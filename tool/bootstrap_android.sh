#!/usr/bin/env bash
# =============================================================================
# Generates the Android platform folder with the current Flutter SDK and applies
# the Misty OS-specific settings that the default template does not have.
#
# Generating (rather than committing) android/ keeps the Gradle/AGP/Kotlin
# template in sync with whatever Flutter version builds the APK.
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

flutter create \
  --platforms=android \
  --org com.matthewcodergamer \
  --project-name micro_os \
  --description "Misty OS - lightweight cloud-native Linux workstation" \
  . >/dev/null

rm -f test/widget_test.dart

# ---- Native X11 surface -----------------------------------------------------
# The desktop renderer is ordinary Android/Java code that talks to the guest's
# X11 bridge over a Unix socket. Keeping it in tool/android-src makes the generated
# Android project small and reproducible.
X11_VIEW_DIR="android/app/src/main/java/com/matthewcodergamer/micro_os"
mkdir -p "$X11_VIEW_DIR"
install -m 644 \
  tool/android-src/com/matthewcodergamer/micro_os/MicroOSX11View.java \
  "$X11_VIEW_DIR/MicroOSX11View.java"
install -m 644 \
  tool/android-src/com/matthewcodergamer/micro_os/MicroOSAudio.java \
  "$X11_VIEW_DIR/MicroOSAudio.java"
install -m 644 \
  tool/android-src/com/matthewcodergamer/micro_os/MicroOSBluetooth.java \
  "$X11_VIEW_DIR/MicroOSBluetooth.java"
install -m 644 \
  tool/android-src/com/matthewcodergamer/micro_os/MicroOSImport.java \
  "$X11_VIEW_DIR/MicroOSImport.java"
install -m 644 \
  tool/android-src/com/matthewcodergamer/micro_os/MicroOSVpn.java \
  "$X11_VIEW_DIR/MicroOSVpn.java"

