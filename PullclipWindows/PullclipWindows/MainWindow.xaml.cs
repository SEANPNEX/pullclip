using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using PullclipWindows.Core;
using PullclipWindows.Localization;
using PullclipWindows.Models;

namespace PullclipWindows;

public partial class MainWindow : Window
{
    private ProbeResult? _probe;
    private int _selectedItemIndex;
    private VideoQuality _selectedQuality = VideoQuality.Best;
    private int _selectedGifWidth = 480;
    private int _selectedGifFps = 15;
    private double? _gifStart;
    private double? _gifEnd;
    private bool _updatingControls;

    private readonly UpdateService _updater = new();
    private UpdateCheckResult? _availableUpdate;
    private static readonly Dictionary<string, ImageSource> ThumbnailCache = new(StringComparer.Ordinal);

    public MainWindow()
    {
        InitializeComponent();
        BuildGifOptionPills();
        RefreshEngineStatusUi();
        ApplyLocalizedStrings();

        App.Engine.JobsChanged += () => Dispatcher.Invoke(RefreshJobs);
        RefreshJobs();
        Loaded += async (_, _) => await RunSilentUpdateCheckAsync();
    }

    private void RefreshEngineStatusUi()
    {
        var st = App.Engine.Status;
        OutputDirText.Text = st.OutputDir;
        VersionText.Text = $"Pullclip v{_updater.CurrentVersion}";

        YtDlpStatusText.Text = st.HasYtDlp
            ? L.T("yt-dlp ready", "yt-dlp 就绪")
            : L.T("yt-dlp missing", "缺少 yt-dlp");
        YtDlpStatusBadge.Background = (Brush)FindResource(st.HasYtDlp ? "SuccessSoftBrush" : "WarningSoftBrush");
        YtDlpStatusText.Foreground = (Brush)FindResource(st.HasYtDlp ? "SuccessBrush" : "WarningBrush");

        FfmpegStatusText.Text = st.HasFfmpeg
            ? L.T("ffmpeg ready", "ffmpeg 就绪")
            : L.T("ffmpeg missing", "缺少 ffmpeg");
        FfmpegStatusBadge.Background = (Brush)FindResource(st.HasFfmpeg ? "SuccessSoftBrush" : "WarningSoftBrush");
        FfmpegStatusText.Foreground = (Brush)FindResource(st.HasFfmpeg ? "SuccessBrush" : "WarningBrush");
    }

