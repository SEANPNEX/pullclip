import Foundation

enum SiteKind: String, Codable, Equatable, Sendable {
    case youtube
    case x
    case bilibili
    case telegram
    case other

    var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .x: return "X"
        case .bilibili: return "Bilibili"
        case .telegram: return "Telegram"
        case .other: return "Web"
        }
    }
}

enum DownloadMode: String, CaseIterable, Codable, Equatable, Sendable {
    case video
    case audio
    case gif
}

enum VideoQuality: String, CaseIterable, Codable, Equatable, Sendable {
    case best
    case p1080 = "1080"
    case p720 = "720"
    case p480 = "480"

    var numericHeight: Int? {
        Int(rawValue)
    }
}

enum GifKind: String, Codable, Equatable, Sendable {
    case x
    case telegram
    case file
}

enum BrowserCookies: String, CaseIterable, Codable, Equatable, Sendable {
    case off = ""
    case chrome
    case safari
    case firefox
    case edge
    case brave

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .chrome: return "Chrome"
        case .safari: return "Safari"
        case .firefox: return "Firefox"
        case .edge: return "Edge"
        case .brave: return "Brave"
        }
    }
}

enum JobStatus: String, Codable, Equatable, Sendable {
    case queued
    case starting
    case downloading
    case processing
    case converting
    case done
    case error
    case cancelled

    var isActive: Bool {
        switch self {
        case .queued, .starting, .downloading, .processing, .converting:
            return true
        case .done, .error, .cancelled:
            return false
        }
    }
}

struct MediaItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let title: String
    let uploader: String
    let duration: Double?
    let thumbnail: String?
    let heights: [Int]
    let vertical: Bool
    let gifOk: Bool
    let nativeGif: Bool
    let gifKind: GifKind?
    let audioOnly: Bool
    let mediaURL: String?
    let mediaExt: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        uploader: String = "",
        duration: Double? = nil,
        thumbnail: String? = nil,
        heights: [Int] = [],
        vertical: Bool = false,
        gifOk: Bool = false,
        nativeGif: Bool = false,
        gifKind: GifKind? = nil,
        audioOnly: Bool = false,
        mediaURL: String? = nil,
        mediaExt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.uploader = uploader
        self.duration = duration
        self.thumbnail = thumbnail
        self.heights = heights
        self.vertical = vertical
        self.gifOk = gifOk
        self.nativeGif = nativeGif
        self.gifKind = gifKind
        self.audioOnly = audioOnly
        self.mediaURL = mediaURL
        self.mediaExt = mediaExt
    }
}

struct ProbeResult: Equatable, Sendable {
    let url: String
    let site: SiteKind
    let items: [MediaItem]
}

struct DownloadRequest: Sendable {
    let url: String
    let site: SiteKind
    let mode: DownloadMode
    let quality: VideoQuality
    let itemIndex: Int
    let width: Int
    let fps: Int
    let start: Double?
    let end: Double?
    let cookiesBrowser: BrowserCookies
    let title: String
    let thumbnail: String?
    let duration: Double?
    let isDirectGif: Bool
    let telegramItem: MediaItem?
}

struct DownloadJob: Identifiable, Equatable, Sendable {
    let id: String
    let url: String
    let site: SiteKind
    var title: String
    var thumbnail: String?
    let mode: DownloadMode
    let quality: VideoQuality
    let itemIndex: Int
    let fps: Int
    let width: Int
    var start: Double?
    var end: Double?
    var status: JobStatus
    var progress: Double
    var speedBytesPerSec: Double?
    var etaSeconds: Int?
    var files: [String]
    var fileSizeBytes: Int64?
    var outputPath: String?
    var error: String?
    var duration: Double?
    let createdAt: Date
    let isDirectGif: Bool
}

struct EngineStatus: Equatable, Sendable {
    var hasFfmpeg: Bool = false
    var ffmpegPath: String? = nil
    var hasYtDlp: Bool = false
    var ytDlpPath: String? = nil
    var ytDlpVersion: String? = nil
    var jsRuntimeName: String? = nil
    var jsRuntimePath: String? = nil
    var outputDir: URL = URLClassifier.defaultOutputDir()
}

struct FormatSelection: Equatable, Sendable {
    let format: String
    let formatSort: [String]
    let mergeOutputFormat: String?
}