# ---- Stream large bundled assets through Android AssetManager ---------------
# Flutter's rootBundle.load() materializes a whole asset in Dart memory. The
# pre-baked rootfs is hundreds of MB, so copy it to app-private storage using a
# native 64 KiB buffer on a worker thread instead.
MAIN_ACTIVITY="android/app/src/main/kotlin/com/matthewcodergamer/micro_os/MainActivity.kt"
mkdir -p "$(dirname "$MAIN_ACTIVITY")"
cat > "$MAIN_ACTIVITY" <<'KOTLIN'
package com.matthewcodergamer.micro_os

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val assetCopyExecutor = Executors.newSingleThreadExecutor()
    private val clipboardExecutor = Executors.newSingleThreadExecutor()
    private var audio: MicroOSAudio? = null
    private var bluetooth: MicroOSBluetooth? = null
    private var importer: MicroOSImport? = null
    private var vpn: MicroOSVpn? = null

    /**
     * The picture on the Android clipboard, if any. Apps put images there as a
     * content:// URI (Chrome, Photos, a screenshot), so read it through the
     * resolver instead of assuming the clipboard holds text.
     */
    private fun clipboardImageUri(): Uri? {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip ?: return null
        val description = clip.description
        for (index in 0 until description.mimeTypeCount) {
            if (description.getMimeType(index).startsWith("image/")) {
                for (item in 0 until clip.itemCount) {
                    clip.getItemAt(item).uri?.let { return it }
                }
            }
        }
        for (item in 0 until clip.itemCount) {
            val uri = clip.getItemAt(item).uri ?: continue
            if (contentResolver.getType(uri)?.startsWith("image/") == true) return uri
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "microos/x11",
            MicroOSX11View.Factory(flutterEngine.dartExecutor.binaryMessenger),
        )
        audio = MicroOSAudio(flutterEngine.dartExecutor.binaryMessenger)
        bluetooth = MicroOSBluetooth(this, flutterEngine.dartExecutor.binaryMessenger)
        bluetooth?.start()
        importer = MicroOSImport(this, flutterEngine.dartExecutor.binaryMessenger)
        vpn = MicroOSVpn(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "microos/rootfs")
            .setMethodCallHandler { call, result ->
                if (call.method == "assetRange") {
                    // Where an uncompressed asset sits inside the APK, so Dart
                    // can stream the Linux image in place instead of copying
                    // gigabytes first. Compressed assets have no file range:
                    // answer null and Dart falls back to copyAssetToFile.
                    val path = call.argument<String>("assetPath")
                    if (path.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    try {
                        assets.openFd(path).use { fd ->
                            val apk = try {
                                android.system.Os.readlink("/proc/self/fd/" + fd.parcelFileDescriptor.fd)
                            } catch (e: Exception) {
                                applicationInfo.sourceDir
                            }
                            result.success(
                                mapOf(
                                    "path" to apk,
                                    "offset" to fd.startOffset,
                                    "length" to fd.length,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        result.success(null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "copyAssetToFile") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val assetPath = call.argument<String>("assetPath")
                val destinationPath = call.argument<String>("destinationPath")
                if (assetPath.isNullOrBlank() || destinationPath.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "assetPath and destinationPath are required", null)
                    return@setMethodCallHandler
                }

                assetCopyExecutor.execute {
                    try {
                        val destination = File(destinationPath)
                        destination.parentFile?.mkdirs()
                        assets.open(assetPath).use { input ->
                            FileOutputStream(destination).use { output ->
                                val buffer = ByteArray(64 * 1024)
                                while (true) {
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    output.write(buffer, 0, count)
                                }
                                output.fd.sync()
                            }
                        }
                        runOnUiThread { result.success(destination.length()) }
                    } catch (error: Exception) {
                        runOnUiThread {
                            result.error("ASSET_COPY_FAILED", error.message, null)
                        }
                    }
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "microos/session")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            val intent = Intent(this, MicroOSSessionService::class.java)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("SESSION_START_FAILED", error.message, null)
                        }
                    }
                    "stop" -> {
                        result.success(stopService(Intent(this, MicroOSSessionService::class.java)))
                    }
                    "scanMedia" -> {
                        // A picture saved into shared storage (Save to Phone in
                        // the screenshot viewer) shows up in Photos right away.
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            android.media.MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Pictures on the Android clipboard, shared with the guest apps:
        // OpenCode references and Files copy/paste are the main users.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "microos/clipboard")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasImage" -> {
                        try {
                            result.success(clipboardImageUri() != null)
                        } catch (error: Exception) {
                            result.error("CLIPBOARD_FAILED", error.message, null)
                        }
                    }
                    "readImage" -> {
                        val destination = call.argument<String>("path")
                        if (destination.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "path is required", null)
                            return@setMethodCallHandler
                        }
                        clipboardExecutor.execute {
                            try {
                                val uri = clipboardImageUri()
                                    ?: throw IllegalStateException("The clipboard has no image")
                                val bitmap = contentResolver.openInputStream(uri)?.use {
                                    BitmapFactory.decodeStream(it)
                                } ?: throw IllegalStateException("Could not decode the clipboard image")
                                val file = File(destination)
                                file.parentFile?.mkdirs()
                                FileOutputStream(file).use { output ->
                                    if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                                        throw IllegalStateException("Could not write the image")
                                    }
                                    output.fd.sync()
                                }
                                val answer = mapOf(
                                    "width" to bitmap.width,
                                    "height" to bitmap.height,
                                )
                                bitmap.recycle()
                                runOnUiThread { result.success(answer) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.error("CLIPBOARD_FAILED", error.message, null)
                                }
                            }
                        }
                    }
                    "writeImage" -> {
                        val source = call.argument<String>("path")
                        if (source.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "path is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(source)
                            if (!file.isFile) {
                                throw IllegalStateException("The image file does not exist")
                            }
                            // FileProvider hands other apps a readable
                            // content:// URI; plain file paths are private.
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.microosfiles",
                                file,
                            )
                            val clip = ClipData.newUri(contentResolver, file.name, uri)
                            val clipboard =
                                getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            clipboard.setPrimaryClip(clip)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("CLIPBOARD_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // The Android document picker owns its own request codes. Everything
        // else goes back to Flutter's plugin registry.
        if (importer?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        // WireGuard's remote-control permission is requested by MicroOSVpn;
        // answer its pending call before Flutter's plugins see the result.
        if (vpn?.onRequestPermissionsResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        audio?.dispose()
        audio = null
        bluetooth?.dispose()
        bluetooth = null
        importer?.dispose()
        importer = null
        vpn?.dispose()
        vpn = null
        assetCopyExecutor.shutdown()
        clipboardExecutor.shutdown()
        super.onDestroy()
    }
}
KOTLIN

SESSION_SERVICE="android/app/src/main/kotlin/com/matthewcodergamer/micro_os/MicroOSSessionService.kt"
cat > "$SESSION_SERVICE" <<'KOTLIN'
package com.matthewcodergamer.micro_os

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder

class MicroOSSessionService : Service() {
    companion object {
        private const val CHANNEL_ID = "microos_linux_session"
        private const val NOTIFICATION_ID = 4201
        private const val ACTION_STOP = "com.matthewcodergamer.micro_os.STOP_BACKGROUND_PROTECTION"
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Misty OS Linux session",
                NotificationManager.IMPORTANCE_LOW
            )
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        startForeground(NOTIFICATION_ID, buildNotification())
        return START_STICKY
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, MicroOSSessionService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("MicroOS Linux session")
            .setContentText("Your Linux session is active in the background")
            .setContentIntent(openPendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(
                Notification.Action.Builder(null, "Stop protection", stopPendingIntent).build()
            )
            .build()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
KOTLIN

python3 - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
manifest = os.path.join(root, "android/app/src/main/AndroidManifest.xml")
gradle_kts = os.path.join(root, "android/app/build.gradle.kts")
gradle_groovy = os.path.join(root, "android/app/build.gradle")

# ---- Manifest ---------------------------------------------------------------
with open(manifest) as f:
    xml = f.read()

permissions = """    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"/>
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"/>
    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="com.wireguard.android.permission.CONTROL_TUNNELS"/>
"""
if "MANAGE_EXTERNAL_STORAGE" not in xml:
    xml = re.sub(r"(<manifest[^>]*>)", r"\1\n" + permissions, xml, count=1)

# Control Center's Bluetooth tile talks to the real radio (state + enable
# dialog). Android 12+ needs the runtime BLUETOOTH_CONNECT permission.
# WireGuard's CONTROL_TUNNELS is a dangerous permission, so the app must
# declare it before Android will show the allow dialog. Check it on its own:
# a reused local tree may already have the storage permissions above.
if "com.wireguard.android.permission.CONTROL_TUNNELS" not in xml:
    xml = re.sub(
        r"(<manifest[^>]*>)",
        r'\1\n    <uses-permission android:name="com.wireguard.android.permission.CONTROL_TUNNELS"/>',
        xml,
        count=1,
    )

if "BLUETOOTH_CONNECT" not in xml:
    bluetooth = """    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30"/>
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30"/>
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN"/>
    <uses-feature android:name="android.hardware.bluetooth" android:required="false"/>
"""
    xml = re.sub(r"(<manifest[^>]*>)", r"\1\n" + bluetooth, xml, count=1)

# VPN apps are invisible to queryIntentServices without package visibility.
# The queries also let the Control Center list every installed VpnService.
if "<queries>" not in xml:
    queries = """    <queries>
        <intent>
            <action android:name="android.net.VpnService"/>
        </intent>
        <intent>
            <action android:name="android.intent.action.VIEW"/>
            <data android:scheme="https"/>
        </intent>
        <package android:name="com.wireguard.android"/>
        <package android:name="ch.protonvpn.android"/>
        <package android:name="net.openvpn.openvpn"/>
        <package android:name="com.tailscale.ipn"/>
    </queries>
"""
    xml = re.sub(r"(<manifest[^>]*>)", r"\1\n" + queries, xml, count=1)

# Keep the native session service in every generated Android project.
if "MicroOSSessionService" not in xml:
    xml = xml.replace(
        "</application>",
        """        <service
            android:name=".MicroOSSessionService"
            android:enabled="true"
            android:exported="false"
            android:stopWithTask="false"/>
    </application>""",
        1,
    )

xml = xml.replace('android:label="micro_os"', 'android:label="Misty OS"')

# FileProvider for Copy Image: other apps (Photos, chat) get a readable
# content:// URI instead of an app-private path.
if "microosfiles" not in xml:
    xml = xml.replace(
        "</application>",
        """        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.microosfiles"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/microos_file_paths"/>
        </provider>
    </application>""",
        1,
    )

# The mobile keyboard must not resize the Android activity frame by frame.
# Flutter still receives viewInsets and lays the desktop out once the keyboard
# settles (see DesktopScreen), so windows stay visible above the keyboard
# without the terminal reflowing on every animation frame.
if "windowSoftInputMode" not in xml:
    xml = xml.replace(
        'android:name=".MainActivity"',
        'android:name=".MainActivity"\n            android:windowSoftInputMode="adjustNothing"',
        1,
    )
else:
    xml = re.sub(
        r'android:windowSoftInputMode="[^"]*"',
        'android:windowSoftInputMode="adjustNothing"',
        xml,
        count=1,
    )

if "usesCleartextTraffic" not in xml:
    xml = xml.replace(
        "<application",
        '<application\n        android:usesCleartextTraffic="true"\n        android:largeHeap="true"\n        android:requestLegacyExternalStorage="true"',
        1,
    )

# Legacy storage access is what lets the guest and Finder read shared storage
# with targetSdk 28. Keep it even when an older manifest already has cleartext.
if "requestLegacyExternalStorage" not in xml:
    xml = xml.replace(
        "<application",
        '<application\n        android:requestLegacyExternalStorage="true"',
        1,
    )

# Impeller is the default on modern Flutter, but pinning it makes the intent
# explicit and keeps the X11 surface from falling back to the legacy renderer.
if "EnableImpeller" not in xml:
    xml = xml.replace(
        "</application>",
        '        <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="true"/>\n    </application>',
        1,
    )

with open(manifest, "w") as f:
    f.write(xml)

# ---- Adaptive launcher icon -------------------------------------------------
# android/ is generated during CI, so create the icon resources after flutter create.
res = os.path.join(root, "android/app/src/main/res")
os.makedirs(os.path.join(res, "mipmap-anydpi-v26"), exist_ok=True)
os.makedirs(os.path.join(res, "drawable"), exist_ok=True)
os.makedirs(os.path.join(res, "values"), exist_ok=True)
os.makedirs(os.path.join(res, "xml"), exist_ok=True)

# Files Copy Image can hand out: the guest rootfs lives under files/, and
# /mnt/android is the shared external storage.
with open(os.path.join(res, "xml/microos_file_paths.xml"), "w") as f:
    f.write("""<paths xmlns:android="http://schemas.android.com/apk/res/android">
    <files-path name="files" path="."/>
    <cache-path name="cache" path="."/>
    <external-path name="external" path="."/>
</paths>
""")

with open(os.path.join(res, "mipmap-anydpi-v26/ic_launcher.xml"), "w") as f:
    f.write("""<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/microos_icon_background"/>
    <foreground android:drawable="@drawable/microos_icon_foreground"/>
</adaptive-icon>
""")

with open(os.path.join(res, "drawable/microos_icon_foreground.xml"), "w") as f:
    f.write("""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#00000000" android:strokeColor="#FFFFFFFF"
        android:strokeWidth="4" android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:pathData="M24,29 Q24,24 29,24 L79,24 Q84,24 84,29 L84,75 Q84,80 79,80 L29,80 Q24,80 24,75 Z"/>
    <path android:fillColor="#FF66B7FF"
        android:pathData="M37,43 L47,52 L37,61 L41,65 L55,52 L41,39 Z"/>
    <path android:fillColor="#FFFFFFFF"
        android:pathData="M59,62 L75,62 L75,67 L59,67 Z"/>
    <path android:fillColor="#FF66B7FF"
        android:pathData="M32,88 L76,88 L76,92 L32,92 Z"/>
</vector>
""")

colors = os.path.join(res, "values/colors.xml")
if os.path.exists(colors):
    with open(colors) as f:
        color_xml = f.read()
else:
    color_xml = '<resources>\n</resources>\n'
if "microos_icon_background" not in color_xml:
    color_xml = color_xml.replace(
        "</resources>",
        '    <color name="microos_icon_background">#101522</color>\n</resources>',
    )
with open(colors, "w") as f:
    f.write(color_xml)

# ---- Gradle: minSdk 26, targetSdk 28 ---------------------------------------
# targetSdk 28 is deliberate and is what Termux does: Android 10+ forbids
# execve() of files inside the app data dir for targetSdk >= 29, and the proot
# rootfs lives there. This is a sideload-only build.
target = gradle_kts if os.path.exists(gradle_kts) else gradle_groovy
with open(target) as f:
    g = f.read()

g = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 26", g)
g = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 26", g)
g = re.sub(r"targetSdk\s*=\s*flutter\.targetSdkVersion", "targetSdk = 28", g)
g = re.sub(r"targetSdkVersion\s+flutter\.targetSdkVersion", "targetSdkVersion 28", g)

# Plugins are compiled against their own pinned compileSdk (34 in several of
# them), while flutter_plugin_android_lifecycle now demands 36. Force 36 here
# and in every subproject below.
g = re.sub(r"compileSdk\s*=\s*flutter\.compileSdkVersion", "compileSdk = 36", g)
g = re.sub(r"compileSdkVersion\s+flutter\.compileSdkVersion", "compileSdkVersion 36", g)

# Pin the NDK to the version the workflow installs, whichever form the
# template uses.
g = re.sub(r'ndkVersion\s*=\s*flutter\.ndkVersion',
           'ndkVersion = "28.2.13676358"', g)
g = re.sub(r'ndkVersion\s+flutter\.ndkVersion',
           'ndkVersion "28.2.13676358"', g)

if "ndkVersion" not in g:
    g = re.sub(r"(compileSdk\s*=\s*flutter\.compileSdkVersion)",
               r"\1\n    ndkVersion = \"28.2.13676358\"", g, count=1)
    g = re.sub(r"(compileSdkVersion\s+flutter\.compileSdkVersion)",
               r"\1\n    ndkVersion \"28.2.13676358\"", g, count=1)

# Release signing. With MICROOS_KEYSTORE_PATH (and the passwords) in the
# environment, release APKs are signed with that permanent key, so each new
# build installs over the previous one and the app can be registered for
# Android developer verification / Play. Without it the Flutter template's
# debug key is used, which differs on every CI machine: Android then refuses
# to update an installed copy ("App not installed").
if target.endswith(".kts"):
    g += '''
android {
    signingConfigs {
        create("misty") {
            val ks = System.getenv("MICROOS_KEYSTORE_PATH")
            if (ks != null && file(ks).exists()) {
                storeFile = file(ks)
                storePassword = System.getenv("MICROOS_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("MICROOS_KEY_ALIAS")
                keyPassword = System.getenv("MICROOS_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        getByName("release") {
            val ks = System.getenv("MICROOS_KEYSTORE_PATH")
            if (ks != null && file(ks).exists()) {
                signingConfig = signingConfigs.getByName("misty")
            }
        }
    }
}
'''
else:
    g += '''
android {
    signingConfigs {
        misty {
            def ks = System.getenv("MICROOS_KEYSTORE_PATH")
            if (ks != null && file(ks).exists()) {
                storeFile file(ks)
                storePassword System.getenv("MICROOS_KEYSTORE_PASSWORD")
                keyAlias System.getenv("MICROOS_KEY_ALIAS")
                keyPassword System.getenv("MICROOS_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            def ks = System.getenv("MICROOS_KEYSTORE_PATH")
            if (ks != null && file(ks).exists()) {
                signingConfig signingConfigs.misty
            }
        }
    }
}
'''


# Store the zstd parts of the Linux image uncompressed in the APK: they are
# already compressed, and stored entries can be read in place through
# AssetManager.openFd (see "assetRange" above) instead of being copied out.
if target.endswith(".kts"):
    g += '\nandroid { androidResources { noCompress += listOf("zst") } }\n'
else:
    g += "\nandroid { androidResources { noCompress 'zst' } }\n"

# targetSdk 28 is required by the current proot execution model. Suppress only
# the Play-Store target-SDK lint rule so sideload release APKs can be built;
# this does not make the APK Play-Store compliant.
if target.endswith(".kts"):
    g += '\nandroid { lint { disable += "ExpiredTargetSdkVersion" } }\n'
else:
    g += "\nandroid { lint { disable 'ExpiredTargetSdkVersion' } }\n"

with open(target, "w") as f:
    f.write(g)

print("patched:", manifest)
print("patched:", target)

# ---- compileSdk alignment lives in tool/patch_plugins.sh ----------------
# Plugin modules that pin an old compileSdk break AGP's AAR metadata check, but
# the fix has to run *before* Gradle configures anything, so the workflow calls
# tool/patch_plugins.sh right after `flutter pub get`. Patching Gradle from here
# is not possible: the root build script is evaluated after the plugin projects
# ("Cannot run Project.afterEvaluate(Action) when the project is already
# evaluated").
PY

grep -q "targetSdk = 28\|targetSdkVersion 28" android/app/build.gradle.kts android/app/build.gradle 2>/dev/null \
  || { echo "!! could not patch targetSdk, inspect android/app/build.gradle*"; exit 1; }

echo "==> android project ready"
