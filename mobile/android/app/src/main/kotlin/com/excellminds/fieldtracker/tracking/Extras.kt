package com.excellminds.fieldtracker.tracking

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

enum class ExtraKind { TRIP_NAME, TRIP_PHOTO, PHOTO_DELETE, PROFILE_PHOTO, PROFILE_REMOVE }

/** [id] is the photo's, or the trip's for a name. [error] is set when only the engineer can help. */
data class Extra(
    val rowId: Long,
    val kind: ExtraKind,
    val id: String,
    val tripId: String?,
    val name: String?,
    val error: String?,
    val createdAt: Long,
)

/**
 * Trip names and photos the server does not have yet. Apart from the [Outbox], so that nothing here
 * can hold up a location. As there, one engineer's changes never go out under another's sign-in.
 */
class ExtrasStore(context: Context, private val box: SecretBox) :
    SQLiteOpenHelper(context, "extras.db", null, 1) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE extras (
              row_id INTEGER PRIMARY KEY AUTOINCREMENT,
              owner TEXT NOT NULL,
              kind TEXT NOT NULL,
              id TEXT NOT NULL,
              trip_id TEXT,
              name BLOB,
              error TEXT,
              created_at INTEGER NOT NULL
            )
            """.trimIndent(),
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    /** Adds a change in place of the waiting ones it makes pointless, whose IDs are returned. */
    fun add(
        owner: String, kind: ExtraKind, id: String, tripId: String? = null, name: String? = null,
    ): List<String> {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val replaced = all(owner).filter {
                when (kind) {
                    ExtraKind.TRIP_NAME -> it.kind == kind && it.id == id
                    ExtraKind.PHOTO_DELETE -> it.id == id
                    ExtraKind.TRIP_PHOTO -> false
                    else -> it.kind == ExtraKind.PROFILE_PHOTO || it.kind == ExtraKind.PROFILE_REMOVE
                }
            }
            replaced.forEach { remove(it) }
            val values = ContentValues().apply {
                put("owner", owner)
                put("kind", kind.name)
                put("id", id)
                put("trip_id", tripId)
                put("name", name?.let { box.seal(it.toByteArray()) })
                put("created_at", System.currentTimeMillis())
            }
            db.insertOrThrow("extras", null, values)
            db.setTransactionSuccessful()
            return replaced.map { it.id }
        } finally {
            db.endTransaction()
        }
    }

    fun all(owner: String): List<Extra> = readableDatabase.rawQuery(
        "SELECT row_id, kind, id, trip_id, name, error, created_at FROM extras " +
            "WHERE owner = ? ORDER BY row_id",
        arrayOf(owner),
    ).use { c -> generateSequence { if (c.moveToNext()) read(c) else null }.toList() }

    fun next(owner: String): Extra? = all(owner).firstOrNull { it.error == null }

    fun pendingCount(owner: String) = all(owner).count { it.error == null }

    fun remove(extra: Extra) {
        writableDatabase.delete("extras", "row_id = ?", arrayOf(extra.rowId.toString()))
    }

    /** Null [error] has it sent again. */
    fun setError(extra: Extra, error: String?) {
        val values = ContentValues().apply { put("error", error) }
        writableDatabase.update("extras", values, "row_id = ?", arrayOf(extra.rowId.toString()))
    }

    private fun read(c: Cursor) = Extra(
        c.getLong(0), ExtraKind.valueOf(c.getString(1)), c.getString(2), c.getString(3),
        c.getBlob(4)?.let { String(box.open(it)) }, c.getString(5), c.getLong(6),
    )
}

/** Uploads the [store] one change at a time, each only once every waiting location has gone. */
class ExtrasEngine(
    private val store: ExtrasStore,
    private val photos: Photos,
    private val state: LocalState,
    private val api: ApiClient,
    /** True once no location or other record waits any more. */
    private val recordsSent: () -> Boolean,
    private val onChange: () -> Unit,
    private val onError: (String) -> Unit,
) {
    private val lock = ReentrantLock()
    @Volatile private var stopping = false
    @Volatile private var failures = 0
    @Volatile private var nextTryAt = 0L

    /** The photo being sent, and how much of it has gone, from 0 to 1. */
    @Volatile var progress: Pair<String, Double>? = null
        private set

    /** After a failure, waits longer each time before it is worth trying by itself. */
    fun isDue() = !lock.isLocked && System.currentTimeMillis() >= nextTryAt

    /** Runs [change] while nothing is sent, breaking off an upload: it starts again later. */
    fun <T> whileIdle(change: () -> T): T {
        stopping = true
        return lock.withLock {
            stopping = false
            change()
        }
    }

    fun upload(): SyncResult = lock.withLock {
        val result = try {
            sendAll()
        } catch (_: SignInRequiredException) {
            SyncResult.SIGN_IN_REQUIRED
        } catch (e: ApiException) {
            onError("${e.status} ${e.code ?: "no code"}")
            SyncResult.RETRY
        } catch (_: IOException) {
            SyncResult.RETRY
        }
        progress = null
        failures = if (result == SyncResult.DONE) 0 else failures + 1
        nextTryAt = if (failures == 0) 0 else System.currentTimeMillis() +
            minOf(MAX_WAIT_MS, FIRST_WAIT_MS shl minOf(failures - 1, 10))
        onChange()
        result
    }

    private fun sendAll(): SyncResult {
        while (true) {
            val owner = state.account?.username ?: return SyncResult.SIGN_IN_REQUIRED
            val extra = store.next(owner) ?: return SyncResult.DONE
            if (!recordsSent()) return SyncResult.RETRY
            try {
                send(extra)
                store.remove(extra)
            } catch (e: ApiException) {
                // Whatever is not known to be final, such as a gateway's error page, is tried again.
                if (e.code !in FINAL && e.status != 413) throw e
                store.setError(extra, if (e.code == null) "The photo is too large." else e.message)
                onError("${extra.kind} refused: ${e.code}")
            }
            progress = null
            onChange()
        }
    }

    private fun send(extra: Extra) {
        when (extra.kind) {
            ExtraKind.TRIP_NAME ->
                api.call("PATCH", "/mobile/trips/${extra.id}", JSONObject().put("name", extra.name))
            ExtraKind.TRIP_PHOTO -> put(extra, "/mobile/trips/${extra.tripId}/photos/${extra.id}")
            ExtraKind.PROFILE_PHOTO -> {
                put(extra, "/mobile/profile/photo/${extra.id}")
                state.photoId = extra.id
            }
            ExtraKind.PROFILE_REMOVE -> {
                api.call("DELETE", "/mobile/profile/photo")
                state.photoId = null
            }
            ExtraKind.PHOTO_DELETE -> try {
                api.call("DELETE", "/mobile/photos/${extra.id}")
            } catch (e: ApiException) {
                if (e.code != "PHOTO_NOT_FOUND") throw e // It never arrived, or is gone already.
            }
        }
    }

    private fun put(extra: Extra, path: String) {
        // The file is gone if the photo was deleted a moment ago; then so is its row.
        val jpeg = photos.waiting(extra.id)
        if (jpeg == null) {
            store.setError(extra, "The photo is no longer on this phone.")
            throw IOException("No file")
        }
        progress = extra.id to 0.0
        onChange()
        api.upload(path, jpeg) { sent ->
            if (stopping) throw IOException("Stopped")
            if (sent - (progress?.second ?: 0.0) >= 0.05) {
                progress = extra.id to sent
                onChange()
            }
        }
        photos.uploaded(extra.id)
    }

    private companion object {
        const val FIRST_WAIT_MS = 15_000L
        const val MAX_WAIT_MS = 15 * 60_000L
        val FINAL = setOf(
            "TRIP_NOT_FOUND", "TOO_MANY_PHOTOS", "PHOTO_CONFLICT", "UNSUPPORTED_PHOTO",
            "PHOTO_TOO_LARGE", "BODY_TOO_LARGE", "VALIDATION_ERROR",
        )
    }
}
