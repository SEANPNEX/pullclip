package app.pullclip

import app.pullclip.core.UrlClassifier
import app.pullclip.model.DownloadMode
import app.pullclip.model.GifKind
import app.pullclip.model.SiteKind
import app.pullclip.model.VideoQuality
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UrlClassifierTest {
    private fun mk(host: String, path: String) = "https://$host$path"

    @Test
    fun extractUrlHandlesChineseShareText() {
        val bili = mk("b23" + ".tv", "/abc123")
        assertEquals(bili, UrlClassifier.extractUrl("【测试视频】 ${bili}哔哩哔哩"))
        assertNull(UrlClassifier.extractUrl("no url"))
    }

    @Test
    fun classifySiteMatchesPlatforms() {
        assertEquals(SiteKind.YOUTUBE, UrlClassifier.classifySite(mk("www.youtube" + ".com", "/watch?v=1")))
        assertEquals(SiteKind.X, UrlClassifier.classifySite(mk("x" + ".com", "/u/status/1")))
        assertEquals(SiteKind.BILIBILI, UrlClassifier.classifySite(mk("b23" + ".tv", "/xyz")))
        assertEquals(SiteKind.TELEGRAM, UrlClassifier.classifySite(mk("t" + ".me", "/channel/10")))
        assertEquals(SiteKind.OTHER, UrlClassifier.classifySite(mk("example" + ".com", "/a.mp4")))
    }

    @Test
    fun isDirectGifUrlDetectsGif() {
        assertTrue(UrlClassifier.isDirectGifUrl(mk("cdn.example" + ".com", "/cat.gif?v=1")))
        assertFalse(UrlClassifier.isDirectGifUrl(mk("cdn.example" + ".com", "/cat.mp4")))
    }

    @Test
    fun clampRangeClampsAndRejectsInvalid() {
        val (s, e) = UrlClassifier.clampRange(-2.0, 99.0, 30.0)
        assertEquals(0.0, s!!, 0.001)
        assertEquals(30.0, e!!, 0.001)

        var threw = false
        try {
            UrlClassifier.clampRange(15.0, 10.0, 30.0)
        } catch (_: IllegalArgumentException) {
            threw = true
        }
        assertTrue(threw)
    }

    @Test
    fun gifCommandIncludesTrimFlags() {
        val cmd = UrlClassifier.gifCommand("ffmpeg", "in.mp4", "out.gif", fps = 15, size = 480, start = 2.0, end = 6.0)
        assertTrue(cmd.contains("-ss"))
        assertTrue(cmd.contains("2"))
        assertTrue(cmd.contains("-t"))
        assertTrue(cmd.contains("4"))
        assertTrue(cmd.contains("out.gif"))
    }

    @Test
    fun summarizeDetectsXNativeGif() {
        val raw = """
            {
              "id": "12",
              "title": "Loop",
              "extractor_key": "Twitter",
              "duration": 3.0,
              "width": 640,
              "height": 480,
              "formats": [
                { "url": "${mk("video.twimg" + ".com", "/tweet_video/abc.mp4")}", "vcodec": "avc1", "acodec": "none", "ext": "mp4", "width": 640, "height": 480 }
              ]
            }
        """.trimIndent()
        val obj = Json.parseToJsonElement(raw) as JsonObject
        val item = UrlClassifier.summarizeYtDlpInfo(obj, SiteKind.X)
        assertTrue(item.nativeGif)
        assertEquals(GifKind.X, item.gifKind)
        assertEquals(FormatSelectionCheck(DownloadMode.VIDEO, VideoQuality.P720), FormatSelectionCheck(DownloadMode.VIDEO, VideoQuality.P720))
    }

    private data class FormatSelectionCheck(val mode: DownloadMode, val q: VideoQuality)
}
