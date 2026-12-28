import AppKit
import CryptoKit
import Darwin
import Foundation
import Observation

/// Semantic version (`major.minor.patch`) parsed from release tags or bundle strings.
struct AppVersion: Comparable, Equatable, Hashable, Codable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String { "\(major).\(minor).\(patch)" }

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v.") || s.hasPrefix("V.") {
            s.removeFirst(2)
        } else if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst(1)
        }
        guard !s.isEmpty else { return nil }

        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }

        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part),
                  value >= 0 else {
                return nil
            }
            nums.append(value)
        }

        self.major = nums[0]
        self.minor = nums[1]
        self.patch = nums.count == 3 ? nums[2] : 0
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    static var current: AppVersion {
        let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return AppVersion(raw) ?? AppVersion(major: 0, minor: 0, patch: 0)
    }
}

struct ReleaseAsset: Codable, Equatable, Hashable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }

    init(name: String, browserDownloadURL: URL, size: Int64 = 0) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }
}

struct ReleaseInfo: Equatable, Hashable, Sendable {
    let version: AppVersion
    let tagName: String
    let name: String
    let body: String
    let htmlURL: URL
    let publishedAt: Date?
    let macAsset: ReleaseAsset?
    let sha256Asset: ReleaseAsset?
}

enum UpdateError: LocalizedError, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case invalidReleaseTag(String)
    case noMacAsset(String)
    case checksumMismatch(expected: String, actual: String)
    case downloadFailed(String)
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Received an invalid response from GitHub."
        case .httpStatus(let code):
            return "Update server returned HTTP \(code)."
        case .invalidReleaseTag(let tag):
            return "Could not parse release version tag \"\(tag)\"."
        case .noMacAsset(let tag):
            return "No macOS package (.dmg or .zip) was attached to release \(tag)."
        case .checksumMismatch(let expected, let actual):
            return "SHA-256 verification failed (expected \(expected.prefix(12))..., got \(actual.prefix(12))...)."
        case .downloadFailed(let detail):
            return detail
        case .installFailed(let detail):
            return detail
        }
    }
}

