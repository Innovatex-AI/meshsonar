package com.meshsonar.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity: the fingerprint and face prompt (local_auth) needs one.
class MainActivity : FlutterFragmentActivity() {
    private var repeaterAlerts: RepeaterAlertsChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // A link that goes back to the browser is taken off the intent first, so app_links never sees it.
        val back = savedInstanceState == null && backToBrowser(intent)
        if (back) intent = Intent(Intent.ACTION_MAIN)
        super.onCreate(savedInstanceState)
        if (back) finish()
    }

    /**
     * A meshsonar.com link tapped on a web page stays in that browser (docs/LINKS.md): Android hands it to this app, so it is passed
     * back to the browser it came from. True when that browser took it. The same link again within ten seconds stays in the app, so a
     * link can never go round in a circle.
     */
    private fun backToBrowser(link: Intent): Boolean {
        val url = link.data ?: return false
        if (link.action != Intent.ACTION_VIEW || url.scheme != "https") return false
        val from = referrer?.takeIf { it.scheme == "android-app" }?.host ?: return false
        if (from !in BROWSERS) return false
        val now = SystemClock.elapsedRealtime()
        if (url == lastBack && now - lastBackAt < 10_000) return false
        lastBack = url
        lastBackAt = now
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE).setPackage(from).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Opens our own site in the phone's browser: a plain VIEW of it would come straight back to this app. */
    private fun openInBrowser(url: String): Boolean = try {
        startActivity(
            Intent.makeMainSelectorActivity(Intent.ACTION_MAIN, Intent.CATEGORY_APP_BROWSER).setData(Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        true
    } catch (_: Exception) {
        false
    }

    private companion object {
        val BROWSERS = setOf(
            "com.android.chrome", "com.chrome.beta", "com.chrome.dev", "com.chrome.canary", "org.mozilla.firefox", "org.mozilla.firefox_beta",
            "org.mozilla.focus", "com.sec.android.app.sbrowser", "com.sec.android.app.sbrowser.beta", "com.microsoft.emmx", "com.brave.browser",
            "com.opera.browser", "com.opera.mini.native", "com.vivaldi.browser", "com.duckduckgo.mobile.android", "com.kiwibrowser.browser",
        )
        var lastBack: Uri? = null
        var lastBackAt = 0L
    }

    override fun onNewIntent(intent: Intent) {
        if (backToBrowser(intent)) return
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
        // lib/platform/open_url.dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.meshsonar/links").setMethodCallHandler { call, result ->
            when (call.method) {
                "openInBrowser" -> result.success((call.arguments as? String)?.let { openInBrowser(it) } ?: false)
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
