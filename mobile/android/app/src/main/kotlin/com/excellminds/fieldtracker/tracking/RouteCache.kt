package com.excellminds.fieldtracker.tracking

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * Routes of finished trips, so that a map opened before opens again at once, and the latest answers
 * about trips, for when there is no connection. Android may empty this folder at any time, and a file
 * that cannot be read counts as missing.
 */
class RouteCache(context: Context, private val box: SecretBox) {
    private val folder = File(context.cacheDir, "routes")

    fun get(id: String, version: String): JSONObject? = runCatching {
        val file = File(folder, id)
        // The reply also names the map provider, which the organisation can change.
        if (System.currentTimeMillis() - file.lastModified() > MAX_AGE_MS) return null
        val saved = JSONObject(String(box.open(file.readBytes())))
        if (saved.getString("version") == version) saved.getJSONObject("route") else null
    }.getOrNull()

    fun put(id: String, version: String, route: JSONObject) {
        runCatching {
            folder.mkdirs()
            val saved = JSONObject().put("version", version).put("route", route)
            File(folder, id).writeBytes(box.seal(saved.toString().toByteArray()))
            folder.listFiles()?.sortedByDescending { it.lastModified() }?.drop(MAX_ROUTES)
                ?.forEach { it.delete() }
        }
    }

    fun clear() {
        folder.deleteRecursively()
    }

    private companion object {
        const val MAX_ROUTES = 100
        const val MAX_AGE_MS = 7 * 24 * 3_600_000L
    }
}
