package app.pullclip.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RangeSlider
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.pullclip.core.UrlClassifier
import app.pullclip.i18n.AppLanguage
import app.pullclip.i18n.Strings
import app.pullclip.model.DownloadJob
import app.pullclip.model.DownloadMode
import app.pullclip.model.GifKind
import app.pullclip.model.JobStatus
import app.pullclip.model.VideoQuality
import app.pullclip.store.PullclipViewModel

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun PullclipScreen(viewModel: PullclipViewModel) {
    val state by viewModel.uiState.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }
    val clipboard = LocalClipboardManager.current
    var showSettings by remember { mutableStateOf(false) }

    LaunchedEffect(state.toast) {
        val msg = state.toast ?: return@LaunchedEffect
        snackbarHostState.showSnackbar(msg)
        viewModel.clearToast()
    }

    val lang = state.language
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Pullclip", fontWeight = FontWeight.SemiBold) },
                actions = {
                    IconButton(onClick = { showSettings = !showSettings }) {
                        Icon(Icons.Default.Tune, contentDescription = "Settings")
                    }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbarHostState) },
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (showSettings) {
                item {
                    Card(modifier = Modifier.fillMaxWidth()) {
                        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(Strings.t(lang, "Language", "语言"), style = MaterialTheme.typography.titleSmall)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                AppLanguage.entries.forEach { option ->
                                    FilterChip(
                                        selected = state.language == option,
                                        onClick = { viewModel.setLanguage(option) },
                                        label = { Text(option.label) },
                                    )
                                }
                            }
                            Text(
                                "yt-dlp ${state.status.ytDlpVersion ?: "..."} · ffmpeg ${if (state.status.hasFfmpeg) "✓" else "✗"}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }

            item {
                Card(modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = state.urlInput,
                            onValueChange = viewModel::onUrlChanged,
                            modifier = Modifier.fillMaxWidth(),
                            singleLine = true,
                            placeholder = {
                                Text(Strings.t(lang, "Paste a YouTube, X, Bilibili or Telegram link", "粘贴 YouTube、X、Bilibili 或 Telegram 链接"))
                            },
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                            OutlinedButton(
                                onClick = {
                                    val clip = clipboard.getText()?.text?.trim().orEmpty()
                                    if (clip.isNotEmpty()) {
                                        viewModel.onUrlChanged(clip)
                                        viewModel.probe(clip)
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(Icons.Default.ContentPaste, contentDescription = null)
                                Spacer(Modifier.padding(4.dp))
                                Text(Strings.t(lang, "Paste", "粘贴"))
                            }
                            Button(
                                onClick = { viewModel.probe() },
                                enabled = !state.isProbing && state.urlInput.isNotBlank(),
                                modifier = Modifier.weight(1f),
                            ) {
                                Text(if (state.isProbing) Strings.t(lang, "Fetching…", "解析中…") else Strings.t(lang, "Fetch", "解析"))
                            }
                        }
                    }
                }
            }

            val probe = state.probe
            if (probe != null && probe.items.isNotEmpty()) {
                val item = probe.items.getOrElse(state.selectedItemIndex) { probe.items.first() }
                item {
                    Card(modifier = Modifier.fillMaxWidth()) {
                        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(probe.site.displayName, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                            Text(item.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (item.uploader.isNotEmpty()) {
                                Text(item.uploader, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }

                            if (probe.items.size > 1) {
                                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    probe.items.forEachIndexed { idx, entry ->
                                        FilterChip(
                                            selected = idx == state.selectedItemIndex,
                                            onClick = { viewModel.selectItem(idx) },
                                            label = { Text("${if (entry.audioOnly) "Audio" else if (entry.nativeGif) "GIF" else "Video"} ${idx + 1}") },
                                        )
                                    }
                                }
                            }

                            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                                val modes = DownloadMode.entries
                                modes.forEachIndexed { idx, mode ->
                                    SegmentedButton(
                                        selected = state.selectedMode == mode,
                                        onClick = { viewModel.selectMode(mode) },
                                        shape = SegmentedButtonDefaults.itemShape(index = idx, count = modes.size),
                                    ) {
                                        Text(
                                            when (mode) {
                                                DownloadMode.VIDEO -> Strings.t(lang, "Video", "视频")
                                                DownloadMode.AUDIO -> Strings.t(lang, "Audio", "音频")
                                                DownloadMode.GIF -> "GIF"
                                            }
                                        )
                                    }
                                }
                            }

                            when (state.selectedMode) {
                                DownloadMode.VIDEO -> {
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        UrlClassifier.availableQualities(item, probe.site).forEach { q ->
                                            FilterChip(
                                                selected = state.selectedQuality == q,
                                                onClick = { viewModel.selectQuality(q) },
                                                label = { Text(if (q == VideoQuality.BEST) "Best" else "${q.raw}p") },
                                            )
                                        }
                                    }
                                }
                                DownloadMode.AUDIO -> {
                                    Text("M4A (AAC)", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                DownloadMode.GIF -> {
                                    if (item.gifKind != GifKind.FILE) {
                                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            UrlClassifier.GIF_WIDTHS.forEach { w ->
                                                FilterChip(
                                                    selected = state.selectedGifWidth == w,
                                                    onClick = { viewModel.selectGifWidth(w) },
                                                    label = { Text("${w}px") },
                                                )
                                            }
                                            UrlClassifier.GIF_FPS.forEach { f ->
                                                FilterChip(
                                                    selected = state.selectedGifFps == f,
                                                    onClick = { viewModel.selectGifFps(f) },
                                                    label = { Text("$f fps") },
                                                )
                                            }
                                        }
                                        val dur = item.duration
                                        if (dur != null && dur > 1.0) {
                                            val startF = (state.gifStart ?: 0.0).toFloat()
                                            val endF = (state.gifEnd ?: dur).toFloat()
                                            Text(
                                                "${UrlClassifier.formatDuration(startF.toDouble())} – ${UrlClassifier.formatDuration(endF.toDouble())}",
                                                style = MaterialTheme.typography.labelMedium,
                                            )
                                            RangeSlider(
                                                value = startF..endF,
                                                valueRange = 0f..dur.toFloat(),
                                                onValueChange = { range ->
                                                    val s = if (range.start <= 0.1f) null else range.start.toDouble()
                                                    val e = if (range.endInclusive >= dur.toFloat() - 0.1f) null else range.endInclusive.toDouble()
                                                    viewModel.setGifRange(s, e)
                                                },
                                            )
                                        }
                                    }
                                }
                            }

                            Button(
                                onClick = viewModel::startDownload,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Icon(Icons.Default.Download, contentDescription = null)
                                Spacer(Modifier.padding(4.dp))
                                Text(Strings.t(lang, "Download", "下载"))
                            }
                        }
                    }
                }
            }

            item {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        Strings.t(lang, "DOWNLOADS", "下载列表"),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    if (state.jobs.any { !it.status.isActive }) {
                        TextButton(onClick = viewModel::clearFinished) {
                            Text(Strings.t(lang, "Clear finished", "清除已完成"))
                        }
                    }
                }
            }

            items(state.jobs, key = { it.id }) { job ->
                DownloadJobCard(
                    job = job,
                    onCancel = { viewModel.cancelJob(job.id) },
                    onRemove = { viewModel.removeJob(job.id) },
                    onOpen = { viewModel.openJob(job) },
                )
            }

            item { Spacer(Modifier.height(24.dp)) }
        }
    }
}

@Composable
private fun DownloadJobCard(
    job: DownloadJob,
    onCancel: () -> Unit,
    onRemove: () -> Unit,
    onOpen: () -> Unit,
) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier.padding(12.dp).fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(job.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val subtitle = when (job.status) {
                    JobStatus.ERROR -> job.error ?: "Failed"
                    JobStatus.DONE -> listOfNotNull(job.location, UrlClassifier.formatSize(job.fileSizeBytes).ifEmpty { null }).joinToString(" · ")
                    else -> "${job.mode.name} · ${job.status.name} · ${job.progress.toInt()}%"
                }
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (job.status.isActive) {
                    LinearProgressIndicator(
                        progress = { (job.progress / 100.0).toFloat().coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            if (job.status.isActive) {
                IconButton(onClick = onCancel) { Icon(Icons.Default.Close, contentDescription = "Cancel") }
            } else if (job.status == JobStatus.DONE) {
                IconButton(onClick = onOpen) { Icon(Icons.Default.OpenInNew, contentDescription = "Open") }
            } else {
                IconButton(onClick = onRemove) { Icon(Icons.Default.Close, contentDescription = "Remove") }
            }
        }
    }
}
