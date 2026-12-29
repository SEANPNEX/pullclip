package app.pullclip.store

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.pullclip.core.MediaStoreExporter
import app.pullclip.core.TelegramExtractor
import app.pullclip.core.UrlClassifier
import app.pullclip.i18n.AppLanguage
import app.pullclip.model.DownloadJob
import app.pullclip.model.DownloadMode
import app.pullclip.model.EngineStatus
import app.pullclip.model.GifKind
import app.pullclip.model.JobStatus
import app.pullclip.model.MediaItem
import app.pullclip.model.ProbeResult
import app.pullclip.model.SiteKind
import app.pullclip.model.VideoQuality
import app.pullclip.update.ReleaseInfo
import app.pullclip.update.UpdateManager
import app.pullclip.update.UpdateUiState
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

data class PullclipUiState(
    val urlInput: String = "",
    val isProbing: Boolean = false,
    val probe: ProbeResult? = null,
    val selectedItemIndex: Int = 0,
    val selectedMode: DownloadMode = DownloadMode.VIDEO,
    val selectedQuality: VideoQuality = VideoQuality.BEST,
    val selectedGifWidth: Int = 480,
    val selectedGifFps: Int = 15,
    val gifStart: Double? = null,
    val gifEnd: Double? = null,
    val jobs: List<DownloadJob> = emptyList(),
    val status: EngineStatus = EngineStatus(),
    val language: AppLanguage = AppLanguage.SYSTEM,
    val toast: String? = null,
)

class PullclipViewModel(app: Application) : AndroidViewModel(app) {
    private val _uiState = MutableStateFlow(PullclipUiState())
    val uiState: StateFlow<PullclipUiState> = _uiState.asStateFlow()

    val updateManager = UpdateManager(app)
    val updateState: StateFlow<UpdateUiState> = updateManager.state

    private val json = Json { ignoreUnknownKeys = true }
    private val slots = Semaphore(2)
    private val runningJobs = ConcurrentHashMap<String, Job>()

    init {
        viewModelScope.launch {
            updateManager.checkForUpdates(silent = true)
        }
        viewModelScope.launch(Dispatchers.IO) {
            val ffmpegFile = File(app.applicationInfo.nativeLibraryDir, "libffmpeg.so")
            val hasFfmpeg = ffmpegFile.isFile
            var ytReady = false
            var ytVersion: String? = null
            try {
                YoutubeDL.getInstance().init(app)
                ytReady = true
                ytVersion = YoutubeDL.getInstance().version(app)
            } catch (_: Exception) {
            }
            _uiState.update {
                it.copy(
                    status = EngineStatus(
                        hasFfmpeg = hasFfmpeg,
                        ffmpegPath = if (hasFfmpeg) ffmpegFile.absolutePath else null,
                        ytDlpReady = ytReady,
                        ytDlpVersion = ytVersion,
                    )
                )
            }
        }
    }

    fun onUrlChanged(text: String) {
        _uiState.update { it.copy(urlInput = text) }
    }

    fun onSharedText(text: String) {
        _uiState.update { it.copy(urlInput = text) }
        probe(text)
    }

    fun setLanguage(lang: AppLanguage) {
        _uiState.update { it.copy(language = lang) }
    }

    fun clearToast() {
        _uiState.update { it.copy(toast = null) }
    }

    fun checkForUpdates(manual: Boolean = true) {
        viewModelScope.launch {
            updateManager.checkForUpdates(silent = !manual)
        }
    }

    fun downloadAndInstallUpdate(release: ReleaseInfo) {
        viewModelScope.launch {
            val result = updateManager.downloadAndVerify(release)
            result.onSuccess { apkFile ->
                val launched = updateManager.installApk(getApplication(), apkFile)
                if (!launched) {
                    _uiState.update { it.copy(toast = "Enable 'Install unknown apps' for Pullclip, then tap Install again.") }
                }
            }
        }
    }

    fun installDownloadedApk(apkFile: File) {
        val launched = updateManager.installApk(getApplication(), apkFile)
        if (!launched) {
            _uiState.update { it.copy(toast = "Enable 'Install unknown apps' for Pullclip, then tap Install again.") }
        }
    }

    fun skipUpdate(version: String) {
        updateManager.skipVersion(version)
    }

    fun dismissUpdate() {
        updateManager.dismiss()
    }

    fun selectItem(index: Int) {
        _uiState.update { state ->
            val probe = state.probe ?: return@update state
            val clamped = index.coerceIn(0, probe.items.lastIndex)
            applyDefaults(state.copy(selectedItemIndex = clamped))
        }
    }

