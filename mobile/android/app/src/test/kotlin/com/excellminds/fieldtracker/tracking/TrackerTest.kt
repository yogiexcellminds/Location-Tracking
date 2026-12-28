package com.excellminds.fieldtracker.tracking

import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.location.Location
import android.location.LocationManager
import android.provider.Settings
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowActivityManager
import java.net.HttpURLConnection
import java.util.concurrent.CopyOnWriteArrayList

/** The Android Keystore does not exist on a development computer. */
private object PlainBox : SecretBox {
    override fun seal(plain: ByteArray) = plain
    override fun open(sealed: ByteArray) = sealed
}

/** Answers like the backend, and can be told to misbehave. */
private class FakeApi : Dispatcher() {
    data class Call(val path: String, val body: JSONObject, val authorization: String?)

    val calls = CopyOnWriteArrayList<Call>()
    @Volatile var online = true
    @Volatile var rejectPoints = false
    @Volatile var sessionExpired = false
    @Volatile var acceptedToken = 1
    @Volatile var oldServer = false

    override fun dispatch(request: RecordedRequest): MockResponse {
        if (!online) return MockResponse().setResponseCode(503).setBody("<html>unavailable</html>")
        val path = request.path!!.removePrefix("/api/v1")
        val text = request.body.readUtf8()
        val body = if (text.isEmpty()) JSONObject() else JSONObject(text)
        val authorization = request.getHeader("Authorization")
        if (!path.startsWith("/auth/") && authorization != "Bearer access-$acceptedToken") {
            return error(401, "UNAUTHENTICATED")
        }
        calls += Call(path, body, authorization)
        return when {
            path == "/auth/token" -> json(
                "access_token" to "access-$acceptedToken",
                "refresh_token" to "refresh-${body.getString("username")}",
                "display_name" to body.getString("username"),
                "employee_code" to "E-1",
            )
            path == "/auth/refresh" ->
                if (sessionExpired) error(401, "INVALID_REFRESH_TOKEN")
                else json("access_token" to "access-$acceptedToken")
            path == "/auth/logout" || path == "/devices/heartbeat" ->
                MockResponse().setResponseCode(204)
            path == "/devices/register" -> json("device_id" to "device-1")
            path == "/mobile/configuration" -> if (oldServer) {
                json("interval_seconds" to 30)
            } else {
                json(
                    "interval_seconds" to 30,
                    "interval_options" to JSONArray(listOf(5, 10, 30, 60, 120, 300)),
                )
            }
            path.endsWith("/batch") -> {
                val records = body.getJSONArray("records")
                val status = if (rejectPoints && path == "/locations/batch") "REJECTED" else "ACCEPTED"
                val results = (0 until records.length()).map {
                    JSONObject()
                        .put("client_record_id", records.getJSONObject(it).get("client_record_id"))
                        .put("status", status)
                        .put("reason", "test")
                }
                json("results" to JSONArray(results))
            }
            path.startsWith("/tracking/sessions") -> json("status" to "ok")
            path.startsWith("/mobile/trips") -> json("path" to path)
            else -> error(404, "NOT_FOUND")
        }
    }

    fun paths() = calls.map { it.path }
    fun events() = calls.filter { it.path == "/device-events/batch" }.flatMap { call ->
        val records = call.body.getJSONArray("records")
        (0 until records.length()).map { records.getJSONObject(it) }
    }
    fun event(type: String) = events().singleOrNull { it.getString("event_type") == type }

    private fun json(vararg fields: Pair<String, Any>) =
        MockResponse().setBody(JSONObject(mapOf(*fields)).toString())

    private fun error(status: Int, code: String) = MockResponse().setResponseCode(status)
        .setBody(JSONObject().put("error", JSONObject().put("code", code).put("message", code)).toString())
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28, 35], application = Application::class)
class TrackerTest {
    private val app: Application = RuntimeEnvironment.getApplication()
    private val api = FakeApi()
    private val server = MockWebServer().apply { dispatcher = api; start() }

    /** A new instance over the same storage is what a restarted process sees. */
    private fun newTracker() = Tracker(app, PlainBox, server.url("/api/v1").toString())
    private val tracker by lazy { newTracker() }

