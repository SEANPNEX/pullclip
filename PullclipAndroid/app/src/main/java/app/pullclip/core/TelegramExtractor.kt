package app.pullclip.core

import app.pullclip.model.GifKind
import app.pullclip.model.MediaItem
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.util.Locale
import kotlin.math.min
import kotlin.math.roundToInt

data class ParsedTelegramUrl(
    val channel: String,
    val msgId: String,
    val canonicalUrl: String,
    val embedUrl: String,
    val single: Boolean,
)

object TelegramExtractor {
    private val TELEGRAM_HOSTS = setOf("t.me", "telegram.me", "telegram.dog")
    private val USER_REGEX = Regex("""^[A-Za-z][A-Za-z0-9_]{2,}$""")

    fun isTelegramHost(host: String?): Boolean {
        var h = (host ?: "").lowercase(Locale.US).substringBefore(':')
        for (prefix in listOf("www.", "m.", "mobile.")) {
            if (h.startsWith(prefix)) h = h.removePrefix(prefix)
        }
        return h in TELEGRAM_HOSTS
    }

    fun parseTelegramUrl(raw: String): ParsedTelegramUrl {
        val uri = try {
            URI(raw.trim())
        } catch (_: Exception) {
            throw IllegalArgumentException("Not a Telegram link.")
        }
        val scheme = uri.scheme?.lowercase(Locale.US)
        if ((scheme != "http" && scheme != "https") || !isTelegramHost(uri.host)) {
            throw IllegalArgumentException("Not a Telegram link.")
        }

        val segs = (uri.rawPath ?: "").split('/').filter { it.isNotEmpty() }.toMutableList()
        if (segs.isEmpty()) {
            throw IllegalArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        val head = segs[0].lowercase(Locale.US)
        if (head == "c" || segs[0].startsWith('+') || head == "joinchat" || head == "addlist") {
            throw IllegalArgumentException("Private Telegram chats and invite links aren't supported — only public channel/group post links work.")
        }

        if (segs.size >= 2 && head == "s") segs.removeAt(0)

        if (segs.size == 1) {
            if (USER_REGEX.matches(segs[0])) {
                throw IllegalArgumentException("That's a Telegram channel link — copy a link to a specific post (e.g. t.me/channel/123).")
            }
            throw IllegalArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        val channel = segs[0]
        if (!USER_REGEX.matches(channel)) {
            throw IllegalArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        val msgId = when {
            segs.size == 2 && segs[1].all { it.isDigit() } -> segs[1]
            segs.size == 3 && segs[1].all { it.isDigit() } && segs[2].all { it.isDigit() } -> segs[2]
            else -> throw IllegalArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        val single = (uri.rawQuery ?: "").split('&').any { it.substringBefore('=').equals("single", ignoreCase = true) }
        val base = "https://" + "t.me/$channel/$msgId"
        return ParsedTelegramUrl(
            channel = channel,
            msgId = msgId,
            canonicalUrl = base + if (single) "?single" else "",
            embedUrl = "$base?embed=1",
            single = single,
        )
    }

    fun parseTelegramEmbed(html: String, channel: String, msgId: String, single: Boolean = false): List<MediaItem> {
        val stripped = html.replace(
            Regex("""<a\b[^>]*class="[^"]*\btgme_widget_message_reply\b[^"]*"[^>]*>[\s\S]*?</a>""", RegexOption.IGNORE_CASE),
            "",
        )
        val owner = extractClassText(stripped, "tgme_widget_message_owner_name")
        val author = extractClassText(stripped, "tgme_widget_message_author")
        val channelName = owner.ifEmpty { author.ifEmpty { "@$channel" } }
        val caption = extractClassText(stripped, "tgme_widget_message_text")
        val errorText = extractClassText(html, "tgme_widget_message_error")

        val playerRegex = Regex(
            """<(a|div)\b([^>]*class="[^"]*\btgme_widget_message_(video|roundvideo|voice)_player\b[^"]*"[^>]*)>([\s\S]*?)</\1>""",
            RegexOption.IGNORE_CASE,
        )
        val items = mutableListOf<MediaItem>()

        for (m in playerRegex.findAll(html)) {
            val attrs = m.groupValues[2]
            val kind = m.groupValues[3].lowercase(Locale.US)
            val inner = m.groupValues[4]

            val itemId = itemIdFromHref(extractAttr(attrs, "href"), msgId)
            val title = caption.ifEmpty { "$channelName $itemId" }
            val duration = parseDuration(extractTimeDuration(inner))
            val thumb = extractThumb(inner)

            when (kind) {
                "video" -> {
                    val videoTag = pickMainVideoTag(inner) ?: continue
                    val src = extractAttr(videoTag, "src")?.takeIf { it.isNotEmpty() } ?: continue
                    val isGif = hasBoolAttr(videoTag, "autoplay") &&
                        hasBoolAttr(videoTag, "loop") &&
                        duration == null &&
                        !inner.contains("message_video_play")
                    val (heights, vertical) = extractDimensions(inner)
                    items += MediaItem(
                        id = itemId,
                        title = title,
                        uploader = channelName,
                        duration = duration,
                        thumbnail = thumb,
                        heights = heights,
                        vertical = vertical,
                        gifOk = true,
                        nativeGif = isGif,
                        gifKind = if (isGif) GifKind.TELEGRAM else null,
                        audioOnly = false,
                        mediaUrl = decodeEntities(src),
                        mediaExt = "mp4",
                    )
                }
                "roundvideo" -> {
                    val videoTag = pickMainVideoTag(inner) ?: continue
                    val src = extractAttr(videoTag, "src")?.takeIf { it.isNotEmpty() } ?: continue
                    items += MediaItem(
                        id = itemId,
                        title = title,
                        uploader = channelName,
                        duration = duration,
                        thumbnail = thumb,
                        gifOk = true,
                        mediaUrl = decodeEntities(src),
                        mediaExt = "mp4",
                    )
                }
                "voice" -> {
                    val src = extractAudioSrc(inner)?.takeIf { it.isNotEmpty() } ?: continue
                    items += MediaItem(
                        id = itemId,
                        title = title,
                        uploader = channelName,
                        duration = duration,
                        gifOk = false,
                        audioOnly = true,
                        mediaUrl = decodeEntities(src),
                        mediaExt = "ogg",
                    )
                }
            }
        }

        val finalItems = if (single && items.size > 1) {
            items.filter { it.id == msgId }.ifEmpty { items }
        } else {
            items
        }

        if (finalItems.isEmpty()) {
            if (errorText.isNotEmpty()) {
                throw IllegalStateException("Telegram post not found or belongs to a private channel.")
            }
            if (html.contains("media is too big", ignoreCase = true)) {
                throw IllegalStateException("This Telegram video is too big for web preview (Telegram limits web embeds to ~20 MB).")
            }
            throw IllegalStateException("No video, GIF, or audio found in that Telegram post.")
        }

        return finalItems
    }

    fun fetchTelegramPost(url: String): Pair<ParsedTelegramUrl, List<MediaItem>> {
        val parsed = parseTelegramUrl(url)
        val conn = (URL(parsed.embedUrl).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20_000
            readTimeout = 20_000
            setRequestProperty("User-Agent", UrlClassifier.HTTP_USER_AGENT)
        }
        val html = conn.inputStream.bufferedReader().use { it.readText() }
        val items = parseTelegramEmbed(html, parsed.channel, parsed.msgId, parsed.single)
        return parsed to items
    }

    private fun extractClassText(html: String, className: String): String {
        val regex = Regex("""<([a-z0-9]+)\b[^>]*class="[^"]*\b${Regex.escape(className)}\b[^"]*"[^>]*>([\s\S]*?)</\1>""", RegexOption.IGNORE_CASE)
        val m = regex.find(html) ?: return ""
        val raw = m.groupValues[2]
            .replace(Regex("""<br\s*/?>""", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("""<[^>]+>"""), "")
        return decodeEntities(raw).replace(Regex("""\s+"""), " ").trim()
    }

    private fun extractAttr(tag: String, name: String): String? {
        val regex = Regex("""\b${Regex.escape(name)}\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))""", RegexOption.IGNORE_CASE)
        val m = regex.find(tag) ?: return null
        return m.groupValues[1].ifEmpty { m.groupValues[2].ifEmpty { m.groupValues[3] } }
    }

    private fun hasBoolAttr(tag: String, name: String): Boolean =
        Regex("""(?:^|\s)${Regex.escape(name)}(?:=|\s|/|>|$)""", RegexOption.IGNORE_CASE).containsMatchIn(tag)

    private fun pickMainVideoTag(inner: String): String? {
        val tags = Regex("""<video\b[^>]*>""", RegexOption.IGNORE_CASE)
            .findAll(inner)
            .map { it.value }
            .filter { extractAttr(it, "src") != null }
            .toList()
        if (tags.isEmpty()) {
            val src = Regex("""<source\b[^>]*src="([^"]+)"[^>]*>""", RegexOption.IGNORE_CASE).find(inner)?.groupValues?.get(1)
            return src?.let { "<video src=\"$it\">" }
        }
        return tags.firstOrNull { t ->
            val cls = (extractAttr(t, "class") ?: "").split(' ')
            "blured" !in cls && "js-message_video_blured" !in cls
        } ?: tags.last()
    }

    private fun extractAudioSrc(inner: String): String? =
        Regex("""<(?:audio|source)\b[^>]*src="([^"]+)"[^>]*>""", RegexOption.IGNORE_CASE)
            .find(inner)?.groupValues?.get(1)

    private fun extractTimeDuration(inner: String): String =
        Regex("""<time\b[^>]*class="[^"]*duration[^"]*"[^>]*>([^<]+)</time>""", RegexOption.IGNORE_CASE)
            .find(inner)?.groupValues?.get(1)?.trim().orEmpty()

    private fun parseDuration(text: String): Double? {
        val parts = text.split(':').map { it.trim() }.filter { it.isNotEmpty() }
        if (parts.isEmpty() || parts.size > 3 || !parts.all { p -> p.all { it.isDigit() } }) return null
        var secs = 0
        for (p in parts) secs = secs * 60 + p.toInt()
        return secs.toDouble()
    }

    private fun extractThumb(inner: String): String? {
        val m = Regex("""background-image\s*:\s*url\((['"]?)(https?://[^)'"]+)\1\)""", RegexOption.IGNORE_CASE).find(inner)
            ?: return null
        val u = decodeEntities(m.groupValues[2])
        return if (u.startsWith("http://")) "https://" + u.removePrefix("http://") else u
    }

    private fun extractDimensions(inner: String): Pair<List<Int>, Boolean> {
        val w = Regex("""width\s*:\s*(\d+)px""", RegexOption.IGNORE_CASE).find(inner)?.groupValues?.get(1)?.toIntOrNull()
        val p = Regex("""padding-top\s*:\s*([\d.]+)%""", RegexOption.IGNORE_CASE).find(inner)?.groupValues?.get(1)?.toDoubleOrNull()
        if (w == null || p == null || w <= 0) return emptyList<Int>() to false
        val h = (w * p / 100.0).roundToInt()
        if (h <= 0) return emptyList<Int>() to false
        return listOf(min(w, h)) to (h > w)
    }

    private fun itemIdFromHref(href: String?, fallback: String): String {
        if (href.isNullOrBlank()) return fallback
        return try {
            val segs = (URI(href).rawPath ?: "").split('/').filter { it.isNotEmpty() }
            if (segs.isNotEmpty() && segs.last().all { it.isDigit() }) segs.last() else fallback
        } catch (_: Exception) {
            fallback
        }
    }

    private fun decodeEntities(s: String): String = s
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&#x27;", "'")
        .replace("&nbsp;", " ")
}
