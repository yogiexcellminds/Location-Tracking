package com.excellminds.fieldtracker.tracking

import android.content.Context
import android.os.BatteryManager
import android.os.Build

class DeviceInfo(private val context: Context) {
    val manufacturer: String = Build.MANUFACTURER.orEmpty().ifBlank { "Unknown" }
    val model: String = Build.MODEL.orEmpty().ifBlank { "Unknown" }
    val androidVersion: String = Build.VERSION.RELEASE.orEmpty().ifBlank { "Unknown" }
    val appVersion: String =
        context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "Unknown"

    fun batteryPercent(): Int? =
        context.getSystemService(BatteryManager::class.java)
            .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            .takeIf { it in 0..100 }

    fun isCharging(): Boolean = context.getSystemService(BatteryManager::class.java).isCharging
}
