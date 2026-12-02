package com.matthewcodergamer.micro_os;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.Uri;
import android.provider.Settings;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The real VPN state behind Control Center, plus one-tap control of WireGuard.
 *
 * Android does not let one app switch another app's VPN on or off: only the
 * app that owns a VpnService may do that. What this bridge can do honestly is
 * read whether a VPN is active, open an installed VPN app, and control a named
 * WireGuard tunnel through WireGuard's documented remote-control intents.
 */
public final class MicroOSVpn implements MethodChannel.MethodCallHandler {
    private static final String CHANNEL = "microos/vpn";
    private static final String WIREGUARD = "com.wireguard.android";
    private static final String WIREGUARD_RECEIVER =
        "com.wireguard.android.model.TunnelManager$IntentReceiver";
    private static final String WIREGUARD_PERMISSION =
        "com.wireguard.android.permission.CONTROL_TUNNELS";
    private static final int REQUEST_WIREGUARD_PERMISSION = 0x4D03;

    private static final String[] KNOWN_VPN_APPS = new String[]{
        "com.wireguard.android",
        "ch.protonvpn.android",
        "net.openvpn.openvpn",
        "com.tailscale.ipn",
        "com.cloudflare.cloudflarewarp",
        "com.windscribe.vpn",
        "org.strongswan.android",
    };

    private final Activity activity;
    private final MethodChannel channel;
    private MethodChannel.Result pendingPermission;

    MicroOSVpn(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        this.channel = new MethodChannel(messenger, CHANNEL);
        this.channel.setMethodCallHandler(this);
    }

