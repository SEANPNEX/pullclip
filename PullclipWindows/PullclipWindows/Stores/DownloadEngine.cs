using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using PullclipWindows.Core;
using PullclipWindows.Models;

namespace PullclipWindows.Stores;

public sealed class DownloadEngine : IDisposable
{
    private readonly HttpClient _http;
    private readonly SemaphoreSlim _slots;
    private readonly ConcurrentDictionary<string, DownloadJob> _jobs = new();
    private readonly ConcurrentDictionary<string, DownloadRequest> _requests = new();
    private readonly ConcurrentDictionary<string, CancellationTokenSource> _ctsMap = new();
    private readonly object _fileLock = new();

    public EngineStatus Status { get; } = new();
    public event Action? JobsChanged;

    public DownloadEngine(int maxParallel = 2, HttpClient? httpClient = null)
    {
        _slots = new SemaphoreSlim(maxParallel, maxParallel);
        _http = httpClient ?? new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        Directory.CreateDirectory(Status.OutputDir);
        RefreshTools();
    }

    public void RefreshTools()
    {
        Status.FfmpegPath = ToolLocator.FindTool("ffmpeg");
        Status.HasFfmpeg = Status.FfmpegPath is not null;
        Status.YtDlpPath = ToolLocator.FindTool("yt-dlp");
        Status.HasYtDlp = Status.YtDlpPath is not null;
        var js = ToolLocator.DetectJsRuntime();
        Status.JsRuntimeName = js?.Name;
        Status.JsRuntimePath = js?.Path;
    }

    public IReadOnlyList<DownloadJob> ListJobs()
        => _jobs.Values.OrderByDescending(j => j.CreatedAt).ToList();

    public async Task<ProbeResult> ProbeAsync(string text, string? cookiesBrowser = null, CancellationToken ct = default)
    {
        var url = UrlClassifier.ExtractUrl(text)
            ?? throw new ArgumentException("That doesn't look like a link.");
        var site = UrlClassifier.ClassifySite(url);

        if (site == SiteKind.Telegram)
        {
            var (parsed, items) = await TelegramExtractor.FetchTelegramPostAsync(_http, url, ct);
            return new ProbeResult(parsed.CanonicalUrl, SiteKind.Telegram, items);
        }

        if (UrlClassifier.IsDirectGifUrl(url))
        {
            var name = Path.GetFileNameWithoutExtension(Uri.UnescapeDataString(new Uri(url).AbsolutePath));
            var item = new MediaItem(
                Id: Guid.NewGuid().ToString("N")[..10],
                Title: string.IsNullOrWhiteSpace(name) ? "GIF" : name,
                Thumbnail: url,
                GifOk: true,
                NativeGif: true,
                GifKind: GifKind.File
            );
            return new ProbeResult(url, site, [item]);
        }

        if (string.IsNullOrEmpty(Status.YtDlpPath))
            throw new InvalidOperationException("yt-dlp not found. Place yt-dlp.exe in bin/ or add it to PATH.");

        var args = new List<string>
        {
            "--dump-single-json", "--no-warnings", "--no-playlist", "--playlist-end", "10", "--socket-timeout", "20"
        };
        if (Status.JsRuntimeName is not null && Status.JsRuntimePath is not null)
        {
            args.Add("--js-runtimes");
            args.Add($"{Status.JsRuntimeName}:{Status.JsRuntimePath}");
        }
        if (!string.IsNullOrWhiteSpace(cookiesBrowser))
        {
            args.Add("--cookies-from-browser");
            args.Add(cookiesBrowser);
        }
        args.Add(url);

        var (code, stdout, stderr) = await RunProcessCaptureAsync(Status.YtDlpPath, args, ct);
        if (code != 0 || string.IsNullOrWhiteSpace(stdout))
            throw new InvalidOperationException(UrlClassifier.CleanError(string.IsNullOrWhiteSpace(stderr) ? "Failed to fetch link." : stderr));

        using var doc = JsonDocument.Parse(stdout);
        var root = doc.RootElement;
        var itemsList = new List<MediaItem>();
        if (root.TryGetProperty("_type", out var t) && t.GetString() == "playlist"
            && root.TryGetProperty("entries", out var entries) && entries.ValueKind == JsonValueKind.Array)
        {
            foreach (var entry in entries.EnumerateArray())
            {
                if (entry.ValueKind == JsonValueKind.Object)
                    itemsList.Add(UrlClassifier.SummarizeYtDlpInfo(entry, site));
            }
        }
        else
        {
            itemsList.Add(UrlClassifier.SummarizeYtDlpInfo(root, site));
        }

        if (itemsList.Count == 0)
            throw new InvalidOperationException("No video found at that link.");
        return new ProbeResult(url, site, itemsList);
    }

