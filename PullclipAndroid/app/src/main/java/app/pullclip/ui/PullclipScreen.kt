package app.pullclip.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Audiotrack
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.GifBox
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.RangeSlider
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.pullclip.core.UrlClassifier
import app.pullclip.i18n.AppLanguage
import app.pullclip.i18n.Strings
import app.pullclip.model.DownloadJob
import app.pullclip.model.DownloadMode
import app.pullclip.model.GifKind
import app.pullclip.model.JobStatus
import app.pullclip.model.MediaItem
import app.pullclip.model.ProbeResult
import app.pullclip.model.SiteKind
import app.pullclip.model.VideoQuality
import app.pullclip.store.PullclipUiState
import app.pullclip.store.PullclipViewModel
import app.pullclip.update.UpdateUiState
import kotlin.math.max

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun PullclipScreen(viewModel: PullclipViewModel) {
    val state by viewModel.uiState.collectAsState()
    val updateState by viewModel.updateState.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }
    val clipboard = LocalClipboardManager.current
    val darkTheme = isSystemInDarkTheme()
    var showSettings by remember { mutableStateOf(false) }
    var showUpdateDialog by remember { mutableStateOf(false) }

    LaunchedEffect(updateState) {
        if (updateState is UpdateUiState.Available ||
            updateState is UpdateUiState.Downloading ||
            updateState is UpdateUiState.ReadyToInstall
        ) {
            showUpdateDialog = true
        }
    }

    LaunchedEffect(state.toast) {
        val msg = state.toast ?: return@LaunchedEffect
        snackbarHostState.showSnackbar(msg)
        viewModel.clearToast()
    }

    val lang = state.language
    if (showUpdateDialog && updateState !is UpdateUiState.Idle) {
        UpdateDialog(
            state = updateState,
            currentVersion = viewModel.updateManager.currentVersion,
            lang = lang,
            onDownload = { viewModel.downloadAndInstallUpdate(it) },
            onInstall = { viewModel.installDownloadedApk(it) },
            onSkip = {
                viewModel.skipUpdate(it)
                showUpdateDialog = false
            },
            onRetry = { viewModel.checkForUpdates(manual = true) },
            onDismiss = {
                showUpdateDialog = false
                if (updateState is UpdateUiState.UpToDate || updateState is UpdateUiState.Error) {
                    viewModel.dismissUpdate()
                }
            },
        )
    }

    val detectedSite = remember(state.urlInput) {
        UrlClassifier.extractUrl(state.urlInput)?.let { UrlClassifier.classifySite(it) }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.background,
                    scrolledContainerColor = MaterialTheme.colorScheme.surface,
                ),
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(32.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(
                                    Brush.linearGradient(
                                        listOf(
                                            PullclipPalette.AccentLight,
                                            PullclipPalette.AccentLightSoft,
                                        )
                                    )
                                ),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Download,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                        Column {
                            Text(
                                text = "Pullclip",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                },
                actions = {
                    if (updateState is UpdateUiState.Available || updateState is UpdateUiState.ReadyToInstall) {
                        Surface(
                            onClick = { showUpdateDialog = true },
                            shape = RoundedCornerShape(999.dp),
                            color = MaterialTheme.colorScheme.primaryContainer,
                            modifier = Modifier.padding(end = 6.dp),
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.SystemUpdate,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(15.dp),
                                )
                                Text(
                                    text = Strings.t(lang, "Update", "有更新"),
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.primary,
                                )
                            }
                        }
                    }
                    Surface(
                        onClick = { showSettings = !showSettings },
                        shape = RoundedCornerShape(10.dp),
                        color = if (showSettings) {
                            MaterialTheme.colorScheme.primaryContainer
                        } else {
                            MaterialTheme.colorScheme.surface
                        },
                        border = BorderStroke(
                            1.dp,
                            if (showSettings) {
                                MaterialTheme.colorScheme.primary.copy(alpha = 0.35f)
                            } else {
                                MaterialTheme.colorScheme.outlineVariant
                            }
                        ),
                        modifier = Modifier.padding(end = 12.dp),
                    ) {
                        Box(
                            modifier = Modifier.size(36.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                Icons.Rounded.Tune,
                                contentDescription = Strings.t(lang, "Settings", "设置"),
                                tint = if (showSettings) {
                                    MaterialTheme.colorScheme.primary
                                } else {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                },
                                modifier = Modifier.size(18.dp),
                            )
                        }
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
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "settings") {
                AnimatedVisibility(
                    visible = showSettings,
                    enter = fadeIn(tween(180)) + expandVertically(tween(220, easing = FastOutSlowInEasing)),
                    exit = fadeOut(tween(140)) + shrinkVertically(tween(180, easing = FastOutSlowInEasing)),
                ) {
                    SettingsCard(
                        state = state,
                        lang = lang,
                        darkTheme = darkTheme,
                        currentVersion = viewModel.updateManager.currentVersion,
                        onSelectLanguage = viewModel::setLanguage,
                        onCheckUpdates = {
                            showUpdateDialog = true
                            viewModel.checkForUpdates(manual = true)
                        },
                    )
                }
            }

            item(key = "url-input") {
                UrlInputCard(
                    urlInput = state.urlInput,
                    detectedSite = detectedSite,
                    isProbing = state.isProbing,
                    showSourcesStrip = state.probe == null && !state.isProbing,
                    lang = lang,
                    darkTheme = darkTheme,
                    onUrlChanged = viewModel::onUrlChanged,
                    onPaste = {
                        val clip = clipboard.getText()?.text?.trim().orEmpty()
                        if (clip.isNotEmpty()) {
                            viewModel.onUrlChanged(clip)
                            viewModel.probe(clip)
                        }
                    },
                    onFetch = { viewModel.probe() },
                )
            }

            if (state.isProbing && state.probe == null) {
                item(key = "probing-skeleton") {
                    ProbingSkeletonCard()
                }
            }

            val probe = state.probe
            if (probe != null && probe.items.isNotEmpty()) {
                val item = probe.items.getOrElse(state.selectedItemIndex) { probe.items.first() }
                item(key = "preview-${probe.url}-${state.selectedItemIndex}") {
                    MediaPreviewCard(
                        probe = probe,
                        item = item,
                        state = state,
                        lang = lang,
                        darkTheme = darkTheme,
                        onSelectItem = viewModel::selectItem,
                        onSelectMode = viewModel::selectMode,
                        onSelectQuality = viewModel::selectQuality,
                        onSelectGifWidth = viewModel::selectGifWidth,
                        onSelectGifFps = viewModel::selectGifFps,
                        onGifRangeChange = viewModel::setGifRange,
                        onStartDownload = viewModel::startDownload,
                    )
                }
            }

            item(key = "downloads-header") {
                val activeCount = state.jobs.count { it.status.isActive }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = Strings.t(lang, "DOWNLOADS", "下载列表"),
                            style = MaterialTheme.typography.labelLarge,
                            letterSpacing = 0.8.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        if (state.jobs.isNotEmpty()) {
                            Surface(
                                shape = RoundedCornerShape(999.dp),
                                color = if (activeCount > 0) {
                                    MaterialTheme.colorScheme.primaryContainer
                                } else {
                                    MaterialTheme.colorScheme.surfaceContainerHigh
                                },
                            ) {
                                Text(
                                    text = if (activeCount > 0) "$activeCount / ${state.jobs.size}" else "${state.jobs.size}",
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (activeCount > 0) {
                                        MaterialTheme.colorScheme.primary
                                    } else {
                                        MaterialTheme.colorScheme.onSurfaceVariant
                                    },
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                                )
                            }
                        }
                    }
                    if (state.jobs.any { !it.status.isActive }) {
                        TextButton(
                            onClick = viewModel::clearFinished,
                            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = Strings.t(lang, "Clear finished", "清除已完成"),
                                style = MaterialTheme.typography.labelMedium,
                            )
                        }
                    }
                }
            }

            if (state.jobs.isEmpty()) {
                item(key = "empty-downloads") {
                    EmptyDownloadsCard(lang = lang)
                }
            } else {
                items(state.jobs, key = { it.id }) { job ->
                    DownloadJobCard(
                        modifier = Modifier.animateItem(),
                        job = job,
                        lang = lang,
                        darkTheme = darkTheme,
                        onCancel = { viewModel.cancelJob(job.id) },
                        onRemove = { viewModel.removeJob(job.id) },
                        onRetry = { viewModel.retryJob(job.id) },
                        onOpen = { viewModel.openJob(job) },
                    )
                }
            }

            item(key = "bottom-spacer") { Spacer(Modifier.height(28.dp)) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SettingsCard(
    state: PullclipUiState,
    lang: AppLanguage,
    darkTheme: Boolean,
    currentVersion: String,
    onSelectLanguage: (AppLanguage) -> Unit,
    onCheckUpdates: () -> Unit,
) {
    val okColor = if (darkTheme) PullclipPalette.SuccessDark else PullclipPalette.SuccessLight
    val warnColor = if (darkTheme) PullclipPalette.WarningDark else PullclipPalette.WarningLight

    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = Strings.t(lang, "LANGUAGE", "界面语言"),
                style = MaterialTheme.typography.labelSmall,
                letterSpacing = 0.7.sp,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                AppLanguage.entries.forEach { option ->
                    FilterChip(
                        selected = state.language == option,
                        onClick = { onSelectLanguage(option) },
                        label = { Text(option.label) },
                        colors = FilterChipDefaults.filterChipColors(
                            selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                            selectedLabelColor = MaterialTheme.colorScheme.primary,
                        ),
                    )
                }
            }

            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StatusPill(
                    label = "yt-dlp ${state.status.ytDlpVersion ?: "..."}",
                    tint = if (state.status.ytDlpReady) okColor else warnColor,
                )
                StatusPill(
                    label = if (state.status.hasFfmpeg) {
                        Strings.t(lang, "ffmpeg ready", "ffmpeg 就绪")
                    } else {
                        Strings.t(lang, "ffmpeg missing", "缺少 ffmpeg")
                    },
                    tint = if (state.status.hasFfmpeg) okColor else warnColor,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = "Pullclip v$currentVersion",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                OutlinedButton(
                    onClick = onCheckUpdates,
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                ) {
                    Text(Strings.t(lang, "Check for Updates", "检查更新"))
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun UrlInputCard(
    urlInput: String,
    detectedSite: SiteKind?,
    isProbing: Boolean,
    showSourcesStrip: Boolean,
    lang: AppLanguage,
    darkTheme: Boolean,
    onUrlChanged: (String) -> Unit,
    onPaste: () -> Unit,
    onFetch: () -> Unit,
) {
    val pasteInteraction = remember { MutableInteractionSource() }
    val fetchInteraction = remember { MutableInteractionSource() }
    val siteTint = detectedSite?.let { PullclipPalette.siteColor(it, darkTheme) }
        ?: MaterialTheme.colorScheme.onSurfaceVariant

    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            OutlinedTextField(
                value = urlInput,
                onValueChange = onUrlChanged,
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                shape = RoundedCornerShape(14.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = MaterialTheme.colorScheme.primary,
                    unfocusedBorderColor = MaterialTheme.colorScheme.outlineVariant,
                    focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                    unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                ),
                leadingIcon = {
                    Icon(
                        imageVector = detectedSite?.let { PullclipPalette.siteIcon(it) } ?: Icons.Rounded.Link,
                        contentDescription = null,
                        tint = siteTint,
                        modifier = Modifier.size(20.dp),
                    )
                },
                trailingIcon = {
                    if (urlInput.isNotEmpty() && !isProbing) {
                        IconButton(onClick = { onUrlChanged("") }) {
                            Icon(
                                Icons.Rounded.Close,
                                contentDescription = Strings.t(lang, "Clear", "清空"),
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    }
                },
                placeholder = {
                    Text(
                        text = Strings.t(
                            lang,
                            "Paste a YouTube, X, Bilibili or Telegram link",
                            "粘贴 YouTube、X、Bilibili 或 Telegram 链接",
                        ),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { if (urlInput.isNotBlank() && !isProbing) onFetch() }),
            )

            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                OutlinedButton(
                    onClick = onPaste,
                    interactionSource = pasteInteraction,
                    shape = RoundedCornerShape(12.dp),
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                    modifier = Modifier
                        .weight(1f)
                        .height(44.dp)
                        .tactilePressScale(pasteInteraction),
                ) {
                    Icon(Icons.Rounded.ContentPaste, contentDescription = null, modifier = Modifier.size(17.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(Strings.t(lang, "Paste", "粘贴"), fontWeight = FontWeight.Medium)
                }
                Button(
                    onClick = onFetch,
                    enabled = !isProbing && urlInput.isNotBlank(),
                    interactionSource = fetchInteraction,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier
                        .weight(1f)
                        .height(44.dp)
                        .tactilePressScale(fetchInteraction),
                ) {
                    if (isProbing) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = MaterialTheme.colorScheme.onPrimary,
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(Strings.t(lang, "Fetching…", "解析中…"), fontWeight = FontWeight.SemiBold)
                    } else {
                        Icon(Icons.Rounded.Search, contentDescription = null, modifier = Modifier.size(17.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(Strings.t(lang, "Fetch", "解析"), fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            if (showSourcesStrip) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    listOf(SiteKind.YOUTUBE, SiteKind.X, SiteKind.BILIBILI, SiteKind.TELEGRAM).forEach { site ->
                        SiteChip(site = site, darkTheme = darkTheme)
                    }
                    Surface(
                        shape = RoundedCornerShape(999.dp),
                        color = MaterialTheme.colorScheme.surfaceContainer,
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Icon(
                                Icons.Rounded.GifBox,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.size(13.dp),
                            )
                            Text(
                                text = "GIF",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ProbingSkeletonCard() {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ShimmerBox(
                    modifier = Modifier
                        .size(width = 112.dp, height = 66.dp)
                        .clip(RoundedCornerShape(12.dp)),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ShimmerBox(
                        modifier = Modifier
                            .width(74.dp)
                            .height(16.dp)
                            .clip(RoundedCornerShape(999.dp)),
                    )
                    ShimmerBox(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(18.dp)
                            .clip(RoundedCornerShape(6.dp)),
                    )
                    ShimmerBox(
                        modifier = Modifier
                            .fillMaxWidth(0.65f)
                            .height(14.dp)
                            .clip(RoundedCornerShape(6.dp)),
                    )
                }
            }
            ShimmerBox(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(38.dp)
                    .clip(RoundedCornerShape(12.dp)),
            )
            ShimmerBox(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp)
                    .clip(RoundedCornerShape(12.dp)),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun MediaPreviewCard(
    probe: ProbeResult,
    item: MediaItem,
    state: PullclipUiState,
    lang: AppLanguage,
    darkTheme: Boolean,
    onSelectItem: (Int) -> Unit,
    onSelectMode: (DownloadMode) -> Unit,
    onSelectQuality: (VideoQuality) -> Unit,
    onSelectGifWidth: (Int) -> Unit,
    onSelectGifFps: (Int) -> Unit,
    onGifRangeChange: (Double?, Double?) -> Unit,
    onStartDownload: () -> Unit,
) {
    val downloadInteraction = remember { MutableInteractionSource() }
    val isDirectGif = item.gifKind == GifKind.FILE || UrlClassifier.isDirectGifUrl(probe.url)
    val gifAvailable = item.gifOk && (state.status.hasFfmpeg || isDirectGif)
    val warnColor = if (darkTheme) PullclipPalette.WarningDark else PullclipPalette.WarningLight

    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.Top,
            ) {
                Box(
                    modifier = Modifier
                        .size(
                            width = if (item.vertical) 68.dp else 128.dp,
                            height = if (item.vertical) 114.dp else 72.dp,
                        )
                        .clip(RoundedCornerShape(12.dp)),
                ) {
                    NetworkThumbnail(
                        url = item.thumbnail,
                        contentDescription = item.title,
                        fallbackIcon = when {
                            item.audioOnly -> Icons.Rounded.Audiotrack
                            item.nativeGif -> Icons.Rounded.GifBox
                            else -> Icons.Rounded.Movie
                        },
                        modifier = Modifier.fillMaxSize(),
                    )
                    val durationText = UrlClassifier.formatDuration(item.duration)
                    if (durationText.isNotEmpty()) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .padding(5.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(Color.Black.copy(alpha = 0.72f))
                                .padding(horizontal = 5.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = durationText,
                                style = MaterialTheme.typography.labelSmall,
                                fontFamily = FontFamily.Monospace,
                                color = Color.White,
                            )
                        }
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        SiteChip(site = probe.site, darkTheme = darkTheme)
                        if (item.nativeGif || isDirectGif) {
                            SmallBadge(
                                text = "GIF",
                                containerColor = MaterialTheme.colorScheme.primaryContainer,
                                contentColor = MaterialTheme.colorScheme.primary,
                            )
                        }
                        if (item.audioOnly) {
                            SmallBadge(
                                text = Strings.t(lang, "Audio only", "仅音频"),
                                containerColor = MaterialTheme.colorScheme.secondaryContainer,
                                contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
                            )
                        }
                    }
                    Text(
                        text = item.title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (item.uploader.isNotEmpty()) {
                        Text(
                            text = item.uploader,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            if (probe.items.size > 1) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    probe.items.forEachIndexed { idx, entry ->
                        val kindLabel = when {
                            entry.audioOnly -> Strings.t(lang, "Audio", "音频")
                            entry.nativeGif -> "GIF"
                            else -> Strings.t(lang, "Video", "视频")
                        }
                        FilterChip(
                            selected = idx == state.selectedItemIndex,
                            onClick = { onSelectItem(idx) },
                            label = { Text("$kindLabel ${idx + 1}") },
                        )
                    }
                }
            }

            if (!isDirectGif) {
                SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                    val modes = DownloadMode.entries
                    modes.forEachIndexed { idx, mode ->
                        val enabled = when (mode) {
                            DownloadMode.VIDEO -> !item.audioOnly
                            DownloadMode.AUDIO -> true
                            DownloadMode.GIF -> gifAvailable
                        }
                        SegmentedButton(
                            selected = state.selectedMode == mode,
                            onClick = { if (enabled) onSelectMode(mode) },
                            enabled = enabled,
                            shape = SegmentedButtonDefaults.itemShape(index = idx, count = modes.size),
                            colors = SegmentedButtonDefaults.colors(
                                activeContainerColor = MaterialTheme.colorScheme.primaryContainer,
                                activeContentColor = MaterialTheme.colorScheme.primary,
                            ),
                        ) {
                            Text(
                                text = when (mode) {
                                    DownloadMode.VIDEO -> Strings.t(lang, "Video", "视频")
                                    DownloadMode.AUDIO -> Strings.t(lang, "Audio", "音频")
                                    DownloadMode.GIF -> "GIF"
                                },
                                fontWeight = if (state.selectedMode == mode) FontWeight.SemiBold else FontWeight.Normal,
                            )
                        }
                    }
                }
                if (item.gifOk && !state.status.hasFfmpeg) {
                    Text(
                        text = Strings.t(lang, "GIF conversion needs bundled ffmpeg.", "GIF 转换需要内置 ffmpeg。"),
                        style = MaterialTheme.typography.bodySmall,
                        color = warnColor,
                    )
                }
            }

            when (state.selectedMode) {
                DownloadMode.VIDEO -> {
                    SectionLabel(Strings.t(lang, "QUALITY", "清晰度"))
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        UrlClassifier.availableQualities(item, probe.site).forEach { q ->
                            FilterChip(
                                selected = state.selectedQuality == q,
                                onClick = { onSelectQuality(q) },
                                label = {
                                    Text(
                                        if (q == VideoQuality.BEST) {
                                            Strings.t(lang, "Best", "最高画质")
                                        } else {
                                            "${q.raw}p"
                                        }
                                    )
                                },
                                colors = FilterChipDefaults.filterChipColors(
                                    selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                                    selectedLabelColor = MaterialTheme.colorScheme.primary,
                                ),
                            )
                        }
                    }
                }

                DownloadMode.AUDIO -> {
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        color = MaterialTheme.colorScheme.surfaceContainerLow,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(
                                Icons.Rounded.Audiotrack,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.size(16.dp),
                            )
                            Text(
                                text = Strings.t(lang, "M4A (AAC) · Best available audio stream", "M4A (AAC) · 最佳音质音频流"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }

                DownloadMode.GIF -> {
                    if (isDirectGif) {
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.GifBox,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text(
                                    text = Strings.t(
                                        lang,
                                        "Original animated GIF · Saved directly without re-encoding",
                                        "原生 GIF 动图 · 直接保存不重新编码",
                                    ),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    } else {
                        SectionLabel(Strings.t(lang, "SIZE", "尺寸"))
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            UrlClassifier.GIF_WIDTHS.forEach { w ->
                                FilterChip(
                                    selected = state.selectedGifWidth == w,
                                    onClick = { onSelectGifWidth(w) },
                                    label = { Text("${w}px") },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                                        selectedLabelColor = MaterialTheme.colorScheme.primary,
                                    ),
                                )
                            }
                        }

                        SectionLabel(Strings.t(lang, "SMOOTHNESS", "帧率"))
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            UrlClassifier.GIF_FPS.forEach { f ->
                                FilterChip(
                                    selected = state.selectedGifFps == f,
                                    onClick = { onSelectGifFps(f) },
                                    label = { Text("$f fps") },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                                        selectedLabelColor = MaterialTheme.colorScheme.primary,
                                    ),
                                )
                            }
                        }

                        val dur = item.duration
                        if (dur != null && dur > 1.0) {
                            val startD = (state.gifStart ?: 0.0).coerceIn(0.0, dur)
                            val endD = (state.gifEnd ?: dur).coerceIn(startD, dur)
                            val span = max(0.0, endD - startD)
                            val isTrimmed = state.gifStart != null || state.gifEnd != null

                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                SectionLabel(Strings.t(lang, "CLIP RANGE", "截取区间"))
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Surface(
                                        shape = RoundedCornerShape(999.dp),
                                        color = MaterialTheme.colorScheme.surfaceContainer,
                                    ) {
                                        Text(
                                            text = "${UrlClassifier.formatDuration(startD)} – ${UrlClassifier.formatDuration(endD)} (${UrlClassifier.formatDuration(span)})",
                                            style = MaterialTheme.typography.labelSmall,
                                            fontFamily = FontFamily.Monospace,
                                            color = MaterialTheme.colorScheme.onSurface,
                                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
                                        )
                                    }
                                    if (isTrimmed) {
                                        TextButton(
                                            onClick = { onGifRangeChange(null, null) },
                                            contentPadding = PaddingValues(horizontal = 6.dp, vertical = 2.dp),
                                        ) {
                                            Text(
                                                text = Strings.t(lang, "Reset", "重置"),
                                                style = MaterialTheme.typography.labelSmall,
                                            )
                                        }
                                    }
                                }
                            }

                            RangeSlider(
                                value = startD.toFloat()..endD.toFloat(),
                                valueRange = 0f..dur.toFloat(),
                                onValueChange = { range ->
                                    val s = if (range.start <= 0.1f) null else range.start.toDouble()
                                    val e = if (range.endInclusive >= dur.toFloat() - 0.1f) null else range.endInclusive.toDouble()
                                    onGifRangeChange(s, e)
                                },
                            )

                            if (span > UrlClassifier.GIF_WARN_SECONDS) {
                                Surface(
                                    shape = RoundedCornerShape(10.dp),
                                    color = warnColor.copy(alpha = 0.12f),
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Row(
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Icon(
                                            Icons.Rounded.WarningAmber,
                                            contentDescription = null,
                                            tint = warnColor,
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Text(
                                            text = Strings.t(
                                                lang,
                                                "Clips over 30s make large GIFs and take longer to convert.",
                                                "超过 30 秒的片段生成 GIF 体积较大，转换耗时更长。",
                                            ),
                                            style = MaterialTheme.typography.bodySmall,
                                            color = warnColor,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            val ctaLabel = when (state.selectedMode) {
                DownloadMode.VIDEO -> Strings.t(lang, "Download Video", "下载视频")
                DownloadMode.AUDIO -> Strings.t(lang, "Download Audio", "下载音频")
                DownloadMode.GIF -> Strings.t(lang, "Download GIF", "下载 GIF")
            }

            Button(
                onClick = onStartDownload,
                interactionSource = downloadInteraction,
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(48.dp)
                    .tactilePressScale(downloadInteraction),
                colors = ButtonDefaults.buttonColors(
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                ),
            ) {
                Icon(Icons.Rounded.Download, contentDescription = null, modifier = Modifier.size(19.dp))
                Spacer(Modifier.width(8.dp))
                Text(ctaLabel, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun EmptyDownloadsCard(lang: AppLanguage) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 28.dp, horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.surfaceContainer),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Download,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(22.dp),
                )
            }
            Text(
                text = Strings.t(lang, "No downloads yet", "还没有下载任务"),
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = Strings.t(
                    lang,
                    "Paste or share any supported link above to save video, audio, or GIFs.",
                    "在上方粘贴或分享任意支持的链接，即可保存视频、音频或 GIF。",
                ),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun DownloadJobCard(
    job: DownloadJob,
    lang: AppLanguage,
    darkTheme: Boolean,
    onCancel: () -> Unit,
    onRemove: () -> Unit,
    onRetry: () -> Unit,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val okColor = if (darkTheme) PullclipPalette.SuccessDark else PullclipPalette.SuccessLight
    val animatedProgress by animateFloatAsState(
        targetValue = (job.progress / 100.0).toFloat().coerceIn(0f, 1f),
        animationSpec = tween(durationMillis = 180, easing = FastOutSlowInEasing),
        label = "jobProgress",
    )

    val modeTag = remember(job.mode, job.quality, job.start, job.end) {
        when (job.mode) {
            DownloadMode.VIDEO -> if (job.quality == VideoQuality.BEST) "MP4" else "MP4 ${job.quality.raw}p"
            DownloadMode.AUDIO -> "M4A"
            DownloadMode.GIF -> {
                if (job.start != null || job.end != null) {
                    val s = UrlClassifier.formatDuration(job.start ?: 0.0)
                    val e = job.end?.let { UrlClassifier.formatDuration(it) } ?: "end"
                    "GIF $s–$e"
                } else {
                    "GIF"
                }
            }
        }
    }

    val statusText = when (job.status) {
        JobStatus.QUEUED -> Strings.t(lang, "Queued", "排队中")
        JobStatus.STARTING -> Strings.t(lang, "Starting…", "正在启动…")
        JobStatus.DOWNLOADING -> {
            val parts = mutableListOf(Strings.t(lang, "Downloading ${job.progress.toInt()}%", "下载中 ${job.progress.toInt()}%"))
            job.etaSeconds?.takeIf { it > 0 }?.let { parts += "ETA ${UrlClassifier.formatDuration(it.toDouble())}" }
            parts.joinToString(" · ")
        }
        JobStatus.PROCESSING -> Strings.t(lang, "Processing…", "处理中…")
        JobStatus.CONVERTING -> Strings.t(lang, "Converting GIF ${job.progress.toInt()}%", "转换 GIF ${job.progress.toInt()}%")
        JobStatus.DONE -> listOfNotNull(
            job.location?.takeIf { it.isNotBlank() },
            UrlClassifier.formatSize(job.fileSizeBytes).takeIf { it.isNotBlank() },
        ).joinToString(" · ").ifEmpty { Strings.t(lang, "Saved", "已保存") }
        JobStatus.ERROR -> job.error?.takeIf { it.isNotBlank() } ?: Strings.t(lang, "Download failed", "下载失败")
        JobStatus.CANCELLED -> Strings.t(lang, "Cancelled", "已取消")
    }

    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Row(
            modifier = Modifier
                .padding(12.dp)
                .fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(54.dp)
                    .clip(RoundedCornerShape(11.dp)),
            ) {
                NetworkThumbnail(
                    url = job.thumbnail,
                    contentDescription = job.title,
                    fallbackIcon = when (job.mode) {
                        DownloadMode.AUDIO -> Icons.Rounded.Audiotrack
                        DownloadMode.GIF -> Icons.Rounded.GifBox
                        DownloadMode.VIDEO -> Icons.Rounded.Movie
                    },
                    modifier = Modifier.fillMaxSize(),
                )
                if (job.status == JobStatus.DONE || job.status == JobStatus.ERROR) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(3.dp)
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.surface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (job.status == JobStatus.DONE) Icons.Rounded.CheckCircle else Icons.Rounded.ErrorOutline,
                            contentDescription = null,
                            tint = if (job.status == JobStatus.DONE) okColor else MaterialTheme.colorScheme.error,
                            modifier = Modifier.size(15.dp),
                        )
                    }
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = job.title,
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    SmallBadge(
                        text = modeTag,
                        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                        contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(
                        text = statusText,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (job.status == JobStatus.ERROR) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (job.status.isActive) {
                    LinearProgressIndicator(
                        progress = { animatedProgress },
                        strokeCap = StrokeCap.Round,
                        trackColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 2.dp)
                            .height(5.dp),
                    )
                }
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                when {
                    job.status.isActive -> {
                        IconButton(onClick = onCancel) {
                            Icon(
                                Icons.Rounded.Close,
                                contentDescription = Strings.t(lang, "Cancel", "取消"),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    job.status == JobStatus.DONE -> {
                        IconButton(onClick = onOpen) {
                            Icon(
                                Icons.AutoMirrored.Rounded.OpenInNew,
                                contentDescription = Strings.t(lang, "Open", "打开"),
                                tint = MaterialTheme.colorScheme.primary,
                            )
                        }
                        IconButton(onClick = onRemove) {
                            Icon(
                                Icons.Rounded.DeleteOutline,
                                contentDescription = Strings.t(lang, "Remove", "移除"),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(19.dp),
                            )
                        }
                    }
                    else -> {
                        IconButton(onClick = onRetry) {
                            Icon(
                                Icons.Rounded.Refresh,
                                contentDescription = Strings.t(lang, "Retry", "重试"),
                                tint = MaterialTheme.colorScheme.primary,
                            )
                        }
                        IconButton(onClick = onRemove) {
                            Icon(
                                Icons.Rounded.Close,
                                contentDescription = Strings.t(lang, "Remove", "移除"),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(19.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SiteChip(site: SiteKind, darkTheme: Boolean) {
    val tint = PullclipPalette.siteColor(site, darkTheme)
    Surface(
        shape = RoundedCornerShape(999.dp),
        color = tint.copy(alpha = if (darkTheme) 0.18f else 0.11f),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Icon(
                imageVector = PullclipPalette.siteIcon(site),
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(12.dp),
            )
            Text(
                text = site.displayName,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.SemiBold,
                color = tint,
            )
        }
    }
}

@Composable
private fun SmallBadge(
    text: String,
    containerColor: Color,
    contentColor: Color,
) {
    Surface(
        shape = RoundedCornerShape(6.dp),
        color = containerColor,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.Medium,
            color = contentColor,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
        )
    }
}

@Composable
private fun StatusPill(label: String, tint: Color) {
    Surface(
        shape = RoundedCornerShape(999.dp),
        color = tint.copy(alpha = 0.13f),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(tint),
            )
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Medium,
                color = tint,
            )
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelSmall,
        letterSpacing = 0.7.sp,
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun UpdateDialog(
    state: UpdateUiState,
    currentVersion: String,
    lang: AppLanguage,
    onDownload: (app.pullclip.update.ReleaseInfo) -> Unit,
    onInstall: (java.io.File) -> Unit,
    onSkip: (String) -> Unit,
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = RoundedCornerShape(20.dp),
        title = {
            Text(
                text = Strings.t(lang, "App Update", "应用更新"),
                fontWeight = FontWeight.SemiBold,
            )
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                when (state) {
                    is UpdateUiState.Checking -> {
                        Text(Strings.t(lang, "Checking for updates…", "正在检查更新…"))
                        LinearProgressIndicator(
                            modifier = Modifier.fillMaxWidth(),
                            strokeCap = StrokeCap.Round,
                        )
                    }
                    is UpdateUiState.UpToDate -> {
                        Text(
                            Strings.t(
                                lang,
                                "Pullclip v$currentVersion is up to date.",
                                "Pullclip v$currentVersion 已是最新版本。",
                            )
                        )
                    }
                    is UpdateUiState.Available -> {
                        Text(
                            Strings.t(
                                lang,
                                "New version ${state.release.tagName} is available (current: v$currentVersion).",
                                "发现新版本 ${state.release.tagName}（当前：v$currentVersion）。",
                            ),
                            fontWeight = FontWeight.Medium,
                        )
                        if (state.release.body.isNotBlank()) {
                            Text(
                                text = state.release.body.take(400),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    is UpdateUiState.Downloading -> {
                        val pct = if (state.progress >= 0f) "${(state.progress * 100).toInt()}%" else ""
                        Text(
                            Strings.t(
                                lang,
                                "Downloading ${state.release.tagName}… $pct",
                                "正在下载 ${state.release.tagName}… $pct",
                            )
                        )
                        if (state.progress >= 0f) {
                            LinearProgressIndicator(
                                progress = { state.progress },
                                strokeCap = StrokeCap.Round,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        } else {
                            LinearProgressIndicator(
                                strokeCap = StrokeCap.Round,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                    is UpdateUiState.ReadyToInstall -> {
                        Text(
                            Strings.t(
                                lang,
                                "Verified ${state.release.tagName}. Tap Install to upgrade in place.",
                                "${state.release.tagName} 校验通过，点击安装即可覆盖升级。",
                            )
                        )
                    }
                    is UpdateUiState.Error -> {
                        Text(state.message, color = MaterialTheme.colorScheme.error)
                    }
                    is UpdateUiState.Idle -> Unit
                }
            }
        },
        confirmButton = {
            when (state) {
                is UpdateUiState.Available -> {
                    Button(onClick = { onDownload(state.release) }) {
                        Text(Strings.t(lang, "Download & Install", "下载并安装"))
                    }
                }
                is UpdateUiState.ReadyToInstall -> {
                    Button(onClick = { onInstall(state.apkFile) }) {
                        Text(Strings.t(lang, "Install", "立即安装"))
                    }
                }
                is UpdateUiState.Error -> {
                    Button(onClick = onRetry) { Text(Strings.t(lang, "Retry", "重试")) }
                }
                else -> {
                    TextButton(onClick = onDismiss) { Text(Strings.t(lang, "Close", "关闭")) }
                }
            }
        },
        dismissButton = {
            when (state) {
                is UpdateUiState.Available -> {
                    TextButton(onClick = { onSkip(state.release.version.toString()) }) {
                        Text(Strings.t(lang, "Skip", "跳过"))
                    }
                }
                is UpdateUiState.ReadyToInstall, is UpdateUiState.Error -> {
                    TextButton(onClick = onDismiss) { Text(Strings.t(lang, "Later", "稍后")) }
                }
                else -> Unit
            }
        },
    )
}
