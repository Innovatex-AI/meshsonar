package com.meshsonar.app

import android.app.Activity
import android.location.Geocoder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Find sites wizard (lib/ui/plan/modes/wizard.dart, PlatformPlaceFinder): a postal code or address looked up by the phone's own
 * geocoder, never sent to MeshSonar. Answers {lat, lon, label}, or null when nothing matched. The twin of GeocoderChannel.swift.
 */
object GeocoderChannel {
    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "app.meshsonar/geocoder").setMethodCallHandler { call, result ->
            val query = call.argument<String>("query")
            // Not every phone has a geocoder: Dart then says to touch the map instead.
            if (call.method != "geocode" || query.isNullOrEmpty() || !Geocoder.isPresent()) return@setMethodCallHandler result.notImplemented()
            thread(name = "geocoder") {
                val answer: Result<Map<String, Any>?> = runCatching {
                    @Suppress("DEPRECATION") // The newer call needs Android 13; this one works on every version off the main thread.
                    Geocoder(activity).getFromLocationName(query, 1)?.firstOrNull()?.takeIf { it.hasLatitude() && it.hasLongitude() }?.let {
                        mapOf(
                            "lat" to it.latitude,
                            "lon" to it.longitude,
                            "label" to listOfNotNull(it.locality, it.adminArea, it.postalCode).joinToString(", "),
                        )
                    }
                }
                activity.runOnUiThread {
                    answer.fold(result::success) { e -> result.error(if (e is IOException) "network" else "failed", null, null) }
                }
            }
        }
    }
}
