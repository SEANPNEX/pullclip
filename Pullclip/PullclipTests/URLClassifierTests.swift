import XCTest
@testable import Pullclip

final class URLClassifierTests: XCTestCase {
    private func mk(_ host: String, _ path: String) -> String { "https://" + host + path }

    func testExtractURLFromShareText() {
        let bili = mk("b23" + ".tv", "/abc123")
        let text = "【测试视频】 " + bili + "哔哩哔哩"
        XCTAssertEqual(URLClassifier.extractURL(from: text), bili)
        let yt = mk("youtu" + ".be", "/abc12345")
        XCTAssertEqual(URLClassifier.extractURL(from: "Check this out (" + yt + ")."), yt)
        XCTAssertNil(URLClassifier.extractURL(from: "just some text"))
    }

    func testClassifySite() {
        XCTAssertEqual(URLClassifier.classifySite(mk("www.youtube" + ".com", "/watch?v=123")), .youtube)
        XCTAssertEqual(URLClassifier.classifySite(mk("youtu" + ".be", "/abc")), .youtube)
        XCTAssertEqual(URLClassifier.classifySite(mk("x" + ".com", "/user/status/123")), .x)
        XCTAssertEqual(URLClassifier.classifySite(mk("vxtwitter" + ".com", "/u/status/1")), .x)
        XCTAssertEqual(URLClassifier.classifySite(mk("b23" + ".tv", "/xyz")), .bilibili)
        XCTAssertEqual(URLClassifier.classifySite(mk("m.bilibili" + ".com", "/video/BV1xx")), .bilibili)
        XCTAssertEqual(URLClassifier.classifySite(mk("t" + ".me", "/channel/42")), .telegram)
        XCTAssertEqual(URLClassifier.classifySite(mk("example" + ".com", "/video.mp4")), .other)
    }

    func testIsDirectGifURL() {
        XCTAssertTrue(URLClassifier.isDirectGifURL(mk("media.example" + ".com", "/cat.gif?v=1#top")))
        XCTAssertTrue(URLClassifier.isDirectGifURL(mk("example" + ".com", "/CAT.GIF")))
        XCTAssertFalse(URLClassifier.isDirectGifURL(mk("example" + ".com", "/video.mp4")))
        XCTAssertFalse(URLClassifier.isDirectGifURL("not-a-url.gif"))
    }

    func testClampRange() throws {
        let (s1, e1) = try URLClassifier.clampRange(start: -5, end: 120, duration: 60)
        XCTAssertEqual(s1, 0)
        XCTAssertEqual(e1, 60)

        XCTAssertThrowsError(try URLClassifier.clampRange(start: 20, end: 10, duration: 60))
        XCTAssertThrowsError(try URLClassifier.clampRange(start: 60, end: nil, duration: 60))
        XCTAssertThrowsError(try URLClassifier.clampRange(start: nil, end: 0, duration: 60))
    }

    func testFormatOptions() {
        let videoWithFfmpeg = URLClassifier.formatOptions(mode: .video, quality: .p720, hasFfmpeg: true)
        XCTAssertEqual(videoWithFfmpeg.format, "bv*+ba/b")
        XCTAssertEqual(videoWithFfmpeg.formatSort, ["res:720", "vcodec:h264", "acodec:m4a"])
        XCTAssertEqual(videoWithFfmpeg.mergeOutputFormat, "mp4")

        let videoNoFfmpeg = URLClassifier.formatOptions(mode: .video, quality: .best, hasFfmpeg: false)
        XCTAssertEqual(videoNoFfmpeg.format, "b")
        XCTAssertNil(videoNoFfmpeg.mergeOutputFormat)

        let audio = URLClassifier.formatOptions(mode: .audio, quality: .best, hasFfmpeg: true)
        XCTAssertEqual(audio.format, "ba[ext=m4a]/ba/b")

        let gif = URLClassifier.formatOptions(mode: .gif, quality: .best, hasFfmpeg: true)
        XCTAssertEqual(gif.formatSort, ["vcodec:h264", "res:720"])
    }

    func testGifCommand() throws {
        let cmd = try URLClassifier.gifCommand(
            ffmpeg: "/usr/bin/ffmpeg",
            src: "/tmp/in.mp4",
            dst: "/tmp/out.gif",
            fps: 15,
            size: 480,
            start: 2.5,
            end: 7.5
        )
        XCTAssertTrue(cmd.contains("-ss"))
        XCTAssertTrue(cmd.contains("2.5"))
        XCTAssertTrue(cmd.contains("-t"))
        XCTAssertTrue(cmd.contains("5"))
        XCTAssertTrue(cmd.contains("/tmp/out.gif"))
    }

    func testSummarizeXNativeGif() {
        let info: [String: Any] = [
            "id": "123",
            "title": "Funny cat",
            "extractor_key": "Twitter",
            "duration": 4.2,
            "width": 640,
            "height": 480,
            "formats": [
                [
                    "url": mk("video.twimg" + ".com", "/tweet_video/abc.mp4"),
                    "vcodec": "avc1",
                    "acodec": "none",
                    "ext": "mp4",
                    "width": 640,
                    "height": 480,
                ]
            ],
        ]
        let item = URLClassifier.summarizeYtDlpInfo(info, site: .x)
        XCTAssertTrue(item.nativeGif)
        XCTAssertEqual(item.gifKind, .x)
        XCTAssertTrue(item.gifOk)
        XCTAssertFalse(item.audioOnly)
        XCTAssertEqual(item.heights, [480])
    }

    func testCleanErrorAddsCookieHint() {
        let cleaned = URLClassifier.cleanError("\u{001B}[31mERROR: [youtube] abc: Sign in to confirm you're not a bot\u{001B}[0m")
        XCTAssertTrue(cleaned.contains("Use browser cookies"))
        XCTAssertFalse(cleaned.contains("ERROR:"))
    }
}
