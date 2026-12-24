package com.meshsonar.app

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URI
import java.security.SecureRandom
import java.time.Instant
import kotlin.concurrent.thread

// My repeaters alerts on Android (Dart: lib/platform/push_channel.dart, lib/app/my_repeater_alerts.dart). There is no push: the phone
// asks the server for its own waiting alerts about every 15 minutes, also with the app closed and after a restart, and shows them.
// Server: meshcore-insights docs/PLATFORM_CONTRACT.md "Repeater watch", POST /api/cmh/repeater-watch {token, after}.

/** What the check needs, in a file that is never backed up: the token belongs to this phone alone. */
private class AlertStore(context: Context) {
    private val file = File(context.noBackupFilesDir, "repeater_alerts.json")

    /** 64 hex characters, made once. */
    val token: String
        get() = synchronized(lock) {
            val old = read().optString("token")
            if (old.length == 64) return old
            val bytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
            bytes.joinToString("") { "%02x".format(it) }.also { put("token", it) }
        }

    /** Where to ask; empty = alerts are off. */
    var url: String
        get() = read().optString("url")
        set(v) = put("url", v)

    /** The newest alert shown. */
    var after: Long
        get() = read().optLong("after")
        set(v) = put("after", v)

    private fun read(): JSONObject = synchronized(lock) {
        try {
            JSONObject(file.readText())
        } catch (_: Exception) {
            JSONObject()
        }
    }

    private fun put(name: String, value: Any): Unit = synchronized(lock) {
        val json = read().put(name, value)
        val tmp = File(file.path + ".tmp")
        tmp.writeText(json.toString())
        tmp.renameTo(file)
    }

    private companion object {
        /** The app and the check share the file. */
        val lock = Any()
    }
}

/** The Flutter side of it: channel "app.meshsonar/push", the same calls as on iPhone plus watch / unwatch. */
class RepeaterAlertsChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.meshsonar/push").apply { setMethodCallHandler(::onCall) }
    private var waiting: MethodChannel.Result? = null
    private var launchTap: Map<String, String>? = tapOf(activity.intent)

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "register" -> register(result)
            "status" -> result.success(if (NotificationManagerCompat.from(activity).areNotificationsEnabled()) "authorized" else "notDetermined")
            "takeLaunchTap" -> {
                result.success(launchTap)
                launchTap = null
            }
            "watch" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrEmpty()) return result.error("url", "url required", null)
                AlertStore(activity).url = url
                RepeaterAlertsJob.schedule(activity)
                result.success(null)
            }
            "unwatch" -> {
                AlertStore(activity).url = ""
                RepeaterAlertsJob.cancel(activity)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun register(result: MethodChannel.Result) {
        if (NotificationManagerCompat.from(activity).areNotificationsEnabled()) return result.success(answer())
        val canAsk = Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        if (!canAsk) return result.success(null)
        waiting?.success(null)
        waiting = result
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSION_REQUEST)
    }

    private fun answer() = mapOf("token" to AlertStore(activity).token, "env" to "production")

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != PERMISSION_REQUEST) return
        val on = NotificationManagerCompat.from(activity).areNotificationsEnabled()
        waiting?.success(if (on) answer() else null)
        waiting = null
    }

    /** An alert tapped while the app is open. */
    fun onNewIntent(intent: Intent) {
        tapOf(intent)?.let { channel.invokeMethod("tap", it) }
    }

    private fun tapOf(intent: Intent?): Map<String, String>? {
        // Reopened from Recents, Android hands over the old intent again.
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val key = intent.getStringExtra(EXTRA_KEY) ?: return null
        return mapOf("key" to key, "event" to (intent.getStringExtra(EXTRA_EVENT) ?: "quiet"))
    }

    companion object {
        private const val PERMISSION_REQUEST = 7301
        const val EXTRA_KEY = "app.meshsonar.repeater.key"
        const val EXTRA_EVENT = "app.meshsonar.repeater.event"
    }
}

/** The check itself, run by Android about every 15 minutes while there is a network. */
class RepeaterAlertsJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread(name = "repeater-alerts") {
            try {
                check(applicationContext)
            } catch (_: Exception) {
                // No answer: the alerts wait on the server for the next run.
            }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = false

    companion object {
        private const val JOB_ID = 7301
        private const val PERIOD_MS = 15 * 60_000L
        private const val CHANNEL = "repeater_alerts"

        fun schedule(context: Context) {
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, RepeaterAlertsJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(PERIOD_MS)
                .setPersisted(true)
                .build()
            val jobs = context.getSystemService(JobScheduler::class.java)
            // Scheduling it again would start its 15 minutes over.
            if (jobs.getPendingJob(JOB_ID) == null) jobs.schedule(job)
        }

        fun cancel(context: Context) = context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)

        private fun check(context: Context) {
            val store = AlertStore(context)
            if (store.url.isEmpty()) return cancel(context)
            // Notifications off: leave the alerts on the server until they are on again.
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            val http = URI(store.url).toURL().openConnection() as HttpURLConnection
            try {
                http.requestMethod = "POST"
                http.connectTimeout = 20_000
                http.readTimeout = 20_000
                http.doOutput = true
                http.setRequestProperty("content-type", "application/json")
                val body = JSONObject().put("token", store.token).put("after", store.after)
                http.outputStream.use { it.write(body.toString().toByteArray()) }
                if (http.responseCode != 200) return
                val alerts = JSONObject(http.inputStream.bufferedReader().use { it.readText() }).getJSONArray("alerts")
                for (i in 0 until alerts.length()) {
                    val a = alerts.getJSONObject(i)
                    val id = a.getLong("id")
                    if (id <= store.after) continue
                    show(context, a)
                    store.after = id
                }
            } finally {
                http.disconnect()
            }
        }

        private fun show(context: Context, a: JSONObject) {
            val notes = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                notes.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Repeater alerts", NotificationManager.IMPORTANCE_DEFAULT)
                        .apply { description = "A repeater of yours went quiet, came back, or has a low battery" },
                )
            }
            val key = a.getString("key")
            val event = a.getString("event")
            // One notification per repeater for quiet / back, one for its battery; a newer one takes the older one's place.
            val slot = if (event == "battery") 2 else 1
            val open = Intent(context, MainActivity::class.java)
                .setAction("app.meshsonar.repeater.$key.$slot")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(RepeaterAlertsChannel.EXTRA_KEY, key)
                .putExtra(RepeaterAlertsChannel.EXTRA_EVENT, event)
            val tap = PendingIntent.getActivity(context, slot, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val text = a.getString("body")
            val note = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_meshsonar)
                .setContentTitle(a.getString("title"))
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setWhen(Instant.parse(a.getString("at")).toEpochMilli())
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(tap)
                .build()
            notes.notify(key, slot, note)
        }
    }
}
