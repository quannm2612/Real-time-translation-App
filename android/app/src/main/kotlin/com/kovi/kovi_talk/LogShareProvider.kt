package com.kovi.kovi_talk

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Cho app khác (Zalo, Gmail, KakaoTalk, Quick Share, Drive…) đọc file nhật ký khi người dùng bấm "Gửi nhật ký".
 * Chỉ đọc, chỉ các file trong thư mục cache/share của app, và chỉ app được người dùng chọn (quyền tạm thời).
 * Viết tay thay cho FileProvider của AndroidX để không cần thêm file cấu hình xml.
 */
class LogShareProvider : ContentProvider() {
    companion object {
        fun dir(ctx: Context): File = File(ctx.cacheDir, "share").apply { mkdirs() }

        fun authority(ctx: Context) = "${ctx.packageName}.logs"

        fun uriFor(ctx: Context, file: File): Uri =
            Uri.Builder().scheme("content").authority(authority(ctx)).appendPath(file.name).build()

        fun mimeOf(name: String) = when {
            name.endsWith(".zip") -> "application/zip"
            name.endsWith(".wav") -> "audio/wav"
            else -> "text/plain"
        }
    }

    override fun onCreate() = true

    private fun fileFor(uri: Uri): File? {
        val ctx = context ?: return null
        val name = uri.lastPathSegment ?: return null
        if (name.isEmpty() || name.contains('/') || name.contains('\\') || name.startsWith(".")) return null
        val f = File(dir(ctx), name)
        return if (f.isFile) f else null
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("Chỉ cho đọc")
        val f = fileFor(uri) ?: throw FileNotFoundException(uri.toString())
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = mimeOf(uri.lastPathSegment ?: "")

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val f = fileFor(uri) ?: return null
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val row = cols.map {
            when (it) {
                OpenableColumns.DISPLAY_NAME -> f.name
                OpenableColumns.SIZE -> f.length()
                else -> null
            }
        }
        return MatrixCursor(cols).apply { addRow(row) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
}
