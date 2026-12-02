package com.matthewcodergamer.micro_os;

import android.Manifest;
import android.app.Activity;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.os.Build;
import android.provider.Settings;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Bridges the phone's Bluetooth radio to the Control Center.
 *
 * Android 13+ forbids silent radio toggles for ordinary apps, so this class
 * reports the real adapter state and opens the system enable dialog or the
 * Bluetooth settings instead of pretending the switch is local.
 * ACTION_STATE_CHANGED is forwarded to Dart, so the tile updates live when the
 * user changes Bluetooth from Quick Settings or another app.
 */
public final class MicroOSBluetooth {
    private final Activity activity;
    private final MethodChannel channel;
    private final BluetoothAdapter adapter;
    private final BroadcastReceiver receiver;
    private boolean registered;

    MicroOSBluetooth(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        this.channel = new MethodChannel(messenger, "microos/bluetooth");
        BluetoothManager manager =
                (BluetoothManager) activity.getSystemService(Context.BLUETOOTH_SERVICE);
        this.adapter = manager == null ? null : manager.getAdapter();
        this.receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (BluetoothAdapter.ACTION_STATE_CHANGED.equals(intent.getAction())) {
                    channel.invokeMethod("stateChanged", state());
                }
            }
        };
        channel.setMethodCallHandler(this::onMethodCall);
    }

    private boolean canReadState() {
        if (adapter == null) return false;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)
                    == PackageManager.PERMISSION_GRANTED;
        }
        return true;
    }

    private String state() {
        if (adapter == null) return "unsupported";
        if (!canReadState()) return "unauthorized";
        try {
            switch (adapter.getState()) {
                case BluetoothAdapter.STATE_ON:
                    return "on";
                case BluetoothAdapter.STATE_TURNING_ON:
                    return "turningOn";
                case BluetoothAdapter.STATE_TURNING_OFF:
                    return "turningOff";
                default:
                    return "off";
            }
        } catch (SecurityException e) {
            return "unauthorized";
        }
    }

    private void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "state":
                result.success(state());
                break;
            case "requestEnable":
                result.success(requestEnable());
                break;
            case "openSettings":
                result.success(openSettings());
                break;
            default:
                result.notImplemented();
        }
    }

    private boolean requestEnable() {
        if (!canReadState()) return false;
        try {
            activity.startActivity(new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE));
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private boolean openSettings() {
        try {
            activity.startActivity(new Intent(Settings.ACTION_BLUETOOTH_SETTINGS));
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    /** Registers for radio state changes. Call once from the activity. */
    void start() {
        if (registered) return;
        IntentFilter filter = new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // ACTION_STATE_CHANGED is sent by the Bluetooth stack, not our
                // own app, so NOT_EXPORTED would silently drop every update.
                activity.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED);
            } else {
                activity.registerReceiver(receiver, filter);
            }
            registered = true;
        } catch (Exception e) {
            // The radio is unavailable; state() still answers "unsupported".
        }
    }

    void dispose() {
        if (registered) {
            try {
                activity.unregisterReceiver(receiver);
            } catch (Exception ignored) {
                // Already unregistered.
            }
            registered = false;
        }
        channel.setMethodCallHandler(null);
    }
}
