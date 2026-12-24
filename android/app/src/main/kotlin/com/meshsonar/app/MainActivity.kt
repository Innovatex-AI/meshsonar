package com.meshsonar.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity: the fingerprint and face prompt (local_auth) needs one.
class MainActivity : FlutterFragmentActivity() {
    private var repeaterAlerts: RepeaterAlertsChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        repeaterAlerts?.onNewIntent(intent)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        repeaterAlerts?.onPermissionResult(requestCode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        repeaterAlerts = RepeaterAlertsChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        PowerSaveChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        GeocoderChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.meshsonar/alerts").setMethodCallHandler { call, result ->
            when (call.method) {
                // lib/platform/local_notifications_plugin.dart: "Open settings" when notifications are blocked.
                "openNotificationSettings" -> {
                    val i = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(i)
                    result.success(null)
                }
                // Badge counts are an iOS notion; Android derives them from active notifications.
                "setBadge" -> result.success(null)
                // lib/platform/background_limits.dart: "exempt", or which settings page can lift the limit.
                "backgroundLimit" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    result.success(
                        when {
                            pm.isIgnoringBatteryOptimizations(packageName) -> "exempt"
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> "app"
                            else -> "list"
                        }
                    )
                }
                "openBatterySettings" -> result.success(openBatterySettings())
                else -> result.notImplemented()
            }
        }
        // lib/platform/test_device.dart: Firebase Test Lab (Play's pre-launch checks) sets this system setting on its devices.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.meshsonar/test-device").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTestLab" -> result.success(Settings.System.getString(contentResolver, "firebase.test.lab") == "true")
                else -> result.notImplemented()
            }
        }
    }

    /** The app's engine and its radio link end with this activity: the "Connected to" notification must not outlive them. */
    override fun onDestroy() {
        stopService(Intent().setClassName(this, "com.dexterous.flutterlocalnotifications.ForegroundService"))
        super.onDestroy()
    }

    /** Android 12+: this app's own page (Battery > Unrestricted). Older: the battery optimization list. False if neither opens. */
    private fun openBatterySettings(): Boolean {
        val app = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
        val list = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        val order = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) listOf(app, list) else listOf(list, app)
        for (i in order) {
            try {
                startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // This phone has no such page: try the next one.
            }
        }
        return false
    }
}
