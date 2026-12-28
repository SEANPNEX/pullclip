import Foundation
import XCTest
@testable import Pullclip

final class UpdateServiceTests: XCTestCase {
    private func mkURL(_ host: String, _ path: String) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = path
        return c.url!
    }

    func testAppVersionParsingAndComparison() {
        XCTAssertEqual(AppVersion("v2.1.0"), AppVersion(major: 2, minor: 1, patch: 0))
        XCTAssertEqual(AppVersion("2.1"), AppVersion(major: 2, minor: 1, patch: 0))
        XCTAssertNil(AppVersion("not-a-version"))
        XCTAssertTrue(AppVersion(major: 2, minor: 0, patch: 0) < AppVersion(major: 2, minor: 1, patch: 0))
        XCTAssertTrue(AppVersion(major: 2, minor: 9, patch: 0) < AppVersion(major: 2, minor: 10, patch: 0))
    }

    func testSHA256SumsParser() {
        let hash = String(repeating: "a", count: 64)
        let text = """
        # comment
        \(hash)  Pullclip-2.1.0-macOS.dmg
        \(String(repeating: "b", count: 64)) *./PullclipAndroid-2.1.0-debug.apk
        """
        XCTAssertEqual(SHA256SumsParser.checksum(for: "Pullclip-2.1.0-macOS.dmg", in: text), hash)
        XCTAssertEqual(
            SHA256SumsParser.checksum(for: "PullclipAndroid-2.1.0-debug.apk", in: text),
            String(repeating: "b", count: 64)
        )
    }

    func testParseReleaseSelectsDmgAndZipFallback() throws {
        let dmgURL = mkURL("example.test", "/Pullclip-2.1.0-macOS.dmg").absoluteString
        let sumURL = mkURL("example.test", "/SHA256SUMS.txt").absoluteString
        let htmlURL = mkURL("example.test", "/releases/v2.1.0").absoluteString
        let json = """
        {
          "tag_name": "v2.1.0",
          "name": "Pullclip v2.1.0",
          "body": "Self update support",
          "draft": false,
          "prerelease": false,
          "html_url": "\(htmlURL)",
          "assets": [
            { "name": "Pullclip-2.1.0-macOS.dmg", "browser_download_url": "\(dmgURL)", "size": 3200000 },
            { "name": "SHA256SUMS.txt", "browser_download_url": "\(sumURL)", "size": 180 }
          ]
        }
        """
        let info = try XCTUnwrap(UpdateChecker.parseRelease(from: Data(json.utf8)))
        XCTAssertEqual(info.version, AppVersion(major: 2, minor: 1, patch: 0))
        XCTAssertEqual(info.macAsset?.name, "Pullclip-2.1.0-macOS.dmg")
        XCTAssertEqual(info.sha256Asset?.name, "SHA256SUMS.txt")
    }

    func testMacSelfUpdaterScriptSupportsDmgAndZip() {
        let script = MacSelfUpdater.makeInstallScript()
        XCTAssertTrue(script.contains("hdiutil attach"))
        XCTAssertTrue(script.contains("ditto -x -k"))
        XCTAssertTrue(script.contains("com.apple.quarantine"))
        XCTAssertTrue(script.contains("open -n \"$APP_PATH\""))
    }

    @MainActor
    func testUpdateManagerDownloadAndSha256Verification() async throws {
        let payload = Data("fake-dmg-payload".utf8)
        let goodHash = SHA256SumsParser.sha256Hex(of: payload)
        let dmgURL = mkURL("example.test", "/Pullclip-2.1.0-macOS.dmg")
        let sumURL = mkURL("example.test", "/SHA256SUMS.txt")
        let htmlURL = mkURL("example.test", "/releases/v2.1.0")
        let releaseJSON = """
        {
          "tag_name": "v2.1.0",
          "name": "Pullclip v2.1.0",
          "body": "Notes",
          "draft": false,
          "prerelease": false,
          "html_url": "\(htmlURL.absoluteString)",
          "assets": [
            { "name": "Pullclip-2.1.0-macOS.dmg", "browser_download_url": "\(dmgURL.absoluteString)", "size": \(payload.count) },
            { "name": "SHA256SUMS.txt", "browser_download_url": "\(sumURL.absoluteString)", "size": 90 }
          ]
        }
        """

        let endpoint = mkURL("example.test", "/latest")
        let checker = UpdateChecker(endpoint: endpoint, manifestFallbackEndpoint: endpoint) { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"v210\""])!
            return (Data(releaseJSON.utf8), resp)
        }

        let suiteName = "pullclip.update.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempCache = FileManager.default.temporaryDirectory.appendingPathComponent("pullclip-ut-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempCache) }

        var installedPath: URL?
        let manager = UpdateManager(
            checker: checker,
            defaults: defaults,
            currentVersion: AppVersion(major: 2, minor: 0, patch: 0),
            cacheDirectory: tempCache,
            autoCheckInterval: 0,
            downloadFile: { _, dest, onProgress in
                try payload.write(to: dest)
                await onProgress(1.0)
            },
            fetchData: { _ in
                Data("\(goodHash)  Pullclip-2.1.0-macOS.dmg\n".utf8)
            },
            openURL: { _ in true },
            installUpdate: { url in
                installedPath = url
            }
        )

        await manager.checkForUpdates(manual: true)
        XCTAssertTrue(manager.hasAvailableUpdate)

        await manager.downloadAndInstallUpdate()
        XCTAssertEqual(installedPath?.lastPathComponent, "Pullclip-2.1.0-macOS.dmg")
    }
}
