package com.excellminds.fieldtracker.tracking

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File

/** Lets the app that the user picks read one report, and nothing else. */
class ExportProvider : FileProvider()

/** The last exported report. It holds locations of people, so it does not stay for long. */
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

    private companion object {
        val NAME = Regex("[a-z0-9_-]+\\.(xlsx|csv|pdf)")
    }
}