    private void ApplyLocalizedStrings()
    {
        HeaderSubtitle.Text = L.T("Video, Audio & GIF Downloader", "视频、音频与 GIF 下载器");
        if (_availableUpdate?.Release is { } rel)
            UpdateBtn.Content = L.T($"Update {rel.TagName}", $"更新 {rel.TagName}");
        else
            UpdateBtn.Content = L.T("Check Updates", "检查更新");

        OpenFolderBtn.Content = L.T("Open Folder", "打开目录");
        SettingsBtn.Content = L.T("Settings", "设置");
        SettingsOpenFolderBtn.Content = L.T("Open", "打开");
        LangLabel.Text = L.T("LANGUAGE", "界面语言");
        CookiesLabel.Text = L.T("BROWSER COOKIES", "浏览器 Cookies");
        SaveFolderLabel.Text = L.T("SAVE FOLDER", "保存位置");

        UrlPlaceholder.Text = L.T("Paste a YouTube, X, Bilibili, Telegram or .gif link…", "粘贴 YouTube、X、Bilibili、Telegram 或 .gif 链接…");
        PasteBtn.Content = L.T("Paste", "粘贴");
        if (FetchBtn.IsEnabled)
            FetchBtn.Content = L.T("Fetch", "解析");

        ModeVideo.Content = L.T("Video (MP4)", "视频 (MP4)");
        ModeAudio.Content = L.T("Audio (M4A)", "音频 (M4A)");
        ModeGif.Content = "GIF";
        QualityLabel.Text = L.T("QUALITY", "清晰度");
        AudioInfoText.Text = L.T("M4A (AAC) · Best available audio stream", "M4A (AAC) · 最佳音质音频流");
        DirectGifNoteText.Text = L.T("Original animated GIF · Saved directly without re-encoding", "原生 GIF 动图 · 直接保存不重新编码");
        GifSizeLabel.Text = L.T("SIZE", "尺寸");
        GifFpsLabel.Text = L.T("SMOOTHNESS", "帧率");
        GifRangeLabel.Text = L.T("CLIP RANGE", "截取区间");
        StartSliderLabel.Text = L.T("Start", "开始");
        EndSliderLabel.Text = L.T("End", "结束");
        ResetRangeBtn.Content = L.T("Reset", "重置");
        GifWarnText.Text = L.T("Clips over 30s make large GIFs and take longer to convert.", "超过 30 秒的片段生成 GIF 体积较大，转换耗时更长。");
        FfmpegHintText.Text = L.T("GIF conversion needs ffmpeg installed or bundled in bin/.", "GIF 转换需要安装或内置 ffmpeg。");
        PreviewAudioOnlyText.Text = L.T("Audio only", "仅音频");

        DownloadsHeader.Text = L.T("DOWNLOADS", "下载列表");
        ClearFinishedBtn.Content = L.T("Clear finished", "清除已完成");
        EmptyTitleText.Text = L.T("No downloads yet", "还没有下载任务");
        EmptyBodyText.Text = L.T("Paste a supported link above to save video, audio, or GIFs.", "在上方粘贴支持的链接即可保存视频、音频或 GIF。");

        if (_probe is null)
            StatusBanner.Text = L.T("Supports YouTube (incl. Shorts), X, Bilibili, public Telegram posts, and direct .gif URLs.", "支持 YouTube（含 Shorts）、X、Bilibili、公开 Telegram 帖子和直链 .gif。");

        RefreshEngineStatusUi();
        UpdateModePanelsAndCta();
        RefreshJobs();
    }

    private void BuildGifOptionPills()
    {
        var pillStyle = (Style)FindResource("PillRadioStyle");
        GifWidthPanel.Children.Clear();
        foreach (var width in UrlClassifier.GifWidths)
        {
            var rb = new RadioButton
            {
                GroupName = "GifWidthGroup",
                Content = $"{width}px",
                Style = pillStyle,
                IsChecked = width == _selectedGifWidth,
                Tag = width
            };
            rb.Checked += (_, _) => _selectedGifWidth = width;
            GifWidthPanel.Children.Add(rb);
        }

        GifFpsPanel.Children.Clear();
        foreach (var fps in UrlClassifier.GifFps)
        {
            var rb = new RadioButton
            {
                GroupName = "GifFpsGroup",
                Content = $"{fps} fps",
                Style = pillStyle,
                IsChecked = fps == _selectedGifFps,
                Tag = fps
            };
            rb.Checked += (_, _) => _selectedGifFps = fps;
            GifFpsPanel.Children.Add(rb);
        }
    }

