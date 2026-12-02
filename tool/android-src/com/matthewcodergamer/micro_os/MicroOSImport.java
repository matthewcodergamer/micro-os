package com.matthewcodergamer.micro_os;

import android.app.Activity;
import android.content.ClipData;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Android's Storage Access Framework, bridged into a Misty OS folder.
 *
 * The picker returns content:// URIs. Copying happens here, on a worker
 * thread, straight into the host directory that backs the guest folder, so
 * Finder, the terminal and the Linux desktop see the same files. Folders are
 * walked with DocumentsContract and keep their structure; name collisions get
 * " (2)", " (3)" instead of overwriting.
 */
public final class MicroOSImport implements MethodChannel.MethodCallHandler {
    public static final int REQUEST_FILES = 0x4D01;
    public static final int REQUEST_FOLDER = 0x4D02;

    private final Activity activity;
    private final ContentResolver resolver;
    private final MethodChannel channel;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final AtomicBoolean copying = new AtomicBoolean(false);
    private volatile boolean cancelled = false;

    private MethodChannel.Result pending;
    private boolean pickingFolder;

    MicroOSImport(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        this.resolver = activity.getContentResolver();
        this.channel = new MethodChannel(messenger, "microos/import");
        this.channel.setMethodCallHandler(this);
    }

