package com.excellminds.fieldtracker.tracking

import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.POST_NOTIFICATIONS
import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.LocationManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import org.json.JSONObject

/** Every phone setting that can stop or degrade tracking. */
data class Health(
    val gpsOn: Boolean = true,
    val batterySavingLocation: Boolean = false,
    val preciseLocation: Boolean = true,
    val anyLocation: Boolean = true,
    val backgroundLocation: Boolean = true,
    val notifications: Boolean = true,
    val batteryOptimised: Boolean = false,
    val backgroundRestricted: Boolean = false,
) {
    val canTrack get() = gpsOn && hasPermissions
    val hasPermissions get() = preciseLocation && backgroundLocation

    fun toMap(): Map<String, Boolean> = mapOf(
        "gpsOn" to gpsOn,
        "batterySavingLocation" to batterySavingLocation,
        "preciseLocation" to preciseLocation,
        "anyLocation" to anyLocation,
        "backgroundLocation" to backgroundLocation,
        "notifications" to notifications,
        "batteryOptimised" to batteryOptimised,
        "backgroundRestricted" to backgroundRestricted,
    )

    fun serialise(): String = JSONObject(toMap()).toString()

    /** Event types for what changed between [before] and this. Names match the backend's alerts. */
    fun changesSince(before: Health): List<String> = buildList {
        fun change(was: Boolean, now: Boolean, turnedOn: String, turnedOff: String) {
            if (was != now) add(if (now) turnedOn else turnedOff)
        }
        change(before.gpsOn, gpsOn, "GPS_ENABLED", "GPS_DISABLED")
        change(
            before.batterySavingLocation, batterySavingLocation,
            "GPS_BATTERY_SAVING_MODE", "GPS_BATTERY_SAVING_MODE_OFF",
        )
        if (before.anyLocation && !anyLocation) {
            // Losing everything also loses "precise" and "all the time"; report it once.
            add("LOCATION_PERMISSION_REVOKED")
        } else {
            change(
                before.backgroundLocation, backgroundLocation,
                "LOCATION_PERMISSION_ALL_THE_TIME", "LOCATION_PERMISSION_DOWNGRADED",
            )
            change(
                before.preciseLocation, preciseLocation,
                "PRECISE_LOCATION_ENABLED", "PRECISE_LOCATION_DISABLED",
            )
        }
        change(
            before.batteryOptimised, batteryOptimised,
            "BATTERY_OPTIMIZATION_ENABLED", "BATTERY_OPTIMIZATION_DISABLED",
        )
        change(
            before.backgroundRestricted, backgroundRestricted,
            "BACKGROUND_RESTRICTED", "BACKGROUND_UNRESTRICTED",
        )
    }

    companion object {
        fun parse(text: String): Health = JSONObject(text).run {
            Health(
                getBoolean("gpsOn"),
                getBoolean("batterySavingLocation"),
                getBoolean("preciseLocation"),
                getBoolean("anyLocation"),
                getBoolean("backgroundLocation"),
                getBoolean("notifications"),
                getBoolean("batteryOptimised"),
                getBoolean("backgroundRestricted"),
            )
        }

        fun read(context: Context): Health {
            fun granted(permission: String) =
                context.checkSelfPermission(permission) == PERMISSION_GRANTED
            val location = context.getSystemService(LocationManager::class.java)
            val power = context.getSystemService(PowerManager::class.java)
            val activity = context.getSystemService(ActivityManager::class.java)
            val fine = granted(ACCESS_FINE_LOCATION)
            val any = fine || granted(ACCESS_COARSE_LOCATION)
            return Health(
                gpsOn = location.isProviderEnabled(LocationManager.GPS_PROVIDER),
                batterySavingLocation = isLocationInBatterySaving(context, power),
                preciseLocation = fine,
                anyLocation = any,
                backgroundLocation = any &&
                    (Build.VERSION.SDK_INT < 29 || granted(ACCESS_BACKGROUND_LOCATION)),
                notifications = Build.VERSION.SDK_INT < 33 || granted(POST_NOTIFICATIONS),
                batteryOptimised = !power.isIgnoringBatteryOptimizations(context.packageName),
                backgroundRestricted =
                    Build.VERSION.SDK_INT >= 28 && activity.isBackgroundRestricted,
            )
        }

        /**
         * Android 8 has a "Battery saving" location mode. Android 9 removed it; the nearest
         * equivalent there is Battery Saver limiting location while the screen is off.
         */
        private fun isLocationInBatterySaving(context: Context, power: PowerManager): Boolean =
            if (Build.VERSION.SDK_INT >= 28) {
                power.isPowerSaveMode &&
                    power.locationPowerSaveMode != PowerManager.LOCATION_MODE_NO_CHANGE
            } else {
                @Suppress("DEPRECATION")
                Settings.Secure.getInt(
                    context.contentResolver, Settings.Secure.LOCATION_MODE, 0,
                ) == Settings.Secure.LOCATION_MODE_BATTERY_SAVING
            }
    }
}
