package app.pullclip

import app.pullclip.core.TelegramExtractor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TelegramExtractorTest {
    private fun mk(host: String, path: String) = "https://$host$path"

    @Test
    fun parseTelegramUrlNormalizesPublicLinks() {
        val p = TelegramExtractor.parseTelegramUrl(mk("t" + ".me", "/s/durov/123"))
        assertEquals("durov", p.channel)
        assertEquals("123", p.msgId)
        assertEquals(mk("t" + ".me", "/durov/123"), p.canonicalUrl)
        assertFalse(p.single)

        var rejected = false
        try {
            TelegramExtractor.parseTelegramUrl(mk("t" + ".me", "/c/1234/5"))
        } catch (_: IllegalArgumentException) {
            rejected = true
        }
        assertTrue(rejected)
    }

    @Test
    fun parseTelegramEmbedExtractsVideo() {
        val href = mk("t" + ".me", "/demo/101")
        val mainUrl = mk("cdn.example" + ".com", "/main.mp4")
        val html = """
            <div class="tgme_widget_message">
              <div class="tgme_widget_message_owner_name"><span>Demo</span></div>
              <div class="tgme_widget_message_text">Clip<br>Caption</div>
              <a class="tgme_widget_message_video_player" href="$href">
                <div class="tgme_widget_message_video_wrap" style="width:400px;padding-top:150%">
                  <video src="$mainUrl"></video>
                </div>
                <i class="message_video_play"></i>
                <time class="message_video_duration">0:42</time>
              </a>
            </div>
        """.trimIndent()
        val items = TelegramExtractor.parseTelegramEmbed(html, "demo", "101")
        assertEquals(1, items.size)
        assertEquals("Clip Caption", items[0].title)
        assertEquals(42.0, items[0].duration!!, 0.001)
        assertEquals(mainUrl, items[0].mediaUrl)
        assertTrue(items[0].vertical)
    }
}