    /** Desktop Java's HttpURLConnection refuses PATCH; Android's accepts it. */
    @Before
    @Suppress("UNCHECKED_CAST")
    fun allowPatchLikeAndroid() {
        val field = HttpURLConnection::class.java.getDeclaredField("methods")
        field.isAccessible = true
        val methods = field.get(null) as Array<String>
        if ("PATCH" !in methods) methods[methods.indexOf("TRACE")] = "PATCH"
    }

    @Before
    fun healthyPhone() {
        shadowOf(app).grantPermissions(
            ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, ACCESS_BACKGROUND_LOCATION,
        )
        setGps(true)
        Settings.Global.putInt(app.contentResolver, Settings.Global.BOOT_COUNT, 5)
    }

    @After
    fun stopServer() = server.shutdown()

    private fun setGps(on: Boolean) =
        shadowOf(app.getSystemService(LocationManager::class.java))
            .setProviderEnabled(LocationManager.GPS_PROVIDER, on)

    private fun point(latitude: Double = 18.52) = Location("gps").apply {
        this.latitude = latitude
        longitude = 73.85
        accuracy = 6f
        time = System.currentTimeMillis()
    }

    private fun startedTracker() = tracker.apply { signIn("Asha", "pw"); startTracking("WALKING") }

    @Test
    fun `a trip is uploaded in an order the server can accept`() {
        startedTracker()
        repeat(3) { tracker.recordLocation(point()) }
        tracker.stopTracking()
        api.calls.clear()

        assertEquals(SyncResult.DONE, tracker.sync())
        val sessionPath = "/tracking/sessions/" + api.calls[0].body.getString("session_id")
        assertEquals(
            listOf("/tracking/sessions", "/locations/batch", "/device-events/batch", sessionPath),
            api.paths(),
        )
        assertEquals("device-1", api.calls[0].body.getString("device_id"))
        assertEquals(30, api.calls[0].body.getInt("interval_seconds"))
        assertEquals("WALKING", api.calls[0].body.getString("travel_mode"))
        assertEquals(3, api.calls[1].body.getJSONArray("records").length())
        assertEquals(0, tracker.outbox.pendingCount("asha"))
    }

    @Test
    fun `the way of travelling belongs to the trip and is offered again`() {
        tracker.signIn("Asha", "pw")
        assertNull(tracker.status()["travelMode"])
        tracker.startTracking("DRIVING")
        assertEquals("DRIVING", newTracker().status()["travelMode"])
        tracker.stopTracking()
        assertEquals("DRIVING", tracker.status()["travelMode"])
        assertThrows(IllegalArgumentException::class.java) { tracker.startTracking("FLYING") }
    }

    @Test
    fun `nothing is lost while the server is unreachable, even across a restart`() {
        startedTracker()
        api.online = false
        repeat(250) { tracker.recordLocation(point()) }
        assertEquals(SyncResult.RETRY, tracker.sync())
        assertTrue(tracker.outbox.pendingCount("asha") >= 250)

        api.online = true
        assertEquals(SyncResult.DONE, newTracker().sync())
        val uploaded = api.calls.filter { it.path == "/locations/batch" }
            .sumOf { it.body.getJSONArray("records").length() }
        assertEquals(250, uploaded)
        assertEquals(0, tracker.outbox.pendingCount("asha"))
    }

    @Test
    fun `a refused record is kept and does not block the queue`() {
        startedTracker()
        api.rejectPoints = true
        tracker.recordLocation(point())
        assertEquals(SyncResult.DONE, tracker.sync())
        assertEquals(1, tracker.outbox.rejectedCount("asha"))
        assertEquals(0, tracker.outbox.pendingCount("asha"))
    }

    @Test
    fun `an expired access token is renewed during upload`() {
        startedTracker()
        api.acceptedToken = 2
        assertEquals(SyncResult.DONE, tracker.sync())
        assertTrue("/auth/refresh" in api.paths())
    }

    @Test
    fun `an expired sign-in keeps the records and asks to sign in`() {
        startedTracker()
        tracker.recordLocation(point())
        api.acceptedToken = 2
        api.sessionExpired = true
        assertEquals(SyncResult.SIGN_IN_REQUIRED, tracker.sync())
        assertEquals(true, tracker.status()["signInRequired"])
        assertTrue(tracker.outbox.pendingCount("asha") > 0)
    }

