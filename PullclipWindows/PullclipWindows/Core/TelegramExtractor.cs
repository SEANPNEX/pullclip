using System.Globalization;
using System.Net;
using System.Text.RegularExpressions;
using PullclipWindows.Models;

namespace PullclipWindows.Core;

public sealed record ParsedTelegramUrl(
    string Channel,
    string MsgId,
    string CanonicalUrl,
    string EmbedUrl,
    bool Single
);

public static partial class TelegramExtractor
{
    private static readonly HashSet<string> TelegramHosts = new(StringComparer.OrdinalIgnoreCase)
    {
        "t.me", "telegram.me", "telegram.dog"
    };

    [GeneratedRegex(@"^[A-Za-z][A-Za-z0-9_]{2,}$", RegexOptions.Compiled)]
    private static partial Regex UserRegex();

    public static bool IsTelegramHost(string? host)
    {
        var h = (host ?? "").ToLowerInvariant().Split(':')[0];
        foreach (var prefix in new[] { "www.", "m.", "mobile." })
        {
            if (h.StartsWith(prefix, StringComparison.Ordinal))
                h = h[prefix.Length..];
        }
        return TelegramHosts.Contains(h);
    }

    public static ParsedTelegramUrl ParseTelegramUrl(string raw)
    {
        if (!Uri.TryCreate((raw ?? "").Trim(), UriKind.Absolute, out var uri)
            || uri.Scheme is not ("http" or "https")
            || !IsTelegramHost(uri.Host))
        {
            throw new ArgumentException("Not a Telegram link.");
        }

        var segs = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        if (segs.Count == 0)
            throw new ArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.");

        var head = segs[0].ToLowerInvariant();
        if (head == "c" || segs[0].StartsWith('+') || head is "joinchat" or "addlist")
            throw new ArgumentException("Private Telegram chats and invite links aren't supported — only public channel/group post links work.");

        if (segs.Count >= 2 && head == "s")
            segs.RemoveAt(0);

        if (segs.Count == 1)
        {
            if (UserRegex().IsMatch(segs[0]))
                throw new ArgumentException("That's a Telegram channel link — copy a link to a specific post (e.g. t.me/channel/123).");
            throw new ArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.");
        }

        var channel = segs[0];
        if (!UserRegex().IsMatch(channel))
            throw new ArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.");

        string msgId;
        if (segs.Count == 2 && segs[1].All(char.IsAsciiDigit))
            msgId = segs[1];
        else if (segs.Count == 3 && segs[1].All(char.IsAsciiDigit) && segs[2].All(char.IsAsciiDigit))
            msgId = segs[2];
        else
            throw new ArgumentException("Unsupported Telegram link — copy a link to a public channel or group post.");

        var single = uri.Query.TrimStart('?')
            .Split('&', StringSplitOptions.RemoveEmptyEntries)
            .Any(p => p.Split('=')[0].Equals("single", StringComparison.OrdinalIgnoreCase));

        var baseUrl = "https://" + $"t.me/{channel}/{msgId}";
        return new ParsedTelegramUrl(
            Channel: channel,
            MsgId: msgId,
            CanonicalUrl: baseUrl + (single ? "?single" : ""),
            EmbedUrl: baseUrl + "?embed=1",
            Single: single
        );
    }

