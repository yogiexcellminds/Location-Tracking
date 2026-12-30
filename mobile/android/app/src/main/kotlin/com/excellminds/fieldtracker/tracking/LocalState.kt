package com.excellminds.fieldtracker.tracking

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class Account(
    val username: String,
    val displayName: String,
    val employeeCode: String?,
    val refreshToken: String,
    /** Signed out by the engineer, but kept until the remaining records have been uploaded. */
    val signedOut: Boolean = false,
    /** ADMIN, MANAGER or ENGINEER. Null in a sign-in stored before version 0.11.0. */
    val role: String? = null,
) {
    /** Looks after engineers and records no trips, so nothing is ever kept or sent for it. */
    val isPortal get() = employeeCode == null
}

data class ActiveSession(
    val id: String,
    val startedAt: Long,
    val intervalSeconds: Int,
    /** Null for a trip that an older version of the app started. */
    val travelMode: String? = null,
) {
    val onFoot get() = travelMode in ON_FOOT

    companion object {
        val ON_FOOT = listOf("WALKING", "RUNNING")
    }
}

/**
 * Small facts that must survive a restart. Writes use commit(), not apply(), because the process
 * can be killed at any moment and these decide whether tracking resumes.
 */
@SuppressLint("ApplySharedPref")
class LocalState(context: Context, private val box: SecretBox) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("tracking_state", Context.MODE_PRIVATE)

    /** Identifies this installation. It is random, not a hardware identifier. */
    val deviceKey: String
        @Synchronized get() = prefs.getString("device_key", null)
            ?: UUID.randomUUID().toString().also { put("device_key", it) }

    var account: Account?
        get() = prefs.getString("account", null)?.let { stored ->
            val json = JSONObject(String(box.open(Base64.decode(stored, Base64.NO_WRAP))))
            Account(
                json.getString("username"),
                json.getString("display_name"),
                if (json.isNull("employee_code")) null else json.getString("employee_code"),
                json.getString("refresh_token"),
                json.getBoolean("signed_out"),
                json.optString("role").ifEmpty { null },
            )
        }
        set(value) = put(
            "account",
            value?.let {
                val json = JSONObject()
                    .put("username", it.username)
                    .put("display_name", it.displayName)
                    .put("employee_code", it.employeeCode ?: JSONObject.NULL)
                    .put("refresh_token", it.refreshToken)
                    .put("signed_out", it.signedOut)
                    .put("role", it.role)
                Base64.encodeToString(box.seal(json.toString().toByteArray()), Base64.NO_WRAP)
            },
        )

    var session: ActiveSession?
        get() = prefs.getString("session", null)?.let {
            val json = JSONObject(it)
            ActiveSession(
                json.getString("id"), json.getLong("started_at"), json.getInt("interval"),
                json.optString("travel_mode").ifEmpty { null },
            )
        }
        set(value) = put(
            "session",
            value?.let {
                JSONObject().put("id", it.id).put("started_at", it.startedAt)
                    .put("interval", it.intervalSeconds)
                    .put("travel_mode", it.travelMode).toString()
            },
        )

    /** Health at the last check of the active session, so changes made while killed are noticed. */
    var health: Health?
        get() = prefs.getString("health", null)?.let(Health::parse)
        set(value) = put("health", value?.serialise())

    var deviceId: String?
        get() = prefs.getString("device_id", null)
        set(value) = put("device_id", value)

    /** The profile picture the server has. */
    var photoId: String?
        get() = prefs.getString("photo_id", null)
        set(value) = put("photo_id", value)

    /** The latest trips this phone recorded, newest first. The server may lack them. */
    fun recentTrips(username: String): JSONArray =
        JSONArray(prefs.getString("recent_trips_$username", "[]"))

    fun rememberTrip(username: String, session: ActiveSession, endedAt: Long?) {
        val trip = JSONObject().put("id", session.id).put("startedAt", session.startedAt)
            .put("endedAt", endedAt ?: JSONObject.NULL).put("intervalSeconds", session.intervalSeconds)
            .put("travelMode", session.travelMode ?: JSONObject.NULL)
        val others = recentTrips(username).let { all -> List(all.length()) { all.getJSONObject(it) } }
            .filter { it.getString("id") != session.id }
        put("recent_trips_$username", JSONArray((listOf(trip) + others).take(20)).toString())
    }

    /** The organisation's interval, from the server. */
    var intervalSeconds: Int
        get() = prefs.getInt("interval_seconds", 60)
        set(value) { prefs.edit().putInt("interval_seconds", value).commit() }

    /** For walking and running. 0 while the server has not sent one. */
    var footIntervalSeconds: Int
        get() = prefs.getInt("foot_interval_seconds", 0)
        set(value) { prefs.edit().putInt("foot_interval_seconds", value).commit() }

    /** What the server accepts. One that does not say accepts only these four. */
    var intervalOptions: List<Int>
        get() = prefs.getString("interval_options", null)?.split(",")?.map(String::toInt)
            ?: listOf(30, 60, 120, 300)
        set(value) = put("interval_options", value.joinToString(","))

    /** The engineer's own choice on this phone, or null to follow the organisation. */
    fun chosenInterval(username: String): Int? =
        prefs.getInt("chosen_interval_$username", 0).takeIf { it > 0 }

    fun chooseInterval(username: String, seconds: Int?) {
        prefs.edit().putInt("chosen_interval_$username", seconds ?: 0).commit()
    }

    /** How the engineer travelled on their last trip, offered again for the next one. */
    fun travelMode(username: String): String? = prefs.getString("travel_mode_$username", null)

    fun rememberTravelMode(username: String, mode: String) = put("travel_mode_$username", mode)

    /** The engineer agreed to the location notice. Someone else on this phone has not. */
    fun noticeAccepted(username: String) = prefs.getBoolean("notice_accepted_$username", false)

    fun acceptNotice(username: String) {
        prefs.edit().putBoolean("notice_accepted_$username", true).commit()
    }

    var bootCount: Int
        get() = prefs.getInt("boot_count", -1)
        set(value) { prefs.edit().putInt("boot_count", value).commit() }

    var lastAliveAt: Long by LongPref("last_alive_at")
    var lastPointAt: Long by LongPref("last_point_at")
    var lastSyncAt: Long by LongPref("last_sync_at")

    private fun put(key: String, value: String?) {
        prefs.edit().putString(key, value).commit()
    }

    private inner class LongPref(private val key: String) {
        operator fun getValue(owner: Any?, property: Any?): Long = prefs.getLong(key, 0)
        operator fun setValue(owner: Any?, property: Any?, value: Long) {
            prefs.edit().putLong(key, value).commit()
        }
    }
}
