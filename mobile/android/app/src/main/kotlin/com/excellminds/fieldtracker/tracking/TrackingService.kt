package com.excellminds.fieldtracker.tracking

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationRequest
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import com.excellminds.fieldtracker.MainActivity
import com.excellminds.fieldtracker.R
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.random.Random

/** Collects locations while a session is active, with or without the UI. */
class TrackingService : Service() {
    private lateinit var tracker: Tracker
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler
    private lateinit var wakeLock: PowerManager.WakeLock
    private val uploads = Executors.newSingleThreadExecutor()
    private val uploadQueued = AtomicBoolean()
    private var started = false

    // Used on the tracking thread only, in elapsedRealtime milliseconds.
    private var nextMaintenance = 0L
    @Volatile private var nextUpload = 0L
    @Volatile private var failures = 0
    @Volatile private var nextHeartbeat = 0L

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            val saved = tracker.received(location)
            // Managers follow the trip live. After a failure, or to save battery, this waits.
            if (saved && SystemClock.elapsedRealtime() >= nextUpload) upload()
            maintain()
        }

        // Before Android 11 these have no default implementation and would crash when called.
        override fun onProviderEnabled(provider: String) = Unit
        override fun onProviderDisabled(provider: String) = Unit
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    }

    private val settingsReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = checkHealth()
    }

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            failures = 0
            upload()
            tracker.changed()
        }

        override fun onLost(network: Network) = tracker.changed()
    }

    private val timer = object : Runnable {
        override fun run() {
            maintain()
            handler.postDelayed(this, MAINTENANCE_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        tracker = Tracker.get(this)
        thread = HandlerThread("tracking").apply { start() }
        handler = Handler(thread.looper)
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "fieldtracker:upload")
            .apply { setReferenceCounted(false) }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val session = tracker.state.session
        try {
            showNotification()
            if (session == null) {
                stopSelf()
                return START_NOT_STICKY
            }
            if (!started) {
                requestLocations(session.intervalSeconds * 1000L, session.onFoot)
                watchPhone()
                started = true
            }
        } catch (e: RuntimeException) {
            // Location permission was removed, or Android refused the foreground start.
            tracker.log("ERROR", "TRACKING_START_FAILED", e.javaClass.simpleName)
            stopSelf()
            return START_NOT_STICKY
        }
        tracker.serviceRunning = true
        return START_STICKY
    }

    override fun onDestroy() {
        if (started) {
            getSystemService(LocationManager::class.java).removeUpdates(locationListener)
            unregisterReceiver(settingsReceiver)
            getSystemService(ConnectivityManager::class.java)
                .unregisterNetworkCallback(networkCallback)
        }
        thread.quitSafely()
        uploads.shutdown()
        tracker.serviceRunning = false
        super.onDestroy()
    }

    @SuppressLint("MissingPermission") // A missing permission is caught in onStartCommand.
    private fun requestLocations(savedEveryMs: Long, onFoot: Boolean) {
        // On foot, the best of several readings is saved.
        val intervalMs = if (onFoot) READING_MS else savedEveryMs
        val manager = getSystemService(LocationManager::class.java)
        if (Build.VERSION.SDK_INT >= 31 && manager.hasProvider(LocationManager.FUSED_PROVIDER)) {
            val request = LocationRequest.Builder(intervalMs)
                .setQuality(LocationRequest.QUALITY_HIGH_ACCURACY)
                // Phones that can collect the readings do not wake the processor for each of them.
                .setMaxUpdateDelayMillis(if (onFoot) savedEveryMs / 2 else 0)
                .build()
            manager.requestLocationUpdates(
                LocationManager.FUSED_PROVIDER, request, { handler.post(it) }, locationListener,
            )
        } else {
            manager.requestLocationUpdates(
                LocationManager.GPS_PROVIDER, intervalMs, 0f, locationListener, thread.looper,
            )
        }
    }

    private fun watchPhone() {
        val filter = IntentFilter().apply {
            addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
            addAction(LocationManager.MODE_CHANGED_ACTION)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
        }
        // These are system broadcasts, which reach a receiver that is closed to other apps.
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(settingsReceiver, filter, null, handler, RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(settingsReceiver, filter, null, handler)
        }
        getSystemService(ConnectivityManager::class.java)
            .registerDefaultNetworkCallback(networkCallback, handler)
        handler.post(timer)
    }

    private fun checkHealth() {
        // Alerts are marked "Immediate" in the requirements, so they do not wait for the timer.
        if (tracker.checkHealth("live")) upload()
    }

    /**
     * The timer pauses while the phone sleeps, so each location also calls this. Both run on the
     * tracking thread.
     */
    private fun maintain() {
        val now = SystemClock.elapsedRealtime()
        if (now < nextMaintenance) return
        nextMaintenance = now + MAINTENANCE_MS - 1000
        tracker.state.lastAliveAt = System.currentTimeMillis()
        checkHealth()
        tracker.saveWaiting()
        if (now >= nextUpload) upload()
        tracker.changed()
    }

    private fun upload() {
        if (!uploadQueued.compareAndSet(false, true)) return
        wakeLock.acquire(WAKE_LOCK_MS)
        try {
            uploads.execute(::runUpload)
        } catch (_: RejectedExecutionException) {
            wakeLock.release() // The service is being destroyed; SyncJob uploads the rest.
        }
    }

    private fun runUpload() {
        uploadQueued.set(false)
        try {
            val result = tracker.sync()
            failures = if (result == SyncResult.DONE) 0 else failures + 1
            val now = SystemClock.elapsedRealtime()
            nextUpload = now + uploadDelay(failures, isSavingBattery(tracker.device))
            if (result == SyncResult.DONE && now >= nextHeartbeat) {
                nextHeartbeat = now + HEARTBEAT_MS
                tracker.heartbeat()
            }
        } finally {
            wakeLock.release()
        }
    }

    private fun showNotification() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL, getString(R.string.tracking_channel), NotificationManager.IMPORTANCE_LOW,
            ),
        )
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_tracking)
            .setContentTitle(getString(R.string.tracking_title))
            .setContentText(getString(R.string.tracking_text))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIFICATION, notification)
        }
    }

    companion object {
        private const val CHANNEL = "tracking"
        private const val NOTIFICATION = 1
        private const val MAINTENANCE_MS = 60_000L
        private const val READING_MS = 1000L
        private const val WAKE_LOCK_MS = 60_000L
        private const val SAVING_MS = 5 * 60_000L
        private const val HEARTBEAT_MS = 5 * 60_000L - 1000
        private const val LOW_BATTERY_PERCENT = 20
        private const val MAX_BACKOFF_MS = 30 * 60_000L

        internal fun isSavingBattery(device: DeviceInfo): Boolean {
            val battery = device.batteryPercent() ?: return false
            return battery < LOW_BATTERY_PERCENT && !device.isCharging()
        }

        /**
         * Normally each location is sent as it is recorded, and with little battery left every five
         * minutes. After failures, exponential backoff with jitter.
         */
        internal fun uploadDelay(failures: Int, savingBattery: Boolean): Long {
            if (failures == 0) return if (savingBattery) SAVING_MS else 0
            val limit = minOf(MAX_BACKOFF_MS, 30_000L shl minOf(failures - 1, 10))
            return limit / 2 + Random.nextLong(limit / 2)
        }
    }
}
