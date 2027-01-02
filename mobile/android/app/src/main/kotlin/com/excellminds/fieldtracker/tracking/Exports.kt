package com.excellminds.fieldtracker.tracking

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File

/** Lets the app that the user picks read one report or picture, and nothing else. */
class ExportProvider : FileProvider()

/** The last shared report or picture. It holds locations of people, so it does not stay for long. */
class Exports(private val context: Context) {
    private val folder = File(context.cacheDir, "exports")

    fun save(name: String, content: ByteArray): Uri {
        require(NAME.matches(name))
        clear()
        folder.mkdirs()
        val file = File(folder, name).apply { writeBytes(content) }
        return FileProvider.getUriForFile(context, "${context.packageName}.exports", file)
    }

    fun clear() {
        folder.deleteRecursively()
    }

    /** The other app may still be reading a new one, so only an old one is removed. */
    fun clearOld(now: Long = System.currentTimeMillis()) {
        val files = folder.listFiles() ?: return
        files.filter { now - it.lastModified() > KEEP_MILLIS }.forEach { it.delete() }
    }

    private companion object {
        const val KEEP_MILLIS = 60 * 60 * 1000L
        val NAME = Regex("[a-z0-9_-]+\\.(xlsx|csv|pdf|png)")
    }
}
