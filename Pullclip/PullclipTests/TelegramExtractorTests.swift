import XCTest
@testable import Pullclip

final class TelegramExtractorTests: XCTestCase {
    private func https(_ rest: String) -> String { "https://" + rest }
    private func http(_ rest: String) -> String { "http://" + rest }

    func testParseTelegramURLVariants() throws {
        let p1 = try TelegramExtractor.parseTelegramURL(https("t.me/s/durov/123"))
        XCTAssertEqual(p1.channel, "durov")
        XCTAssertEqual(p1.msgID, "123")
        XCTAssertEqual(p1.canonicalURL, https("t.me/durov/123"))
        XCTAssertEqual(p1.embedURL, https("t.me/durov/123?embed=1"))
        XCTAssertFalse(p1.single)

        let p2 = try TelegramExtractor.parseTelegramURL(https("telegram.me/my_chan/55/99?single"))
        XCTAssertEqual(p2.channel, "my_chan")
        XCTAssertEqual(p2.msgID, "99")
        XCTAssertTrue(p2.single)

        XCTAssertThrowsError(try TelegramExtractor.parseTelegramURL(https("t.me/c/123456/7")))
        XCTAssertThrowsError(try TelegramExtractor.parseTelegramURL(https("t.me/+invitehash")))
        XCTAssertThrowsError(try TelegramExtractor.parseTelegramURL(https("t.me/durov")))
    }

    func testParseTelegramEmbedVideoAndGif() throws {
        let postHref = https("t.me/demo/101")
        let thumbUrl = http("cdn.example/t.jpg")
        let blurUrl = https("cdn.example/blur.mp4")
        let mainUrl = https("cdn.example/main.mp4")
        let html = """
        <div class="tgme_widget_message">
          <div class="tgme_widget_message_owner_name"><span>Demo Channel</span></div>
          <div class="tgme_widget_message_text">Hello<br>World</div>
          <a class="tgme_widget_message_video_player" href="\(postHref)">
            <div class="tgme_widget_message_video_wrap" style="width:400px;padding-top:150%">
              <i class="tgme_widget_message_video_thumb" style="background-image:url('\(thumbUrl)')"></i>
              <video class="js-message_video_blured" src="\(blurUrl)"></video>
              <video src="\(mainUrl)"></video>
            </div>
            <i class="message_video_play"></i>
            <time class="message_video_duration">01:05</time>
          </a>
        </div>
        """
        let items = try TelegramExtractor.parseTelegramEmbed(html: html, channel: "demo", msgID: "101")
        XCTAssertEqual(items.count, 1)
        let it = items[0]
        XCTAssertEqual(it.id, "101")
        XCTAssertEqual(it.title, "Hello World")
        XCTAssertEqual(it.uploader, "Demo Channel")
        XCTAssertEqual(it.duration, 65)
        XCTAssertEqual(it.mediaURL, mainUrl)
        XCTAssertEqual(it.thumbnail, https("cdn.example/t.jpg"))
        XCTAssertTrue(it.vertical)
        XCTAssertEqual(it.heights, [400])
        XCTAssertFalse(it.nativeGif)
    }

    func testParseTelegramTooBigError() {
        let html = "<div>Media is too big</div>"
        XCTAssertThrowsError(try TelegramExtractor.parseTelegramEmbed(html: html, channel: "demo", msgID: "1")) { err in
            XCTAssertTrue(err.localizedDescription.contains("20 MB"))
        }
    }
}
