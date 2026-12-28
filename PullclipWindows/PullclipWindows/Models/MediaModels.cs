namespace PullclipWindows.Models;

public enum SiteKind
{
    YouTube,
    X,
    Bilibili,
    Telegram,
    Other
}

public enum DownloadMode
{
    Video,
    Audio,
    Gif
}

public enum VideoQuality
{
    Best,
    P1080,
    P720,
    P480
}

public enum GifKind
{
    X,
    Telegram,
    File
}

public enum JobStatus
{
    Queued,
    Starting,
    Downloading,
    Processing,
    Converting,
    Done,
    Error,
    Cancelled
}

public sealed record FormatSelection(
    string Format,
    IReadOnlyList<string> FormatSort,
    string? MergeOutputFormat
);

public sealed record MediaItem(
    string Id,
    string Title,
    string Uploader = "",
    double? Duration = null,
    string? Thumbnail = null,
    IReadOnlyList<int>? Heights = null,
    bool Vertical = false,
    bool GifOk = false,
    bool NativeGif = false,
    GifKind? GifKind = null,
    bool AudioOnly = false,
    string? MediaUrl = null,
    string? MediaExt = null
)
{
    public IReadOnlyList<int> SafeHeights => Heights ?? Array.Empty<int>();
}

public sealed record ProbeResult(
    string Url,
    SiteKind Site,
    IReadOnlyList<MediaItem> Items
);

public sealed record DownloadRequest(
    string Url,
    SiteKind Site,
    DownloadMode Mode,
    VideoQuality Quality,
    int ItemIndex,
    int Width,
    int Fps,
    double? Start,
    double? End,
    string? CookiesBrowser,
    string Title,
    string? Thumbnail,
    double? Duration,
    bool IsDirectGif
);

public sealed class DownloadJob
{
    public required string Id { get; init; }
    public required string Url { get; init; }
    public required SiteKind Site { get; init; }
    public required string Title { get; set; }
    public string? Thumbnail { get; set; }
    public required DownloadMode Mode { get; init; }
    public required VideoQuality Quality { get; init; }
    public required int ItemIndex { get; init; }
    public required int Fps { get; init; }
    public required int Width { get; init; }
    public double? Start { get; set; }
    public double? End { get; set; }
    public JobStatus Status { get; set; } = JobStatus.Queued;
    public double Progress { get; set; }
    public double? SpeedBytesPerSec { get; set; }
    public int? EtaSeconds { get; set; }
    public List<string> Files { get; set; } = new();
    public long? FileSizeBytes { get; set; }
    public string? OutputPath { get; set; }
    public string? Error { get; set; }
    public double? Duration { get; set; }
    public DateTimeOffset CreatedAt { get; init; } = DateTimeOffset.UtcNow;
    public bool IsDirectGif { get; init; }

    public bool IsActive => Status is JobStatus.Queued or JobStatus.Starting or JobStatus.Downloading or JobStatus.Processing or JobStatus.Converting;
}

public sealed class EngineStatus
{
    public bool HasFfmpeg { get; set; }
    public string? FfmpegPath { get; set; }
    public bool HasYtDlp { get; set; }
    public string? YtDlpPath { get; set; }
    public string? YtDlpVersion { get; set; }
    public string? JsRuntimeName { get; set; }
    public string? JsRuntimePath { get; set; }
    public string OutputDir { get; set; } = Core.UrlClassifier.DefaultOutputDir();
}