    void dispose() {
        if (pendingPermission != null) {
            try {
                pendingPermission.error("DISPOSED", "The activity closed.", null);
            } catch (Exception ignored) {
                // The engine is already gone.
            }
            pendingPermission = null;
        }
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "status":
                result.success(status());
                break;
            case "openApp":
                openApp(call.argument("package"), result);
                break;
            case "openSettings":
                openSettings(result);
                break;
            case "setWireGuard":
                setWireGuard(call, result);
                break;
            case "requestWireGuardPermission":
                requestWireGuardPermission(result);
                break;
            default:
                result.notImplemented();
                break;
        }
    }

    private Map<String, Object> status() {
        Map<String, Object> value = new HashMap<>();
        value.put("active", vpnActive());
        value.put("wireGuardInstalled", installed(WIREGUARD));
        value.put(
            "wireGuardPermission",
            activity.checkSelfPermission(WIREGUARD_PERMISSION)
                == PackageManager.PERMISSION_GRANTED
        );
        value.put("apps", vpnApps());
        return value;
    }

    private boolean vpnActive() {
        try {
            ConnectivityManager manager =
                (ConnectivityManager) activity.getSystemService(Activity.CONNECTIVITY_SERVICE);
            if (manager == null) return false;
            for (Network network : manager.getAllNetworks()) {
                NetworkCapabilities capabilities = manager.getNetworkCapabilities(network);
                if (capabilities != null
                    && capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                    return true;
                }
            }
        } catch (Exception ignored) {
            // Fall through to the interface check below.
        }
        try {
            for (java.net.NetworkInterface network : Collections.list(
                    java.net.NetworkInterface.getNetworkInterfaces())) {
                String name = network.getName();
                if (name != null && (name.startsWith("tun") || name.startsWith("ppp"))) {
                    if (network.isUp() && !network.isLoopback()) return true;
                }
            }
        } catch (Exception ignored) {
            // No interface information is available.
        }
        return false;
    }

    private List<Map<String, Object>> vpnApps() {
        PackageManager manager = activity.getPackageManager();
        Map<String, Map<String, Object>> found = new LinkedHashMap<>();

        Intent serviceIntent = new Intent("android.net.VpnService");
        List<ResolveInfo> services = manager.queryIntentServices(serviceIntent, 0);
        for (ResolveInfo info : services) {
            ServiceInfo service = info.serviceInfo;
            if (service == null || service.packageName == null) continue;
            if (service.packageName.equals(activity.getPackageName())) continue;
            found.put(service.packageName, appEntry(manager, service.packageName, true));
        }
        for (String packageName : KNOWN_VPN_APPS) {
            if (packageName.equals(activity.getPackageName())) continue;
            if (found.containsKey(packageName)) continue;
            if (installed(packageName)) {
                found.put(packageName, appEntry(manager, packageName, false));
            }
        }

        List<Map<String, Object>> apps = new ArrayList<>(found.values());
        apps.sort(Comparator.comparing(
            value -> String.valueOf(value.get("label")).toLowerCase()
        ));
        return apps;
    }

    private Map<String, Object> appEntry(
        PackageManager manager,
        String packageName,
        boolean vpnService
    ) {
        Map<String, Object> entry = new HashMap<>();
        entry.put("package", packageName);
        String label = packageName;
        try {
            label = String.valueOf(manager.getApplicationLabel(
                manager.getApplicationInfo(packageName, 0)
            ));
        } catch (Exception ignored) {
            // Keep the package name.
        }
        entry.put("label", label);
        entry.put("vpnService", vpnService);
        return entry;
    }

    private boolean installed(String packageName) {
        try {
            activity.getPackageManager().getPackageInfo(packageName, 0);
            return true;
        } catch (Exception ignored) {
            return false;
        }
    }

    private void openApp(String packageName, MethodChannel.Result result) {
        if (packageName == null || packageName.isEmpty()) {
            result.error("INVALID_ARGUMENT", "package is required", null);
            return;
        }
        try {
            Intent launch = activity.getPackageManager().getLaunchIntentForPackage(packageName);
            if (launch == null) {
                launch = new Intent(
                    Intent.ACTION_VIEW,
                    Uri.parse("market://details?id=" + packageName)
                );
            }
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            activity.startActivity(launch);
            result.success(true);
        } catch (Exception error) {
            result.error("NO_APP", error.getMessage(), null);
        }
    }

    private void openSettings(MethodChannel.Result result) {
        try {
            activity.startActivity(new Intent(Settings.ACTION_VPN_SETTINGS));
            result.success(true);
        } catch (Exception error) {
            result.error("NO_SETTINGS", error.getMessage(), null);
        }
    }

    private void setWireGuard(MethodCall call, MethodChannel.Result result) {
        String tunnel = call.argument("tunnel");
        Boolean up = call.argument("up");
        if (tunnel == null || tunnel.trim().isEmpty() || up == null) {
            result.error("INVALID_ARGUMENT", "tunnel and up are required", null);
            return;
        }
        if (!installed(WIREGUARD)) {
            result.error("NO_WIREGUARD", "WireGuard is not installed.", null);
            return;
        }
        if (activity.checkSelfPermission(WIREGUARD_PERMISSION)
                != PackageManager.PERMISSION_GRANTED) {
            result.error(
                "PERMISSION_REQUIRED",
                "Allow Misty OS to control WireGuard first.",
                null
            );
            return;
        }
        try {
            Intent intent = new Intent(
                up
                    ? "com.wireguard.android.action.SET_TUNNEL_UP"
                    : "com.wireguard.android.action.SET_TUNNEL_DOWN"
            );
            intent.setComponent(new ComponentName(WIREGUARD, WIREGUARD_RECEIVER));
            intent.putExtra("tunnel", tunnel.trim());
            intent.addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
            activity.sendBroadcast(intent);
            // WireGuard updates tunnel state asynchronously; refresh shortly.
            result.success(true);
        } catch (Exception error) {
            result.error("WIREGUARD_FAILED", error.getMessage(), null);
        }
    }

    private void requestWireGuardPermission(MethodChannel.Result result) {
        if (activity.checkSelfPermission(WIREGUARD_PERMISSION)
                == PackageManager.PERMISSION_GRANTED) {
            result.success(true);
            return;
        }
        if (pendingPermission != null) {
            result.error("BUSY", "A permission dialog is already open.", null);
            return;
        }
        pendingPermission = result;
        try {
            activity.requestPermissions(
                new String[]{WIREGUARD_PERMISSION},
                REQUEST_WIREGUARD_PERMISSION
            );
        } catch (Exception error) {
            pendingPermission = null;
            result.error("PERMISSION_FAILED", error.getMessage(), null);
        }
    }

    /**
     * Answers the permission request started above. Returns true when the code
     * belongs to this class so MainActivity can pass everything else to Flutter.
     */
    boolean onRequestPermissionsResult(int requestCode, int[] grantResults) {
        if (requestCode != REQUEST_WIREGUARD_PERMISSION) return false;
        MethodChannel.Result result = pendingPermission;
        pendingPermission = null;
        if (result != null) {
            result.success(
                grantResults.length > 0
                    && grantResults[0] == PackageManager.PERMISSION_GRANTED
            );
        }
        return true;
    }
}
