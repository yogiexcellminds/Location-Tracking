package com.excellminds.fieldtracker.tracking

import android.content.Context
import android.graphics.Bitmap
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer

/**
 * Photos on this phone: those waiting to be uploaded, which are kept until the server has them, and
 * copies of uploaded ones, which Android may delete at any time. Both are encrypted.
 */
class Photos(context: Context, private val box: SecretBox) {
    private val waiting = File(context.filesDir, "photos")
    private val copies = File(context.cacheDir, "photos")

    /** Throws an IOException if the storage is full. */
    fun add(id: String, jpeg: ByteArray) {
        waiting.mkdirs()
        val unfinished = File(waiting, "$id.part")
        try {
            unfinished.outputStream().use { it.write(box.seal(jpeg)); it.fd.sync() }
            check(unfinished.renameTo(File(waiting, id)))
        } finally {
            unfinished.delete()
        }
    }

    fun waiting(id: String): ByteArray? = read(File(waiting, id))

    /** A small photo is found in the full one as well. */
    fun get(id: String, small: Boolean): ByteArray? =
        waiting(id) ?: (if (small) read(File(copies, "$id-small")) else null) ?: read(File(copies, id))

    fun keepCopy(id: String, small: Boolean, jpeg: ByteArray) {
        runCatching {
            copies.mkdirs()
            File(copies, if (small) "$id-small" else id).writeBytes(box.seal(jpeg))
            copies.listFiles()?.sortedByDescending { it.lastModified() }?.drop(MAX_COPIES)
                ?.forEach { it.delete() }
        }
    }

    fun uploaded(id: String) {
        copies.mkdirs()
        val file = File(waiting, id)
        if (!file.renameTo(File(copies, id))) file.delete()
    }

    fun delete(id: String) {
        listOf(File(waiting, id), File(copies, id), File(copies, "$id-small")).forEach { it.delete() }
    }

    fun clearCopies() {
        copies.deleteRecursively()
    }

    private fun read(file: File): ByteArray? =
        runCatching { if (file.exists()) box.open(file.readBytes()) else null }.getOrNull()

    companion object {
        private const val MAX_COPIES = 200

        /** Many web servers refuse more than 1 MB unless told otherwise. */
        private const val TARGET_BYTES = 900_000

        /**
         * [rgba] is what the edit screen drew, so nothing hidden in the original file, such as
         * where it was taken, can be in the result.
         */
        fun jpeg(rgba: ByteArray, width: Int, height: Int): ByteArray {
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
                var quality = 85
                while (true) {
                    val out = ByteArrayOutputStream()
                    bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
                    if (out.size() <= TARGET_BYTES || quality <= 40) return out.toByteArray()
                    quality -= 15
                }
            } finally {
                bitmap.recycle()
            }
        }
    }
}
