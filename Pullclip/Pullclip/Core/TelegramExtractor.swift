import Foundation

struct ParsedTelegramURL: Equatable, Sendable {
    let channel: String
    let msgID: String
    let canonicalURL: String
    let embedURL: String
    let single: Bool
}

enum TelegramExtractor {
    static let telegramHosts: Set<String> = ["t.me", "telegram.me", "telegram.dog"]

    static func isTelegramHost(_ host: String?) -> Bool {
        var h = (host ?? "").lowercased().split(separator: ":").first.map(String.init) ?? ""
        for prefix in ["www.", "m.", "mobile."] {
            if h.hasPrefix(prefix) {
                h = String(h.dropFirst(prefix.count))
            }
        }
        return telegramHosts.contains(h)
    }

    static func parseTelegramURL(_ raw: String) throws -> ParsedTelegramURL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              isTelegramHost(components.host) else {
            throw PullclipError.telegramError("Not a Telegram link.")
        }

        var segs = components.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !segs.isEmpty else {
            throw PullclipError.telegramError("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        let head = segs[0].lowercased()
        if head == "c" || segs[0].hasPrefix("+") || head == "joinchat" || head == "addlist" {
            throw PullclipError.telegramError("Private Telegram chats and invite links aren't supported — only public channel/group post links work.")
        }

        if segs.count >= 2 && head == "s" {
            segs.removeFirst()
        }

        let userRegex = try! NSRegularExpression(pattern: #"^[A-Za-z][A-Za-z0-9_]{2,}$"#)
        func isValidUser(_ s: String) -> Bool {
            userRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }

        if segs.count == 1 {
            if isValidUser(segs[0]) {
                throw PullclipError.telegramError("That's a Telegram channel link — copy a link to a specific post (e.g. t.me/channel/123).")
            }
            throw PullclipError.telegramError("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        let channel = segs[0]
        guard isValidUser(channel) else {
            throw PullclipError.telegramError("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        let msgID: String
        if segs.count == 2, segs[1].allSatisfy(\.isNumber) {
            msgID = segs[1]
        } else if segs.count == 3, segs[1].allSatisfy(\.isNumber), segs[2].allSatisfy(\.isNumber) {
            msgID = segs[2]
        } else {
            throw PullclipError.telegramError("Unsupported Telegram link — copy a link to a public channel or group post.")
        }

        let single = (components.queryItems ?? []).contains(where: { $0.name == "single" })
        let base = "https://" + "t.me/\(channel)/\(msgID)"
        let canonical = base + (single ? "?single" : "")
        let embed = base + "?embed=1"
        return ParsedTelegramURL(
            channel: channel,
            msgID: msgID,
            canonicalURL: canonical,
            embedURL: embed,
            single: single
        )
    }

    static func parseTelegramEmbed(
        html: String,
        channel: String,
        msgID: String,
        single: Bool = false
    ) throws -> [MediaItem] {
        let strippedReply = stripReplyBlocks(html)
        let owner = extractClassText(strippedReply, className: "tgme_widget_message_owner_name")
        let author = extractClassText(strippedReply, className: "tgme_widget_message_author")
        let channelName = !owner.isEmpty ? owner : (!author.isEmpty ? author : "@\(channel)")
        let caption = extractClassText(strippedReply, className: "tgme_widget_message_text")
        let errorText = extractClassText(html, className: "tgme_widget_message_error")

        var items: [MediaItem] = []

        let playerPattern = #"<(a|div)\b([^>]*class="[^"]*\btgme_widget_message_(video|roundvideo|voice)_player\b[^"]*"[^>]*)>([\s\S]*?)</\1>"#
        let playerRegex = try! NSRegularExpression(pattern: playerPattern, options: [.caseInsensitive])
        let matches = playerRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        for m in matches {
            guard let attrsRange = Range(m.range(at: 2), in: html),
                  let kindRange = Range(m.range(at: 3), in: html),
                  let innerRange = Range(m.range(at: 4), in: html) else { continue }
            let attrs = String(html[attrsRange])
            let kind = String(html[kindRange]).lowercased()
            let inner = String(html[innerRange])

            let href = extractAttr(attrs, name: "href")
            let itemID = itemIDFromHref(href, fallback: msgID)
            let title = caption.isEmpty ? "\(channelName) \(itemID)" : caption
            let duration = parseDuration(extractTimeDuration(inner))
            let thumb = extractThumb(inner)

            if kind == "video" {
                guard let videoTag = pickMainVideoTag(inner),
                      let src = extractAttr(videoTag, name: "src"), !src.isEmpty else { continue }
                let isGif = hasBoolAttr(videoTag, name: "autoplay")
                    && hasBoolAttr(videoTag, name: "loop")
                    && duration == nil
                    && !inner.contains("message_video_play")
                let (heights, vertical) = extractDimensions(inner)
                items.append(MediaItem(
                    id: itemID,
                    title: title,
                    uploader: channelName,
                    duration: duration,
                    thumbnail: thumb,
                    heights: heights,
                    vertical: vertical,
                    gifOk: true,
                    nativeGif: isGif,
                    gifKind: isGif ? .telegram : nil,
                    audioOnly: false,
                    mediaURL: decodeHTMLEntities(src),
                    mediaExt: "mp4"
                ))
            } else if kind == "roundvideo" {
                guard let videoTag = pickMainVideoTag(inner),
                      let src = extractAttr(videoTag, name: "src"), !src.isEmpty else { continue }
                items.append(MediaItem(
                    id: itemID,
                    title: title,
                    uploader: channelName,
                    duration: duration,
                    thumbnail: thumb,
                    heights: [],
                    vertical: false,
                    gifOk: true,
                    nativeGif: false,
                    gifKind: nil,
                    audioOnly: false,
                    mediaURL: decodeHTMLEntities(src),
                    mediaExt: "mp4"
                ))
            } else if kind == "voice" {
                guard let src = extractAudioSrc(inner), !src.isEmpty else { continue }
                items.append(MediaItem(
                    id: itemID,
                    title: title,
                    uploader: channelName,
                    duration: duration,
                    thumbnail: nil,
                    heights: [],
                    vertical: false,
                    gifOk: false,
                    nativeGif: false,
                    gifKind: nil,
                    audioOnly: true,
                    mediaURL: decodeHTMLEntities(src),
                    mediaExt: "ogg"
                ))
            }
        }

        if single && items.count > 1 {
            let matched = items.filter { $0.id == msgID }
            if !matched.isEmpty {
                items = matched
            }
        }

        if items.isEmpty {
            if !errorText.isEmpty {
                throw PullclipError.telegramError("Telegram post not found or belongs to a private channel.")
            }
            if html.lowercased().contains("media is too big") {
                throw PullclipError.telegramError("This Telegram video is too big for web preview (Telegram limits web embeds to ~20 MB).")
            }
            throw PullclipError.telegramError("No video, GIF, or audio found in that Telegram post.")
        }

        return items
    }

    static func fetchTelegramPost(url: String) async throws -> (ParsedTelegramURL, [MediaItem]) {
        let parsed = try parseTelegramURL(url)
        guard let embedURL = URL(string: parsed.embedURL) else {
            throw PullclipError.invalidLink
        }
        var req = URLRequest(url: embedURL)
        req.timeoutInterval = 20
        req.setValue(URLClassifier.httpUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let html = String(decoding: data, as: UTF8.self)
        let items = try parseTelegramEmbed(
            html: html,
            channel: parsed.channel,
            msgID: parsed.msgID,
            single: parsed.single
        )
        return (parsed, items)
    }

    private static func stripReplyBlocks(_ html: String) -> String {
        let pattern = #"<a\b[^>]*class="[^"]*\btgme_widget_message_reply\b[^"]*"[^>]*>[\s\S]*?</a>"#
        return html.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }

    private static func extractClassText(_ html: String, className: String) -> String {
        let pattern = #"<([a-z0-9]+)\b[^>]*class="[^"]*\b\#(className)\b[^"]*"[^>]*>([\s\S]*?)</\1>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 2), in: html) else {
            return ""
        }
        let raw = String(html[range])
            .replacingOccurrences(of: #"<br\s*/?>"#, with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let decoded = decodeHTMLEntities(raw)
        return decoded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func extractAttr(_ tag: String, name: String) -> String? {
        let pattern = #"\b\#(name)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else {
            return nil
        }
        for i in 1...3 {
            if let r = Range(match.range(at: i), in: tag) {
                return String(tag[r])
            }
        }
        return nil
    }

    private static func hasBoolAttr(_ tag: String, name: String) -> Bool {
        let pattern = #"(?:^|\s)\#(name)(?:=|\s|/|>|$)"#
        return tag.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func pickMainVideoTag(_ inner: String) -> String? {
        let regex = try! NSRegularExpression(pattern: #"<video\b[^>]*>"#, options: [.caseInsensitive])
        let tags = regex.matches(in: inner, range: NSRange(inner.startIndex..., in: inner))
            .compactMap { Range($0.range, in: inner).map { String(inner[$0]) } }
            .filter { extractAttr($0, name: "src") != nil }
        if tags.isEmpty {
            let srcRegex = try! NSRegularExpression(pattern: #"<source\b[^>]*src="([^"]+)"[^>]*>"#, options: [.caseInsensitive])
            if let m = srcRegex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
               let r = Range(m.range(at: 1), in: inner) {
                return "<video src=\"\(inner[r])\">"
            }
            return nil
        }
        if let nonBlur = tags.first(where: { tag in
            let cls = (extractAttr(tag, name: "class") ?? "").split(separator: " ")
            return !cls.contains("blured") && !cls.contains("js-message_video_blured")
        }) {
            return nonBlur
        }
        return tags.last
    }

    private static func extractAudioSrc(_ inner: String) -> String? {
        let regex = try! NSRegularExpression(pattern: #"<(?:audio|source)\b[^>]*src="([^"]+)"[^>]*>"#, options: [.caseInsensitive])
        guard let m = regex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let r = Range(m.range(at: 1), in: inner) else {
            return nil
        }
        return String(inner[r])
    }

    private static func extractTimeDuration(_ inner: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"<time\b[^>]*class="[^"]*duration[^"]*"[^>]*>([^<]+)</time>"#, options: [.caseInsensitive])
        guard let m = regex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let r = Range(m.range(at: 1), in: inner) else {
            return ""
        }
        return String(inner[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDuration(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else {
            return nil
        }
        var secs = 0
        for p in parts {
            secs = secs * 60 + (Int(p) ?? 0)
        }
        return Double(secs)
    }

    private static func extractThumb(_ inner: String) -> String? {
        let regex = try! NSRegularExpression(
            pattern: #"background-image\s*:\s*url\((['"]?)(https?://[^)'"]+)\1\)"#,
            options: [.caseInsensitive]
        )
        guard let m = regex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let r = Range(m.range(at: 2), in: inner) else {
            return nil
        }
        let url = decodeHTMLEntities(String(inner[r]))
        return url.hasPrefix("http://") ? "https://" + url.dropFirst(7) : url
    }

    private static func extractDimensions(_ inner: String) -> ([Int], Bool) {
        let wRegex = try! NSRegularExpression(pattern: #"width\s*:\s*(\d+)px"#, options: [.caseInsensitive])
        let pRegex = try! NSRegularExpression(pattern: #"padding-top\s*:\s*([\d.]+)%"#, options: [.caseInsensitive])
        guard let wm = wRegex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let wr = Range(wm.range(at: 1), in: inner),
              let pm = pRegex.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)),
              let pr = Range(pm.range(at: 1), in: inner),
              let width = Int(inner[wr]),
              let pad = Double(inner[pr]),
              width > 0 else {
            return ([], false)
        }
        let height = Int((Double(width) * pad / 100.0).rounded())
        guard height > 0 else { return ([], false) }
        return ([min(width, height)], height > width)
    }

    private static func itemIDFromHref(_ href: String?, fallback: String) -> String {
        guard let href, let u = URL(string: href) else { return fallback }
        let segs = u.path.split(separator: "/").map(String.init)
        if let last = segs.last, last.allSatisfy(\.isNumber) {
            return last
        }
        return fallback
    }

    private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