    void dispose() {
        MethodChannel.Result waiting = pending;
        pending = null;
        if (waiting != null) {
            try {
                waiting.error("DISPOSED", "The activity closed.", null);
            } catch (Exception ignored) {
                // The engine is already gone.
            }
        }
        channel.setMethodCallHandler(null);
        executor.shutdown();
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "isSupported":
                result.success(true);
                break;
            case "pickFiles":
                pick(false, result);
                break;
            case "pickFolder":
                pick(true, result);
                break;
            case "copy":
                startCopy(call, result);
                break;
            case "cancel":
                cancelled = true;
                result.success(true);
                break;
            default:
                result.notImplemented();
                break;
        }
    }

    private void pick(boolean folder, MethodChannel.Result result) {
        if (pending != null) {
            result.error("BUSY", "Another import picker is already open.", null);
            return;
        }
        Intent intent;
        if (folder) {
            intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
        } else {
            intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType("*/*");
            intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        intent.addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        pending = result;
        pickingFolder = folder;
        try {
            activity.startActivityForResult(
                intent,
                folder ? REQUEST_FOLDER : REQUEST_FILES
            );
        } catch (Exception error) {
            pending = null;
            result.error("NO_PICKER", error.getMessage(), null);
        }
    }

    /**
     * Forwards the picker result. Returns true when the code belongs to this
     * class, so MainActivity can fall through to Flutter for everything else.
     */
    boolean onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQUEST_FILES && requestCode != REQUEST_FOLDER) {
            return false;
        }
        MethodChannel.Result result = pending;
        pending = null;
        if (result == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null);
            return true;
        }

        if (pickingFolder) {
            Uri uri = data.getData();
            if (uri != null) {
                try {
                    resolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    );
                } catch (Exception ignored) {
                    // Not every provider offers persistable grants. The copy
                    // starts immediately while the temporary grant is alive.
                }
            }
            result.success(uri == null ? null : uri.toString());
            return true;
        }

        ArrayList<String> uris = new ArrayList<>();
        ClipData clip = data.getClipData();
        if (clip != null) {
            for (int i = 0; i < clip.getItemCount(); i++) {
                Uri uri = clip.getItemAt(i).getUri();
                if (uri == null) continue;
                uris.add(uri.toString());
                takeGrant(uri);
            }
        } else if (data.getData() != null) {
            uris.add(data.getData().toString());
            takeGrant(data.getData());
        }
        result.success(uris);
        return true;
    }

    private void takeGrant(Uri uri) {
        try {
            resolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION
            );
        } catch (Exception ignored) {
            // The temporary picker grant covers the copy.
        }
    }

    private void startCopy(MethodCall call, MethodChannel.Result result) {
        List<String> uris = call.argument("uris");
        String destination = call.argument("destination");
        if (uris == null || uris.isEmpty() || destination == null || destination.isEmpty()) {
            result.error("INVALID_ARGUMENT", "uris and destination are required", null);
            return;
        }
        if (!copying.compareAndSet(false, true)) {
            result.error("BUSY", "An import is already running.", null);
            return;
        }
        final List<String> sources = new ArrayList<>(uris);
        cancelled = false;
        executor.execute(() -> {
            try {
                Map<String, Object> summary = copyAll(sources, new File(destination));
                activity.runOnUiThread(() -> result.success(summary));
            } catch (Exception error) {
                activity.runOnUiThread(() -> result.error(
                    "IMPORT_FAILED",
                    error.getMessage() == null ? "The import failed." : error.getMessage(),
                    null
                ));
            } finally {
                copying.set(false);
            }
        });
    }

    private Map<String, Object> copyAll(List<String> uris, File destination) throws IOException {
        if (!destination.exists() && !destination.mkdirs()) {
            throw new IOException("Could not create " + destination.getAbsolutePath());
        }
        if (!destination.isDirectory()) {
            throw new IOException("The import destination is not a folder.");
        }

        Progress progress = new Progress();
        List<String> names = new ArrayList<>();
        for (String value : uris) {
            if (cancelled) throw new IOException("Import cancelled.");
            if (progress.files + progress.folders > 500000) {
                throw new IOException("Too many items to import.");
            }
            Uri uri = Uri.parse(value);
            File created = null;
            try {
                if (DocumentsContract.isTreeUri(uri)) {
                    String documentId = DocumentsContract.getTreeDocumentId(uri);
                    Uri rootUri = DocumentsContract.buildDocumentUriUsingTree(uri, documentId);
                    String name = displayName(rootUri);
                    if (name == null || name.trim().isEmpty()) name = "Imported Folder";
                    File folder = unique(destination, sanitize(name));
                    created = folder;
                    if (!folder.mkdirs()) {
                        throw new IOException("Could not create " + folder.getName());
                    }
                    progress.folders++;
                    names.add(folder.getName());
                    copyTree(uri, documentId, folder, progress, 0);
                } else {
                    String name = displayName(uri);
                    if (name == null || name.trim().isEmpty()) name = "Imported file";
                    File file = unique(destination, sanitize(name));
                    created = file;
                    progress.files++;
                    progress.current = file.getName();
                    copyFile(uri, file, progress);
                    names.add(file.getName());
                }
            } catch (Exception error) {
                // Never leave a half-copied item in the user's folder.
                if (created != null) deleteRecursively(created);
                throw error;
            }
            report(progress);
        }

        Map<String, Object> summary = new HashMap<>();
        summary.put("names", names);
        summary.put("files", progress.files);
        summary.put("folders", progress.folders);
        summary.put("bytes", progress.bytes);
        return summary;
    }

    /** Copies one picked folder's children, recursing into subfolders. */
    private void copyTree(
            Uri treeUri,
            String parentDocumentId,
            File target,
            Progress progress,
            int depth
    ) throws IOException {
        // A destination inside the source tree can otherwise recurse into its
        // own copy until the disk fills. Real folders are never this deep.
        if (depth > 64) {
            throw new IOException("The folder is nested too deeply to import.");
        }
        if (progress.files + progress.folders > 500000) {
            throw new IOException("The folder has too many items to import.");
        }
        Uri childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            parentDocumentId
        );
        String[] projection = new String[]{
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        };
        try (Cursor cursor = resolver.query(childrenUri, projection, null, null, null)) {
            if (cursor == null) {
                throw new IOException("Android did not list the folder's contents.");
            }
            int idColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID);
            int nameColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME);
            int typeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE);
            while (cursor.moveToNext()) {
                if (cancelled) throw new IOException("Import cancelled.");
                if (progress.files + progress.folders > 500000) {
                    throw new IOException("Too many items to import.");
                }
                String documentId = idColumn >= 0 ? cursor.getString(idColumn) : null;
                if (documentId == null) continue;
                String name = nameColumn >= 0 ? cursor.getString(nameColumn) : null;
                String type = typeColumn >= 0 ? cursor.getString(typeColumn) : null;
                Uri childUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId);
                if (type == null) type = resolver.getType(childUri);
                File child = unique(target, sanitize(name == null ? "Imported" : name));
                if (DocumentsContract.Document.MIME_TYPE_DIR.equals(type)) {
                    if (!child.mkdirs() && !child.isDirectory()) {
                        throw new IOException("Could not create " + child.getName());
                    }
                    progress.folders++;
                    copyTree(treeUri, documentId, child, progress, depth + 1);
                } else {
                    progress.files++;
                    progress.current = child.getName();
                    copyFile(childUri, child, progress);
                }
                report(progress);
            }
        }
    }

    private void copyFile(Uri source, File target, Progress progress) throws IOException {
        long before = progress.bytes;
        long lastReport = before;
        try (InputStream input = resolver.openInputStream(source)) {
            if (input == null) throw new IOException("Could not read " + displayName(source));
            try (FileOutputStream output = new FileOutputStream(target)) {
                byte[] buffer = new byte[128 * 1024];
                int read;
                while ((read = input.read(buffer)) != -1) {
                    if (cancelled) throw new IOException("Import cancelled.");
                    output.write(buffer, 0, read);
                    progress.bytes += read;
                    // A single huge video should still show movement.
                    if (progress.bytes - lastReport >= 8L * 1024 * 1024) {
                        lastReport = progress.bytes;
                        report(progress);
                    }
                }
                output.getFD().sync();
            }
        } catch (IOException error) {
            // Leave no half-written file in the user's folder.
            //noinspection ResultOfMethodCallIgnored
            target.delete();
            throw error;
        }
        if (progress.bytes == before && target.length() == 0) {
            target.setLastModified(System.currentTimeMillis());
        }
    }

    private void report(Progress progress) {
        Map<String, Object> value = new HashMap<>();
        value.put("name", progress.current == null ? "" : progress.current);
        value.put("files", progress.files);
        value.put("folders", progress.folders);
        value.put("bytes", progress.bytes);
        activity.runOnUiThread(() -> {
            try {
                channel.invokeMethod("progress", value);
            } catch (Exception ignored) {
                // The Dart side may have closed the progress sheet.
            }
        });
    }

    private String displayName(Uri uri) {
        try (Cursor cursor = resolver.query(
                uri,
                new String[]{OpenableColumns.DISPLAY_NAME},
                null,
                null,
                null
        )) {
            if (cursor != null && cursor.moveToFirst()) {
                int index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (index >= 0) {
                    String name = cursor.getString(index);
                    if (name != null && !name.isEmpty()) return name;
                }
            }
        } catch (Exception ignored) {
            // Fall back to the URI's last path segment below.
        }
        String segment = uri.getLastPathSegment();
        return segment == null ? null : Uri.decode(segment);
    }

    /** Keeps provider names inside the destination folder. */
    private static String sanitize(String name) {
        String clean = name.replace('/', '_').replace('\\', '_').replace("\u0000", "");
        clean = clean.trim();
        if (clean.isEmpty() || clean.equals(".") || clean.equals("..")) {
            return "Imported";
        }
        // ext4 caps a name at 255 bytes, not characters. Leave room for the
        // " (9999)" collision suffix, so CJK and emoji names stay valid.
        return truncateUtf8(clean, 120);
    }

    private static String truncateUtf8(String value, int maxBytes) {
        if (value.getBytes(StandardCharsets.UTF_8).length <= maxBytes) return value;
        StringBuilder out = new StringBuilder();
        int bytes = 0;
        for (int index = 0; index < value.length(); ) {
            int codePoint = value.codePointAt(index);
            int length = new String(Character.toChars(codePoint))
                    .getBytes(StandardCharsets.UTF_8).length;
            if (bytes + length > maxBytes) break;
            out.appendCodePoint(codePoint);
            bytes += length;
            index += Character.charCount(codePoint);
        }
        return out.length() == 0 ? "Imported" : out.toString();
    }

    private static void deleteRecursively(File target) {
        if (target == null || !target.exists()) return;
        if (target.isDirectory()) {
            File[] children = target.listFiles();
            if (children != null) {
                for (File child : children) deleteRecursively(child);
            }
        }
        //noinspection ResultOfMethodCallIgnored
        target.delete();
    }

    private static File unique(File directory, String name) {
        File candidate = new File(directory, name);
        if (!candidate.exists()) return candidate;
        int dot = name.lastIndexOf('.');
        String base = dot > 0 ? name.substring(0, dot) : name;
        String extension = dot > 0 ? name.substring(dot) : "";
        for (int index = 2; index < 10000; index++) {
            candidate = new File(directory, base + " (" + index + ")" + extension);
            if (!candidate.exists()) return candidate;
        }
        return new File(directory, base + " " + System.currentTimeMillis() + extension);
    }

    private static final class Progress {
        int files;
        int folders;
        long bytes;
        String current = "";
    }
}
