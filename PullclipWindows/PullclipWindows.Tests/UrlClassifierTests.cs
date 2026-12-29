using System.Text.Json;
using PullclipWindows.Core;
using PullclipWindows.Models;
using Xunit;

namespace PullclipWindows.Tests;

public class UrlClassifierTests
{
    private static string Mk(string host, string path) => "https://" + host + path;

    [Fact]
    public void ExtractUrl_HandlesChineseShareText()
    {
        var bili = Mk("b23" + ".tv", "/abc123");
        Assert.Equal(bili, UrlClassifier.ExtractUrl("【测试视频】 " + bili + "哔哩哔哩"));
        Assert.Null(UrlClassifier.ExtractUrl("no url here"));
    }

    [Fact]
    public void ClassifySite_MatchesSupportedPlatforms()
    {
        Assert.Equal(SiteKind.YouTube, UrlClassifier.ClassifySite(Mk("www.youtube" + ".com", "/watch?v=1")));
        Assert.Equal(SiteKind.X, UrlClassifier.ClassifySite(Mk("x" + ".com", "/u/status/1")));
        Assert.Equal(SiteKind.Bilibili, UrlClassifier.ClassifySite(Mk("b23" + ".tv", "/xyz")));
        Assert.Equal(SiteKind.Telegram, UrlClassifier.ClassifySite(Mk("t" + ".me", "/channel/10")));
        Assert.Equal(SiteKind.Other, UrlClassifier.ClassifySite(Mk("example" + ".com", "/clip.mp4")));
    }

    [Fact]
    public void IsDirectGifUrl_DetectsGifPath()
    {
        Assert.True(UrlClassifier.IsDirectGifUrl(Mk("cdn.example" + ".com", "/anim.gif?q=1")));
        Assert.False(UrlClassifier.IsDirectGifUrl(Mk("cdn.example" + ".com", "/video.mp4")));
    }

    [Fact]
    public void ClampRange_ClampsAndValidates()
    {
        var (s, e) = UrlClassifier.ClampRange(-3, 90, 45);
        Assert.Equal(0, s);
        Assert.Equal(45, e);

        Assert.Throws<ArgumentException>(() => UrlClassifier.ClampRange(10, 5, 45));
        Assert.Throws<ArgumentException>(() => UrlClassifier.ClampRange(45, null, 45));
    }

    [Fact]
    public void GifCommand_IncludesTrimAndPaletteFilters()
    {
        var cmd = UrlClassifier.GifCommand("ffmpeg", "in.mp4", "out.gif", fps: 15, size: 480, start: 1.5, end: 6.5);
        Assert.Contains("-ss", cmd);
        Assert.Contains("1.5", cmd);
        Assert.Contains("-t", cmd);
        Assert.Contains("5", cmd);
        Assert.Contains("out.gif", cmd);
    }

    [Fact]
    public void SummarizeYtDlpInfo_DetectsXNativeGif()
    {
        var json = $$"""
        {
          "id": "99",
          "title": "Loop",
          "extractor_key": "Twitter",
          "duration": 3.5,
          "width": 640,
          "height": 480,
          "formats": [
            { "url": "{{Mk("video.twimg" + ".com", "/tweet_video/abc.mp4")}}", "vcodec": "avc1", "acodec": "none", "ext": "mp4", "width": 640, "height": 480 }
          ]
        }
        """;
        using var doc = JsonDocument.Parse(json);
        var item = UrlClassifier.SummarizeYtDlpInfo(doc.RootElement, SiteKind.X);
        Assert.True(item.NativeGif);
        Assert.Equal(GifKind.X, item.GifKind);
        Assert.True(item.GifOk);
    }

    [Fact]
    public void AvailableQualities_FiltersBySiteAndHeights()
    {
        var yt4k = new MediaItem("1", "4K Clip", Heights: [2160, 1080, 720, 480]);
        Assert.Equal(
            [VideoQuality.Best, VideoQuality.P1080, VideoQuality.P720, VideoQuality.P480],
            UrlClassifier.AvailableQualities(yt4k, SiteKind.YouTube));

        var yt1080 = new MediaItem("2", "HD Clip", Heights: [1080, 720]);
        Assert.Equal(
            [VideoQuality.Best, VideoQuality.P720, VideoQuality.P480],
            UrlClassifier.AvailableQualities(yt1080, SiteKind.YouTube));

        var yt480 = new MediaItem("2b", "SD Clip", Heights: [480]);
        Assert.Equal(
            [VideoQuality.Best],
            UrlClassifier.AvailableQualities(yt480, SiteKind.YouTube));

        var tg = new MediaItem("3", "TG Clip", Heights: [1080, 720]);
        Assert.Equal(
            [VideoQuality.Best],
            UrlClassifier.AvailableQualities(tg, SiteKind.Telegram));
    }

    [Fact]
    public void FormatSpeed_FormatsKilobytesAndMegabytes()
    {
        Assert.Equal("", UrlClassifier.FormatSpeed(null));
        Assert.Equal("", UrlClassifier.FormatSpeed(0));
        Assert.Equal("512 KB/s", UrlClassifier.FormatSpeed(512_000));
        Assert.Equal("2.5 MB/s", UrlClassifier.FormatSpeed(2_500_000));
    }
}
