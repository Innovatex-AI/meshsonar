package com.meshsonar.app

import android.content.Context
import android.location.Geocoder
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Find sites wizard (lib/ui/plan/modes/wizard.dart, PlatformPlaceFinder): a ZIP code or address looked up on the phone, like
 * ios/Runner/GeocoderChannel.swift. The query goes to the phone's own geocoder only, never to MeshSonar. Answers
 * {lat, lon, label} or null when nothing matched. A phone without a geocoder answers "not implemented", which the wizard
 * words as "cannot look up addresses on this phone".
 */
object GeocoderChannel {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, "app.meshsonar/geocoder").setMethodCallHandler { call, result ->
            val query = call.argument<String>("query")
            if (call.method != "geocode" || query.isNullOrBlank() || !Geocoder.isPresent()) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            worker.execute {
                try {
                    // The blocking call works on every Android version we support; it runs on its own thread.
                    @Suppress("DEPRECATION")
                    val hit = Geocoder(app).getFromLocationName(query, 1)?.firstOrNull { it.hasLatitude() && it.hasLongitude() }
                    val answer: Map<String, Any>? = hit?.let {
                        val label = listOfNotNull(it.locality, it.adminArea, it.postalCode).joinToString(", ")
                        mapOf("lat" to it.latitude, "lon" to it.longitude, "label" to label)
                    }
                    main.post { result.success(answer) }
                } catch (e: IOException) {
                    main.post { result.error("network", null, null) }
                } catch (e: Exception) {
                    main.post { result.error("failed", null, null) }
                }
            }
        }
    }
}
