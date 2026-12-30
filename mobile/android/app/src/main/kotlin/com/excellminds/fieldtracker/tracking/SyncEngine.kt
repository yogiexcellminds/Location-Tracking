package com.excellminds.fieldtracker.tracking

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.UUID

enum class SyncResult { DONE, RETRY, SIGN_IN_REQUIRED }

/**
 * Uploads the outbox. Safe to call from anywhere: runs are serialised, and a record leaves the
 * outbox only when the server has acknowledged that exact record.
 */
class SyncEngine(
    private val outbox: Outbox,
    private val state: LocalState,
    private val api: ApiClient,
    private val device: DeviceInfo,
    /** Whether trip names or photos still need this sign-in. */
    private val othersNeedSignIn: () -> Boolean,
    private val onError: (String) -> Unit,
) {
    /** Runs [change] while no upload is running, so records never go out under another account. */
    @Synchronized
    fun <T> whileIdle(change: () -> T): T = change()

    @Synchronized
    fun sync(): SyncResult {
        val owner = state.account?.username ?: return SyncResult.SIGN_IN_REQUIRED
        return try {
            if (state.deviceId == null) registerDevice()
            for (kind in Kind.entries) drain(owner, kind)
            finishSignOut()
            state.lastSyncAt = System.currentTimeMillis()
            SyncResult.DONE
        } catch (_: SignInRequiredException) {
            SyncResult.SIGN_IN_REQUIRED
        } catch (e: ApiException) {
            if (e.code == "DEVICE_NOT_FOUND") state.deviceId = null
            onError("${e.status} ${e.code ?: "no code"}")
            SyncResult.RETRY
        } catch (_: IOException) {
            SyncResult.RETRY // No network, or it dropped. Expected in the field, so not logged.
        }
    }

    fun registerDevice() {
        val body = JSONObject()
            .put("device_key", state.deviceKey)
            .put("manufacturer", device.manufacturer)
            .put("model", device.model)
            .put("android_version", device.androidVersion)
            .put("app_version", device.appVersion)
        state.deviceId = api.call("POST", "/devices/register", body).getString("device_id")
    }

    /** Reports that the app is alive, and picks up a changed interval for the next session. */
    fun heartbeat() {
        val owner = state.account?.username ?: return
        val body = JSONObject()
            .put("device_id", state.deviceId ?: return)
            .put("app_version", device.appVersion)
            .put("android_version", device.androidVersion)
            .put("battery_percent", device.batteryPercent() ?: JSONObject.NULL)
            .put("pending_records", outbox.pendingCount(owner))
        try {
            api.call("POST", "/devices/heartbeat", body)
            refreshConfiguration()
        } catch (_: IOException) {
            // The server notices missing heartbeats by itself; the next one follows shortly.
        }
    }

    fun refreshConfiguration() {
        val config = api.call("GET", "/mobile/configuration")
        state.intervalSeconds = config.getInt("interval_seconds")
        // Older servers do not send these.
        state.footIntervalSeconds = config.optInt("foot_interval_seconds")
        if (config.has("photo_id")) state.photoId = config.optText("photo_id")
        config.optJSONArray("interval_options")?.let { options ->
            state.intervalOptions = List(options.length()) { options.getInt(it) }
        }
    }

    private fun finishSignOut() {
        val account = state.account ?: return
        if (!account.signedOut || outbox.pendingCount(account.username) > 0) return
        if (othersNeedSignIn()) return
        api.signOut(account.refreshToken)
        state.account = null
    }

    private fun drain(owner: String, kind: Kind) {
        while (true) {
            val single = kind == Kind.SESSION_START || kind == Kind.SESSION_END
            val records = outbox.next(owner, kind, if (single) 1 else BATCH_SIZE)
            if (records.isEmpty()) return
            try {
                if (single) sendSession(kind, records[0]) else sendBatch(kind, records)
            } catch (e: ApiException) {
                // Set aside only what our own API says can never succeed. Anything else, such as
                // a gateway's 404 page, is worth retrying.
                if (e.code !in PERMANENT_ERRORS) throw e
                records.forEach { outbox.reject(it, e.code!!) }
                onError("$kind refused: ${e.code}")
            }
        }
    }

    private fun sendSession(kind: Kind, record: OutboxRecord) {
        if (kind == Kind.SESSION_START) {
            record.payload.put("device_id", state.deviceId)
            api.call("POST", "/tracking/sessions", record.payload)
        } else {
            api.call("PATCH", "/tracking/sessions/${record.sessionId}", record.payload)
        }
        outbox.acknowledge(record)
    }

    private fun sendBatch(kind: Kind, records: List<OutboxRecord>) {
        val body = JSONObject()
            .put("device_id", state.deviceId)
            .put("records", JSONArray(records.map { it.payload }))
        val path = when (kind) {
            Kind.POINT -> "/locations/batch".also { body.put("session_id", records[0].sessionId) }
            Kind.EVENT -> "/device-events/batch"
            else -> "/application-logs/batch"
        }
        val results = api.call("POST", path, body, UUID.randomUUID().toString())
            .getJSONArray("results")
        val byId = records.associateBy { it.recordId }
        var settled = 0
        for (i in 0 until results.length()) {
            val result = results.getJSONObject(i)
            val record = byId[result.optString("client_record_id")] ?: continue
            if (result.getString("status") == "ACCEPTED") {
                outbox.acknowledge(record)
            } else {
                outbox.reject(record, result.optString("reason"))
            }
            settled++
        }
        // Without this, a reply that settles nothing would send the same batch forever.
        if (settled == 0) throw IOException("Server acknowledged none of the records")
    }

    private fun JSONObject.optText(key: String) = if (isNull(key)) null else getString(key)

    private companion object {
        const val BATCH_SIZE = 100
        val PERMANENT_ERRORS = setOf("SESSION_NOT_FOUND", "SESSION_CONFLICT", "VALIDATION_ERROR")
    }
}