    @Test
    fun `signing out without a network still delivers everything later`() {
        startedTracker()
        api.online = false
        tracker.signOut()
        assertEquals(false, tracker.status()["signedIn"])
        assertNotNull(tracker.state.account)

        api.online = true
        assertEquals(SyncResult.DONE, tracker.sync())
        assertNotNull(api.event("USER_LOGGED_OUT"))
        assertEquals("/auth/logout", api.paths().last())
        assertNull(tracker.state.account)
    }

    @Test
    fun `one engineer's records are never uploaded by another`() {
        startedTracker()
        api.online = false
        tracker.recordLocation(point())
        tracker.signOut()
        val left = tracker.outbox.pendingCount("asha")

        api.online = true
        tracker.signIn("ravi", "pw")
        api.calls.clear()
        tracker.sync()
        assertEquals(emptyList<String>(), api.paths())
        assertEquals(left, tracker.outbox.pendingCount("asha"))
        assertEquals(left, tracker.status()["othersPending"])
    }

    @Test
    fun `tracking needs GPS and permission for all the time`() {
        tracker.signIn("asha", "pw")
        setGps(false)
        assertThrows(TrackerException::class.java) { tracker.startTracking("WALKING") }
        setGps(true)
        shadowOf(app).denyPermissions(ACCESS_FINE_LOCATION)
        assertThrows(TrackerException::class.java) { tracker.startTracking("WALKING") }
        assertNull(tracker.state.session)
    }

    @Test
    fun `the engineer's interval is used from the next trip and survives a restart`() {
        startedTracker()
        tracker.chooseInterval(300)
        assertEquals(30, tracker.status()["intervalSeconds"])
        assertEquals(300, tracker.status()["chosenIntervalSeconds"])

        tracker.stopTracking()
        val restarted = newTracker()
        restarted.heartbeat() // Fetches the organisation's interval again.
        restarted.startTracking("WALKING")
        assertEquals(300, restarted.state.session!!.intervalSeconds)
        restarted.stopTracking()
        restarted.chooseInterval(null)
        restarted.startTracking("WALKING")
        assertEquals(30, restarted.state.session!!.intervalSeconds)
    }

    @Test
    fun `an interval belongs to the engineer who chose it`() {
        tracker.signIn("asha", "pw")
        tracker.chooseInterval(300)
        tracker.signOut()
        tracker.signIn("ravi", "pw")
        assertEquals(30, tracker.status()["intervalSeconds"])
        tracker.signOut()
        tracker.signIn("asha", "pw")
        assertEquals(300, tracker.status()["intervalSeconds"])
    }

    @Test
    fun `an interval the server would refuse is not stored`() {
        tracker.signIn("asha", "pw")
        assertThrows(IllegalArgumentException::class.java) { tracker.chooseInterval(45) }
        assertNull(tracker.status()["chosenIntervalSeconds"])

        tracker.chooseInterval(5)
        assertEquals(5, tracker.status()["intervalSeconds"])
    }

    @Test
    fun `short intervals are not offered by a server that does not know them`() {
        api.oldServer = true
        tracker.signIn("asha", "pw")
        assertEquals(listOf(30, 60, 120, 300), tracker.status()["intervalOptions"])
        assertThrows(IllegalArgumentException::class.java) { tracker.chooseInterval(5) }
    }

    @Test
    fun `turning GPS off is reported once`() {
        startedTracker()
        setGps(false)
        assertTrue(tracker.checkHealth("live"))
        assertEquals(false, tracker.checkHealth("live"))
        tracker.sync()
        assertEquals("CONFIRMED", api.event("GPS_DISABLED")!!.getString("detection_source"))
    }

    @Test
    fun `phone settings are not reported while tracking is off`() {
        startedTracker()
        tracker.stopTracking()
        setGps(false)
        assertEquals(false, tracker.checkHealth("live"))
    }

    @Test
    fun `a permission removed while the app was dead is reported on restart`() {
        startedTracker()
        shadowOf(app).denyPermissions(
            ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, ACCESS_BACKGROUND_LOCATION,
        )
        newTracker().apply { reconcile() }.sync()
        val event = api.event("LOCATION_PERMISSION_REVOKED")!!
        assertEquals("after_restart", event.getJSONObject("payload").getString("detected"))
    }

