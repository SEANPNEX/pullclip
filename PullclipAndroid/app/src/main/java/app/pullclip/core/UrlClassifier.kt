package app.pullclip.core

import app.pullclip.model.DownloadMode
import app.pullclip.model.FormatSelection
import app.pullclip.model.GifKind
import app.pullclip.model.MediaItem
import app.pullclip.model.SiteKind
import app.pullclip.model.VideoQuality
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import java.net.URI
import java.net.URLDecoder
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object UrlClassifier {
    const val GIF_WARN_SECONDS = 30.0
    val GIF_WIDTHS = listOf(320, 480, 640)
    val GIF_FPS = listOf(10, 15, 20)

    const val HTTP_USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

    private val AUDIO_ONLY_EXTS = setOf("m4a", "mp3", "aac", "opus", "ogg", "oga", "flac", "wav", "wma")
    private val NON_VIDEO_EXTS = AUDIO_ONLY_EXTS + setOf("mhtml", "jpg", "jpeg", "png", "webp", "vtt", "srt", "ass")

    private val URL_REGEX = Regex("""https?://[^\s<>"'\u0080-\uFFFF]+""")
    private val INVALID_FILENAME_REGEX = Regex("""[<>:"/\\|?*\x00-\x1f]""")
    private val ANSI_REGEX = Regex("""\u001B\[[0-9;]*m""")
    private val EXTRACTOR_PREFIX_REGEX = Regex("""^\[[\w:]+\] [\w-]+: """)

    fun extractUrl(text: String?): String? {
        if (text.isNullOrEmpty()) return null
        val match = URL_REGEX.find(text) ?: return null
        return match.value.trimEnd('.', ',', ';', ')', ']', '}')
    }

    fun classifySite(url: String?): SiteKind {
        if (url.isNullOrBlank()) return SiteKind.OTHER
        var host = url.trim().replaceFirst(Regex("^https?://", RegexOption.IGNORE_CASE), "")
            .substringBefore('/')
            .substringBefore(':')
            .lowercase(Locale.US)
        for (prefix in listOf("www.", "m.", "mobile.")) {
            if (host.startsWith(prefix)) host = host.removePrefix(prefix)
        }
        return when {
            host in setOf("youtube.com", "youtu.be", "music.youtube.com", "youtube-nocookie.com") -> SiteKind.YOUTUBE
            host in setOf("x.com", "twitter.com", "fixupx.com", "fxtwitter.com", "vxtwitter.com") -> SiteKind.X
            host in setOf("bilibili.com", "b23.tv", "bilibili.tv", "space.bilibili.com") || host.endsWith(".bilibili.com") -> SiteKind.BILIBILI
            TelegramExtractor.isTelegramHost(host) -> SiteKind.TELEGRAM
            else -> SiteKind.OTHER
        }
    }

    fun isDirectGifUrl(url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        return try {
            val uri = URI(url.trim())
            val scheme = uri.scheme?.lowercase(Locale.US)
            if (scheme != "http" && scheme != "https") return false
            if (uri.host.isNullOrBlank()) return false
            val path = URLDecoder.decode(uri.rawPath ?: "", "UTF-8")
            path.lowercase(Locale.US).endsWith(".gif")
        } catch (_: Exception) {
            false
        }
    }

    fun clampRange(start: Double?, end: Double?, duration: Double?): Pair<Double?, Double?> {
        val s = start?.takeIf { it.isFinite() }?.let { max(0.0, it) }
        var e = end?.takeIf { it.isFinite() }
        val dur = duration?.takeIf { it.isFinite() && it > 0.0 }
        if (e != null && dur != null) e = min(e, dur)

        if (s != null && e != null && e <= s) {
            throw IllegalArgumentException("End time must be after start time.")
        }
        if (s == null && e != null && e <= 0.0) {
            throw IllegalArgumentException("End time must be after start time.")
        }
        if (dur != null && s != null && s >= dur) {
            throw IllegalArgumentException("Start time must be before video end.")
        }
        return s to e
    }

    fun formatOptions(mode: DownloadMode, quality: VideoQuality, hasFfmpeg: Boolean): FormatSelection {
        val res = quality.height?.let { listOf("res:$it") } ?: listOf("res")
        return when (mode) {
            DownloadMode.AUDIO -> FormatSelection("ba[ext=m4a]/ba/b", listOf("acodec:m4a"))
            DownloadMode.GIF -> FormatSelection("bv*/b", listOf("vcodec:h264", "res:720"))
            DownloadMode.VIDEO -> when {
                !hasFfmpeg -> FormatSelection("b", res + "vcodec:h264")
                quality == VideoQuality.BEST -> FormatSelection("bv*+ba/b", res + "acodec:m4a", "mp4")
                else -> FormatSelection("bv*+ba/b", res + listOf("vcodec:h264", "acodec:m4a"), "mp4")
            }
        }
    }

    fun gifCommand(
        ffmpeg: String,
        src: String,
        dst: String,
        fps: Int = 15,
        size: Int = 480,
        start: Double? = null,
        end: Double? = null,
    ): List<String> {
        val scale = "scale=w='min($size,iw)':h='min($size,ih)':force_original_aspect_ratio=decrease:flags=lanczos"
        val vf = "fps=$fps,$scale,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle"
        val cmd = mutableListOf(ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y")
        if (start != null && start.isFinite() && start > 0.0) {
            cmd += listOf("-ss", formatSecondsParam(start))
        }
        if (end != null && end.isFinite()) {
            val base = if (start != null && start.isFinite() && start > 0.0) start else 0.0
            val span = end - base
            if (span <= 0.0) throw IllegalArgumentException("End time must be after start time.")
            cmd += listOf("-t", formatSecondsParam(span))
        }
        cmd += listOf("-i", src, "-vf", vf, "-loop", "0", "-progress", "pipe:1", dst)
        return cmd
    }

    fun formatSecondsParam(value: Double): String {
        var str = String.format(Locale.US, "%.3f", value)
        while (str.contains('.') && (str.endsWith('0') || str.endsWith('.'))) {
            str = str.dropLast(1)
        }
        return str.ifEmpty { "0" }
    }

    fun summarizeYtDlpInfo(info: JsonObject, site: SiteKind? = null): MediaItem {
        val formats = (info["formats"] as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
        val heightSet = linkedSetOf<Int>()
        var hasVideo = false
        var hasAudio = false
        var hasTweetVideo = false

        for (f in formats) {
            val vcodec = f.str("vcodec")
            val acodec = f.str("acodec")
            val ext = (f.str("ext") ?: "").lowercase(Locale.US)
            val url = f.str("url") ?: ""
            if (url.contains("/tweet_video/")) hasTweetVideo = true

            val h = f.intVal("height")
            if (h != null && h > 0 && vcodec != "none") {
                val w = f.intVal("width") ?: h
                heightSet.add(min(h, if (w > 0) w else h))
            }
            if (vcodec != "none" && ext !in NON_VIDEO_EXTS) hasVideo = true
            if ((acodec != null && acodec != "none") || (vcodec == "none" && acodec != "none")) hasAudio = true
        }
        if (formats.isEmpty() && info.str("url") != null && info.str("vcodec") != "none") {
            val ext = (info.str("ext") ?: "").lowercase(Locale.US)
            if (ext !in NON_VIDEO_EXTS) hasVideo = true
        }

        val extKey = (info.str("extractor_key") ?: info.str("extractor") ?: "").lowercase(Locale.US)
        val isX = site == SiteKind.X || extKey == "twitter" || extKey.startsWith("twitter:") || classifySite(info.str("webpage_url")) == SiteKind.X
        val isXGif = hasVideo && (hasTweetVideo || (isX && !hasAudio))
        val isLive = (info["is_live"] as? JsonPrimitive)?.booleanOrNull == true
        val gifOk = (hasVideo && !isLive) || isXGif

        var thumb = info.str("thumbnail")
        if (thumb.isNullOrEmpty()) {
            thumb = (info["thumbnails"] as? JsonArray)?.lastOrNull()?.let { (it as? JsonObject)?.str("url") }
        }
        if (thumb != null && thumb.startsWith("http://")) {
            thumb = "https://" + thumb.removePrefix("http://")
        }

        val w = info.doubleVal("width") ?: 0.0
        val h = info.doubleVal("height") ?: 0.0
        val id = info.str("id") ?: "item"
        val title = info.str("title")?.takeIf { it.isNotBlank() } ?: id
        val uploader = info.str("uploader") ?: info.str("channel") ?: ""

        return MediaItem(
            id = id,
            title = title,
            uploader = uploader,
            duration = info.doubleVal("duration"),
            thumbnail = thumb,
            heights = heightSet.sortedDescending(),
            vertical = w > 0 && h > 0 && h > w,
            gifOk = gifOk,
            nativeGif = isXGif,
            gifKind = if (isXGif) GifKind.X else null,
            audioOnly = !hasVideo && hasAudio,
        )
    }

    fun availableQualities(item: MediaItem, site: SiteKind): List<VideoQuality> {
        if (site == SiteKind.TELEGRAM) return listOf(VideoQuality.BEST)
        val out = mutableListOf(VideoQuality.BEST)
        val top = item.heights.firstOrNull()
        for (q in listOf(VideoQuality.P1080, VideoQuality.P720, VideoQuality.P480)) {
            val h = q.height ?: continue
            if (item.heights.any { it >= h } && top != h) out += q
        }
        return out
    }

    fun sanitizeFilename(raw: String, ext: String = ".gif", defaultName: String = "animation", maxLen: Int = 120): String {
        val normExt = if (ext.startsWith('.')) ext else ".$ext"
        val cleaned = INVALID_FILENAME_REGEX.replace(raw.trim(), "_").trim(' ', '.')
        val base = cleaned.substringAfterLast('/').substringAfterLast('\\')
        var stem = when {
            base.lowercase(Locale.US).endsWith(normExt.lowercase(Locale.US)) -> base.dropLast(normExt.length)
            normExt.equals(".gif", ignoreCase = true) -> base.substringBeforeLast('.', base)
            else -> base
        }.trim(' ', '.')
        if (stem.isEmpty() || stem == "." || stem == "..") stem = defaultName
        if (stem.length > maxLen) stem = stem.take(maxLen).trimEnd(' ', '.')
        return stem + normExt
    }

    fun cleanError(raw: String?): String {
        var msg = ANSI_REGEX.replace(raw.orEmpty(), "")
        if (msg.startsWith("ERROR: ")) msg = msg.removePrefix("ERROR: ")
        msg = msg.trim()
        msg = EXTRACTOR_PREFIX_REGEX.replace(msg, "")
        return msg.take(400)
    }

    fun formatDuration(seconds: Double?): String {
        if (seconds == null || !seconds.isFinite() || seconds < 0) return ""
        val total = seconds.roundToInt()
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s)
        else String.format(Locale.US, "%d:%02d", m, s)
    }

    fun formatSize(bytes: Long?): String {
        if (bytes == null || bytes <= 0) return ""
        return when {
            bytes > 1_000_000_000L -> String.format(Locale.US, "%.2f GB", bytes / 1e9)
            bytes > 1_000_000L -> String.format(Locale.US, "%.1f MB", bytes / 1e6)
            else -> "${max(1, (bytes / 1e3).roundToInt())} KB"
        }
    }

    private fun JsonObject.str(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun JsonObject.intVal(key: String): Int? = (this[key] as? JsonPrimitive)?.intOrNull
    private fun JsonObject.doubleVal(key: String): Double? = (this[key] as? JsonPrimitive)?.doubleOrNull
}
