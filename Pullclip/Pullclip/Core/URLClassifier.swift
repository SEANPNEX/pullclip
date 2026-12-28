import Foundation

enum PullclipError: LocalizedError, Equatable {
    case invalidLink
    case invalidRange(String)
    case missingFfmpeg(String)
    case missingYtDlp
    case telegramError(String)
    case downloadFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "That doesn't look like a link."
        case .invalidRange(let msg):
            return msg
        case .missingFfmpeg(let msg):
            return msg
        case .missingYtDlp:
            return "yt-dlp not found. Install it (brew install yt-dlp) or update in Settings."
        case .telegramError(let msg):
            return msg
        case .downloadFailed(let msg):
            return msg
        case .cancelled:
            return "Cancelled"
        }
    }
}

enum URLClassifier {
    static let gifWarnSeconds: Double = 30
    static let gifWidths = [320, 480, 640]
    static let gifFps = [10, 15, 20]

    static let httpUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private static let audioOnlyExts: Set<String> = [
        "m4a", "mp3", "aac", "opus", "ogg", "oga", "flac", "wav", "wma",
    ]
    private static let nonVideoExts: Set<String> = audioOnlyExts.union([
        "mhtml", "jpg", "jpeg", "png", "webp", "vtt", "srt", "ass",
    ])

    static func defaultOutputDir() -> URL {
        if let env = ProcessInfo.processInfo.environment["VDL_OUT"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent("Pullclip", isDirectory: true)
    }

    static func extractURL(from text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let pattern = #"https?://[^\s<>"'\u0080-\U0010FFFF]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else {
            return nil
        }
        var url = String(text[range])
        while let last = url.last, ".,;)]}".contains(last) {
            url.removeLast()
        }
        return url.isEmpty ? nil : url
    }

    static func classifySite(_ url: String?) -> SiteKind {
        guard let url, !url.isEmpty else { return .other }
        var host = url.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
        host = host.split(separator: "/").first.map(String.init) ?? ""
        host = host.split(separator: ":").first.map(String.init) ?? ""
        host = host.lowercased()
        for prefix in ["www.", "m.", "mobile."] {
            if host.hasPrefix(prefix) {
                host = String(host.dropFirst(prefix.count))
            }
        }
        if ["youtube.com", "youtu.be", "music.youtube.com", "youtube-nocookie.com"].contains(host) {
            return .youtube
        }
        if ["x.com", "twitter.com", "fixupx.com", "fxtwitter.com", "vxtwitter.com"].contains(host) {
            return .x
        }
        if ["bilibili.com", "b23.tv", "bilibili.tv", "space.bilibili.com"].contains(host)
            || host.hasSuffix(".bilibili.com") {
            return .bilibili
        }
        if TelegramExtractor.isTelegramHost(host) {
            return .telegram
        }
        return .other
    }

    static func isDirectGifURL(_ url: String?) -> Bool {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = URL(string: raw),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = parsed.host, !host.isEmpty else {
            return false
        }
        let path = parsed.path.removingPercentEncoding ?? parsed.path
        return path.lowercased().hasSuffix(".gif")
    }

