package com.meshsonar.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Android's Battery Saver for the battery profile (lib/platform/low_power_mode.dart), the twin of LowPowerModeChannel in
 * AppDelegate.swift: `isOn` answers the current state, the event channel sends it on listen and on every change.
 */
class PowerSaveChannel(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val app = context.applicationContext
    private val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
    private var receiver: BroadcastReceiver? = null

    init {
        MethodChannel(messenger, "meshsonar/power").setMethodCallHandler { call, result ->
            if (call.method == "isOn") result.success(power.isPowerSaveMode) else result.notImplemented()
        }
        EventChannel(messenger, "meshsonar/power/events").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        events.success(power.isPowerSaveMode)
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = events.success(power.isPowerSaveMode)
        }
        // A system broadcast: it reaches a receiver registered this way on every Android version.
        app.registerReceiver(receiver, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED))
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let(app::unregisterReceiver)
        receiver = null
    }
}
