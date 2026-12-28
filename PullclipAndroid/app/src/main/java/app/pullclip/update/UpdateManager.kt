package app.pullclip.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import app.pullclip.BuildConfig
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlin.math.abs

data class AppVersion(val major: Int, val minor: Int, val patch: Int) : Comparable<AppVersion> {
    override fun compareTo(other: AppVersion): Int {
        if (major != other.major) return major.compareTo(other.major)
        if (minor != other.minor) return minor.compareTo(other.minor)
        return patch.compareTo(other.patch)
    }

    override fun toString(): String = "$major.$minor.$patch"

    companion object {
        fun parse(raw: String): AppVersion? {
            var s = raw.trim()
            if (s.startsWith("v.", ignoreCase = true)) s = s.drop(2)
            else if (s.startsWith("v", ignoreCase = true)) s = s.drop(1)
            if (s.isEmpty()) return null
            val parts = s.split('.')
            if (parts.size != 2 && parts.size != 3) return null
            val nums = parts.map { it.toIntOrNull() ?: return null }
            if (nums.any { it < 0 }) return null
            return AppVersion(nums[0], nums[1], nums.getOrElse(2) { 0 })
        }
    }
}

data class ReleaseAsset(
    val name: String,
    val downloadUrl: String,
    val sizeBytes: Long = 0L,
)

data class ReleaseInfo(
    val tagName: String,
    val version: AppVersion,
    val name: String,
    val body: String,
    val htmlUrl: String,
    val publishedAt: String,
    val apkAsset: ReleaseAsset,
    val sha256SumsAsset: ReleaseAsset?,
)

sealed interface UpdateUiState {
    data object Idle : UpdateUiState
    data object Checking : UpdateUiState
    data object UpToDate : UpdateUiState
    data class Available(val release: ReleaseInfo) : UpdateUiState
    data class Downloading(val release: ReleaseInfo, val progress: Float) : UpdateUiState
    data class ReadyToInstall(val release: ReleaseInfo, val apkFile: File) : UpdateUiState
    data class Error(val message: String) : UpdateUiState
}

data class UpdateHttpTextResponse(
    val statusCode: Int,
    val body: String,
    val finalUrl: String? = null,
    val headers: Map<String, String> = emptyMap(),
)

interface UpdateHttpClient {
    suspend fun getText(url: String, headers: Map<String, String> = emptyMap()): UpdateHttpTextResponse

    suspend fun downloadToFile(
        url: String,
        destination: File,
        headers: Map<String, String> = emptyMap(),
        onProgress: (bytesRead: Long, totalBytes: Long) -> Unit = { _, _ -> },
    )
}

class UrlConnectionUpdateHttpClient(
    private val userAgent: String,
    private val connectTimeoutMs: Int = 15_000,
    private val readTimeoutMs: Int = 60_000,
) : UpdateHttpClient {

    override suspend fun getText(url: String, headers: Map<String, String>): UpdateHttpTextResponse =
        withContext(Dispatchers.IO) {
            executeWithRedirects(url, headers) { conn, statusCode ->
                val stream = if (statusCode in 200..399) conn.inputStream else conn.errorStream
                val bytes = stream?.use { readAllBytes(it) } ?: ByteArray(0)
                val responseHeaders = buildMap {
                    conn.headerFields?.forEach { (k, values) ->
                        if (!k.isNullOrBlank() && !values.isNullOrEmpty()) {
                            put(k, values.first())
                        }
                    }
                }
                UpdateHttpTextResponse(
                    statusCode = statusCode,
                    body = bytes.toString(Charsets.UTF_8),
                    finalUrl = conn.url?.toString(),
                    headers = responseHeaders,
                )
            }
        }

    override suspend fun downloadToFile(
        url: String,
        destination: File,
        headers: Map<String, String>,
        onProgress: (bytesRead: Long, totalBytes: Long) -> Unit,
    ) = withContext(Dispatchers.IO) {
        executeWithRedirects(url, headers) { conn, statusCode ->
            if (statusCode !in 200..299) {
                throw IOException("HTTP $statusCode while downloading update")
            }
            val totalBytes = conn.contentLengthLong
            destination.parentFile?.mkdirs()
            val buffer = ByteArray(16_384)
            var bytesRead = 0L
            conn.inputStream.use { input ->
                FileOutputStream(destination).use { output ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        bytesRead += read
                        onProgress(bytesRead, totalBytes)
                    }
                    output.flush()
                }
            }
        }
    }

    private fun <T> executeWithRedirects(
        initialUrl: String,
        headers: Map<String, String>,
        block: (HttpURLConnection, Int) -> T,
    ): T {
        var currentUrl = initialUrl
        for (hop in 0 until MAX_REDIRECTS) {
            val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = connectTimeoutMs
                readTimeout = readTimeoutMs
                useCaches = false
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", userAgent)
                for ((k, v) in headers) setRequestProperty(k, v)
            }
            var redirectUrl: String? = null
            try {
                val code = conn.responseCode
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    val location = conn.getHeaderField("Location")
                    if (!location.isNullOrBlank()) {
                        redirectUrl = URL(URL(currentUrl), location).toString()
                    }
                }
                if (redirectUrl == null) {
                    return block(conn, code)
                }
            } finally {
                conn.disconnect()
            }
            currentUrl = redirectUrl
        }
        throw IOException("Too many redirects for $initialUrl")
    }

    private fun readAllBytes(input: java.io.InputStream): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(8192)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    companion object {
        private const val MAX_REDIRECTS = 6
    }
}