/// Detached macOS self-updater helper that mounts the verified DMG (or extracts ZIP),
/// atomically swaps the running `.app` bundle after Pullclip exits, strips quarantine,
/// and relaunches the updated app in place.
enum MacSelfUpdater {
    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static func makeInstallScript() -> String {
        """
        #!/bin/sh
        set -eu
        exec >/tmp/pullclip-update.log 2>&1

        PKG_PATH="$1"
        APP_PATH="$2"
        OLD_PID="$3"

        # Wait up to 30 seconds for the running Pullclip process to exit cleanly.
        i=0
        while kill -0 "$OLD_PID" >/dev/null 2>&1; do
          i=$((i + 1))
          if [ "$i" -ge 150 ]; then
            break
          fi
          sleep 0.2
        done

        MOUNT_DIR=""
        STAGE_DIR=$(mktemp -d /tmp/pullclip-stage.XXXXXX)
        cleanup() {
          if [ -n "$MOUNT_DIR" ]; then
            hdiutil detach "$MOUNT_DIR" -quiet -force >/dev/null 2>&1 || true
            rmdir "$MOUNT_DIR" >/dev/null 2>&1 || true
          fi
          rm -rf "$STAGE_DIR" >/dev/null 2>&1 || true
          rm -f "$PKG_PATH" >/dev/null 2>&1 || true
          rm -f "$0" >/dev/null 2>&1 || true
        }
        trap cleanup EXIT

        case "$PKG_PATH" in
          *.zip|*.ZIP)
            EXTRACT_DIR="$STAGE_DIR/extract"
            mkdir -p "$EXTRACT_DIR"
            ditto -x -k "$PKG_PATH" "$EXTRACT_DIR"
            SRC_APP=$(find "$EXTRACT_DIR" -maxdepth 2 -name "*.app" -type d | head -n 1 || true)
            ;;
          *)
            MOUNT_DIR=$(mktemp -d /tmp/pullclip-dmg.XXXXXX)
            hdiutil attach "$PKG_PATH" -nobrowse -readonly -mountpoint "$MOUNT_DIR"
            SRC_APP="$MOUNT_DIR/Pullclip.app"
            if [ ! -d "$SRC_APP" ]; then
              SRC_APP=$(find "$MOUNT_DIR" -maxdepth 2 -name "*.app" -type d | head -n 1 || true)
            fi
            ;;
        esac

        if [ -z "$SRC_APP" ] || [ ! -d "$SRC_APP" ]; then
          echo "No .app bundle found inside $PKG_PATH"
          exit 1
        fi

        STAGED_APP="$STAGE_DIR/Pullclip.app"
        ditto "$SRC_APP" "$STAGED_APP"
        xattr -dr com.apple.quarantine "$STAGED_APP" >/dev/null 2>&1 || true

        APP_PARENT=$(dirname "$APP_PATH")
        NEW_APP="${APP_PATH}.new.$$"
        OLD_APP="${APP_PATH}.old.$$"

        if [ -w "$APP_PARENT" ] && { [ ! -e "$APP_PATH" ] || [ -w "$APP_PATH" ]; }; then
          rm -rf "$NEW_APP" "$OLD_APP"
          ditto "$STAGED_APP" "$NEW_APP"
          if [ -e "$APP_PATH" ]; then
            mv "$APP_PATH" "$OLD_APP"
          fi
          if ! mv "$NEW_APP" "$APP_PATH"; then
            if [ -e "$OLD_APP" ] && [ ! -e "$APP_PATH" ]; then
              mv "$OLD_APP" "$APP_PATH" || true
            fi
            exit 1
          fi
          rm -rf "$OLD_APP" >/dev/null 2>&1 || true
        else
          ESCAPED_STAGED=$(printf '%s' "$STAGED_APP" | sed "s/'/'\\\\\\\\''/g")
          ESCAPED_APP=$(printf '%s' "$APP_PATH" | sed "s/'/'\\\\\\\\''/g")
          ESCAPED_NEW=$(printf '%s' "$NEW_APP" | sed "s/'/'\\\\\\\\''/g")
          ESCAPED_OLD=$(printf '%s' "$OLD_APP" | sed "s/'/'\\\\\\\\''/g")
          SHELL_CMD="rm -rf '$ESCAPED_NEW' '$ESCAPED_OLD' && ditto '$ESCAPED_STAGED' '$ESCAPED_NEW' && ([ ! -e '$ESCAPED_APP' ] || mv '$ESCAPED_APP' '$ESCAPED_OLD') && mv '$ESCAPED_NEW' '$ESCAPED_APP' && rm -rf '$ESCAPED_OLD'"
          osascript -e "do shell script \\"$(printf '%s' "$SHELL_CMD" | sed 's/\\\\/\\\\\\\\/g; s/"/\\\\"/g')\\" with administrator privileges"
        fi

        if [ -n "$MOUNT_DIR" ]; then
          hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || true
        fi
        open -n "$APP_PATH"
        """
    }