    private async Task RunSilentUpdateCheckAsync()
    {
        var result = await _updater.CheckForUpdatesAsync(manual: false);
        if (result.Status == UpdateCheckStatus.UpdateAvailable && result.Release is not null)
        {
            _availableUpdate = result;
            UpdateBtn.Content = L.T($"Update {result.Release.TagName}", $"更新 {result.Release.TagName}");
            UpdateBtn.Background = (Brush)FindResource("AccentSoftBrush");
            UpdateBtn.Foreground = (Brush)FindResource("AccentBrush");
        }
    }

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        var opening = SettingsCard.Visibility != Visibility.Visible;
        SettingsCard.Visibility = opening ? Visibility.Visible : Visibility.Collapsed;
        SettingsBtn.Background = (Brush)FindResource(opening ? "AccentSoftBrush" : "SurfaceBrush");
        SettingsBtn.Foreground = (Brush)FindResource(opening ? "AccentBrush" : "TextPrimaryBrush");
        if (opening)
        {
            App.Engine.RefreshTools();
            RefreshEngineStatusUi();
        }
    }

    private void LanguageCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!IsLoaded) return;
        var tag = (LanguageCombo.SelectedItem as ComboBoxItem)?.Tag as string;
        L.Current = tag switch
        {
            "en" => AppLanguage.En,
            "zh" => AppLanguage.ZhHans,
            _ => AppLanguage.System
        };
        ApplyLocalizedStrings();
        if (_probe is not null)
            RenderPreviewItem();
    }

    private async void CheckUpdate_Click(object sender, RoutedEventArgs e)
    {
        UpdateBtn.IsEnabled = false;
        try
        {
            var result = _availableUpdate ?? await _updater.CheckForUpdatesAsync(manual: true);
            if (result.Status == UpdateCheckStatus.UpdateAvailable && result.Release is not null)
            {
                _availableUpdate = result;
                var answer = MessageBox.Show(
                    L.T(
                        $"Pullclip {result.Release.TagName} is available (current: v{result.CurrentVersion}).\n\nDownload and install in place now?",
                        $"发现新版本 {result.Release.TagName}（当前：v{result.CurrentVersion}）。\n\n立即下载并覆盖安装？"),
                    L.T("Pullclip Update", "Pullclip 更新"),
                    MessageBoxButton.YesNo,
                    MessageBoxImage.Information);
                if (answer == MessageBoxResult.Yes)
                {
                    var progress = new Progress<UpdateProgress>(p => StatusBanner.Text = p.Stage);
                    await _updater.DownloadAndApplyUpdateAsync(result, () => Dispatcher.Invoke(() => Application.Current.Shutdown()), progress);
                }
            }
            else if (result.Status == UpdateCheckStatus.UpToDate)
            {
                MessageBox.Show(
                    L.T($"Pullclip v{result.CurrentVersion} is up to date.", $"Pullclip v{result.CurrentVersion} 已是最新版本。"),
                    L.T("Pullclip Update", "Pullclip 更新"),
                    MessageBoxButton.OK,
                    MessageBoxImage.Information);
            }
            else if (result.Status == UpdateCheckStatus.Error)
            {
                MessageBox.Show(
                    result.ErrorMessage ?? L.T("Update check failed.", "检查更新失败。"),
                    L.T("Pullclip Update", "Pullclip 更新"),
                    MessageBoxButton.OK,
                    MessageBoxImage.Warning);
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, L.T("Pullclip Update", "Pullclip 更新"), MessageBoxButton.OK, MessageBoxImage.Error);
        }
        finally
        {
            UpdateBtn.IsEnabled = true;
        }
    }

    private string? SelectedCookieBrowser()
        => (CookieCombo.SelectedItem as ComboBoxItem)?.Tag as string;

    private void UrlBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        var text = UrlBox.Text;
        var hasText = !string.IsNullOrWhiteSpace(text);
        UrlPlaceholder.Visibility = hasText ? Visibility.Collapsed : Visibility.Visible;
        ClearUrlBtn.Visibility = hasText ? Visibility.Visible : Visibility.Collapsed;

        var url = UrlClassifier.ExtractUrl(text);
        if (url is not null)
        {
            var site = UrlClassifier.ClassifySite(url);
            SiteBadgeText.Text = SiteDisplayName(site);
            var (bg, fg) = SiteColors(site);
            SiteBadgeBorder.Background = bg;
            SiteBadgeText.Foreground = fg;
            SiteBadgeBorder.Visibility = Visibility.Visible;
        }
        else
        {
            SiteBadgeBorder.Visibility = Visibility.Collapsed;
        }
    }

    private void UrlBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && FetchBtn.IsEnabled && !string.IsNullOrWhiteSpace(UrlBox.Text))
        {
            e.Handled = true;
            Fetch_Click(sender, e);
        }
    }

    private void ClearUrl_Click(object sender, RoutedEventArgs e)
    {
        UrlBox.Text = "";
        UrlBox.Focus();
    }

    private void Paste_Click(object sender, RoutedEventArgs e)
    {
        if (Clipboard.ContainsText())
        {
            UrlBox.Text = Clipboard.GetText().Trim();
            Fetch_Click(sender, e);
        }
    }

    private async void Fetch_Click(object sender, RoutedEventArgs e)
    {
        var raw = UrlBox.Text.Trim();
        if (string.IsNullOrEmpty(raw)) return;
        FetchBtn.IsEnabled = false;
        FetchBtn.Content = L.T("Fetching…", "解析中…");
        StatusBanner.Text = L.T("Fetching link info…", "正在解析链接信息…");
        try
        {
            _probe = await App.Engine.ProbeAsync(raw, SelectedCookieBrowser());
            UrlBox.Text = _probe.Url;
            _selectedItemIndex = 0;
            BuildItemPicker();
            RenderPreviewItem();
            PreviewCard.Visibility = Visibility.Visible;
            StatusBanner.Text = L.T($"Ready · {_probe.Items.Count} item(s)", $"解析完成 · 共 {_probe.Items.Count} 项");
        }
        catch (Exception ex)
        {
            _probe = null;
            PreviewCard.Visibility = Visibility.Collapsed;
            StatusBanner.Text = UrlClassifier.CleanError(ex.Message);
        }
        finally
        {
            FetchBtn.IsEnabled = true;
            FetchBtn.Content = L.T("Fetch", "解析");
        }
    }

    private void BuildItemPicker()
    {
        ItemPickerPanel.Children.Clear();
        if (_probe is null || _probe.Items.Count <= 1)
        {
            ItemPickerPanel.Visibility = Visibility.Collapsed;
            return;
        }

        var pillStyle = (Style)FindResource("PillRadioStyle");
        for (var i = 0; i < _probe.Items.Count; i++)
        {
            var idx = i;
            var entry = _probe.Items[i];
            var kind = entry.AudioOnly ? L.T("Audio", "音频") : (entry.NativeGif ? "GIF" : L.T("Video", "视频"));
            var rb = new RadioButton
            {
                GroupName = "AlbumItemGroup",
                Content = $"{kind} {i + 1}",
                Style = pillStyle,
                IsChecked = i == _selectedItemIndex
            };
            rb.Checked += (_, _) =>
            {
                _selectedItemIndex = idx;
                RenderPreviewItem();
            };
            ItemPickerPanel.Children.Add(rb);
        }
        ItemPickerPanel.Visibility = Visibility.Visible;
    }

    private void RenderPreviewItem()
    {
        if (_probe is null || _probe.Items.Count == 0) return;
        var item = _probe.Items[Math.Clamp(_selectedItemIndex, 0, _probe.Items.Count - 1)];
        var isDirectGif = item.GifKind == GifKind.File || UrlClassifier.IsDirectGifUrl(_probe.Url);
        var gifAvailable = item.GifOk && (App.Engine.Status.HasFfmpeg || isDirectGif);

        _updatingControls = true;
        try
        {
            var (bg, fg) = SiteColors(_probe.Site);
            PreviewSiteBadge.Background = bg;
            PreviewSite.Foreground = fg;
            PreviewSite.Text = SiteDisplayName(_probe.Site);
            PreviewGifBadge.Visibility = (item.NativeGif || isDirectGif) ? Visibility.Visible : Visibility.Collapsed;
            PreviewAudioOnlyBadge.Visibility = item.AudioOnly ? Visibility.Visible : Visibility.Collapsed;

            PreviewTitle.Text = item.Title;
            PreviewUploader.Text = item.Uploader;
            PreviewUploader.Visibility = string.IsNullOrWhiteSpace(item.Uploader) ? Visibility.Collapsed : Visibility.Visible;

            PreviewThumbFrame.Width = item.Vertical ? 74 : 136;
            PreviewThumbFrame.Height = item.Vertical ? 116 : 78;
            LoadThumbnail(PreviewThumb, item.Thumbnail);

            var durStr = UrlClassifier.FormatDuration(item.Duration);
            PreviewDurationText.Text = durStr;
            PreviewDurationBadge.Visibility = string.IsNullOrEmpty(durStr) ? Visibility.Collapsed : Visibility.Visible;

            ModeBarBorder.Visibility = isDirectGif ? Visibility.Collapsed : Visibility.Visible;
            ModeVideo.IsEnabled = !item.AudioOnly;
            ModeAudio.IsEnabled = true;
            ModeGif.IsEnabled = gifAvailable;
            FfmpegHintText.Visibility = (!isDirectGif && item.GifOk && !App.Engine.Status.HasFfmpeg)
                ? Visibility.Visible
                : Visibility.Collapsed;

            if (isDirectGif || (item.NativeGif && gifAvailable))
            {
                ModeGif.IsChecked = true;
            }
            else if (item.AudioOnly)
            {
                ModeAudio.IsChecked = true;
            }
            else
            {
                ModeVideo.IsChecked = true;
            }

            // Quality pills
            var qualities = UrlClassifier.AvailableQualities(item, _probe.Site);
            if (!qualities.Contains(_selectedQuality))
                _selectedQuality = VideoQuality.Best;
            QualityPanel.Children.Clear();
            var pillStyle = (Style)FindResource("PillRadioStyle");
            foreach (var q in qualities)
            {
                var quality = q;
                var label = q switch
                {
                    VideoQuality.Best => L.T("Best", "最高画质"),
                    VideoQuality.P1080 => "1080p",
                    VideoQuality.P720 => "720p",
                    VideoQuality.P480 => "480p",
                    _ => "Best"
                };
                var rb = new RadioButton
                {
                    GroupName = "VideoQualityGroup",
                    Content = label,
                    Style = pillStyle,
                    IsChecked = quality == _selectedQuality
                };
                rb.Checked += (_, _) => _selectedQuality = quality;
                QualityPanel.Children.Add(rb);
            }

            // GIF trim range
            _gifStart = null;
            _gifEnd = null;
            if (!isDirectGif && item.Duration is { } dur && dur > 1.0)
            {
                GifStartSlider.Minimum = 0;
                GifStartSlider.Maximum = dur;
                GifStartSlider.Value = 0;
                GifEndSlider.Minimum = 0;
                GifEndSlider.Maximum = dur;
                GifEndSlider.Value = dur;
                GifRangePanel.Visibility = Visibility.Visible;
                UpdateGifRangeReadout(dur);
            }
            else
            {
                GifRangePanel.Visibility = Visibility.Collapsed;
                GifWarnBanner.Visibility = Visibility.Collapsed;
            }
        }
        finally
        {
            _updatingControls = false;
        }

        UpdateModePanelsAndCta();
    }

    private void ModeRadio_Checked(object sender, RoutedEventArgs e)
    {
        if (_updatingControls || !IsLoaded) return;
        UpdateModePanelsAndCta();
    }

    private void UpdateModePanelsAndCta()
    {
        if (!IsLoaded) return;
        var mode = CurrentMode();
        var item = CurrentItem();
        var isDirectGif = item is not null && (item.GifKind == GifKind.File || (_probe is not null && UrlClassifier.IsDirectGifUrl(_probe.Url)));

        VideoOptionsPanel.Visibility = mode == DownloadMode.Video ? Visibility.Visible : Visibility.Collapsed;
        AudioOptionsPanel.Visibility = mode == DownloadMode.Audio ? Visibility.Visible : Visibility.Collapsed;
        GifOptionsPanel.Visibility = mode == DownloadMode.Gif ? Visibility.Visible : Visibility.Collapsed;
        DirectGifNote.Visibility = isDirectGif ? Visibility.Visible : Visibility.Collapsed;
        GifEncodePanel.Visibility = isDirectGif ? Visibility.Collapsed : Visibility.Visible;

        DownloadBtn.Content = mode switch
        {
            DownloadMode.Audio => L.T("Download Audio", "下载音频"),
            DownloadMode.Gif => L.T("Download GIF", "下载 GIF"),
            _ => L.T("Download Video", "下载视频")
        };
    }

    private void GifSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (_updatingControls || !IsLoaded) return;
        var item = CurrentItem();
        if (item?.Duration is not { } dur || dur <= 1.0) return;

        _updatingControls = true;
        try
        {
            const double minGap = 0.5;
            if (sender == GifStartSlider && GifStartSlider.Value > GifEndSlider.Value - minGap)
                GifStartSlider.Value = Math.Max(0, GifEndSlider.Value - minGap);
            else if (sender == GifEndSlider && GifEndSlider.Value < GifStartSlider.Value + minGap)
                GifEndSlider.Value = Math.Min(dur, GifStartSlider.Value + minGap);

            _gifStart = GifStartSlider.Value <= 0.1 ? null : GifStartSlider.Value;
            _gifEnd = GifEndSlider.Value >= dur - 0.1 ? null : GifEndSlider.Value;
            UpdateGifRangeReadout(dur);
        }
        finally
        {
            _updatingControls = false;
        }
    }

    private void ResetRange_Click(object sender, RoutedEventArgs e)
    {
        var item = CurrentItem();
        if (item?.Duration is not { } dur || dur <= 1.0) return;
        _updatingControls = true;
        try
        {
            _gifStart = null;
            _gifEnd = null;
            GifStartSlider.Value = 0;
            GifEndSlider.Value = dur;
            UpdateGifRangeReadout(dur);
        }
        finally
        {
            _updatingControls = false;
        }
    }

    private void UpdateGifRangeReadout(double dur)
    {
        var start = _gifStart ?? 0.0;
        var end = _gifEnd ?? dur;
        var span = Math.Max(0.0, end - start);
        GifRangeReadout.Text = $"{UrlClassifier.FormatDuration(start)} – {UrlClassifier.FormatDuration(end)} ({UrlClassifier.FormatDuration(span)})";
        ResetRangeBtn.Visibility = (_gifStart.HasValue || _gifEnd.HasValue) ? Visibility.Visible : Visibility.Collapsed;
        GifWarnBanner.Visibility = span > UrlClassifier.GifWarnSeconds ? Visibility.Visible : Visibility.Collapsed;
    }

    private DownloadMode CurrentMode()
    {
        if (ModeGif.IsChecked == true) return DownloadMode.Gif;
        if (ModeAudio.IsChecked == true) return DownloadMode.Audio;
        return DownloadMode.Video;
    }

    private MediaItem? CurrentItem()
    {
        if (_probe is null || _probe.Items.Count == 0) return null;
        return _probe.Items[Math.Clamp(_selectedItemIndex, 0, _probe.Items.Count - 1)];
    }

    private void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_probe is null || CurrentItem() is not { } item) return;
        var mode = CurrentMode();
        var isDirectGif = mode == DownloadMode.Gif && (item.GifKind == GifKind.File || UrlClassifier.IsDirectGifUrl(_probe.Url));
        try
        {
            App.Engine.Enqueue(new DownloadRequest(
                Url: _probe.Url,
                Site: _probe.Site,
                Mode: mode,
                Quality: _selectedQuality,
                ItemIndex: _selectedItemIndex,
                Width: _selectedGifWidth,
                Fps: _selectedGifFps,
                Start: mode == DownloadMode.Gif && !isDirectGif ? _gifStart : null,
                End: mode == DownloadMode.Gif && !isDirectGif ? _gifEnd : null,
                CookiesBrowser: SelectedCookieBrowser(),
                Title: item.Title,
                Thumbnail: item.Thumbnail,
                Duration: item.Duration,
                IsDirectGif: isDirectGif
            ));
            StatusBanner.Text = L.T("Added to downloads.", "已添加到下载队列。");
        }
        catch (Exception ex)
        {
            StatusBanner.Text = UrlClassifier.CleanError(ex.Message);
        }
    }

    private void OpenFolder_Click(object sender, RoutedEventArgs e)
    {
        Directory.CreateDirectory(App.Engine.Status.OutputDir);
        Process.Start(new ProcessStartInfo("explorer.exe", App.Engine.Status.OutputDir) { UseShellExecute = true });
    }

    private void ClearFinished_Click(object sender, RoutedEventArgs e)
        => App.Engine.ClearFinished();

    private void CancelJob_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string id)
            App.Engine.Cancel(id);
    }

    private void RemoveJob_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string id)
            App.Engine.Remove(id);
    }

    private void RetryJob_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string id)
        {
            try
            {
                App.Engine.Retry(id);
                StatusBanner.Text = L.T("Retrying download…", "正在重试下载…");
            }
            catch (Exception ex)
            {
                StatusBanner.Text = UrlClassifier.CleanError(ex.Message);
            }
        }
    }

    private void OpenJob_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is not string id) return;
        var job = App.Engine.ListJobs().FirstOrDefault(j => j.Id == id);
        if (job?.OutputPath is { } path && File.Exists(path))
            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
    }

    private void RevealJob_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is not string id) return;
        var job = App.Engine.ListJobs().FirstOrDefault(j => j.Id == id);
        if (job?.OutputPath is { } path && File.Exists(path))
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
    }

    private void RefreshJobs()
    {
        var jobs = App.Engine.ListJobs();
        var activeCount = jobs.Count(j => j.IsActive);

        EmptyDownloadsCard.Visibility = jobs.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        ClearFinishedBtn.Visibility = jobs.Any(j => !j.IsActive) ? Visibility.Visible : Visibility.Collapsed;
        JobsCountBadge.Visibility = jobs.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        JobsCountText.Text = activeCount > 0 ? $"{activeCount} / {jobs.Count}" : jobs.Count.ToString();

        var errBrush = (Brush)FindResource("DangerBrush");
        var okBrush = (Brush)FindResource("SuccessBrush");
        var secondaryBrush = (Brush)FindResource("TextSecondaryBrush");

        JobsList.ItemsSource = jobs.Select(j => new JobRowViewModel(j, errBrush, okBrush, secondaryBrush)).ToList();
    }

    private static ImageSource? GetCachedThumbnail(string? url, int? decodeWidth = null)
    {
        if (string.IsNullOrWhiteSpace(url) || !Uri.TryCreate(url, UriKind.Absolute, out var uri))
            return null;
        var key = decodeWidth.HasValue ? $"{decodeWidth.Value}:{url}" : url;
        if (ThumbnailCache.TryGetValue(key, out var existing))
            return existing;
        try
        {
            var bmp = new BitmapImage();
            bmp.BeginInit();
            bmp.UriSource = uri;
            if (decodeWidth.HasValue)
                bmp.DecodePixelWidth = decodeWidth.Value;
            bmp.CacheOption = BitmapCacheOption.OnLoad;
            bmp.EndInit();
            if (ThumbnailCache.Count > 64)
                ThumbnailCache.Clear();
            ThumbnailCache[key] = bmp;
            return bmp;
        }
        catch
        {
            return null;
        }
    }

    private static void LoadThumbnail(Image target, string? url)
    {
        target.Source = GetCachedThumbnail(url);
    }

    private static string SiteDisplayName(SiteKind site) => site switch
    {
        SiteKind.YouTube => "YouTube",
        SiteKind.X => "X",
        SiteKind.Bilibili => "Bilibili",
        SiteKind.Telegram => "Telegram",
        _ => "Web"
    };

    private static (Brush Bg, Brush Fg) SiteColors(SiteKind site) => site switch
    {
        SiteKind.YouTube => (new SolidColorBrush(Color.FromRgb(254, 226, 226)), new SolidColorBrush(Color.FromRgb(217, 45, 32))),
        SiteKind.X => (new SolidColorBrush(Color.FromRgb(236, 238, 244)), new SolidColorBrush(Color.FromRgb(24, 27, 36))),
        SiteKind.Bilibili => (new SolidColorBrush(Color.FromRgb(224, 244, 255)), new SolidColorBrush(Color.FromRgb(0, 149, 217))),
        SiteKind.Telegram => (new SolidColorBrush(Color.FromRgb(224, 242, 254)), new SolidColorBrush(Color.FromRgb(34, 158, 217))),
        _ => (new SolidColorBrush(Color.FromRgb(237, 238, 255)), new SolidColorBrush(Color.FromRgb(91, 91, 247)))
    };

    private sealed class JobRowViewModel
    {
        public string Id { get; }
        public string Title { get; }
        public ImageSource? ThumbnailSource { get; }
        public string ModeShort { get; }
        public string ModeTag { get; }
        public string StatusLine { get; }
        public Brush StatusBrush { get; }
        public double Progress { get; }
        public Visibility ProgressVisibility { get; }
        public Visibility CancelVisibility { get; }
        public Visibility OpenVisibility { get; }
        public Visibility RetryVisibility { get; }
        public Visibility RemoveVisibility { get; }
        public string CancelLabel { get; }
        public string OpenLabel { get; }
        public string RevealLabel { get; }
        public string RetryLabel { get; }

        public JobRowViewModel(DownloadJob job, Brush errBrush, Brush okBrush, Brush secondaryBrush)
        {
            Id = job.Id;
            Title = job.Title;
            Progress = Math.Clamp(job.Progress, 0, 100);
            ProgressVisibility = job.IsActive ? Visibility.Visible : Visibility.Collapsed;
            CancelVisibility = job.IsActive ? Visibility.Visible : Visibility.Collapsed;
            OpenVisibility = job.Status == JobStatus.Done ? Visibility.Visible : Visibility.Collapsed;
            RetryVisibility = (job.Status == JobStatus.Error || job.Status == JobStatus.Cancelled) ? Visibility.Visible : Visibility.Collapsed;
            RemoveVisibility = !job.IsActive ? Visibility.Visible : Visibility.Collapsed;

            CancelLabel = L.T("Cancel", "取消");
            OpenLabel = L.T("Open", "打开");
            RevealLabel = L.T("Folder", "定位");
            RetryLabel = L.T("Retry", "重试");

            ModeShort = job.Mode switch
            {
                DownloadMode.Audio => "M4A",
                DownloadMode.Gif => "GIF",
                _ => "MP4"
            };

            ModeTag = job.Mode switch
            {
                DownloadMode.Audio => "M4A",
                DownloadMode.Gif when job.Start.HasValue || job.End.HasValue =>
                    $"GIF {UrlClassifier.FormatDuration(job.Start ?? 0)}–{(job.End.HasValue ? UrlClassifier.FormatDuration(job.End) : "end")}",
                DownloadMode.Gif => "GIF",
                _ => job.Quality switch
                {
                    VideoQuality.P1080 => "MP4 1080p",
                    VideoQuality.P720 => "MP4 720p",
                    VideoQuality.P480 => "MP4 480p",
                    _ => "MP4"
                }
            };

            StatusBrush = job.Status switch
            {
                JobStatus.Error => errBrush,
                JobStatus.Done => okBrush,
                _ => secondaryBrush
            };

            StatusLine = FormatStatus(job);
            ThumbnailSource = GetCachedThumbnail(job.Thumbnail, decodeWidth: 108);
        }

        private static string FormatStatus(DownloadJob job) => job.Status switch
        {
            JobStatus.Queued => L.T("Queued", "排队中"),
            JobStatus.Starting => L.T("Starting…", "正在启动…"),
            JobStatus.Downloading => string.Join(" · ", new[]
            {
                L.T($"Downloading {(int)job.Progress}%", $"下载中 {(int)job.Progress}%"),
                UrlClassifier.FormatSpeed(job.SpeedBytesPerSec),
                job.EtaSeconds is > 0 ? $"ETA {UrlClassifier.FormatDuration(job.EtaSeconds)}" : ""
            }.Where(s => !string.IsNullOrEmpty(s))),
            JobStatus.Processing => L.T("Merging streams…", "正在封装…"),
            JobStatus.Converting => L.T($"Converting GIF {(int)job.Progress}%", $"转换 GIF {(int)job.Progress}%"),
            JobStatus.Done => string.Join(" · ", new[]
            {
                L.T("Saved", "已保存"),
                UrlClassifier.FormatSize(job.FileSizeBytes)
            }.Where(s => !string.IsNullOrEmpty(s))),
            JobStatus.Error => string.IsNullOrWhiteSpace(job.Error) ? L.T("Download failed", "下载失败") : job.Error,
            JobStatus.Cancelled => L.T("Cancelled", "已取消"),
            _ => job.Status.ToString()
        };
    }
}
