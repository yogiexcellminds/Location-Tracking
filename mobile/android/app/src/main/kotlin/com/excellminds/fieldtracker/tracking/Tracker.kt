package com.excellminds.fieldtracker.tracking

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteException
import android.location.Location
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.excellminds.fieldtracker.BuildConfig
import org.json.JSONObject
import java.io.IOException
import java.time.Instant
import java.util.UUID
import java.util.concurrent.CopyOnWriteArraySet

/** Shown to the engineer as it is. */
class TrackerException(message: String) : Exception(message)

/**
 * The one place that owns sign-in, tracking sessions and the outbox. The Flutter UI, the foreground
 * service, the boot receiver and the sync job all go through it, so it works without the UI.
 */
class Tracker internal constructor(
    private val context: Context,
    box: SecretBox = KeystoreSecretBox(),
    baseUrl: String = BuildConfig.API_BASE_URL,
) {
    val state = LocalState(context, box)
    val outbox = Outbox(context, box)
    val device = DeviceInfo(context)
    private val api = ApiClient(baseUrl, state)
    private val routes = RouteCache(context, box)
    private val engine = SyncEngine(outbox, state, api, device) { log("WARNING", "SYNC_FAILED", it) }

    /** Called on any thread whenever something the UI shows may have changed. */
    val listeners = CopyOnWriteArraySet<() -> Unit>()

    @Volatile var serviceRunning = false
        set(value) { field = value; changed() }
    @Volatile private var signInRequired = false
    @Volatile private var storageFailed = false

    fun changed() = listeners.forEach { it() }

    // region Sign-in

    fun signIn(username: String, password: String) {
        engine.whileIdle { replaceAccount(username, password) }
        SyncJob.schedule(context)
        changed()
    }

    private fun replaceAccount(username: String, password: String) {
        val account = try {
            api.signIn(username.trim(), password)
        } catch (e: ApiException) {
            throw TrackerException(e.message!!)
        } catch (_: IOException) {
            throw TrackerException("Cannot reach the server. Check your internet connection.")
        }
        if (account.employeeCode == null) {
            runCatching { api.signOut(account.refreshToken) }
            throw TrackerException("This account is not set up as an engineer.")
        }
        routes.clear()
        state.account = account
        signInRequired = false
        try {
            engine.registerDevice()
            engine.refreshConfiguration()
        } catch (e: IOException) {
            state.account = null
            val reason = if (e is ApiException) e.message!! else "The connection was lost. Try again."
            throw TrackerException(reason)
        }
    }

    fun signOut() {
        val account = state.account ?: return
        stopTracking("LOGOUT")
        recordEvent("USER_LOGGED_OUT")
        // Kept until the queue is empty, so that a sign-out without signal loses nothing.
        state.account = account.copy(signedOut = true)
        routes.clear()
        changed()
        if (sync() != SyncResult.DONE) SyncJob.schedule(context)
    }

    // endregion
    // region Tracking sessions

    /** [travelMode] is one of [TRAVEL_MODES]. The server needs it to choose roads or footpaths. */
    @Synchronized
    fun startTracking(travelMode: String) {
        val account = state.account
        if (account?.signedOut != false) throw TrackerException("Sign in first.")
        require(travelMode in TRAVEL_MODES)
        val health = Health.read(context)
        if (!health.hasPermissions) {
            throw TrackerException("Allow precise location all the time to start tracking.")
        }
        if (state.session == null) {
            if (!health.gpsOn) throw TrackerException("Turn on GPS to start tracking.")
            val session = ActiveSession(
                UUID.randomUUID().toString(), System.currentTimeMillis(),
                chosenInterval() ?: state.intervalSeconds, travelMode,
            )
            val payload = JSONObject()
                .put("session_id", session.id)
                .put("started_at", iso(session.startedAt))
                .put("interval_seconds", session.intervalSeconds)
                .put("travel_mode", travelMode)
            if (!add(Kind.SESSION_START, session.id, session.id, payload)) {
                throw TrackerException("The phone's storage is full. Free some space and try again.")
            }
            state.lastPointAt = 0
            state.lastAliveAt = session.startedAt
            state.bootCount = readBootCount()
            state.session = session
            state.rememberTravelMode(account.username, travelMode)
            recordEvent("TRACKING_STARTED")
            // Settings that already endanger tracking at the start are reported as well.
            state.health = Health()
            checkHealth("start")
        }
        startService()
    }

    @Synchronized
    fun stopTracking(reason: String = "USER") {
        val session = state.session ?: return
        checkHealth("live")
        recordEvent("TRACKING_STOPPED", payload = JSONObject().put("reason", reason))
        add(
            Kind.SESSION_END, session.id, session.id,
            JSONObject().put("ended_at", iso(System.currentTimeMillis())),
        )
        state.session = null
        state.health = null
        context.stopService(Intent(context, TrackingService::class.java))
        SyncJob.schedule(context)
        changed()
    }

    /**
     * Null follows the organisation's interval. A trip keeps the interval it started with, because
     * the server measures its completeness against that, so a change waits for the next trip.
     */
    fun chooseInterval(seconds: Int?) {
        val account = state.account ?: throw TrackerException("Sign in first.")
        require(seconds == null || seconds in state.intervalOptions)
        state.chooseInterval(account.username, seconds)
        changed()
    }

    private fun chosenInterval() = state.account?.let { state.chosenInterval(it.username) }

    /** Restarts the service for a session that was active when the process or phone stopped. */
    fun resumeIfActive() {
        if (state.session == null || serviceRunning) return
        if (!Health.read(context).hasPermissions) return
        startService()
    }

    private fun startService() {
        try {
            context.startForegroundService(Intent(context, TrackingService::class.java))
        } catch (e: RuntimeException) {
            // Android can refuse a start from the background. Opening the app resumes tracking.
            log("ERROR", "SERVICE_START_REFUSED", e.javaClass.simpleName)
        }
    }

    // endregion
    // region Trip history

    /** Trips live on the server, so one that is not uploaded yet is not in the list. */
    fun trips(offset: Int): JSONObject = readTrips("/mobile/trips?offset=$offset")

    fun trip(id: String): JSONObject = readTrips("/mobile/trips/${UUID.fromString(id)}")

    /** A route with a [version] is kept on the phone until its version changes. */
    fun tripRoute(id: String, version: String? = null): JSONObject {
        val trip = UUID.fromString(id).toString()
        version?.let { routes.get(trip, it) }?.let { return it }
        return readTrips("/mobile/trips/$trip/route")
            .also { if (version != null) routes.put(trip, version, it) }
    }

    private fun readTrips(path: String): JSONObject = try {
        api.call("GET", path)
    } catch (e: ApiException) {
        throw TrackerException(e.message!!)
    } catch (_: SignInRequiredException) {
        throw TrackerException("Your sign-in has expired. Sign out and sign in again.")
    } catch (_: IOException) {
        throw TrackerException("Cannot reach the server. Trips are shown when you are online.")
    }

    // endregion
    // region Recording

    fun recordLocation(location: Location) {
        val session = state.session ?: return
        val isMock = if (Build.VERSION.SDK_INT >= 31) {
            location.isMock
        } else {
            @Suppress("DEPRECATION") location.isFromMockProvider
        }
        val id = UUID.randomUUID().toString()
        val payload = JSONObject()
            .put("client_record_id", id)
            .put("event_time", iso(location.time))
            .put("latitude", location.latitude)
            .put("longitude", location.longitude)
            .put("is_mock", isMock)
        if (location.hasAccuracy()) payload.put("accuracy_m", location.accuracy.toDouble())
        if (location.hasSpeed()) payload.put("speed_mps", location.speed.toDouble())
        if (location.hasBearing()) payload.put("bearing_deg", location.bearing.toDouble())
        if (location.hasAltitude()) payload.put("altitude_m", location.altitude)
        device.batteryPercent()?.let { payload.put("battery_percent", it) }
        if (add(Kind.POINT, id, session.id, payload)) state.lastPointAt = System.currentTimeMillis()
        if (isMock && mockReportedFor != session.id) {
            mockReportedFor = session.id
            recordEvent("MOCK_LOCATION_DETECTED")
        }
        changed()
    }

    @Volatile private var mockReportedFor: String? = null

    /** Compares phone settings with the last check. Returns true if something was recorded. */
    @Synchronized
    fun checkHealth(detected: String): Boolean {
        if (state.session == null) return false
        val before = state.health ?: Health()
        val now = Health.read(context)
        if (now == before) return false
        val changes = now.changesSince(before)
        changes.forEach { recordEvent(it, payload = JSONObject().put("detected", detected)) }
        state.health = now
        changed()
        return changes.isNotEmpty()
    }

    fun recordEvent(
        type: String,
        at: Long = System.currentTimeMillis(),
        confirmed: Boolean = true,
        payload: JSONObject = JSONObject(),
    ) {
        val id = UUID.randomUUID().toString()
        val sessionId = state.session?.id
        add(
            Kind.EVENT, id, sessionId,
            JSONObject()
                .put("client_record_id", id)
                .put("session_id", sessionId ?: JSONObject.NULL)
                .put("event_type", type)
                .put("event_time", iso(at))
                .put("detection_source", if (confirmed) "CONFIRMED" else "INFERRED")
                .put("payload", payload),
        )
    }

    /** Never pass coordinates, passwords or tokens in [message]. */
    fun log(severity: String, code: String, message: String) {
        val id = UUID.randomUUID().toString()
        add(
            Kind.LOG, id, null,
            JSONObject()
                .put("client_record_id", id)
                .put("occurred_at", iso(System.currentTimeMillis()))
                .put("severity", severity)
                .put("error_code", code)
                .put("message", message.take(2000))
                .put("app_version", device.appVersion),
        )
    }

    private fun add(kind: Kind, id: String, sessionId: String?, payload: JSONObject): Boolean {
        val owner = state.account?.username ?: return false
        val stored = try {
            outbox.add(owner, kind, id, sessionId, payload)
            true
        } catch (e: SQLiteException) {
            Log.e(TAG, "Cannot store $kind", e)
            false
        }
        if (storageFailed == stored) {
            storageFailed = !stored
            changed()
        }
        return stored
    }

    // endregion
    // region After a restart

    /**
     * Runs once per process. If a session was active, works out what ended the previous process:
     * Android gives an app no chance to report its own force stop at the moment it happens.
     */
    @SuppressLint("NewApi") // ApplicationExitInfo is only touched when lastExit returned one.
    @Synchronized
    internal fun reconcile() {
        val session = state.session ?: return
        val lastAlive = maxOf(state.lastAliveAt, session.startedAt)
        val payload = JSONObject().put("last_alive_at", iso(lastAlive))
        val exit = lastExit(lastAlive)
        val silence = System.currentTimeMillis() - lastAlive
        if (readBootCount() != state.bootCount) {
            recordEvent("DEVICE_REBOOTED", payload = payload)
        } else if (exit != null) {
            payload.put("exit_reason", exit.reason).put("detail", exit.description.orEmpty())
            when (exit.reason) {
                ApplicationExitInfo.REASON_USER_REQUESTED,
                ApplicationExitInfo.REASON_USER_STOPPED,
                -> recordEvent("APP_FORCE_STOPPED", exit.timestamp, payload = payload)
                // Covered by the permission event that checkHealth records below.
                ApplicationExitInfo.REASON_PERMISSION_CHANGE -> Unit
                else -> recordEvent("TRACKING_INTERRUPTED", exit.timestamp, payload = payload)
            }
        } else if (silence > INTERRUPTION_MS) {
            recordEvent("TRACKING_INTERRUPTED", lastAlive, confirmed = false, payload = payload)
        }
        state.bootCount = readBootCount()
        state.lastAliveAt = System.currentTimeMillis()
        checkHealth("after_restart")
    }

    private fun lastExit(since: Long): ApplicationExitInfo? {
        if (Build.VERSION.SDK_INT < 30) return null
        // The last "alive" mark is up to a minute older than the exit, never newer.
        return context.getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(context.packageName, 0, 1)
            .firstOrNull { it.timestamp >= since }
    }

    private fun readBootCount() =
        Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, 0)

    // endregion
    // region Sync and status

    fun sync(): SyncResult {
        val result = engine.sync()
        signInRequired = result == SyncResult.SIGN_IN_REQUIRED && state.account != null
        changed()
        return result
    }

    fun heartbeat() = engine.heartbeat()

    /** Everything the UI shows. Keys are read by lib/src/tracking/tracker_status.dart. */
    fun status(): Map<String, Any?> {
        val account = state.account
        val session = state.session
        val owner = account?.username.orEmpty()
        return mapOf(
            "signedIn" to (account != null && !account.signedOut),
            "displayName" to account?.displayName,
            "employeeCode" to account?.employeeCode,
            "sessionStartedAt" to session?.startedAt,
            "intervalSeconds" to (session?.intervalSeconds ?: chosenInterval() ?: state.intervalSeconds),
            "organisationIntervalSeconds" to state.intervalSeconds,
            "intervalOptions" to state.intervalOptions,
            "chosenIntervalSeconds" to chosenInterval(),
            "travelMode" to if (session != null) session.travelMode else state.travelMode(owner),
            "serviceRunning" to serviceRunning,
            "online" to isOnline(),
            "pending" to outbox.pendingCount(owner),
            "rejected" to outbox.rejectedCount(owner),
            "othersPending" to outbox.othersPendingCount(owner),
            "lastPointAt" to state.lastPointAt.takeIf { it > 0 },
            "lastSyncAt" to state.lastSyncAt.takeIf { it > 0 },
            "signInRequired" to signInRequired,
            "storageFailed" to storageFailed,
            "health" to Health.read(context).toMap(),
            "manufacturer" to device.manufacturer,
            "model" to device.model,
            "androidVersion" to device.androidVersion,
            "appVersion" to device.appVersion,
            "batteryPercent" to device.batteryPercent(),
        )
    }

    private fun isOnline(): Boolean {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        return connectivity.getNetworkCapabilities(connectivity.activeNetwork)
            ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
    }

    // endregion

    companion object {
        private const val TAG = "Tracker"
        val TRAVEL_MODES = listOf("WALKING", "RUNNING", "DRIVING")
        private const val INTERRUPTION_MS = 3 * 60_000L

        @SuppressLint("StaticFieldLeak") // Holds the application context only.
        @Volatile private var instance: Tracker? = null

        fun get(context: Context): Tracker = instance ?: synchronized(this) {
            instance ?: Tracker(context.applicationContext).also {
                instance = it
                it.reconcile()
                it.recordCrashes()
            }
        }

        private fun iso(millis: Long) = Instant.ofEpochMilli(millis).toString()
    }

    private fun recordCrashes() {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            // Class and location only: exception messages can contain personal data.
            val origin = error.stackTrace.firstOrNull()?.toString().orEmpty()
            runCatching { log("FATAL", "APP_CRASH", "${error.javaClass.name} at $origin") }
            previous?.uncaughtException(thread, error)
        }
    }
}