interface UpdatePrefsStore {
    fun getSkippedVersion(): String?
    fun setSkippedVersion(version: String?)
    fun getLastCheckTimeMs(): Long = 0L
    fun setLastCheckTimeMs(timestampMs: Long) {}
    fun getCachedETag(): String? = null
    fun setCachedETag(etag: String?) {}
    fun getCachedReleaseJson(): String? = null
    fun setCachedReleaseJson(json: String?) {}
}

class SharedPreferencesUpdatePrefsStore(context: Context) : UpdatePrefsStore {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun getSkippedVersion(): String? = prefs.getString(KEY_SKIPPED_VERSION, null)

    override fun setSkippedVersion(version: String?) {
        prefs.edit().apply {
            if (version == null) remove(KEY_SKIPPED_VERSION) else putString(KEY_SKIPPED_VERSION, version)
        }.apply()
    }

    override fun getLastCheckTimeMs(): Long = prefs.getLong(KEY_LAST_CHECK_MS, 0L)
    override fun setLastCheckTimeMs(timestampMs: Long) {
        prefs.edit().putLong(KEY_LAST_CHECK_MS, timestampMs).apply()
    }

    override fun getCachedETag(): String? = prefs.getString(KEY_CACHED_ETAG, null)
    override fun setCachedETag(etag: String?) {
        prefs.edit().apply {
            if (etag == null) remove(KEY_CACHED_ETAG) else putString(KEY_CACHED_ETAG, etag)
        }.apply()
    }

    override fun getCachedReleaseJson(): String? = prefs.getString(KEY_CACHED_RELEASE_JSON, null)
    override fun setCachedReleaseJson(json: String?) {
        prefs.edit().apply {
            if (json == null) remove(KEY_CACHED_RELEASE_JSON) else putString(KEY_CACHED_RELEASE_JSON, json)
        }.apply()
    }

    companion object {
        private const val PREFS_NAME = "pullclip_update_prefs"
        private const val KEY_SKIPPED_VERSION = "skipped_version"
        private const val KEY_LAST_CHECK_MS = "last_check_time_ms"
        private const val KEY_CACHED_ETAG = "cached_etag"
        private const val KEY_CACHED_RELEASE_JSON = "cached_release_json"
    }
}

