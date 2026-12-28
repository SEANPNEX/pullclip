package app.pullclip.model

enum class SiteKind(val displayName: String) {
    YOUTUBE("YouTube"),
    X("X"),
    BILIBILI("Bilibili"),
    TELEGRAM("Telegram"),
    OTHER("Web"),
}

enum class DownloadMode { VIDEO, AUDIO, GIF }

enum class VideoQuality(val raw: String, val height: Int?) {
    BEST("best", null),
    P1080("1080", 1080),
    P720("720", 720),
    P480("480", 480),
}

enum class GifKind { X, TELEGRAM, FILE }

enum class JobStatus {
    QUEUED,
    STARTING,
    DOWNLOADING,
    PROCESSING,
    CONVERTING,
    DONE,
    ERROR,
    CANCELLED;

    val isActive: Boolean
        get() = this == QUEUED || this == STARTING || this == DOWNLOADING || this == PROCESSING || this == CONVERTING
}

data class FormatSelection(
    val format: String,
    val formatSort: List<String>,
    val mergeOutputFormat: String? = null,
)

data class MediaItem(
    val id: String,
    val title: String,
    val uploader: String = "",
    val duration: Double? = null,
    val thumbnail: String? = null,
    val heights: List<Int> = emptyList(),
    val vertical: Boolean = false,
    val gifOk: Boolean = false,
    val nativeGif: Boolean = false,
    val gifKind: GifKind? = null,
    val audioOnly: Boolean = false,
    val mediaUrl: String? = null,
    val mediaExt: String? = null,
)

data class ProbeResult(
    val url: String,
    val site: SiteKind,
    val items: List<MediaItem>,
)

data class DownloadJob(
    val id: String,
    val url: String,
    val site: SiteKind,
    val title: String,
    val thumbnail: String? = null,
    val mode: DownloadMode,
    val quality: VideoQuality,
    val itemIndex: Int = 0,
    val fps: Int = 15,
    val width: Int = 480,
    val start: Double? = null,
    val end: Double? = null,
    val status: JobStatus = JobStatus.QUEUED,
    val progress: Double = 0.0,
    val speedBytesPerSec: Double? = null,
    val etaSeconds: Int? = null,
    val fileName: String? = null,
    val fileSizeBytes: Long? = null,
    val location: String? = null,
    val contentUri: String? = null,
    val error: String? = null,
    val duration: Double? = null,
    val isDirectGif: Boolean = false,
)

data class EngineStatus(
    val hasFfmpeg: Boolean = false,
    val ffmpegPath: String? = null,
    val ytDlpReady: Boolean = false,
    val ytDlpVersion: String? = null,
)
