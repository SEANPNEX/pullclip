using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using PullclipWindows.Models;

namespace PullclipWindows.Core;

public static partial class UrlClassifier
{
    public const double GifWarnSeconds = 30.0;
    public static readonly int[] GifWidths = [320, 480, 640];
    public static readonly int[] GifFps = [10, 15, 20];

    public const string HttpUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

    private static readonly HashSet<string> AudioOnlyExts = new(StringComparer.OrdinalIgnoreCase)
    {
        "m4a", "mp3", "aac", "opus", "ogg", "oga", "flac", "wav", "wma"
    };

    private static readonly HashSet<string> NonVideoExts = new(
        AudioOnlyExts.Concat(["mhtml", "jpg", "jpeg", "png", "webp", "vtt", "srt", "ass"]),
        StringComparer.OrdinalIgnoreCase
    );

    [GeneratedRegex(@"https?://[^\s<>""'\u0080-\uFFFF]+", RegexOptions.Compiled)]
    private static partial Regex UrlRegex();

    [GeneratedRegex(@"[<>:""/\\|?*\x00-\x1f]", RegexOptions.Compiled)]
    private static partial Regex InvalidFilenameRegex();

    [GeneratedRegex(@"\x1B\[[0-9;]*m", RegexOptions.Compiled)]
    private static partial Regex AnsiRegex();

    [GeneratedRegex(@"^\[[\w:]+\] [\w-]+: ", RegexOptions.Compiled)]
    private static partial Regex ExtractorPrefixRegex();

    public static string DefaultOutputDir()
    {
        var env = Environment.GetEnvironmentVariable("VDL_OUT");
        if (!string.IsNullOrWhiteSpace(env))
        {
            return Path.GetFullPath(env);
        }
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return Path.Combine(home, "Downloads", "Pullclip");
    }

    public static string? ExtractUrl(string? text)
    {
        if (string.IsNullOrEmpty(text)) return null;
        var m = UrlRegex().Match(text);
        if (!m.Success) return null;
        return m.Value.TrimEnd('.', ',', ';', ')', ']', '}');
    }

    public static SiteKind ClassifySite(string? url)
    {
        if (string.IsNullOrWhiteSpace(url)) return SiteKind.Other;
        var host = Regex.Replace(url.Trim(), @"^https?://", "", RegexOptions.IgnoreCase)
            .Split('/')[0]
            .Split(':')[0]
            .ToLowerInvariant();
        foreach (var prefix in new[] { "www.", "m.", "mobile." })
        {
            if (host.StartsWith(prefix, StringComparison.Ordinal))
                host = host[prefix.Length..];
        }

        if (host is "youtube.com" or "youtu.be" or "music.youtube.com" or "youtube-nocookie.com")
            return SiteKind.YouTube;
        if (host is "x.com" or "twitter.com" or "fixupx.com" or "fxtwitter.com" or "vxtwitter.com")
            return SiteKind.X;
        if (host is "bilibili.com" or "b23.tv" or "bilibili.tv" or "space.bilibili.com"
            || host.EndsWith(".bilibili.com", StringComparison.Ordinal))
            return SiteKind.Bilibili;
        if (TelegramExtractor.IsTelegramHost(host))
            return SiteKind.Telegram;
        return SiteKind.Other;
    }

    public static bool IsDirectGifUrl(string? url)
    {
        if (string.IsNullOrWhiteSpace(url)) return false;
        if (!Uri.TryCreate(url.Trim(), UriKind.Absolute, out var uri)) return false;
        if (uri.Scheme is not ("http" or "https") || string.IsNullOrEmpty(uri.Host)) return false;
        var path = Uri.UnescapeDataString(uri.AbsolutePath);
        return path.EndsWith(".gif", StringComparison.OrdinalIgnoreCase);
    }

    public static (double? Start, double? End) ClampRange(double? start, double? end, double? duration)
    {
        double? s = start is { } sv && double.IsFinite(sv) ? Math.Max(0.0, sv) : null;
        double? e = end is { } ev && double.IsFinite(ev) ? ev : null;
        double? dur = duration is { } dv && double.IsFinite(dv) && dv > 0 ? dv : null;

        if (e.HasValue && dur.HasValue)
            e = Math.Min(e.Value, dur.Value);

        if (s.HasValue && e.HasValue && e.Value <= s.Value)
            throw new ArgumentException("End time must be after start time.");
        if (!s.HasValue && e.HasValue && e.Value <= 0)
            throw new ArgumentException("End time must be after start time.");
        if (dur.HasValue && s.HasValue && s.Value >= dur.Value)
            throw new ArgumentException("Start time must be before video end.");

        return (s, e);
    }