    public DownloadJob Enqueue(DownloadRequest req)
    {
        var isDirectGif = req.Mode == DownloadMode.Gif && (req.IsDirectGif || UrlClassifier.IsDirectGifUrl(req.Url));
        if (req.Mode == DownloadMode.Gif && !isDirectGif && !Status.HasFfmpeg)
            throw new InvalidOperationException("GIF conversion needs ffmpeg installed.");

        var (start, end) = req.Mode == DownloadMode.Gif && !isDirectGif
            ? UrlClassifier.ClampRange(req.Start, req.End, req.Duration)
            : (null, null);

        var job = new DownloadJob
        {
            Id = Guid.NewGuid().ToString("N")[..10],
            Url = req.Url,
            Site = req.Site,
            Title = string.IsNullOrWhiteSpace(req.Title) ? req.Url : req.Title,
            Thumbnail = req.Thumbnail,
            Mode = req.Mode,
            Quality = req.Quality,
            ItemIndex = Math.Max(0, req.ItemIndex),
            Fps = UrlClassifier.GifFps.Contains(req.Fps) ? req.Fps : 15,
            Width = UrlClassifier.GifWidths.Contains(req.Width) ? req.Width : 480,
            Start = start,
            End = end,
            Duration = req.Duration,
            IsDirectGif = isDirectGif
        };

        var cts = new CancellationTokenSource();
        _jobs[job.Id] = job;
        _requests[job.Id] = req;
        _ctsMap[job.Id] = cts;
        JobsChanged?.Invoke();

        _ = Task.Run(() => RunJobAsync(job, req, cts.Token));
        return job;
    }

    public DownloadJob? Retry(string jobId)
    {
        if (!_jobs.TryGetValue(jobId, out var old) || old.IsActive)
            return null;
        if (!_requests.TryGetValue(jobId, out var req))
            return null;

        _jobs.TryRemove(jobId, out _);
        _requests.TryRemove(jobId, out _);
        return Enqueue(req);
    }

    public void Cancel(string jobId)
    {
        if (_ctsMap.TryGetValue(jobId, out var cts))
            cts.Cancel();
    }

    public void Remove(string jobId)
    {
        if (_jobs.TryGetValue(jobId, out var job) && !job.IsActive)
        {
            _jobs.TryRemove(jobId, out _);
            _requests.TryRemove(jobId, out _);
            JobsChanged?.Invoke();
        }
    }

    public void ClearFinished()
    {
        foreach (var kv in _jobs.Where(kv => !kv.Value.IsActive).ToList())
        {
            _jobs.TryRemove(kv.Key, out _);
            _requests.TryRemove(kv.Key, out _);
        }
        JobsChanged?.Invoke();
    }

    private async Task RunJobAsync(DownloadJob job, DownloadRequest req, CancellationToken ct)
    {
        await _slots.WaitAsync(ct).ConfigureAwait(false);
        var partDir = Path.Combine(Status.OutputDir, $".partial-{job.Id}");
        try
        {
            ct.ThrowIfCancellationRequested();
            Directory.CreateDirectory(Status.OutputDir);
            Directory.CreateDirectory(partDir);

            string finalPath;
            if (job.IsDirectGif)
            {
                finalPath = await DownloadDirectGifAsync(job, partDir, ct);
            }
            else if (job.Site == SiteKind.Telegram)
            {
                var raw = await DownloadTelegramAsync(job, partDir, ct);
                finalPath = job.Mode == DownloadMode.Gif ? await ConvertToGifAsync(job, raw, partDir, ct) : raw;
            }
            else
            {
                var raw = await DownloadWithYtDlpAsync(job, req, partDir, ct);
                finalPath = job.Mode == DownloadMode.Gif ? await ConvertToGifAsync(job, raw, partDir, ct) : raw;
            }

            job.Files = [Path.GetFileName(finalPath)];
            job.OutputPath = finalPath;
            job.FileSizeBytes = new FileInfo(finalPath).Length;
            job.Progress = 100;
            job.SpeedBytesPerSec = null;
            job.EtaSeconds = null;
            job.Status = JobStatus.Done;
        }
        catch (OperationCanceledException)
        {
            job.Status = JobStatus.Cancelled;
        }
        catch (Exception ex)
        {
            job.Status = ct.IsCancellationRequested ? JobStatus.Cancelled : JobStatus.Error;
            job.Error = UrlClassifier.CleanError(ex.Message);
        }
        finally
        {
            try { if (Directory.Exists(partDir)) Directory.Delete(partDir, true); } catch { }
            _ctsMap.TryRemove(job.Id, out _);
            _slots.Release();
            JobsChanged?.Invoke();
        }
    }

