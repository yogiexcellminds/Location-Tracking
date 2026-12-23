package com.excellminds.fieldtracker.tracking

import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.POST_NOTIFICATIONS
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** Opens the permission prompt or settings screen for each thing tracking needs. */
class PhoneSettings(private val activity: Activity) {
    private val packageUri = Uri.fromParts("package", activity.packageName, null)
    private val appSettings = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)

    fun open(target: String) {
        when (target) {
            "location" -> request(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION)
            // Android requires this to be asked separately, after "location" has been granted.
            "backgroundLocation" ->
                if (Build.VERSION.SDK_INT >= 29) request(ACCESS_BACKGROUND_LOCATION)
            "notifications" -> if (Build.VERSION.SDK_INT >= 33) request(POST_NOTIFICATIONS)
            "gps" -> openFirst(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
            "battery" -> openFirst(ignoreBatteryOptimisation())
            "manufacturer" -> openFirst(*manufacturerScreens().toTypedArray())
            "app" -> openFirst()
            else -> throw IllegalArgumentException("Unknown settings target: $target")
        }
    }

    private fun request(vararg permissions: String) = activity.requestPermissions(permissions, 0)

    private fun openFirst(vararg intents: Intent) {
        for (intent in intents) {
            try {
                return activity.startActivity(intent)
            } catch (_: ActivityNotFoundException) {
                // Manufacturers move these screens between versions; try the next one.
            } catch (_: SecurityException) {
                // The screen exists but is closed to other apps.
            }
        }
        activity.startActivity(appSettings)
    }

    @SuppressLint("BatteryLife") // Continuous tracking is this app's purpose. See mobile/README.md.
    private fun ignoreBatteryOptimisation() =
        Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, packageUri)

    /**
     * "Auto start" and "sleeping apps" screens. They are undocumented, so they have to be checked
     * on real phones; if none opens, the app's normal settings page is shown.
     */
    private fun manufacturerScreens(): List<Intent> {
        val screens = when (Build.MANUFACTURER.lowercase()) {
            "xiaomi", "redmi", "poco" -> listOf(
                "com.miui.securitycenter" to
                    "com.miui.permcenter.autostart.AutoStartManagementActivity",
            )
            "vivo", "iqoo" -> listOf(
                "com.vivo.permissionmanager" to
                    "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            )
            "oppo", "realme" -> listOf(
                "com.coloros.safecenter" to
                    "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                "com.coloros.safecenter" to
                    "com.coloros.safecenter.startupapp.StartupAppListActivity",
            )
            "oneplus" -> listOf(
                "com.oneplus.security" to
                    "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
            )
            "samsung" -> listOf(
                "com.samsung.android.lool" to
                    "com.samsung.android.sm.battery.ui.BatteryActivity",
                "com.samsung.android.lool" to
                    "com.samsung.android.sm.ui.battery.BatteryActivity",
            )
            else -> emptyList()
        }
        return screens.map { (pkg, name) -> Intent().setComponent(ComponentName(pkg, name)) }
    }
}