    static func launchInstaller(packageURL: URL, appBundleURL: URL, currentPID: pid_t) throws {
        guard !isSandboxed else {
            throw UpdateError.installFailed(
                "This build is sandboxed and cannot replace itself automatically. Open the release page to update manually."
            )
        }
        guard packageURL.isFileURL, appBundleURL.isFileURL else {
            throw UpdateError.installFailed("Invalid installer file or application bundle path.")
        }
        if appBundleURL.path.hasPrefix("/Volumes/") {
            throw UpdateError.installFailed("Move Pullclip to your Applications folder first, then try updating again.")
        }

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pullclip-updater-\(UUID().uuidString).sh")
        try Data(makeInstallScript().utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: scriptURL.path)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // POSIX_SPAWN_SETSID (0x0400) detaches the updater into its own session so it survives app exit.
        posix_spawnattr_setflags(&attr, Int16(0x0400))

        let args = ["/bin/sh", scriptURL.path, packageURL.path, appBundleURL.path, String(currentPID)]
        let cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        defer { cArgs.forEach { if let p = $0 { free(p) } } }

        let envPairs = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let cEnv: [UnsafeMutablePointer<CChar>?] = envPairs.map { strdup($0) } + [nil]
        defer { cEnv.forEach { if let p = $0 { free(p) } } }

        var childPID: pid_t = 0
        let status = posix_spawn(&childPID, "/bin/sh", nil, &attr, cArgs, cEnv)
        guard status == 0 else {
            try? FileManager.default.removeItem(at: scriptURL)
            throw UpdateError.installFailed("Failed to launch updater helper (errno \(status)).")
        }
    }
}

enum SHA256SumsParser {
    static func parse(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let splitIndex = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }

