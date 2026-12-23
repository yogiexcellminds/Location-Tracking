package com.excellminds.fieldtracker.tracking

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject

/** In upload order: a session must exist on the server before its points, and ends after them. */
enum class Kind { SESSION_START, POINT, EVENT, LOG, SESSION_END }

data class OutboxRecord(
    val rowId: Long,
    val recordId: String,
    val sessionId: String?,
    val payload: JSONObject,
)

/**
 * Durable queue of everything the server has not acknowledged yet.
 *
 * Records are removed only after acknowledgement. Records the server refuses are kept, marked with
 * the reason, so they can be investigated. `owner` is the engineer who produced the record: on a
 * shared phone, one engineer's records are never uploaded under another's sign-in.
 */
class Outbox(context: Context, private val box: SecretBox) :
    SQLiteOpenHelper(context, "outbox.db", null, 1) {

    override fun onConfigure(db: SQLiteDatabase) {
        db.enableWriteAheadLogging()
        // WAL's default may lose the last commits on power loss; a captured point must survive.
        db.execSQL("PRAGMA synchronous = FULL")
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE outbox (
              row_id INTEGER PRIMARY KEY AUTOINCREMENT,
              record_id TEXT NOT NULL,
              owner TEXT NOT NULL,
              kind TEXT NOT NULL,
              session_id TEXT,
              payload BLOB NOT NULL,
              rejection_reason TEXT,
              UNIQUE (record_id, kind)
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE INDEX outbox_pending ON outbox (owner, kind, rejection_reason, row_id)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    fun add(owner: String, kind: Kind, recordId: String, sessionId: String?, payload: JSONObject) {
        writableDatabase.insertOrThrow(
            "outbox",
            null,
            ContentValues().apply {
                put("record_id", recordId)
                put("owner", owner)
                put("kind", kind.name)
                put("session_id", sessionId)
                put("payload", box.seal(payload.toString().toByteArray()))
            },
        )
    }

    /** The oldest pending records of one kind. Points come from a single session per call. */
    fun next(owner: String, kind: Kind, limit: Int): List<OutboxRecord> {
        val rows = mutableListOf<OutboxRecord>()
        readableDatabase.rawQuery(
            "SELECT row_id, record_id, session_id, payload FROM outbox " +
                "WHERE owner = ? AND kind = ? AND rejection_reason IS NULL ORDER BY row_id LIMIT ?",
            arrayOf(owner, kind.name, limit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                val sessionId = c.getString(2)
                if (kind == Kind.POINT && rows.isNotEmpty() && rows[0].sessionId != sessionId) break
                val payload = JSONObject(String(box.open(c.getBlob(3))))
                rows += OutboxRecord(c.getLong(0), c.getString(1), sessionId, payload)
            }
        }
        return rows
    }

    fun acknowledge(record: OutboxRecord) {
        writableDatabase.delete("outbox", "row_id = ?", arrayOf(record.rowId.toString()))
    }

    fun reject(record: OutboxRecord, reason: String) {
        val values = ContentValues().apply { put("rejection_reason", reason) }
        writableDatabase.update("outbox", values, "row_id = ?", arrayOf(record.rowId.toString()))
    }

    fun pendingCount(owner: String) = count("owner = ? AND rejection_reason IS NULL", owner)

    fun rejectedCount(owner: String) = count("owner = ? AND rejection_reason IS NOT NULL", owner)

    fun othersPendingCount(owner: String) = count("owner <> ? AND rejection_reason IS NULL", owner)

    private fun count(where: String, owner: String): Int =
        readableDatabase.rawQuery("SELECT count(*) FROM outbox WHERE $where", arrayOf(owner))
            .use { it.moveToFirst(); it.getInt(0) }
}