    fun selectMode(mode: DownloadMode) {
        _uiState.update { it.copy(selectedMode = mode) }
    }

    fun selectQuality(quality: VideoQuality) {
        _uiState.update { it.copy(selectedQuality = quality) }
    }

    fun selectGifWidth(width: Int) {
        _uiState.update { it.copy(selectedGifWidth = width) }
    }

    fun selectGifFps(fps: Int) {
        _uiState.update { it.copy(selectedGifFps = fps) }
    }

    fun setGifRange(start: Double?, end: Double?) {
        _uiState.update { it.copy(gifStart = start, gifEnd = end) }
    }

    fun probe(rawInput: String = _uiState.value.urlInput) {
        val text = rawInput.trim()
        if (text.isEmpty()) return
        _uiState.update { it.copy(isProbing = true) }
        viewModelScope.launch {
            try {
                val res = withContext(Dispatchers.IO) { probeInternal(text) }
                _uiState.update { state ->
                    applyDefaults(
                        state.copy(
                            isProbing = false,
                            urlInput = res.url,
                            probe = res,
                            selectedItemIndex = 0,
                        )
                    )
                }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(
                        isProbing = false,
                        probe = null,
                        toast = UrlClassifier.cleanError(e.message ?: "Failed to fetch link."),
                    )
                }
            }
        }
    }

    private fun probeInternal(text: String): ProbeResult {
        val url = UrlClassifier.extractUrl(text) ?: throw IllegalArgumentException("That doesn't look like a link.")
        val site = UrlClassifier.classifySite(url)

        if (site == SiteKind.TELEGRAM) {
            val (parsed, items) = TelegramExtractor.fetchTelegramPost(url)
            return ProbeResult(parsed.canonicalUrl, SiteKind.TELEGRAM, items)
        }

        if (UrlClassifier.isDirectGifUrl(url)) {
            val item = MediaItem(
                id = UUID.randomUUID().toString().take(8),
                title = url.substringAfterLast('/').substringBefore('?').removeSuffix(".gif").ifEmpty { "GIF" },
                thumbnail = url,
                gifOk = true,
                nativeGif = true,
                gifKind = GifKind.FILE,
            )
            return ProbeResult(url, site, listOf(item))
        }

        val req = YoutubeDLRequest(url).apply {
            addOption("--dump-single-json")
            addOption("--no-warnings")
            addOption("--no-playlist")
            addOption("--playlist-end", "10")
            addOption("--socket-timeout", "20")
        }
        val resp = YoutubeDL.getInstance().execute(req)
        val root = json.parseToJsonElement(resp.out) as? JsonObject
            ?: throw IllegalStateException("Unexpected probe response.")
        val entries: List<JsonObject> = if (root["_type"]?.jsonPrimitive?.content == "playlist") {
            (root["entries"] as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
        } else {
            listOf(root)
        }
        if (entries.isEmpty()) throw IllegalStateException("No video found at that link.")
        return ProbeResult(url, site, entries.map { UrlClassifier.summarizeYtDlpInfo(it, site) })
    }

    fun startDownload() {
        val state = _uiState.value
        val probe = state.probe ?: return
        val item = probe.items.getOrNull(state.selectedItemIndex) ?: return
        val isDirectGif = state.selectedMode == DownloadMode.GIF &&
            (item.gifKind == GifKind.FILE || UrlClassifier.isDirectGifUrl(probe.url))
        if (state.selectedMode == DownloadMode.GIF && !isDirectGif && !state.status.hasFfmpeg) {
            _uiState.update { it.copy(toast = "GIF conversion needs ffmpeg.") }
            return
        }
        val range = try {
            if (state.selectedMode == DownloadMode.GIF && !isDirectGif) {
                UrlClassifier.clampRange(state.gifStart, state.gifEnd, item.duration)
            } else {
                null to null
            }
        } catch (e: Exception) {
            _uiState.update { it.copy(toast = e.message) }
            return
        }

        val jobId = UUID.randomUUID().toString().replace("-", "").take(10)
        val job = DownloadJob(
            id = jobId,
            url = probe.url,
            site = probe.site,
            title = item.title.ifEmpty { probe.url },
            thumbnail = item.thumbnail,
            mode = state.selectedMode,
            quality = state.selectedQuality,
            itemIndex = state.selectedItemIndex,
            fps = state.selectedGifFps,
            width = state.selectedGifWidth,
            start = range.first,
            end = range.second,
            duration = item.duration,
            isDirectGif = isDirectGif,
        )
        _uiState.update { it.copy(jobs = listOf(job) + it.jobs, toast = "Added to downloads") }

        val coroutineJob = viewModelScope.launch(Dispatchers.IO) {
            slots.withPermit {
                executeJob(job)
            }
        }
        runningJobs[jobId] = coroutineJob
    }

    fun cancelJob(id: String) {
        YoutubeDL.getInstance().destroyProcessById(id)
        runningJobs.remove(id)?.cancel()
        updateJob(id) { it.copy(status = JobStatus.CANCELLED) }
    }

    fun retryJob(id: String) {
        val old = _uiState.value.jobs.firstOrNull { it.id == id && !it.status.isActive } ?: return
        val newId = UUID.randomUUID().toString().replace("-", "").take(10)
        val fresh = DownloadJob(
            id = newId,
            url = old.url,
            site = old.site,
            title = old.title,
            thumbnail = old.thumbnail,
            mode = old.mode,
            quality = old.quality,
            itemIndex = old.itemIndex,
            fps = old.fps,
            width = old.width,
            start = old.start,
            end = old.end,
            duration = old.duration,
            isDirectGif = old.isDirectGif,
        )
        _uiState.update { state ->
            state.copy(
                jobs = listOf(fresh) + state.jobs.filterNot { it.id == id },
                toast = "Retrying download",
            )
        }
        val coroutineJob = viewModelScope.launch(Dispatchers.IO) {
            slots.withPermit {
                executeJob(fresh)
            }
        }
        runningJobs[newId] = coroutineJob
    }

    fun removeJob(id: String) {
        _uiState.update { s -> s.copy(jobs = s.jobs.filterNot { it.id == id && !it.status.isActive }) }
    }

    fun clearFinished() {
        _uiState.update { s -> s.copy(jobs = s.jobs.filter { it.status.isActive }) }
    }

    fun openJob(job: DownloadJob) {
        val uri = job.contentUri ?: return
        MediaStoreExporter.openContentUri(getApplication(), uri)
    }

    private suspend fun executeJob(job: DownloadJob) {
        val ctx = getApplication<Application>()
        val workDir = File(ctx.filesDir, "downloads/.partial-${job.id}").apply { mkdirs() }
        try {
            val rawFile: File = when {
                job.isDirectGif -> downloadStream(job.url, File(workDir, UrlClassifier.sanitizeFilename(job.title, ".gif")), job.id)
                job.site == SiteKind.TELEGRAM -> {
                    updateJob(job.id) { it.copy(status = JobStatus.STARTING) }
                    val (parsed, items) = TelegramExtractor.fetchTelegramPost(job.url)
                    val item = items.getOrElse(job.itemIndex) { items.first() }
                    val ext = item.mediaExt ?: "mp4"
                    val name = UrlClassifier.sanitizeFilename("${item.title.take(80)} [tg-${parsed.channel}-${item.id}]", ".$ext")
                    downloadStream(item.mediaUrl!!, File(workDir, name), job.id)
                }
                else -> downloadWithYtDlp(job, workDir)
            }

            val finalFile = if (job.mode == DownloadMode.GIF && !job.isDirectGif) {
                convertToGif(job, rawFile, workDir)
            } else {
                rawFile
            }

            val size = finalFile.length()
            val exported = MediaStoreExporter.export(ctx, finalFile, job.mode)
            updateJob(job.id) {
                it.copy(
                    status = JobStatus.DONE,
                    progress = 100.0,
                    fileName = finalFile.name,
                    fileSizeBytes = size,
                    location = exported.location,
                    contentUri = exported.contentUri,
                )
            }
        } catch (_: CancellationException) {
            updateJob(job.id) { it.copy(status = JobStatus.CANCELLED) }
        } catch (e: Exception) {
            updateJob(job.id) {
                it.copy(
                    status = JobStatus.ERROR,
                    error = UrlClassifier.cleanError(e.message ?: "Download failed."),
                )
            }
        } finally {
            runningJobs.remove(job.id)
            workDir.deleteRecursively()
        }
    }

    private fun downloadStream(urlStr: String, dest: File, jobId: String): File {
        updateJob(jobId) { it.copy(status = JobStatus.DOWNLOADING) }
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20_000
            readTimeout = 20_000
            setRequestProperty("User-Agent", UrlClassifier.HTTP_USER_AGENT)
        }
        val total = conn.contentLengthLong.takeIf { it > 0 }
        var downloaded = 0L
        conn.inputStream.use { input ->
            dest.outputStream().use { out ->
                val buf = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    out.write(buf, 0, read)
                    downloaded += read
                    if (total != null) {
                        val pct = (downloaded.toDouble() / total * 100.0).coerceIn(0.0, 99.0)
                        updateJob(jobId) { it.copy(progress = pct) }
                    }
                }
            }
        }
        return dest
    }

    private fun downloadWithYtDlp(job: DownloadJob, workDir: File): File {
        updateJob(job.id) { it.copy(status = JobStatus.STARTING) }
        val status = _uiState.value.status
        val opts = UrlClassifier.formatOptions(job.mode, job.quality, status.hasFfmpeg)
        val req = YoutubeDLRequest(job.url).apply {
            addOption("--no-warnings")
            addOption("--no-playlist")
            addOption("--playlist-items", (job.itemIndex + 1).toString())
            addOption("-f", opts.format)
            addOption("-S", opts.formatSort.joinToString(","))
            if (opts.mergeOutputFormat != null) addOption("--merge-output-format", opts.mergeOutputFormat)
            if (job.mode == DownloadMode.AUDIO && status.hasFfmpeg) {
                addOption("-x")
                addOption("--audio-format", "m4a")
            }
            if (status.ffmpegPath != null) addOption("--ffmpeg-location", status.ffmpegPath)
            addOption("-o", File(workDir, "%(title).80B [%(id)s].%(ext)s").absolutePath)
        }
        YoutubeDL.getInstance().execute(req, job.id) { progress, eta, _ ->
            updateJob(job.id) {
                it.copy(
                    status = JobStatus.DOWNLOADING,
                    progress = progress.toDouble().coerceIn(0.0, 99.0),
                    etaSeconds = if (eta >= 0) eta.toInt() else null,
                )
            }
        }
        return workDir.listFiles()?.firstOrNull { it.isFile && !it.name.endsWith(".part") }
            ?: throw IllegalStateException("Download finished but output file is missing.")
    }

    private fun convertToGif(job: DownloadJob, src: File, workDir: File): File {
        val ffmpeg = _uiState.value.status.ffmpegPath ?: throw IllegalStateException("ffmpeg missing")
        updateJob(job.id) { it.copy(status = JobStatus.CONVERTING, progress = 0.0) }
        val dst = File(workDir, src.nameWithoutExtension + ".gif")
        val cmd = UrlClassifier.gifCommand(ffmpeg, src.absolutePath, dst.absolutePath, job.fps, job.width, job.start, job.end)
        val proc = ProcessBuilder(cmd).redirectErrorStream(false).start()
        val start = job.start ?: 0.0
        val total = job.end?.let { (it - start).coerceAtLeast(0.1) }
            ?: job.duration?.let { (it - start).coerceAtLeast(0.1) } ?: 10.0
        proc.inputStream.bufferedReader().forEachLine { line ->
            if (line.startsWith("out_time_us=")) {
                val us = line.removePrefix("out_time_us=").trim().toDoubleOrNull()
                if (us != null) {
                    val pct = ((us / 1e6) / total * 100.0).coerceIn(0.0, 99.0)
                    updateJob(job.id) { it.copy(progress = pct) }
                }
            }
        }
        val err = proc.errorStream.bufferedReader().readText()
        val code = proc.waitFor()
        src.delete()
        if (code != 0 || !dst.isFile) {
            throw IllegalStateException("GIF conversion failed: $err")
        }
        return dst
    }

    private fun applyDefaults(state: PullclipUiState): PullclipUiState {
        val probe = state.probe ?: return state
        val item = probe.items.getOrNull(state.selectedItemIndex) ?: return state
        val gifOk = item.gifOk && (state.status.hasFfmpeg || item.gifKind == GifKind.FILE)
        val mode = when {
            item.audioOnly -> DownloadMode.AUDIO
            item.nativeGif && gifOk -> DownloadMode.GIF
            else -> DownloadMode.VIDEO
        }
        val qualities = UrlClassifier.availableQualities(item, probe.site)
        val quality = if (state.selectedQuality in qualities) state.selectedQuality else VideoQuality.BEST
        return state.copy(selectedMode = mode, selectedQuality = quality, gifStart = null, gifEnd = null)
    }

    private fun updateJob(id: String, transform: (DownloadJob) -> DownloadJob) {
        _uiState.update { state ->
            state.copy(jobs = state.jobs.map { if (it.id == id) transform(it) else it })
        }
    }
}