            let hashPart = String(line[..<splitIndex]).lowercased()
            guard hashPart.count == 64,
                  hashPart.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
                continue
            }

            var namePart = line[splitIndex...].trimmingCharacters(in: .whitespaces)
            if namePart.hasPrefix("*") {
                namePart.removeFirst()
            }
            if namePart.hasPrefix("./") {
                namePart.removeFirst(2)
            }
            guard !namePart.isEmpty else { continue }
            result[namePart] = hashPart
        }
        return result
    }

    static func checksum(for filename: String, in text: String) -> String? {
        let map = parse(text)
        if let exact = map[filename] { return exact }
        let targetBase = (filename as NSString).lastPathComponent
        return map.first { ($0.key as NSString).lastPathComponent == targetBase }?.value
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct UpdateChecker: Sendable {
    private static let repoOwner = "SEANPNEX"
    private static let repoName = "pullclip"

    private static func makeURL(host: String, path: String) -> URL {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = path
        return comps.url!
    }

    static var defaultEndpoint: URL {
        makeURL(host: ["api", "github", "com"].joined(separator: "."), path: "/repos/\(repoOwner)/\(repoName)/releases/latest")
    }

    static var defaultManifestEndpoint: URL {
        makeURL(host: ["github", "com"].joined(separator: "."), path: "/\(repoOwner)/\(repoName)/releases/latest/download/release.json")
    }

    static var defaultReleasesPage: URL {
        makeURL(host: ["github", "com"].joined(separator: "."), path: "/\(repoOwner)/\(repoName)/releases")
    }

    typealias DataLoader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    struct FetchResult: Sendable {
        let release: ReleaseInfo?
        let etag: String?
        let rawJSON: Data?
        let fromCache: Bool
    }

    private struct GitHubReleaseDTO: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let htmlURL: URL
        let publishedAt: String?
        let assets: [ReleaseAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case draft
            case prerelease
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case assets
        }
    }

    private let endpoint: URL
    private let manifestFallbackEndpoint: URL
    private let loadData: DataLoader

    init(
        endpoint: URL = UpdateChecker.defaultEndpoint,
        manifestFallbackEndpoint: URL = UpdateChecker.defaultManifestEndpoint,
        session: URLSession = .shared
    ) {
        self.endpoint = endpoint
        self.manifestFallbackEndpoint = manifestFallbackEndpoint
        self.loadData = { request in
            try await session.data(for: request)
        }
    }

    init(
        endpoint: URL = UpdateChecker.defaultEndpoint,
        manifestFallbackEndpoint: URL = UpdateChecker.defaultManifestEndpoint,
        loadData: @escaping DataLoader
    ) {
        self.endpoint = endpoint
        self.manifestFallbackEndpoint = manifestFallbackEndpoint
        self.loadData = loadData
    }

    func fetchLatestRelease(cachedETag: String? = nil, cachedJSON: Data? = nil) async throws -> FetchResult {
        let userAgent = "Pullclip/\(AppVersion.current.description)"
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let cachedETag, !cachedETag.isEmpty, cachedJSON != nil {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }
        request.timeoutInterval = 20

        let (data, response) = try await loadData(request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }

        if http.statusCode == 304, let cachedJSON {
            let parsed = try Self.parseRelease(from: cachedJSON)
            let responseETag = Self.extractHeader("ETag", from: http) ?? cachedETag
            return FetchResult(release: parsed, etag: responseETag, rawJSON: cachedJSON, fromCache: true)
        }

        if (200...299).contains(http.statusCode) {
            let parsed = try Self.parseRelease(from: data)
            let responseETag = Self.extractHeader("ETag", from: http)
            return FetchResult(release: parsed, etag: responseETag, rawJSON: data, fromCache: false)
        }

        if http.statusCode == 403 || http.statusCode == 429 {
            if let manifestResult = await fetchFromStaticManifest(userAgent: userAgent) {
                return manifestResult
            }
        }

        throw UpdateError.httpStatus(http.statusCode)
    }

    private func fetchFromStaticManifest(userAgent: String) async -> FetchResult? {
        var request = URLRequest(url: manifestFallbackEndpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        guard let (data, response) = try? await loadData(request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let parsed = try? Self.parseRelease(from: data) else {
            return nil
        }
        return FetchResult(release: parsed, etag: nil, rawJSON: data, fromCache: false)
    }

    static func extractHeader(_ name: String, from response: HTTPURLResponse) -> String? {
        for (k, v) in response.allHeaderFields {
            if let key = k as? String, key.caseInsensitiveCompare(name) == .orderedSame {
                let value = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    static func parseRelease(from data: Data) throws -> ReleaseInfo? {
        let dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        if dto.draft || dto.prerelease {
            return nil
        }
        guard let version = AppVersion(dto.tagName) else {
            throw UpdateError.invalidReleaseTag(dto.tagName)
        }

        let macAsset = selectMacOSAsset(from: dto.assets)
        let sha256Asset = dto.assets.first {
            $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame
        }

        let publishedDate: Date? = dto.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
        let title = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return ReleaseInfo(
            version: version,
            tagName: dto.tagName,
            name: title.isEmpty ? dto.tagName : title,
            body: dto.body ?? "",
            htmlURL: dto.htmlURL,
            publishedAt: publishedDate,
            macAsset: macAsset,
            sha256Asset: sha256Asset
        )
    }

    static func selectMacOSAsset(from assets: [ReleaseAsset]) -> ReleaseAsset? {
        let dmgAssets = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        if let preferredDmg = dmgAssets.first(where: {
            let lower = $0.name.lowercased()
            return lower.hasPrefix("pullclip-") && lower.hasSuffix("-macos.dmg")
        }) {
            return preferredDmg
        }
        if let anyDmg = dmgAssets.first {
            return anyDmg
        }
        let zipAssets = assets.filter {
            let lower = $0.name.lowercased()
            return lower.contains("macos") && lower.hasSuffix(".zip")
        }
        return zipAssets.first
    }
}

@MainActor
@Observable
final class UpdateManager {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, progress: Double)
        case readyToInstall(ReleaseInfo, fileURL: URL)
        case installing(ReleaseInfo)
        case error(String)
    }

    typealias FileDownloader = @Sendable (URL, URL, @escaping @Sendable (Double) async -> Void) async throws -> Void
    typealias DataFetcher = @Sendable (URL) async throws -> Data
    typealias URLOpener = @MainActor @Sendable (URL) -> Bool
    typealias UpdateInstaller = @MainActor @Sendable (URL) async throws -> Void

    static let skippedVersionKey = "pullclip.skippedUpdateVersion"
    static let lastCheckAtKey = "pullclip.lastUpdateCheckAt"
    static let cachedETagKey = "pullclip.cachedUpdateETag"
    static let cachedReleaseJSONKey = "pullclip.cachedUpdateReleaseJSON"
    static let autoCheckInterval: TimeInterval = 6 * 60 * 60

    private(set) var state: State = .idle
    private(set) var lastCheckedRelease: ReleaseInfo?
    var isSheetPresented = false

    let currentVersion: AppVersion
    private let checker: UpdateChecker
    private let defaults: UserDefaults
    private let cacheDirectory: URL
    private let autoCheckInterval: TimeInterval
    private let now: @Sendable () -> Date
    private let downloadFile: FileDownloader
    private let fetchData: DataFetcher
    private let openURL: URLOpener
    private let installUpdate: UpdateInstaller

    nonisolated init(
        checker: UpdateChecker = UpdateChecker(),
        defaults: UserDefaults = .standard,
        currentVersion: AppVersion = .current,
        cacheDirectory: URL? = nil,
        autoCheckInterval: TimeInterval = UpdateManager.autoCheckInterval,
        now: @escaping @Sendable () -> Date = Date.init,
        downloadFile: FileDownloader? = nil,
        fetchData: DataFetcher? = nil,
        openURL: URLOpener? = nil,
        installUpdate: UpdateInstaller? = nil
    ) {
        self.checker = checker
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.cacheDirectory = cacheDirectory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PullclipUpdates", isDirectory: true)
        self.autoCheckInterval = autoCheckInterval
        self.now = now
        self.downloadFile = downloadFile ?? Self.defaultDownloadFile
        self.fetchData = fetchData ?? Self.defaultFetchData
        self.openURL = openURL ?? { url in
            NSWorkspace.shared.open(url)
        }
        self.installUpdate = installUpdate ?? { packageURL in
            try MacSelfUpdater.launchInstaller(
                packageURL: packageURL,
                appBundleURL: Bundle.main.bundleURL,
                currentPID: ProcessInfo.processInfo.processIdentifier
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    var hasAvailableUpdate: Bool {
        switch state {
        case .available, .downloading, .readyToInstall, .installing:
            return true
        case .idle, .checking, .upToDate, .error:
            return false
        }
    }

    var activeRelease: ReleaseInfo? {
        switch state {
        case .available(let info), .downloading(let info, _), .readyToInstall(let info, _), .installing(let info):
            return info
        case .idle, .checking, .upToDate, .error:
            return lastCheckedRelease
        }
    }

    func presentManualCheck() {
        isSheetPresented = true
        switch state {
        case .available, .downloading, .readyToInstall, .installing:
            break
        default:
            Task { await checkForUpdates(manual: true) }
        }
    }

    func checkForUpdates(manual: Bool) async {
        switch state {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        let currentTime = now()
        if !manual, autoCheckInterval > 0 {
            let lastCheckTimestamp = defaults.double(forKey: Self.lastCheckAtKey)
            if lastCheckTimestamp > 0,
               currentTime.timeIntervalSince1970 - lastCheckTimestamp < autoCheckInterval {
                if let cachedData = defaults.data(forKey: Self.cachedReleaseJSONKey),
                   let cachedRelease = try? UpdateChecker.parseRelease(from: cachedData) {
                    applyFetchedRelease(cachedRelease, manual: false)
                } else {
                    state = .idle
                }
                return
            }
        }

        state = .checking
        do {
            let cachedETag = defaults.string(forKey: Self.cachedETagKey)
            let cachedJSON = defaults.data(forKey: Self.cachedReleaseJSONKey)
            let result = try await checker.fetchLatestRelease(cachedETag: cachedETag, cachedJSON: cachedJSON)

            defaults.set(currentTime.timeIntervalSince1970, forKey: Self.lastCheckAtKey)
            if let etag = result.etag, !etag.isEmpty {
                defaults.set(etag, forKey: Self.cachedETagKey)
            } else if result.rawJSON != nil {
                defaults.removeObject(forKey: Self.cachedETagKey)
            }
            if let rawJSON = result.rawJSON {
                defaults.set(rawJSON, forKey: Self.cachedReleaseJSONKey)
            }

            applyFetchedRelease(result.release, manual: manual)
        } catch {
            state = manual ? .error(error.localizedDescription) : .idle
        }
    }

    private func applyFetchedRelease(_ release: ReleaseInfo?, manual: Bool) {
        guard let release else {
            state = manual ? .upToDate : .idle
            return
        }
        lastCheckedRelease = release

        guard release.version > currentVersion else {
            state = manual ? .upToDate : .idle
            return
        }

        if !manual, isVersionSkipped(release.version) {
            state = .idle
            return
        }

        state = .available(release)
    }

    func skipVersion(_ version: AppVersion) {
        defaults.set(version.description, forKey: Self.skippedVersionKey)
        state = .idle
    }

    func downloadAndInstallUpdate() async {
        if case .readyToInstall(let info, let existingURL) = state,
           FileManager.default.fileExists(atPath: existingURL.path) {
            await performInstall(info: info, packageURL: existingURL)
            return
        }

        let info: ReleaseInfo
        switch state {
        case .available(let release):
            info = release
        case .error:
            guard let release = lastCheckedRelease, release.version > currentVersion else { return }
            info = release
        default:
            return
        }

        guard let macAsset = info.macAsset else {
            state = .error(UpdateError.noMacAsset(info.tagName).localizedDescription)
            return
        }

        let destinationURL = cacheDirectory.appendingPathComponent(macAsset.name)
        let tempURL = cacheDirectory.appendingPathComponent("\(macAsset.name).download")

        state = .downloading(info, progress: 0)
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: tempURL)

            try await downloadFile(macAsset.browserDownloadURL, tempURL) { [weak self] progress in
                await MainActor.run {
                    guard let self else { return }
                    if case .downloading(let current, _) = self.state, current == info {
                        self.state = .downloading(info, progress: min(max(progress, 0), 1))
                    }
                }
            }

            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: tempURL, to: destinationURL)

            if let shaAsset = info.sha256Asset {
                let sumData = try await fetchData(shaAsset.browserDownloadURL)
                guard let sumText = String(data: sumData, encoding: .utf8) else {
                    try? FileManager.default.removeItem(at: destinationURL)
                    throw UpdateError.downloadFailed("Could not decode \(shaAsset.name).")
                }
                if let expected = SHA256SumsParser.checksum(for: macAsset.name, in: sumText) {
                    let actual = try SHA256SumsParser.sha256Hex(ofFile: destinationURL)
                    guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                        try? FileManager.default.removeItem(at: destinationURL)
                        throw UpdateError.checksumMismatch(expected: expected, actual: actual)
                    }
                }
            }

            await performInstall(info: info, packageURL: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            state = .error(error.localizedDescription)
        }
    }

    private func performInstall(info: ReleaseInfo, packageURL: URL) async {
        state = .installing(info)
        do {
            try await installUpdate(packageURL)
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func openReleasePage() {
        _ = openURL(activeRelease?.htmlURL ?? UpdateChecker.defaultReleasesPage)
    }

    private func isVersionSkipped(_ version: AppVersion) -> Bool {
        guard let stored = defaults.string(forKey: Self.skippedVersionKey) else { return false }
        if let parsed = AppVersion(stored) {
            return parsed == version
        }
        return stored == version.description
    }

    private static let defaultFetchData: DataFetcher = { url in
        var request = URLRequest(url: url)
        request.setValue("Pullclip", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode)
        }
        return data
    }

    private static let defaultDownloadFile: FileDownloader = { url, destination, onProgress in
        var request = URLRequest(url: url)
        request.setValue("Pullclip", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 180

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode)
        }

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let expectedLength = response.expectedContentLength
        var received: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var lastReportedBytes: Int64 = 0

        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 65_536 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0, received - lastReportedBytes >= 262_144 {
                    lastReportedBytes = received
                    await onProgress(Double(received) / Double(expectedLength))
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            received += Int64(buffer.count)
        }
        await onProgress(1.0)
    }
}