    @Test
    fun `a phone restart during tracking is reported`() {
        startedTracker()
        Settings.Global.putInt(app.contentResolver, Settings.Global.BOOT_COUNT, 6)
        newTracker().apply { reconcile() }.sync()
        assertNotNull(api.event("DEVICE_REBOOTED"))
        assertNull(api.event("TRACKING_INTERRUPTED"))
    }

    @Test
    fun `an unexplained silence is only inferred`() {
        startedTracker()
        val silentSince = System.currentTimeMillis() - 3_600_000
        tracker.state.session = tracker.state.session!!.copy(startedAt = silentSince)
        tracker.state.lastAliveAt = silentSince
        newTracker().apply { reconcile() }.sync()
        assertEquals("INFERRED", api.event("TRACKING_INTERRUPTED")!!.getString("detection_source"))
    }

    @Test
    @Config(sdk = [35])
    fun `a force stop is reported with the time Android recorded`() {
        startedTracker()
        val stoppedAt = System.currentTimeMillis() + 1000
        shadowOf(app.getSystemService(ActivityManager::class.java)).addApplicationExitInfo(
            ShadowActivityManager.ApplicationExitInfoBuilder.newBuilder()
                .setPid(1)
                .setProcessName(app.packageName)
                .setReason(ApplicationExitInfo.REASON_USER_REQUESTED)
                .setTimestamp(stoppedAt)
                .build(),
        )
        newTracker().apply { reconcile() }.sync()
        val event = api.event("APP_FORCE_STOPPED")!!
        assertEquals(java.time.Instant.ofEpochMilli(stoppedAt).toString(), event.getString("event_time"))
    }

    @Test
    fun tripHistoryIsReadFromTheServer() {
        tracker.signIn("asha", "secret")
        val id = "7f0c2f4e-52a5-4a53-9b51-3b0f5f0f7a11"
        assertEquals("/mobile/trips?offset=30", tracker.trips(30).getString("path"))
        assertEquals("/mobile/trips/$id", tracker.trip(id).getString("path"))
        assertEquals("/mobile/trips/$id/route", tracker.tripRoute(id).getString("path"))
        server.shutdown()
        val error = assertThrows(TrackerException::class.java) { tracker.trips(0) }
        assertTrue(error.message!!.contains("online"))
    }

    @Test
    fun aFinishedRouteIsKeptUntilItChangesOrTheEngineerSignsOut() {
        tracker.signIn("asha", "secret")
        val id = "7f0c2f4e-52a5-4a53-9b51-3b0f5f0f7a11"
        val requests = { api.paths().count { it.endsWith("/route") } }
        tracker.tripRoute(id)
        tracker.tripRoute(id, "v1")
        assertEquals("a trip in progress is not kept", 2, requests())
        assertEquals("/mobile/trips/$id/route", tracker.tripRoute(id, "v1").getString("path"))
        assertEquals(2, requests())
        tracker.tripRoute(id, "v2")
        assertEquals(3, requests())
        tracker.signOut()
        tracker.signIn("asha", "secret")
        tracker.tripRoute(id, "v2")
        assertEquals(4, requests())
    }

    @Test
    fun tripHistoryExplainsAnExpiredSignIn() {
        tracker.signIn("asha", "secret")
        api.acceptedToken = 2
        api.sessionExpired = true
        val error = assertThrows(TrackerException::class.java) { tracker.trips(0) }
        assertTrue(error.message!!.contains("expired"))
    }

    @Test
    fun startingAgainIsANewTrip() {
        tracker.signIn("asha", "secret")
        repeat(2) {
            tracker.startTracking("WALKING")
            tracker.stopTracking()
        }
        tracker.sync()
        val started = api.calls.filter { it.path == "/tracking/sessions" }
            .map { it.body.getString("session_id") }
        assertEquals(2, started.distinct().size)
        assertEquals(
            started.map { "/tracking/sessions/$it" },
            api.paths().filter { it.startsWith("/tracking/sessions/") },
        )
    }
}
