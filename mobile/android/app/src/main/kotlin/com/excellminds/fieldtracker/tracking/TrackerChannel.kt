package com.excellminds.fieldtracker.tracking

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/** Connects the Flutter UI (lib/src/tracking/tracker_platform.dart) to [Tracker]. */
class TrackerChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val tracker = Tracker.get(activity)
    private val settings = PhoneSettings(activity)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    // Separate, so that the screen keeps updating while a slow request occupies the worker.
    private val statusWorker = Executors.newSingleThreadExecutor()
    // Separate, so that Stop does not wait for the trip history to load.
    private val reader = Executors.newSingleThreadExecutor()
    // Separate, so that a trip opens without waiting for its photos.
    private val pictures = Executors.newFixedThreadPool(3)
    // Several, so that a page opens while a long report is still being made.
    private val portal = Executors.newFixedThreadPool(3)
    private val methods = MethodChannel(messenger, "fieldtracker/tracker")
    private val events = EventChannel(messenger, "fieldtracker/status")
    private val statusQueued = AtomicBoolean()
    private var sink: EventChannel.EventSink? = null
    private val listener: () -> Unit = { sendStatus() }

    init {
        methods.setMethodCallHandler(::handle)
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
                sink = eventSink
                tracker.listeners += listener
                sendStatus()
            }

            override fun onCancel(arguments: Any?) {
                tracker.listeners -= listener
                sink = null
            }
        })
    }

    fun close() {
        tracker.listeners -= listener
        sink = null
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        worker.shutdown()
        statusWorker.shutdown()
        reader.shutdown()
        pictures.shutdown()
        portal.shutdown()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "signIn" -> inBackground(result) {
                tracker.signIn(call.argument("username")!!, call.argument("password")!!)
            }
            "signOut" -> inBackground(result) { tracker.signOut() }
            "acceptNotice" -> inBackground(result) { tracker.acceptNotice() }
            "startTracking" -> inBackground(result) {
                tracker.startTracking(call.argument("travelMode")!!)
            }
            "stopTracking" -> inBackground(result) { tracker.stopTracking() }
            "chooseInterval" -> inBackground(result) {
                tracker.chooseInterval(call.argument("seconds"))
            }
            "sync" -> inBackground(result) { tracker.sync() }
            "refresh" -> inBackground(result) {
                tracker.checkHealth("app_opened")
                tracker.resumeIfActive()
                tracker.clearOldFiles()
                tracker.changed()
            }
            "trips" -> reading(result) {
                tracker.trips(call.argument("offset")!!, call.argument("from"), call.argument("to"))
            }
            "portal" -> run(portal, result) {
                val (method, path) = call.argument<String>("method")!! to call.argument<String>("path")!!
                tracker.portal(method, path, call.argument("body")).toString()
            }
            "portalPhoto" -> run(pictures, result) {
                tracker.portalPhoto(
                    call.argument("path")!!, call.argument("id")!!, call.argument("small")!!,
                )
            }
            "export" -> run(portal, result) {
                val file = tracker.export(call.argument("body")!!, call.argument("name")!!)
                main.post { share(file) }
                null
            }
            "sharePicture" -> run(pictures, result) {
                val file = tracker.fileToShare(call.argument("name")!!, call.argument("png")!!)
                main.post { share(file) }
                null
            }
            "trip" -> reading(result) { tracker.trip(call.argument("id")!!) }
            "tripRoute" -> reading(result) {
                tracker.tripRoute(call.argument("id")!!, call.argument("version"))
            }
            "renameTrip" -> inBackground(result) {
                tracker.renameTrip(call.argument("id")!!, call.argument("name")!!)
            }
            "addPhoto" -> run(pictures, result) {
                val rgba = call.argument<ByteArray>("rgba")!!
                val jpeg = Photos.jpeg(rgba, call.argument("width")!!, call.argument("height")!!)
                tracker.addPhoto(call.argument("tripId"), jpeg)
                null
            }
            "deletePhoto" -> inBackground(result) { tracker.deletePhoto(call.argument("id")!!) }
            "removeProfilePhoto" -> inBackground(result) { tracker.removeProfilePhoto() }
            "retryExtras" -> inBackground(result) { tracker.retryExtras() }
            "photo" -> run(pictures, result) {
                tracker.photo(call.argument("id")!!, call.argument("small")!!)
            }
            "logError" -> inBackground(result) {
                tracker.log("ERROR", call.argument("code")!!, call.argument("message")!!)
            }
            "openSettings" -> {
                try {
                    settings.open(call.argument("target")!!)
                    result.success(null)
                } catch (e: TrackerException) {
                    result.error("tracker", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun share(file: Uri) {
        val send = Intent(Intent.ACTION_SEND)
            .setType(activity.contentResolver.getType(file))
            .putExtra(Intent.EXTRA_STREAM, file)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The chooser passes the permission on only if the file is here as well.
        send.clipData = ClipData.newRawUri(null, file)
        activity.startActivity(Intent.createChooser(send, null))
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Unit) =
        run(worker, result) { work(); null }

    /** The server's JSON goes to Flutter as text and is read there. */
    private fun reading(result: MethodChannel.Result, work: () -> JSONObject) =
        run(reader, result) { work().toString() }

    private fun run(executor: Executor, result: MethodChannel.Result, work: () -> Any?) {
        executor.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: TrackerException) {
                main.post { result.error("tracker", e.message, null) }
            } catch (e: Exception) {
                tracker.log("ERROR", "UNEXPECTED", e.javaClass.name)
                main.post { result.error("unexpected", "Something went wrong. Try again.", null) }
            }
        }
    }

    /** Several changes in quick succession become one update. */
    private fun sendStatus() {
        if (!statusQueued.compareAndSet(false, true)) return
        try {
            statusWorker.execute {
                statusQueued.set(false)
                val status = tracker.status()
                main.post { sink?.success(status) }
            }
        } catch (_: RejectedExecutionException) {
            // The screen was closed at the same moment.
        }
    }
}