    public static IReadOnlyList<MediaItem> ParseTelegramEmbed(string html, string channel, string msgId, bool single = false)
    {
        var stripped = Regex.Replace(
            html ?? "",
            @"<a\b[^>]*class=""[^""]*\btgme_widget_message_reply\b[^""]*""[^>]*>[\s\S]*?</a>",
            "",
            RegexOptions.IgnoreCase
        );

        var owner = ExtractClassText(stripped, "tgme_widget_message_owner_name");
        var author = ExtractClassText(stripped, "tgme_widget_message_author");
        var channelName = !string.IsNullOrEmpty(owner) ? owner : (!string.IsNullOrEmpty(author) ? author : $"@{channel}");
        var caption = ExtractClassText(stripped, "tgme_widget_message_text");
        var errorText = ExtractClassText(html ?? "", "tgme_widget_message_error");

        var items = new List<MediaItem>();
        var playerMatches = Regex.Matches(
            html ?? "",
            @"<(a|div)\b([^>]*class=""[^""]*\btgme_widget_message_(video|roundvideo|voice)_player\b[^""]*""[^>]*)>([\s\S]*?)</\1>",
            RegexOptions.IgnoreCase
        );

        foreach (Match m in playerMatches)
        {
            var attrs = m.Groups[2].Value;
            var kind = m.Groups[3].Value.ToLowerInvariant();
            var inner = m.Groups[4].Value;

            var href = ExtractAttr(attrs, "href");
            var itemId = ItemIdFromHref(href, msgId);
            var title = string.IsNullOrEmpty(caption) ? $"{channelName} {itemId}" : caption;
            var duration = ParseDuration(ExtractTimeDuration(inner));
            var thumb = ExtractThumb(inner);

            if (kind == "video")
            {
                var videoTag = PickMainVideoTag(inner);
                var src = videoTag is not null ? ExtractAttr(videoTag, "src") : null;
                if (string.IsNullOrEmpty(src)) continue;
                var isGif = HasBoolAttr(videoTag!, "autoplay")
                    && HasBoolAttr(videoTag!, "loop")
                    && !duration.HasValue
                    && !inner.Contains("message_video_play", StringComparison.Ordinal);
                var (heights, vertical) = ExtractDimensions(inner);
                items.Add(new MediaItem(
                    Id: itemId,
                    Title: title,
                    Uploader: channelName,
                    Duration: duration,
                    Thumbnail: thumb,
                    Heights: heights,
                    Vertical: vertical,
                    GifOk: true,
                    NativeGif: isGif,
                    GifKind: isGif ? GifKind.Telegram : null,
                    AudioOnly: false,
                    MediaUrl: WebUtility.HtmlDecode(src),
                    MediaExt: "mp4"
                ));
            }
            else if (kind == "roundvideo")
            {
                var videoTag = PickMainVideoTag(inner);
                var src = videoTag is not null ? ExtractAttr(videoTag, "src") : null;
                if (string.IsNullOrEmpty(src)) continue;
                items.Add(new MediaItem(
                    Id: itemId, Title: title, Uploader: channelName, Duration: duration, Thumbnail: thumb,
                    GifOk: true, MediaUrl: WebUtility.HtmlDecode(src), MediaExt: "mp4"
                ));
            }
            else if (kind == "voice")
            {
                var src = ExtractAudioSrc(inner);
                if (string.IsNullOrEmpty(src)) continue;
                items.Add(new MediaItem(
                    Id: itemId, Title: title, Uploader: channelName, Duration: duration,
                    GifOk: false, AudioOnly: true, MediaUrl: WebUtility.HtmlDecode(src), MediaExt: "ogg"
                ));
            }
        }

        if (single && items.Count > 1)
        {
            var matched = items.Where(it => it.Id == msgId).ToList();
            if (matched.Count > 0) items = matched;
        }

        if (items.Count == 0)
        {
            if (!string.IsNullOrEmpty(errorText))
                throw new InvalidOperationException("Telegram post not found or belongs to a private channel.");
            if ((html ?? "").Contains("media is too big", StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("This Telegram video is too big for web preview (Telegram limits web embeds to ~20 MB).");
            throw new InvalidOperationException("No video, GIF, or audio found in that Telegram post.");
        }

        return items;
    }

    public static async Task<(ParsedTelegramUrl Parsed, IReadOnlyList<MediaItem> Items)> FetchTelegramPostAsync(
        HttpClient http, string url, CancellationToken ct = default)
    {
        var parsed = ParseTelegramUrl(url);
        using var req = new HttpRequestMessage(HttpMethod.Get, parsed.EmbedUrl);
        req.Headers.UserAgent.ParseAdd(UrlClassifier.HttpUserAgent);
        using var resp = await http.SendAsync(req, ct);
        resp.EnsureSuccessStatusCode();
        var html = await resp.Content.ReadAsStringAsync(ct);
        var items = ParseTelegramEmbed(html, parsed.Channel, parsed.MsgId, parsed.Single);
        return (parsed, items);
    }

    private static string ExtractClassText(string html, string className)
    {
        var m = Regex.Match(
            html,
            $@"<([a-z0-9]+)\b[^>]*class=""[^""]*\b{Regex.Escape(className)}\b[^""]*""[^>]*>([\s\S]*?)</\1>",
            RegexOptions.IgnoreCase
        );
        if (!m.Success) return "";
        var raw = Regex.Replace(m.Groups[2].Value, @"<br\s*/?>", " ", RegexOptions.IgnoreCase);
        raw = Regex.Replace(raw, @"<[^>]+>", "");
        raw = WebUtility.HtmlDecode(raw);
        return Regex.Replace(raw, @"\s+", " ").Trim();
    }

    private static string? ExtractAttr(string tag, string name)
    {
        var m = Regex.Match(tag, $@"\b{Regex.Escape(name)}\s*=\s*(?:""([^""]*)""|'([^']*)'|([^\s>]+))", RegexOptions.IgnoreCase);
        if (!m.Success) return null;
        for (var i = 1; i <= 3; i++)
            if (m.Groups[i].Success) return m.Groups[i].Value;
        return null;
    }

    private static bool HasBoolAttr(string tag, string name)
        => Regex.IsMatch(tag, $@"(?:^|\s){Regex.Escape(name)}(?:=|\s|/|>|$)", RegexOptions.IgnoreCase);

    private static string? PickMainVideoTag(string inner)
    {
        var tags = Regex.Matches(inner, @"<video\b[^>]*>", RegexOptions.IgnoreCase)
            .Select(m => m.Value)
            .Where(t => ExtractAttr(t, "src") is not null)
            .ToList();
        if (tags.Count == 0)
        {
            var srcM = Regex.Match(inner, @"<source\b[^>]*src=""([^""]+)""[^>]*>", RegexOptions.IgnoreCase);
            return srcM.Success ? $"<video src=\"{srcM.Groups[1].Value}\">" : null;
        }
        return tags.FirstOrDefault(t =>
        {
            var cls = (ExtractAttr(t, "class") ?? "").Split(' ');
            return !cls.Contains("blured") && !cls.Contains("js-message_video_blured");
        }) ?? tags[^1];
    }

    private static string? ExtractAudioSrc(string inner)
    {
        var m = Regex.Match(inner, @"<(?:audio|source)\b[^>]*src=""([^""]+)""[^>]*>", RegexOptions.IgnoreCase);
        return m.Success ? m.Groups[1].Value : null;
    }

    private static string ExtractTimeDuration(string inner)
    {
        var m = Regex.Match(inner, @"<time\b[^>]*class=""[^""]*duration[^""]*""[^>]*>([^<]+)</time>", RegexOptions.IgnoreCase);
        return m.Success ? m.Groups[1].Value.Trim() : "";
    }

    private static double? ParseDuration(string text)
    {
        var parts = text.Split(':', StringSplitOptions.RemoveEmptyEntries).Select(p => p.Trim()).ToArray();
        if (parts.Length is 0 or > 3 || !parts.All(p => p.All(char.IsAsciiDigit))) return null;
        var secs = 0;
        foreach (var p in parts) secs = secs * 60 + int.Parse(p, CultureInfo.InvariantCulture);
        return secs;
    }

    private static string? ExtractThumb(string inner)
    {
        var m = Regex.Match(inner, @"background-image\s*:\s*url\((['""]?)(https?://[^)'""]+)\1\)", RegexOptions.IgnoreCase);
        if (!m.Success) return null;
        var u = WebUtility.HtmlDecode(m.Groups[2].Value);
        return u.StartsWith("http://", StringComparison.Ordinal) ? "https://" + u[7..] : u;
    }

    private static (IReadOnlyList<int> Heights, bool Vertical) ExtractDimensions(string inner)
    {
        var wm = Regex.Match(inner, @"width\s*:\s*(\d+)px", RegexOptions.IgnoreCase);
        var pm = Regex.Match(inner, @"padding-top\s*:\s*([\d.]+)%", RegexOptions.IgnoreCase);
        if (!wm.Success || !pm.Success) return (Array.Empty<int>(), false);
        var width = int.Parse(wm.Groups[1].Value, CultureInfo.InvariantCulture);
        var pad = double.Parse(pm.Groups[1].Value, CultureInfo.InvariantCulture);
        var height = (int)Math.Round(width * pad / 100.0);
        if (width <= 0 || height <= 0) return (Array.Empty<int>(), false);
        return ([Math.Min(width, height)], height > width);
    }

    private static string ItemIdFromHref(string? href, string fallback)
    {
        if (Uri.TryCreate(href, UriKind.Absolute, out var u))
        {
            var segs = u.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (segs.Length > 0 && segs[^1].All(char.IsAsciiDigit)) return segs[^1];
        }
        return fallback;
    }
}
