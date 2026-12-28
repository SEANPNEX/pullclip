package app.pullclip

import app.pullclip.update.AppVersion
import app.pullclip.update.UpdateHttpClient
import app.pullclip.update.UpdateHttpTextResponse
import app.pullclip.update.UpdateManager
import app.pullclip.update.UpdatePrefsStore
import app.pullclip.update.UpdateUiState
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class UpdateManagerTest {
    private class MemoryPrefs : UpdatePrefsStore {
        private var skipped: String? = null
        private var lastCheck = 0L
        private var etag: String? = null
        private var cached: String? = null
        override fun getSkippedVersion() = skipped
        override fun setSkippedVersion(version: String?) { skipped = version }
        override fun getLastCheckTimeMs() = lastCheck
        override fun setLastCheckTimeMs(timestampMs: Long) { lastCheck = timestampMs }
        override fun getCachedETag() = etag
        override fun setCachedETag(etag: String?) { this.etag = etag }
        override fun getCachedReleaseJson() = cached
        override fun setCachedReleaseJson(json: String?) { cached = json }
    }

    private fun mkUrl(path: String) = "https://" + "example.test$path"

    @Test
    fun appVersionParsesAndCompares() {
        assertEquals(AppVersion(2, 1, 0), AppVersion.parse("v2.1.0"))
        assertTrue(AppVersion(2, 0, 0) < AppVersion(2, 1, 0))
        assertTrue(AppVersion(2, 9, 0) < AppVersion(2, 10, 0))
    }

    @Test
    fun downloadVerifiesSha256AndCleansUpOnMismatch() = runBlocking {
        val tempDir = Files.createTempDirectory("pullclip-upd-test").toFile()
        try {
            val payload = "fake-apk-bytes".toByteArray()
            val payloadFile = File(tempDir, "ref.apk").apply { writeBytes(payload) }
            val goodHash = UpdateManager.computeSha256(payloadFile)

            val apkUrl = mkUrl("/PullclipAndroid-2.1.0-debug.apk")
            val sumsUrl = mkUrl("/SHA256SUMS.txt")
            val releaseJson = """
                {
                  "tag_name": "v2.1.0",
                  "name": "Pullclip v2.1.0",
                  "body": "In-app update",
                  "draft": false,
                  "prerelease": false,
                  "html_url": "${mkUrl("/releases/v2.1.0")}",
                  "assets": [
                    { "name": "PullclipAndroid-2.1.0-debug.apk", "browser_download_url": "$apkUrl", "size": ${payload.size} },
                    { "name": "SHA256SUMS.txt", "browser_download_url": "$sumsUrl", "size": 90 }
                  ]
                }
            """.trimIndent()

            var returnBadSum = false
            val http = object : UpdateHttpClient {
                override suspend fun getText(url: String, headers: Map<String, String>): UpdateHttpTextResponse {
                    return if (url == sumsUrl) {
                        val h = if (returnBadSum) "0".repeat(64) else goodHash
                        UpdateHttpTextResponse(200, "$h  PullclipAndroid-2.1.0-debug.apk\n")
                    } else {
                        UpdateHttpTextResponse(200, releaseJson, headers = mapOf("ETag" to "\"v210\""))
                    }
                }

                override suspend fun downloadToFile(
                    url: String,
                    destination: File,
                    headers: Map<String, String>,
                    onProgress: (Long, Long) -> Unit,
                ) {
                    destination.parentFile?.mkdirs()
                    destination.writeBytes(payload)
                    onProgress(payload.size.toLong(), payload.size.toLong())
                }
            }

            val manager = UpdateManager(
                cacheDir = tempDir,
                currentVersion = "2.0.0",
                prefs = MemoryPrefs(),
                httpClient = http,
                latestReleaseUrl = mkUrl("/latest"),
                manifestFallbackUrl = mkUrl("/release.json"),
                autoCheckIntervalMs = 0L,
            )

            val checkState = manager.checkForUpdates(silent = false)
            assertTrue(checkState is UpdateUiState.Available)
            val release = (checkState as UpdateUiState.Available).release

            val ok = manager.downloadAndVerify(release)
            assertTrue(ok.isSuccess)
            assertTrue(manager.state.value is UpdateUiState.ReadyToInstall)

            returnBadSum = true
            val bad = manager.downloadAndVerify(release)
            assertFalse(bad.isSuccess)
            assertTrue(manager.state.value is UpdateUiState.Error)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
