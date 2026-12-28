package app.pullclip.core

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import app.pullclip.model.DownloadMode
import java.io.File

data class ExportedMedia(
    val location: String,
    val contentUri: String,
)

object MediaStoreExporter {
    private val MIMES = mapOf(
        ".mp4" to "video/mp4",
        ".webm" to "video/webm",
        ".mkv" to "video/x-matroska",
        ".gif" to "image/gif",
        ".mp3" to "audio/mpeg",
        ".m4a" to "audio/mp4",
        ".opus" to "audio/ogg",
        ".ogg" to "audio/ogg",
    )

    fun export(context: Context, file: File, mode: DownloadMode): ExportedMedia {
        val (collection, folder) = when (mode) {
            DownloadMode.VIDEO -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI to "Movies/Pullclip"
            DownloadMode.GIF -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI to "Pictures/Pullclip"
            DownloadMode.AUDIO -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI to "Music/Pullclip"
        }
        val ext = "." + file.extension.lowercase()
        val mime = MIMES[ext] ?: "application/octet-stream"
        val resolver = context.contentResolver

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("Could not save to shared storage.")

        resolver.openOutputStream(uri)?.use { out ->
            file.inputStream().use { input -> input.copyTo(out, bufferSize = 1 shl 20) }
        } ?: throw IllegalStateException("Could not open MediaStore output stream.")

        values.clear()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        file.delete()

        return ExportedMedia(location = folder, contentUri = uri.toString())
    }

    fun openContentUri(context: Context, uriString: String) {
        val uri = Uri.parse(uriString)
        val mime = context.contentResolver.getType(uri) ?: "*/*"
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