    private async Task<string> DownloadDirectGifAsync(DownloadJob job, string partDir, CancellationToken ct)
    {
        job.Status = JobStatus.Downloading;
        JobsChanged?.Invoke();
        var tmp = Path.Combine(partDir, "download.gif");
        using var req = new HttpRequestMessage(HttpMethod.Get, job.Url);
        req.Headers.UserAgent.ParseAdd(UrlClassifier.HttpUserAgent);
        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        resp.EnsureSuccessStatusCode();
        await using (var src = await resp.Content.ReadAsStreamAsync(ct))
        await using (var dst = File.Create(tmp))
        {
            await src.CopyToAsync(dst, ct);
        }
        var filename = UrlClassifier.SanitizeFilename(job.Title, ".gif", "animation");
        string finalPath;
        lock (_fileLock)
        {
            finalPath = UrlClassifier.UniquePath(Status.OutputDir, filename);
            File.Move(tmp, finalPath);
        }
        return finalPath;
    }

    private async Task<string> DownloadTelegramAsync(DownloadJob job, string partDir, CancellationToken ct)
    {
        job.Status = JobStatus.Starting;
        JobsChanged?.Invoke();
        var (parsed, items) = await TelegramExtractor.FetchTelegramPostAsync(_http, job.Url, ct);
        var item = items[Math.Clamp(job.ItemIndex, 0, items.Count - 1)];
        if (string.IsNullOrEmpty(item.MediaUrl))
            throw new InvalidOperationException("Missing Telegram media URL.");

        job.Title = item.Title;
        job.Duration = item.Duration;
        job.Status = JobStatus.Downloading;
        JobsChanged?.Invoke();

        var ext = item.MediaExt ?? "mp4";
        var partFile = Path.Combine(partDir, $"media.{ext}");
        using var req = new HttpRequestMessage(HttpMethod.Get, item.MediaUrl);
        req.Headers.UserAgent.ParseAdd(UrlClassifier.HttpUserAgent);
        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        resp.EnsureSuccessStatusCode();
        await using (var src = await resp.Content.ReadAsStreamAsync(ct))
        await using (var dst = File.Create(partFile))
        {
            await src.CopyToAsync(dst, ct);
        }

        var tag = $"[tg-{parsed.Channel}-{item.Id}]";
        var stem = string.IsNullOrWhiteSpace(item.Title) ? tag : $"{item.Title[..Math.Min(80, item.Title.Length)]} {tag}";
        var filename = UrlClassifier.SanitizeFilename(stem, "." + ext, tag, 160);
        if (job.Mode == DownloadMode.Gif)
        {
            var staged = Path.Combine(partDir, filename);
            if (!staged.Equals(partFile, StringComparison.OrdinalIgnoreCase))
                File.Move(partFile, staged, true);
            return staged;
        }
        lock (_fileLock)
        {
            var dest = UrlClassifier.UniquePath(Status.OutputDir, filename);
            File.Move(partFile, dest);
            return dest;
        }
    }

    private async Task<string> DownloadWithYtDlpAsync(DownloadJob job, DownloadRequest req, string partDir, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(Status.YtDlpPath))
            throw new InvalidOperationException("yt-dlp not found.");

        job.Status = JobStatus.Starting;
        JobsChanged?.Invoke();

        var opts = UrlClassifier.FormatOptions(job.Mode, job.Quality, Status.HasFfmpeg);
        var targetDir = job.Mode == DownloadMode.Gif ? partDir : Status.OutputDir;
        var args = new List<string>
        {
            "--no-warnings", "--no-playlist", "--playlist-items", (job.ItemIndex + 1).ToString(CultureInfo.InvariantCulture),
            "--windows-filenames", "--concurrent-fragments", "4", "--socket-timeout", "20", "--retries", "3",
            "--newline",
            "--progress-template", "download:PULLCLIP|%(progress._percent_str)s|%(progress.speed)s|%(progress.eta)s",
            "--print", "after_move:PULLCLIP_FILE|%(filepath)s",
            "-f", opts.Format,
            "-S", string.Join(",", opts.FormatSort),
            "-P", $"home:{targetDir}",
            "-P", $"temp:{partDir}",
            "-o", "%(title).80B [%(id)s].%(ext)s"
        };
        if (opts.MergeOutputFormat is not null)
        {
            args.Add("--merge-output-format");
            args.Add(opts.MergeOutputFormat);
        }
        if (job.Mode == DownloadMode.Audio && Status.HasFfmpeg)
            args.AddRange(["-x", "--audio-format", "m4a"]);
        if (Status.FfmpegPath is not null)
            args.AddRange(["--ffmpeg-location", Status.FfmpegPath]);
        if (Status.JsRuntimeName is not null && Status.JsRuntimePath is not null)
            args.AddRange(["--js-runtimes", $"{Status.JsRuntimeName}:{Status.JsRuntimePath}"]);
        if (!string.IsNullOrWhiteSpace(req.CookiesBrowser))
            args.AddRange(["--cookies-from-browser", req.CookiesBrowser]);
        args.Add(job.Url);