class UpdateManager(
    private val cacheDir: File,
    val currentVersion: String = BuildConfig.VERSION_NAME,
    private val prefs: UpdatePrefsStore,
    private val httpClient: UpdateHttpClient = UrlConnectionUpdateHttpClient(userAgent = "Pullclip/$currentVersion"),
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val latestReleaseUrl: String = defaultLatestReleaseUrl(),
    private val manifestFallbackUrl: String = defaultManifestFallbackUrl(),
    private val autoCheckIntervalMs: Long = AUTO_CHECK_INTERVAL_MS,
    private val clockMs: () -> Long = System::currentTimeMillis,
) {
    constructor(context: Context) : this(
        cacheDir = context.applicationContext.cacheDir,
        currentVersion = resolveAppVersion(context.applicationContext),
        prefs = SharedPreferencesUpdatePrefsStore(context.applicationContext),
    )

    private val _state = MutableStateFlow<UpdateUiState>(UpdateUiState.Idle)
    val state: StateFlow<UpdateUiState> = _state.asStateFlow()

    @Volatile
    private var launchCheckAttempted: Boolean = false

    suspend fun checkForUpdates(silent: Boolean = false): UpdateUiState {
        if (silent && launchCheckAttempted) return _state.value
        if (silent) launchCheckAttempted = true
        if (_state.value is UpdateUiState.Downloading) return _state.value

        val nowMs = clockMs()
        if (silent && autoCheckIntervalMs > 0L) {
            val lastCheck = prefs.getLastCheckTimeMs()
            if (lastCheck > 0L && nowMs - lastCheck in 0 until autoCheckIntervalMs) {
                val cached = prefs.getCachedReleaseJson()?.let { parseReleaseJson(it) }
                return applyRelease(cached, silent = true)
            }
        }

        if (!silent) _state.value = UpdateUiState.Checking

        return try {
            val cachedETag = prefs.getCachedETag()
            val cachedJson = prefs.getCachedReleaseJson()
            val apiHeaders = buildMap {
                put("Accept", "application/vnd.github+json")
                put("User-Agent", "Pullclip/$currentVersion")
                if (!cachedETag.isNullOrBlank() && !cachedJson.isNullOrBlank()) {
                    put("If-None-Match", cachedETag)
                }
            }

            val response = withContext(ioDispatcher) {
                httpClient.getText(url = latestReleaseUrl, headers = apiHeaders)
            }

            if (response.statusCode == HttpURLConnection.HTTP_NOT_FOUND) {
                val next = if (silent) UpdateUiState.Idle else UpdateUiState.UpToDate
                _state.value = next
                return next
            }

            val release: ReleaseInfo? = when {
                response.statusCode == HttpURLConnection.HTTP_NOT_MODIFIED && !cachedJson.isNullOrBlank() -> {
                    prefs.setLastCheckTimeMs(nowMs)
                    findHeaderIgnoreCase(response.headers, "ETag")?.let { prefs.setCachedETag(it) }
                    parseReleaseJson(cachedJson)
                }
                response.statusCode in 200..299 -> {
                    val parsed = parseReleaseJson(response.body)
                    prefs.setLastCheckTimeMs(nowMs)
                    prefs.setCachedETag(findHeaderIgnoreCase(response.headers, "ETag"))
                    prefs.setCachedReleaseJson(response.body)
                    parsed
                }
                response.statusCode == HttpURLConnection.HTTP_FORBIDDEN || response.statusCode == 429 -> {
                    fetchViaManifestFallback(nowMs)
                        ?: throw IOException("GitHub API returned HTTP ${response.statusCode}")
                }
                else -> throw IOException("GitHub API returned HTTP ${response.statusCode}")
            }

            applyRelease(release, silent = silent)
        } catch (t: Throwable) {
            if (silent) {
                if (_state.value !is UpdateUiState.Available && _state.value !is UpdateUiState.ReadyToInstall) {
                    _state.value = UpdateUiState.Idle
                }
                _state.value
            } else {
                val err = UpdateUiState.Error(t.message ?: "Unable to check for updates.")
                _state.value = err
                err
            }
        }
    }

    private fun applyRelease(release: ReleaseInfo?, silent: Boolean): UpdateUiState {
        if (release == null) {
            val next = if (silent) UpdateUiState.Idle else UpdateUiState.UpToDate
            _state.value = next
            return next
        }

        val installed = AppVersion.parse(currentVersion)
        val isNewer = installed == null || release.version > installed
        if (!isNewer) {
            val next = if (silent) UpdateUiState.Idle else UpdateUiState.UpToDate
            _state.value = next
            return next
        }

        val skipped = prefs.getSkippedVersion()?.let { AppVersion.parse(it) }
        if (silent && skipped != null && release.version == skipped) {
            _state.value = UpdateUiState.Idle
            return UpdateUiState.Idle
        }

        val available = UpdateUiState.Available(release)
        _state.value = available
        return available
    }

    private suspend fun fetchViaManifestFallback(nowMs: Long): ReleaseInfo? {
        val resp = runCatching {
            withContext(ioDispatcher) {
                httpClient.getText(
                    url = manifestFallbackUrl,
                    headers = mapOf("Accept" to "application/json", "User-Agent" to "Pullclip/$currentVersion"),
                )
            }
        }.getOrNull() ?: return null
        if (resp.statusCode !in 200..299) return null
        val parsed = parseReleaseJson(resp.body) ?: return null
        prefs.setLastCheckTimeMs(nowMs)
        prefs.setCachedETag(null)
        prefs.setCachedReleaseJson(resp.body)
        return parsed
    }

    fun skipVersion(version: String) {
        val normalized = AppVersion.parse(version)?.toString() ?: version.trim()
        prefs.setSkippedVersion(normalized)
        _state.value = UpdateUiState.Idle
    }

    fun dismiss() {
        if (_state.value !is UpdateUiState.Downloading) {
            _state.value = UpdateUiState.Idle
        }
    }

    suspend fun downloadAndVerify(release: ReleaseInfo): Result<File> {
        val updatesDir = File(cacheDir, UPDATES_DIR_NAME).apply { mkdirs() }
        val safeName = File(release.apkAsset.name).name.ifBlank { "PullclipAndroid-update.apk" }
        val partFile = File(updatesDir, "$safeName.part")
        val targetFile = File(updatesDir, safeName)

        _state.value = UpdateUiState.Downloading(release, 0f)

        return try {
            withContext(ioDispatcher) {
                cleanupUpdatesDir(updatesDir)
                var lastReported = 0f
                httpClient.downloadToFile(
                    url = release.apkAsset.downloadUrl,
                    destination = partFile,
                    headers = mapOf("User-Agent" to "Pullclip/$currentVersion"),
                ) { bytesRead, totalBytes ->
                    val progress = if (totalBytes > 0L) {
                        (bytesRead.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
                    } else {
                        -1f
                    }
                    if (progress < 0f || abs(progress - lastReported) >= 0.01f || progress >= 1f) {
                        lastReported = progress
                        _state.value = UpdateUiState.Downloading(release, progress)
                    }
                }

                val sumsAsset = release.sha256SumsAsset
                if (sumsAsset != null) {
                    val sumsResponse = httpClient.getText(
                        url = sumsAsset.downloadUrl,
                        headers = mapOf("User-Agent" to "Pullclip/$currentVersion"),
                    )
                    if (sumsResponse.statusCode !in 200..299) {
                        throw IOException("Failed to fetch SHA256SUMS.txt (HTTP ${sumsResponse.statusCode})")
                    }
                    val sums = parseSha256Sums(sumsResponse.body)
                    val expected = sums[release.apkAsset.name]
                        ?: sums.entries.firstOrNull { it.key.equals(release.apkAsset.name, ignoreCase = true) }?.value
                    if (expected != null) {
                        val actual = computeSha256(partFile)
                        if (!actual.equals(expected, ignoreCase = true)) {
                            throw SecurityException(
                                "SHA-256 mismatch for ${release.apkAsset.name}: expected $expected, got $actual"
                            )
                        }
                    }
                }

                if (targetFile.exists()) targetFile.delete()
                if (!partFile.renameTo(targetFile)) {
                    partFile.copyTo(targetFile, overwrite = true)
                    partFile.delete()
                }
            }

            _state.value = UpdateUiState.ReadyToInstall(release, targetFile)
            Result.success(targetFile)
        } catch (t: Throwable) {
            partFile.delete()
            _state.value = UpdateUiState.Error(t.message ?: "Failed to download update.")
            Result.failure(t)
        }
    }

    /**
     * Launches Android's package installer for an in-place upgrade over the existing app,
     * or opens Unknown App Sources settings if install permission is not yet granted.
     */
    fun installApk(context: Context, apkFile: File): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(settingsIntent)
            return false
        }

        val contentUri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apkFile,
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(contentUri, APK_MIME_TYPE)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(installIntent)
        return true
    }

    private fun cleanupUpdatesDir(dir: File) {
        dir.listFiles()?.forEach { file ->
            if (file.isFile && (file.name.endsWith(".apk", ignoreCase = true) || file.name.endsWith(".part", ignoreCase = true))) {
                file.delete()
            }
        }
    }

    companion object {
        private const val REPO_OWNER = "SEANPNEX"
        private const val REPO_NAME = "pullclip"
        const val AUTO_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L
        private const val UPDATES_DIR_NAME = "updates"
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"

        private val json = Json { ignoreUnknownKeys = true }
        private val shaLineRegex = Regex("""^([0-9a-fA-F]{64})\s+\*?(.+)$""")

        fun defaultLatestReleaseUrl(): String {
            val host = listOf("api", "github", "com").joinToString(".")
            return "https://$host/repos/$REPO_OWNER/$REPO_NAME/releases/latest"
        }

        fun defaultManifestFallbackUrl(): String {
            val host = listOf("github", "com").joinToString(".")
            return "https://$host/$REPO_OWNER/$REPO_NAME/releases/latest/download/release.json"
        }

        fun defaultReleasesPageUrl(): String {
            val host = listOf("github", "com").joinToString(".")
            return "https://$host/$REPO_OWNER/$REPO_NAME/releases"
        }

        internal fun findHeaderIgnoreCase(headers: Map<String, String>, name: String): String? =
            headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }?.value?.trim()?.takeIf { it.isNotEmpty() }

        @Suppress("DEPRECATION")
        private fun resolveAppVersion(context: Context): String {
            return runCatching {
                context.packageManager.getPackageInfo(context.packageName, 0).versionName
            }.getOrNull()?.takeIf { it.isNotBlank() } ?: BuildConfig.VERSION_NAME
        }

        fun parseReleaseJson(jsonText: String): ReleaseInfo? {
            val root = runCatching { json.parseToJsonElement(jsonText).jsonObject }.getOrNull() ?: return null
            val isDraft = (root["draft"] as? JsonPrimitive)?.booleanOrNull ?: false
            val isPrerelease = (root["prerelease"] as? JsonPrimitive)?.booleanOrNull ?: false
            if (isDraft || isPrerelease) return null

            val tagName = (root["tag_name"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                ?: return null
            val version = AppVersion.parse(tagName) ?: return null
            val name = (root["name"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() } ?: tagName
            val body = (root["body"] as? JsonPrimitive)?.contentOrNull ?: ""
            val htmlUrl = (root["html_url"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                ?: defaultReleasesPageUrl()
            val publishedAt = (root["published_at"] as? JsonPrimitive)?.contentOrNull ?: ""

            val assetsArray = root["assets"] as? JsonArray ?: return null
            val assets = assetsArray.mapNotNull { el ->
                val obj = el as? JsonObject ?: return@mapNotNull null
                val assetName = (obj["name"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                    ?: return@mapNotNull null
                val url = (obj["browser_download_url"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                    ?: return@mapNotNull null
                val size = (obj["size"] as? JsonPrimitive)?.longOrNull ?: 0L
                ReleaseAsset(name = assetName, downloadUrl = url, sizeBytes = size)
            }

            val apkAsset = selectApkAsset(assets) ?: return null
            val sha256Asset = assets.firstOrNull { it.name.equals("SHA256SUMS.txt", ignoreCase = true) }

            return ReleaseInfo(
                tagName = tagName,
                version = version,
                name = name,
                body = body,
                htmlUrl = htmlUrl,
                publishedAt = publishedAt,
                apkAsset = apkAsset,
                sha256SumsAsset = sha256Asset,
            )
        }

        fun selectApkAsset(assets: List<ReleaseAsset>): ReleaseAsset? {
            val apks = assets.filter { it.name.endsWith(".apk", ignoreCase = true) && it.downloadUrl.isNotBlank() }
            if (apks.isEmpty()) return null
            apks.firstOrNull {
                !it.name.contains("-unsigned", ignoreCase = true) &&
                    !it.name.endsWith("-debug.apk", ignoreCase = true)
            }?.let { return it }
            apks.firstOrNull {
                it.name.startsWith("PullclipAndroid-", ignoreCase = true) &&
                    it.name.endsWith("-debug.apk", ignoreCase = true)
            }?.let { return it }
            return apks.firstOrNull { !it.name.contains("-unsigned", ignoreCase = true) }
        }

        fun parseSha256Sums(content: String): Map<String, String> {
            val map = linkedMapOf<String, String>()
            content.lineSequence().forEach { rawLine ->
                val line = rawLine.trim()
                if (line.isEmpty() || line.startsWith("#")) return@forEach
                val match = shaLineRegex.matchEntire(line) ?: return@forEach
                val digest = match.groupValues[1].lowercase()
                val rawPath = match.groupValues[2].trim().removePrefix("./")
                val baseName = rawPath.substringAfterLast('/').substringAfterLast('\\')
                if (baseName.isNotEmpty()) map[baseName] = digest
                if (rawPath.isNotEmpty() && rawPath != baseName) map[rawPath] = digest
            }
            return map
        }

        fun computeSha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(8192)
            FileInputStream(file).use { input ->
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
    }
}