    static func clampRange(start: Double?, end: Double?, duration: Double?) throws -> (Double?, Double?) {
        let s = start.flatMap { $0.isFinite ? max(0.0, $0) : nil }
        var e = end.flatMap { $0.isFinite ? $0 : nil }
        let dur = duration.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }
        if let endVal = e, let durVal = dur {
            e = min(endVal, durVal)
        }
        if let sVal = s, let eVal = e, eVal <= sVal {
            throw PullclipError.invalidRange("End time must be after start time.")
        }
        if s == nil, let eVal = e, eVal <= 0 {
            throw PullclipError.invalidRange("End time must be after start time.")
        }
        if let durVal = dur, let sVal = s, sVal >= durVal {
            throw PullclipError.invalidRange("Start time must be before video end.")
        }
        return (s, e)
    }

    static func formatOptions(mode: DownloadMode, quality: VideoQuality, hasFfmpeg: Bool) -> FormatSelection {
        let res = quality.numericHeight.map { ["res:\($0)"] } ?? ["res"]
        switch mode {
        case .audio:
            return FormatSelection(format: "ba[ext=m4a]/ba/b", formatSort: ["acodec:m4a"], mergeOutputFormat: nil)
        case .gif:
            return FormatSelection(format: "bv*/b", formatSort: ["vcodec:h264", "res:720"], mergeOutputFormat: nil)
        case .video:
            if !hasFfmpeg {
                return FormatSelection(format: "b", formatSort: res + ["vcodec:h264"], mergeOutputFormat: nil)
            }
            let sort = quality == .best
                ? res + ["acodec:m4a"]
                : res + ["vcodec:h264", "acodec:m4a"]
            return FormatSelection(format: "bv*+ba/b", formatSort: sort, mergeOutputFormat: "mp4")
        }
    }

    static func gifCommand(
        ffmpeg: String,
        src: String,
        dst: String,
        fps: Int = 15,
        size: Int = 480,
        start: Double? = nil,
        end: Double? = nil
    ) throws -> [String] {
        let scale = "scale=w='min(\(size),iw)':h='min(\(size),ih)':force_original_aspect_ratio=decrease:flags=lanczos"
        let vf = "fps=\(fps),\(scale),split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle"
        var cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y"]
        if let s = start, s.isFinite, s > 0 {
            cmd.append(contentsOf: ["-ss", formatSecondsParam(s)])
        }
        if let e = end, e.isFinite {
            let base = (start != nil && start!.isFinite && start! > 0) ? start! : 0.0
            let span = e - base
            if span <= 0 {
                throw PullclipError.invalidRange("End time must be after start time.")
            }
            cmd.append(contentsOf: ["-t", formatSecondsParam(span)])
        }
        cmd.append(contentsOf: ["-i", src, "-vf", vf, "-loop", "0", "-progress", "pipe:1", dst])
        return cmd
    }

    static func formatSecondsParam(_ value: Double) -> String {
        var str = String(format: "%.3f", value)
        while str.contains(".") && (str.hasSuffix("0") || str.hasSuffix(".")) {
            str.removeLast()
        }
        return str.isEmpty ? "0" : str
    }

    static func summarizeYtDlpInfo(_ info: [String: Any], site: SiteKind? = nil) -> MediaItem {
        let formats = (info["formats"] as? [[String: Any]]) ?? []
        var heightSet = Set<Int>()
        var hasVideo = false
        var hasAudio = false
        var hasTweetVideo = false

        for f in formats {
            let vcodec = f["vcodec"] as? String
            let acodec = f["acodec"] as? String
            let ext = (f["ext"] as? String ?? "").lowercased()
            let url = (f["url"] as? String) ?? ""
            if url.contains("/tweet_video/") {
                hasTweetVideo = true
            }
            if let h = (f["height"] as? NSNumber)?.intValue, h > 0, vcodec != "none" {
                let w = (f["width"] as? NSNumber)?.intValue ?? h
                heightSet.insert(min(h, w > 0 ? w : h))
            }
            if vcodec != "none" && !nonVideoExts.contains(ext) {
                hasVideo = true
            }
            if (acodec != nil && acodec != "none") || (vcodec == "none" && acodec != "none") {
                hasAudio = true
            }
        }
        if formats.isEmpty, info["url"] != nil, (info["vcodec"] as? String) != "none" {
            let ext = (info["ext"] as? String ?? "").lowercased()
            if !nonVideoExts.contains(ext) {
                hasVideo = true
            }
        }

        let isX: Bool = {
            if site == .x { return true }
            let extKey = ((info["extractor_key"] as? String) ?? (info["extractor"] as? String) ?? "").lowercased()
            if extKey == "twitter" || extKey.hasPrefix("twitter:") { return true }
            return classifySite(info["webpage_url"] as? String) == .x
        }()

        let isXGif = hasVideo && (hasTweetVideo || (isX && !hasAudio))
        let isLive = (info["is_live"] as? Bool) == true
        let gifOk = (hasVideo && !isLive) || isXGif

        var thumb = info["thumbnail"] as? String
        if thumb == nil, let thumbs = info["thumbnails"] as? [[String: Any]] {
            thumb = thumbs.last?["url"] as? String
        }
        if let t = thumb, t.hasPrefix("http://") {
            thumb = "https://" + t.dropFirst(7)
        }

        let width = (info["width"] as? NSNumber)?.doubleValue ?? 0
        let height = (info["height"] as? NSNumber)?.doubleValue ?? 0
        let duration = (info["duration"] as? NSNumber)?.doubleValue
        let title = (info["title"] as? String)?.isEmpty == false
            ? (info["title"] as! String)
            : ((info["id"] as? String) ?? "Untitled")
        let uploader = (info["uploader"] as? String) ?? (info["channel"] as? String) ?? ""

        return MediaItem(
            id: (info["id"] as? String) ?? UUID().uuidString,
            title: title,
            uploader: uploader,
            duration: duration,
            thumbnail: thumb,
            heights: heightSet.sorted(by: >),
            vertical: width > 0 && height > 0 && height > width,
            gifOk: gifOk,
            nativeGif: isXGif,
            gifKind: isXGif ? .x : nil,
            audioOnly: !hasVideo && hasAudio
        )
    }

    static func availableQualities(for item: MediaItem, site: SiteKind) -> [VideoQuality] {
        if site == .telegram { return [.best] }
        var result: [VideoQuality] = [.best]
        let topHeight = item.heights.first
        for q in [VideoQuality.p1080, .p720, .p480] {
            if let target = q.numericHeight,
               item.heights.contains(where: { $0 >= target }),
               topHeight != target {
                result.append(q)
            }
        }
        return result
    }

    static func sanitizeFilename(_ raw: String, ext: String = ".gif", defaultName: String = "animation", maxLen: Int = 120) -> String {
        let normalizedExt = ext.hasPrefix(".") ? ext : ".\(ext)"
        let invalid = try? NSRegularExpression(pattern: #"[<>:"/\\|?*\x00-\x1f]"#)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let replaced: String
        if let invalid {
            replaced = invalid.stringByReplacingMatches(
                in: trimmed,
                range: NSRange(trimmed.startIndex..., in: trimmed),
                withTemplate: "_"
            )
        } else {
            replaced = trimmed
        }
        let cleaned = replaced.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let baseName = (cleaned as NSString).lastPathComponent
        var stem: String
        if baseName.lowercased().hasSuffix(normalizedExt.lowercased()) {
            stem = String(baseName.dropLast(normalizedExt.count))
        } else if normalizedExt.lowercased() == ".gif" {
            stem = (baseName as NSString).deletingPathExtension
        } else {
            stem = baseName
        }
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if stem.isEmpty || stem == "." || stem == ".." {
            stem = defaultName
        }
        if stem.count > maxLen {
            stem = String(stem.prefix(maxLen)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        }
        return stem + normalizedExt
    }

    static func uniqueURL(in folder: URL, filename: String) -> URL {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: filename)
        let stem = base.deletingPathExtension().lastPathComponent
        let ext = base.pathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = folder.appendingPathComponent(filename)
        var n = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) (\(n))\(suffix)")
            n += 1
        }
        return candidate
    }

    static func cleanError(_ raw: String) -> String {
        var msg = raw.replacingOccurrences(of: #"\x1B\[[0-9;]*m"#, with: "", options: .regularExpression)
        if msg.hasPrefix("ERROR: ") {
            msg = String(msg.dropFirst("ERROR: ".count))
        }
        msg = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        msg = msg.replacingOccurrences(of: #"^\[[\w:]+\] [\w-]+: "#, with: "", options: .regularExpression)
        if msg.contains("Sign in to confirm") || msg.lowercased().contains("login") || msg.contains("NSFW") {
            msg += " — try enabling \"Use browser cookies\" in settings."
        }
        return String(msg.prefix(400))
    }

    static func parseTime(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if let sec = Double(s), sec.isFinite, sec >= 0 {
            return sec
        }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 2,
           let m = Int(parts[0]), m >= 0,
           let sec = Double(parts[1]), sec >= 0, sec < 60 {
            return Double(m) * 60 + sec
        }
        if parts.count == 3,
           let h = Int(parts[0]), h >= 0,
           let m = Int(parts[1]), m >= 0, m < 60,
           let sec = Double(parts[2]), sec >= 0, sec < 60 {
            return Double(h) * 3600 + Double(m) * 60 + sec
        }
        return Double.nan
    }

    static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func formatSpeed(_ bytesPerSec: Double?) -> String {
        guard let b = bytesPerSec, b > 0 else { return "" }
        if b > 1_000_000 {
            return String(format: "%.1f MB/s", b / 1_000_000)
        }
        return "\(Int((b / 1_000).rounded())) KB/s"
    }

    static func formatSize(_ bytes: Int64?) -> String {
        guard let b = bytes, b > 0 else { return "" }
        let d = Double(b)
        if d > 1_000_000_000 {
            return String(format: "%.2f GB", d / 1_000_000_000)
        }
        if d > 1_000_000 {
            return String(format: "%.1f MB", d / 1_000_000)
        }
        return "\(max(1, Int((d / 1_000).rounded()))) KB"
    }
}
