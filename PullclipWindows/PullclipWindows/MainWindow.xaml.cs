using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using PullclipWindows.Core;
using PullclipWindows.Models;

namespace PullclipWindows;

public partial class MainWindow : Window
{
    private ProbeResult? _probe;

    public MainWindow()
    {
        InitializeComponent();
        App.Engine.JobsChanged += () => Dispatcher.Invoke(RefreshJobs);
        RefreshJobs();
    }

    private string? SelectedCookieBrowser()
        => (CookieCombo.SelectedItem as ComboBoxItem)?.Tag as string;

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
        StatusBanner.Text = "Fetching link info…";
        try
        {
            _probe = await App.Engine.ProbeAsync(raw, SelectedCookieBrowser());
            UrlBox.Text = _probe.Url;
            var item = _probe.Items[0];
            PreviewSite.Text = _probe.Site.ToString();
            PreviewTitle.Text = item.Title;
            PreviewUploader.Text = item.Uploader;
            ModeGif.IsChecked = item.NativeGif && item.GifOk;
            ModeAudio.IsChecked = item.AudioOnly;
            ModeVideo.IsChecked = !item.AudioOnly && !(item.NativeGif && item.GifOk);
            PreviewCard.Visibility = Visibility.Visible;
            StatusBanner.Text = $"Ready · {_probe.Items.Count} item(s)";
        }
        catch (Exception ex)
        {
            PreviewCard.Visibility = Visibility.Collapsed;
            StatusBanner.Text = UrlClassifier.CleanError(ex.Message);
        }
        finally
        {
            FetchBtn.IsEnabled = true;
        }
    }

    private void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_probe is null || _probe.Items.Count == 0) return;
        var item = _probe.Items[0];
        var mode = ModeGif.IsChecked == true ? DownloadMode.Gif
            : (ModeAudio.IsChecked == true ? DownloadMode.Audio : DownloadMode.Video);
        try
        {
            App.Engine.Enqueue(new DownloadRequest(
                Url: _probe.Url,
                Site: _probe.Site,
                Mode: mode,
                Quality: VideoQuality.Best,
                ItemIndex: 0,
                Width: 480,
                Fps: 15,
                Start: null,
                End: null,
                CookiesBrowser: SelectedCookieBrowser(),
                Title: item.Title,
                Thumbnail: item.Thumbnail,
                Duration: item.Duration,
                IsDirectGif: item.GifKind == GifKind.File
            ));
            StatusBanner.Text = "Added to downloads.";
        }
        catch (Exception ex)
        {
            StatusBanner.Text = UrlClassifier.CleanError(ex.Message);
        }
    }

    private void OpenFolder_Click(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo("explorer.exe", App.Engine.Status.OutputDir) { UseShellExecute = true });
    }

    private void ClearFinished_Click(object sender, RoutedEventArgs e)
    {
        App.Engine.ClearFinished();
    }

    private void RefreshJobs()
    {
        JobsList.ItemsSource = App.Engine.ListJobs();
    }
}