        string? resolvedFile = null;
        var (code, stderr) = await RunProcessStreamingAsync(Status.YtDlpPath, args, line =>
        {
            if (line.StartsWith("PULLCLIP|", StringComparison.Ordinal))
            {
                var parts = line.Split('|');
                if (parts.Length >= 4)
                {
                    job.Status = JobStatus.Downloading;
                    if (double.TryParse(parts[1].Replace("%", "").Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var pct))
                        job.Progress = Math.Clamp(pct, 0, 99);
                    if (double.TryParse(parts[2].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var spd))
                        job.SpeedBytesPerSec = spd;
                    if (double.TryParse(parts[3].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var eta))
                        job.EtaSeconds = (int)Math.Max(0, eta);
                    JobsChanged?.Invoke();
                }
            }
            else if (line.StartsWith("PULLCLIP_FILE|", StringComparison.Ordinal))
            {
                resolvedFile = line["PULLCLIP_FILE|".Length..].Trim();
            }
            else if (line.Contains("[Merger]", StringComparison.Ordinal) || line.Contains("[ExtractAudio]", StringComparison.Ordinal))
            {
                job.Status = JobStatus.Processing;
                JobsChanged?.Invoke();
            }
        }, ct);

        if (code != 0)
            throw new InvalidOperationException(string.IsNullOrWhiteSpace(stderr) ? $"yt-dlp exited with code {code}" : stderr);
        if (string.IsNullOrEmpty(resolvedFile) || !File.Exists(resolvedFile))
            throw new InvalidOperationException("Download finished but output file is missing.");
        return resolvedFile;
    }

    private async Task<string> ConvertToGifAsync(DownloadJob job, string src, string partDir, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(Status.FfmpegPath))
            throw new InvalidOperationException("GIF conversion needs ffmpeg installed.");

        job.Status = JobStatus.Converting;
        job.Progress = 0;
        JobsChanged?.Invoke();

        var tmpDst = Path.Combine(partDir, "out.gif");
        var cmd = UrlClassifier.GifCommand(Status.FfmpegPath, src, tmpDst, job.Fps, job.Width, job.Start, job.End);
        var start = job.Start ?? 0;
        var total = job.End.HasValue ? Math.Max(0.1, job.End.Value - start)
            : (job.Duration is > 0 ? Math.Max(0.1, job.Duration.Value - start) : 10.0);

        var (code, stderr) = await RunProcessStreamingAsync(cmd[0], cmd.Skip(1), line =>
        {
            if (line.StartsWith("out_time_us=", StringComparison.Ordinal)
                && double.TryParse(line["out_time_us=".Length..].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var us))
            {
                job.Progress = Math.Clamp((us / 1e6) / total * 100.0, 0, 99);
                JobsChanged?.Invoke();
            }
        }, ct);

        try { File.Delete(src); } catch { }
        if (code != 0 || !File.Exists(tmpDst))
            throw new InvalidOperationException("GIF conversion failed: " + stderr);

        var gifName = Path.GetFileNameWithoutExtension(src) + ".gif";
        lock (_fileLock)
        {
            var dest = UrlClassifier.UniquePath(Status.OutputDir, gifName);
            File.Move(tmpDst, dest);
            return dest;
        }
    }

    private static async Task<(int Code, string Stdout, string Stderr)> RunProcessCaptureAsync(
        string exe, IEnumerable<string> args, CancellationToken ct)
    {
        var psi = new ProcessStartInfo(exe)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        using var proc = Process.Start(psi) ?? throw new InvalidOperationException($"Failed to start {exe}");
        var outTask = proc.StandardOutput.ReadToEndAsync(ct);
        var errTask = proc.StandardError.ReadToEndAsync(ct);
        await proc.WaitForExitAsync(ct);
        return (proc.ExitCode, await outTask, await errTask);
    }

    private static async Task<(int Code, string Stderr)> RunProcessStreamingAsync(
        string exe, IEnumerable<string> args, Action<string> onLine, CancellationToken ct)
    {
        var psi = new ProcessStartInfo(exe)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        using var proc = Process.Start(psi) ?? throw new InvalidOperationException($"Failed to start {exe}");
        using var reg = ct.Register(() => { try { if (!proc.HasExited) proc.Kill(true); } catch { } });
        var errTask = proc.StandardError.ReadToEndAsync(CancellationToken.None);
        while (await proc.StandardOutput.ReadLineAsync(ct) is { } line)
        {
            onLine(line);
        }
        await proc.WaitForExitAsync(ct);
        return (proc.ExitCode, (await errTask).Trim());
    }

    public void Dispose()
    {
        foreach (var cts in _ctsMap.Values) cts.Cancel();
        _slots.Dispose();
        _http.Dispose();
    }
}