    public static FormatSelection FormatOptions(DownloadMode mode, VideoQuality quality, bool hasFfmpeg)
    {
        int? height = quality switch
        {
            VideoQuality.P1080 => 1080,
            VideoQuality.P720 => 720,
            VideoQuality.P480 => 480,
            _ => null
        };
        var res = height.HasValue ? new[] { $"res:{height.Value}" } : new[] { "res" };

        return mode switch
        {
            DownloadMode.Audio => new FormatSelection("ba[ext=m4a]/ba/b", ["acodec:m4a"], null),
            DownloadMode.Gif => new FormatSelection("bv*/b", ["vcodec:h264", "res:720"], null),
            DownloadMode.Video when !hasFfmpeg => new FormatSelection("b", [.. res, "vcodec:h264"], null),
            DownloadMode.Video when !height.HasValue => new FormatSelection("bv*+ba/b", [.. res, "acodec:m4a"], "mp4"),
            _ => new FormatSelection("bv*+ba/b", [.. res, "vcodec:h264", "acodec:m4a"], "mp4")
        };
    }

    public static IReadOnlyList<string> GifCommand(
        string ffmpeg,
        string src,
        string dst,
        int fps = 15,
        int size = 480,
        double? start = null,
        double? end = null)
    {
        var scale = $"scale=w='min({size},iw)':h='min({size},ih)':force_original_aspect_ratio=decrease:flags=lanczos";
        var vf = $"fps={fps},{scale},split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle";
        var cmd = new List<string> { ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y" };

        if (start is { } s && double.IsFinite(s) && s > 0)
        {
            cmd.Add("-ss");
            cmd.Add(FormatSecondsParam(s));
        }
        if (end is { } e && double.IsFinite(e))
        {
            var baseSec = start is { } sv && double.IsFinite(sv) && sv > 0 ? sv : 0.0;
            var span = e - baseSec;
            if (span <= 0)
                throw new ArgumentException("End time must be after start time.");
            cmd.Add("-t");
            cmd.Add(FormatSecondsParam(span));
        }

        cmd.AddRange(["-i", src, "-vf", vf, "-loop", "0", "-progress", "pipe:1", dst]);
        return cmd;
    }

    public static string FormatSecondsParam(double value)
    {
        var str = value.ToString("0.###", CultureInfo.InvariantCulture);
        return string.IsNullOrEmpty(str) ? "0" : str;
    }

    public static MediaItem SummarizeYtDlpInfo(JsonElement info, SiteKind? site = null)
    {
        var heights = new HashSet<int>();
        var hasVideo = false;
        var hasAudio = false;
        var hasTweetVideo = false;

        if (info.TryGetProperty("formats", out var formats) && formats.ValueKind == JsonValueKind.Array)
        {
            foreach (var f in formats.EnumerateArray())
            {
                var vcodec = GetString(f, "vcodec");
                var acodec = GetString(f, "acodec");
                var ext = (GetString(f, "ext") ?? "").ToLowerInvariant();
                var url = GetString(f, "url") ?? "";
                if (url.Contains("/tweet_video/", StringComparison.Ordinal))
                    hasTweetVideo = true;

                var h = GetInt(f, "height");
                if (h is > 0 && vcodec != "none")
                {
                    var w = GetInt(f, "width") ?? h.Value;
                    heights.Add(Math.Min(h.Value, w > 0 ? w : h.Value));
                }
                if (vcodec != "none" && !NonVideoExts.Contains(ext))
                    hasVideo = true;
                if ((acodec is not null and not "none") || (vcodec == "none" && acodec != "none"))
                    hasAudio = true;
            }
        }
        else if (GetString(info, "url") is not null && GetString(info, "vcodec") != "none")
        {
            var ext = (GetString(info, "ext") ?? "").ToLowerInvariant();
            if (!NonVideoExts.Contains(ext))
                hasVideo = true;
        }

        var extKey = (GetString(info, "extractor_key") ?? GetString(info, "extractor") ?? "").ToLowerInvariant();
        var isX = site == SiteKind.X
            || extKey == "twitter"
            || extKey.StartsWith("twitter:", StringComparison.Ordinal)
            || ClassifySite(GetString(info, "webpage_url")) == SiteKind.X;

        var isXGif = hasVideo && (hasTweetVideo || (isX && !hasAudio));
        var isLive = info.TryGetProperty("is_live", out var liveEl) && liveEl.ValueKind == JsonValueKind.True;
        var gifOk = (hasVideo && !isLive) || isXGif;

        var thumb = GetString(info, "thumbnail");
        if (string.IsNullOrEmpty(thumb) && info.TryGetProperty("thumbnails", out var thumbs) && thumbs.ValueKind == JsonValueKind.Array)
        {
            foreach (var t in thumbs.EnumerateArray())
            {
                var u = GetString(t, "url");
                if (!string.IsNullOrEmpty(u)) thumb = u;
            }
        }
        if (thumb is not null && thumb.StartsWith("http://", StringComparison.Ordinal))
            thumb = "https://" + thumb[7..];

        var width = GetDouble(info, "width") ?? 0;
        var height = GetDouble(info, "height") ?? 0;
        var duration = GetDouble(info, "duration");
        var id = GetString(info, "id") ?? Guid.NewGuid().ToString("N")[..10];
        var title = GetString(info, "title");
        if (string.IsNullOrWhiteSpace(title)) title = id;
        var uploader = GetString(info, "uploader") ?? GetString(info, "channel") ?? "";

        return new MediaItem(
            Id: id,
            Title: title,
            Uploader: uploader,
            Duration: duration,
            Thumbnail: thumb,
            Heights: heights.OrderByDescending(x => x).ToList(),
            Vertical: width > 0 && height > 0 && height > width,
            GifOk: gifOk,
            NativeGif: isXGif,
            GifKind: isXGif ? GifKind.X : null,
            AudioOnly: !hasVideo && hasAudio
        );
    }

    public static IReadOnlyList<VideoQuality> AvailableQualities(MediaItem item, SiteKind site)
    {
        if (site == SiteKind.Telegram) return [VideoQuality.Best];
        var result = new List<VideoQuality> { VideoQuality.Best };
        var heights = item.SafeHeights;
        int? top = heights.Count > 0 ? heights[0] : null;
        var candidates = new (VideoQuality Quality, int Height)[]
        {
            (VideoQuality.P1080, 1080),
            (VideoQuality.P720, 720),
            (VideoQuality.P480, 480)
        };
        foreach (var (quality, height) in candidates)
        {
            if (heights.Any(h => h >= height) && top != height)
                result.Add(quality);
        }
        return result;
    }

    public static string SanitizeFilename(string raw, string ext = ".gif", string defaultName = "animation", int maxLen = 120)
    {
        var normalizedExt = ext.StartsWith('.') ? ext : "." + ext;
        var cleaned = InvalidFilenameRegex().Replace((raw ?? "").Trim(), "_").Trim(' ', '.');
        var baseName = Path.GetFileName(cleaned);
        string stem;
        if (baseName.EndsWith(normalizedExt, StringComparison.OrdinalIgnoreCase))
            stem = baseName[..^normalizedExt.Length];
        else if (normalizedExt.Equals(".gif", StringComparison.OrdinalIgnoreCase))
            stem = Path.GetFileNameWithoutExtension(baseName);
        else
            stem = baseName;

        stem = stem.Trim(' ', '.');
        if (string.IsNullOrEmpty(stem) || stem is "." or "..")
            stem = defaultName;
        if (stem.Length > maxLen)
            stem = stem[..maxLen].TrimEnd(' ', '.');
        return stem + normalizedExt;
    }

    public static string UniquePath(string folder, string filename)
    {
        var stem = Path.GetFileNameWithoutExtension(filename);
        var ext = Path.GetExtension(filename);
        var candidate = Path.Combine(folder, filename);
        var n = 1;
        while (File.Exists(candidate))
        {
            candidate = Path.Combine(folder, $"{stem} ({n}){ext}");
            n++;
        }
        return candidate;
    }

    public static string CleanError(string raw)
    {
        var msg = AnsiRegex().Replace(raw ?? "", "");
        if (msg.StartsWith("ERROR: ", StringComparison.Ordinal))
            msg = msg["ERROR: ".Length..];
        msg = msg.Trim();
        msg = ExtractorPrefixRegex().Replace(msg, "");
        if (msg.Contains("Sign in to confirm", StringComparison.Ordinal)
            || msg.Contains("login", StringComparison.OrdinalIgnoreCase)
            || msg.Contains("NSFW", StringComparison.Ordinal))
        {
            msg += " — try enabling \"Use browser cookies\" in settings.";
        }
        return msg.Length > 400 ? msg[..400] : msg;
    }

    public static string FormatDuration(double? seconds)
    {
        if (seconds is not { } s || !double.IsFinite(s) || s < 0) return "";
        var total = (int)Math.Round(s);
        var h = total / 3600;
        var m = (total % 3600) / 60;
        var sec = total % 60;
        return h > 0 ? $"{h}:{m:D2}:{sec:D2}" : $"{m}:{sec:D2}";
    }

    public static string FormatSize(long? bytes)
    {
        if (bytes is not { } b || b <= 0) return "";
        if (b > 1_000_000_000) return $"{(b / 1e9).ToString("F2", CultureInfo.InvariantCulture)} GB";
        if (b > 1_000_000) return $"{(b / 1e6).ToString("F1", CultureInfo.InvariantCulture)} MB";
        return $"{Math.Max(1, (int)Math.Round(b / 1e3))} KB";
    }

    public static string FormatSpeed(double? bytesPerSec)
    {
        if (bytesPerSec is not { } b || !double.IsFinite(b) || b <= 0) return "";
        if (b >= 1_000_000) return $"{(b / 1e6).ToString("F1", CultureInfo.InvariantCulture)} MB/s";
        return $"{Math.Max(1, (int)Math.Round(b / 1e3))} KB/s";
    }

    private static string? GetString(JsonElement el, string prop)
        => el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static int? GetInt(JsonElement el, string prop)
        => el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var n) ? n : null;

    private static double? GetDouble(JsonElement el, string prop)
        => el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) ? d : null;
}
