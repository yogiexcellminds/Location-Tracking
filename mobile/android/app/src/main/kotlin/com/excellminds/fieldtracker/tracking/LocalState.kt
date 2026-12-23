package com.excellminds.fieldtracker.tracking

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import org.json.JSONObject
import java.util.UUID

data class Account(
    val username: String,
    val displayName: String,
    val employeeCode: String?,
    val refreshToken: String,
    /** Signed out by the engineer, but kept until the remaining records have been uploaded. */
    val signedOut: Boolean = false,
)

data class ActiveSession(val id: String, val startedAt: Long, val intervalSeconds: Int)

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
                Base64.encodeToString(box.seal(json.toString().toByteArray()), Base64.NO_WRAP)
            },
        )

    var session: ActiveSession?
        get() = prefs.getString("session", null)?.let {
            val json = JSONObject(it)
            ActiveSession(json.getString("id"), json.getLong("started_at"), json.getInt("interval"))
        }
        set(value) = put(
            "session",
            value?.let {
                JSONObject().put("id", it.id).put("started_at", it.startedAt)
                    .put("interval", it.intervalSeconds).toString()
            },
        )

    /** Health at the last check of the active session, so changes made while killed are noticed. */
    var health: Health?
        get() = prefs.getString("health", null)?.let(Health::parse)
        set(value) = put("health", value?.serialise())

    var deviceId: String?
        get() = prefs.getString("device_id", null)
        set(value) = put("device_id", value)

    var intervalSeconds: Int
        get() = prefs.getInt("interval_seconds", 60)
        set(value) { prefs.edit().putInt("interval_seconds", value).commit() }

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
