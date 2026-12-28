using System.Diagnostics;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace PullclipWindows.Core;

public readonly record struct AppVersion(int Major, int Minor, int Patch) : IComparable<AppVersion>
{
    public int CompareTo(AppVersion other)
    {
        int c = Major.CompareTo(other.Major);
        if (c != 0) return c;
        c = Minor.CompareTo(other.Minor);
        if (c != 0) return c;
        return Patch.CompareTo(other.Patch);
    }

    public static bool operator <(AppVersion a, AppVersion b) => a.CompareTo(b) < 0;
    public static bool operator >(AppVersion a, AppVersion b) => a.CompareTo(b) > 0;
    public static bool operator <=(AppVersion a, AppVersion b) => a.CompareTo(b) <= 0;
    public static bool operator >=(AppVersion a, AppVersion b) => a.CompareTo(b) >= 0;

    public override string ToString() => $"{Major}.{Minor}.{Patch}";

    public static bool TryParse(string? raw, out AppVersion version)
    {
        version = default;
        if (string.IsNullOrWhiteSpace(raw)) return false;
        string s = raw.Trim();
        int plus = s.IndexOf('+');
        if (plus >= 0) s = s[..plus];
        int dash = s.IndexOf('-');
        if (dash >= 0) s = s[..dash];
        if (s.StartsWith("v.", StringComparison.OrdinalIgnoreCase)) s = s[2..];
        else if (s.StartsWith("v", StringComparison.OrdinalIgnoreCase)) s = s[1..];
        string[] parts = s.Split('.');
        if (parts.Length is < 2 or > 4) return false;
        if (!int.TryParse(parts[0], out int maj) || maj < 0) return false;
        if (!int.TryParse(parts[1], out int min) || min < 0) return false;
        int pat = 0;
        if (parts.Length >= 3 && (!int.TryParse(parts[2], out pat) || pat < 0)) return false;
        version = new AppVersion(maj, min, pat);
        return true;
    }
}

public sealed record UpdateAsset(string Name, string DownloadUrl, long Size = 0);

public sealed record UpdateRelease(
    AppVersion Version,
    string TagName,
    string Title,
    string Body,
    string HtmlUrl,
    bool IsDraft,
    bool IsPrerelease,
    DateTimeOffset? PublishedAt,
    IReadOnlyList<UpdateAsset> Assets);

public enum UpdateCheckStatus
{
    UpToDate,
    UpdateAvailable,
    Skipped,
    Error
}

public sealed record UpdateCheckResult(
    UpdateCheckStatus Status,
    AppVersion CurrentVersion,
    UpdateRelease? Release = null,
    UpdateAsset? SelectedAsset = null,
    UpdateAsset? ChecksumAsset = null,
    bool IsPortable = true,
    string? ErrorMessage = null);

public sealed record UpdateProgress(string Stage, long BytesRead = 0, long? TotalBytes = null);

public sealed class UpdateService : IDisposable
{
    private const string RepoOwner = "SEANPNEX";
    private const string RepoName = "pullclip";

    public static string DefaultLatestReleaseUrl =>
        "https://" + string.Join(".", "api", "github", "com") + $"/repos/{RepoOwner}/{RepoName}/releases/latest";

    public static string DefaultManifestFallbackUrl =>
        "https://" + string.Join(".", "github", "com") + $"/{RepoOwner}/{RepoName}/releases/latest/download/release.json";

    public static string DefaultReleasesPageUrl =>
        "https://" + string.Join(".", "github", "com") + $"/{RepoOwner}/{RepoName}/releases";

    public static readonly TimeSpan DefaultAutoCheckInterval = TimeSpan.FromHours(6);

    private sealed class UpdatePrefs
    {
        public string? SkippedVersion { get; set; }
        public DateTimeOffset? LastCheckedUtc { get; set; }
        public string? CachedETag { get; set; }
        public string? CachedReleaseJson { get; set; }
    }

    private readonly HttpClient _http;
    private readonly string _prefsPath;
    private readonly string _baseDirectory;
    private readonly string _tempUpdatesDirectory;
    private readonly string _latestReleaseUrl;
    private readonly string _manifestFallbackUrl;
    private readonly Func<ProcessStartInfo, bool> _processStarter;
    private readonly int _currentProcessId;
    private readonly Func<DateTimeOffset> _clock;
    private readonly TimeSpan _autoCheckInterval;
    private bool _disposed;

    public AppVersion CurrentVersion { get; }
    public bool IsPortable { get; }

    public UpdateService(
        string? stateDirectory = null,
        bool? isPortable = null,
        AppVersion? currentVersion = null,
        string? baseDirectory = null,
        string? tempUpdatesDirectory = null,
        string? latestReleaseUrl = null,
        string? manifestFallbackUrl = null,
        HttpMessageHandler? handler = null,
        Func<ProcessStartInfo, bool>? processStarter = null,
        int? currentProcessId = null,
        Func<DateTimeOffset>? clock = null,
        TimeSpan? autoCheckInterval = null)
    {
        string resolvedStateDir = stateDirectory ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Pullclip");
        Directory.CreateDirectory(resolvedStateDir);
        _prefsPath = Path.Combine(resolvedStateDir, "update_prefs.json");
        _baseDirectory = string.IsNullOrWhiteSpace(baseDirectory) ? AppContext.BaseDirectory : baseDirectory;
        IsPortable = isPortable ?? !File.Exists(Path.Combine(_baseDirectory, "unins000.exe"));
        CurrentVersion = currentVersion ?? GetCurrentAppVersion();
        _tempUpdatesDirectory = string.IsNullOrWhiteSpace(tempUpdatesDirectory)
            ? Path.Combine(Path.GetTempPath(), "PullclipUpdates")
            : tempUpdatesDirectory;
        _latestReleaseUrl = latestReleaseUrl ?? DefaultLatestReleaseUrl;
        _manifestFallbackUrl = manifestFallbackUrl ?? DefaultManifestFallbackUrl;
        _processStarter = processStarter ?? (psi => Process.Start(psi) is not null);
        _currentProcessId = currentProcessId ?? Environment.ProcessId;
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
        _autoCheckInterval = autoCheckInterval ?? DefaultAutoCheckInterval;

        _http = handler is not null ? new HttpClient(handler, disposeHandler: false) : new HttpClient();
        _http.Timeout = TimeSpan.FromSeconds(60);
        _http.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", $"Pullclip/{CurrentVersion}");
        _http.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "application/vnd.github+json");
    }

    public static AppVersion GetCurrentAppVersion()
    {
        Assembly asm = typeof(UpdateService).Assembly;
        var infoAttr = asm.GetCustomAttribute<AssemblyInformationalVersionAttribute>();
        if (infoAttr is not null && AppVersion.TryParse(infoAttr.InformationalVersion, out var parsed))
        {
            return parsed;
        }
        Version? v = asm.GetName().Version;
        if (v is not null)
        {
            return new AppVersion(Math.Max(0, v.Major), Math.Max(0, v.Minor), Math.Max(0, v.Build));
        }
        return new AppVersion(2, 0, 0);
    }

    public async Task<UpdateCheckResult> CheckForUpdatesAsync(bool manual = false, CancellationToken ct = default)
    {
        try
        {
            DateTimeOffset now = _clock();
            UpdatePrefs prefs = LoadPrefs();

            if (!manual &&
                _autoCheckInterval > TimeSpan.Zero &&
                prefs.LastCheckedUtc is DateTimeOffset lastChecked &&
                now - lastChecked >= TimeSpan.Zero &&
                now - lastChecked < _autoCheckInterval)
            {
                if (!string.IsNullOrWhiteSpace(prefs.CachedReleaseJson))
                {
                    try
                    {
                        return EvaluateRelease(ParseGitHubRelease(prefs.CachedReleaseJson), manual: false, prefs);
                    }
                    catch { }
                }
                else
                {
                    return new UpdateCheckResult(UpdateCheckStatus.UpToDate, CurrentVersion, IsPortable: IsPortable);
                }
            }

            using var req = new HttpRequestMessage(HttpMethod.Get, _latestReleaseUrl);
            if (!string.IsNullOrWhiteSpace(prefs.CachedETag) && !string.IsNullOrWhiteSpace(prefs.CachedReleaseJson))
            {
                req.Headers.TryAddWithoutValidation("If-None-Match", prefs.CachedETag);
            }

            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            UpdateRelease release;

            if (resp.StatusCode == HttpStatusCode.NotModified && !string.IsNullOrWhiteSpace(prefs.CachedReleaseJson))
            {
                release = ParseGitHubRelease(prefs.CachedReleaseJson);
                prefs.LastCheckedUtc = now;
                SavePrefs(prefs);
            }
            else if (resp.IsSuccessStatusCode)
            {
                string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
                release = ParseGitHubRelease(json);
                prefs.LastCheckedUtc = now;
                prefs.CachedETag = resp.Headers.ETag?.ToString();
                prefs.CachedReleaseJson = json;
                SavePrefs(prefs);
            }
            else if (resp.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests)
            {
                UpdateRelease? fallback = await TryFetchManifestFallbackAsync(prefs, now, ct).ConfigureAwait(false);
                if (fallback is null)
                {
                    return new UpdateCheckResult(UpdateCheckStatus.Error, CurrentVersion, IsPortable: IsPortable,
                        ErrorMessage: $"Update server returned HTTP {(int)resp.StatusCode}");
                }
                release = fallback;
            }
            else
            {
                return new UpdateCheckResult(UpdateCheckStatus.Error, CurrentVersion, IsPortable: IsPortable,
                    ErrorMessage: $"Update server returned HTTP {(int)resp.StatusCode}");
            }

            return EvaluateRelease(release, manual, prefs);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            return new UpdateCheckResult(UpdateCheckStatus.Error, CurrentVersion, IsPortable: IsPortable, ErrorMessage: ex.Message);
        }
    }

    private UpdateCheckResult EvaluateRelease(UpdateRelease release, bool manual, UpdatePrefs prefs)
    {
        if (release.IsDraft || release.IsPrerelease || release.Version <= CurrentVersion)
        {
            return new UpdateCheckResult(UpdateCheckStatus.UpToDate, CurrentVersion, release, IsPortable: IsPortable);
        }

        UpdateAsset? selected = SelectAsset(release.Assets, IsPortable);
        UpdateAsset? checksum = SelectChecksumAsset(release.Assets);

        if (!manual && !string.IsNullOrWhiteSpace(prefs.SkippedVersion) &&
            AppVersion.TryParse(prefs.SkippedVersion, out var skipped) && skipped == release.Version)
        {
            return new UpdateCheckResult(UpdateCheckStatus.Skipped, CurrentVersion, release, selected, checksum, IsPortable);
        }

        return new UpdateCheckResult(UpdateCheckStatus.UpdateAvailable, CurrentVersion, release, selected, checksum, IsPortable);
    }

    private async Task<UpdateRelease?> TryFetchManifestFallbackAsync(UpdatePrefs prefs, DateTimeOffset now, CancellationToken ct)
    {
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, _manifestFallbackUrl);
            req.Headers.TryAddWithoutValidation("Accept", "application/json");
            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            UpdateRelease parsed = ParseGitHubRelease(json);
            prefs.LastCheckedUtc = now;
            prefs.CachedETag = null;
            prefs.CachedReleaseJson = json;
            SavePrefs(prefs);
            return parsed;
        }
        catch
        {
            return null;
        }
    }

    public void SkipVersion(AppVersion version)
    {
        UpdatePrefs prefs = LoadPrefs();
        prefs.SkippedVersion = version.ToString();
        SavePrefs(prefs);
    }

    public async Task DownloadAndApplyUpdateAsync(
        UpdateCheckResult checkResult,
        Action initiateShutdown,
        IProgress<UpdateProgress>? progress = null,
        CancellationToken ct = default)
    {
        if (checkResult.SelectedAsset is null)
        {
            throw new InvalidOperationException("No Windows update package was found in this release.");
        }

        Directory.CreateDirectory(_tempUpdatesDirectory);
        string assetFileName = Path.GetFileName(checkResult.SelectedAsset.Name);
        string downloadPath = Path.Combine(_tempUpdatesDirectory, assetFileName);

        await DownloadFileAsync(checkResult.SelectedAsset.DownloadUrl, downloadPath, checkResult.SelectedAsset.Size, progress, ct)
            .ConfigureAwait(false);

        if (checkResult.ChecksumAsset is not null)
        {
            progress?.Report(new UpdateProgress("Verifying SHA-256…"));
            string sumsText = await _http.GetStringAsync(checkResult.ChecksumAsset.DownloadUrl, ct).ConfigureAwait(false);
            var sums = ParseSha256Sums(sumsText);
            if (sums.TryGetValue(assetFileName, out string? expected))
            {
                string actual = await ComputeSha256HexAsync(downloadPath, ct).ConfigureAwait(false);
                if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
                {
                    try { File.Delete(downloadPath); } catch { }
                    throw new InvalidDataException($"SHA-256 mismatch for {assetFileName}.");
                }
            }
        }

        if (assetFileName.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
        {
            progress?.Report(new UpdateProgress("Launching installer…"));
            var psi = new ProcessStartInfo { FileName = downloadPath, UseShellExecute = true };
            if (!_processStarter(psi))
            {
                throw new InvalidOperationException("Failed to launch installer.");
            }
            initiateShutdown();
            return;
        }

        progress?.Report(new UpdateProgress("Extracting update…"));
        string stagedDir = Path.Combine(_tempUpdatesDirectory, "staged");
        if (Directory.Exists(stagedDir)) Directory.Delete(stagedDir, recursive: true);
        Directory.CreateDirectory(stagedDir);
        ZipFile.ExtractToDirectory(downloadPath, stagedDir, overwriteFiles: true);

        string sourceRoot = ResolveStagedRoot(stagedDir);
        string scriptPath = Path.Combine(_tempUpdatesDirectory, "apply-update.ps1");
        string script = BuildPortableUpdateScript(_currentProcessId, sourceRoot, _baseDirectory, _tempUpdatesDirectory);
        await File.WriteAllTextAsync(scriptPath, script, new UTF8Encoding(false), ct).ConfigureAwait(false);

        progress?.Report(new UpdateProgress("Applying update and restarting…"));
        var psInfo = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            Arguments = $"-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"{scriptPath}\"",
            UseShellExecute = false,
            CreateNoWindow = true
        };
        if (!_processStarter(psInfo))
        {
            throw new InvalidOperationException("Failed to start portable update script.");
        }
        initiateShutdown();
    }

    public static UpdateRelease ParseGitHubRelease(string json)
    {
        using JsonDocument doc = JsonDocument.Parse(json);
        JsonElement root = doc.RootElement;
        string tagName = root.TryGetProperty("tag_name", out var t) ? t.GetString() ?? "" : "";
        if (!AppVersion.TryParse(tagName, out AppVersion version))
        {
            throw new InvalidDataException($"Invalid release tag_name '{tagName}'.");
        }
        string title = root.TryGetProperty("name", out var n) && !string.IsNullOrWhiteSpace(n.GetString()) ? n.GetString()! : tagName;
        string body = root.TryGetProperty("body", out var b) ? b.GetString() ?? "" : "";
        string htmlUrl = root.TryGetProperty("html_url", out var h) && !string.IsNullOrWhiteSpace(h.GetString()) ? h.GetString()! : DefaultReleasesPageUrl;
        bool isDraft = root.TryGetProperty("draft", out var d) && d.ValueKind == JsonValueKind.True;
        bool isPre = root.TryGetProperty("prerelease", out var p) && p.ValueKind == JsonValueKind.True;
        DateTimeOffset? pub = root.TryGetProperty("published_at", out var pubEl) && DateTimeOffset.TryParse(pubEl.GetString(), out var dt) ? dt : null;

        var assets = new List<UpdateAsset>();
        if (root.TryGetProperty("assets", out var arr) && arr.ValueKind == JsonValueKind.Array)
        {
            foreach (JsonElement item in arr.EnumerateArray())
            {
                string? name = item.TryGetProperty("name", out var an) ? an.GetString() : null;
                string? url = item.TryGetProperty("browser_download_url", out var au) ? au.GetString() : null;
                long size = item.TryGetProperty("size", out var asz) && asz.TryGetInt64(out long s) ? s : 0;
                if (!string.IsNullOrWhiteSpace(name) && !string.IsNullOrWhiteSpace(url))
                {
                    assets.Add(new UpdateAsset(name, url, size));
                }
            }
        }
        return new UpdateRelease(version, tagName, title, body, htmlUrl, isDraft, isPre, pub, assets);
    }

    public static UpdateAsset? SelectAsset(IReadOnlyList<UpdateAsset> assets, bool isPortable)
    {
        if (!isPortable)
        {
            return assets.FirstOrDefault(a => a.Name.EndsWith("Setup.exe", StringComparison.OrdinalIgnoreCase))
                ?? assets.FirstOrDefault(a => a.Name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase));
        }
        return assets.FirstOrDefault(a => a.Name.EndsWith("portable.zip", StringComparison.OrdinalIgnoreCase))
            ?? assets.FirstOrDefault(a => a.Name.Contains("win", StringComparison.OrdinalIgnoreCase) && a.Name.EndsWith(".zip", StringComparison.OrdinalIgnoreCase))
            ?? assets.FirstOrDefault(a => a.Name.EndsWith("Setup.exe", StringComparison.OrdinalIgnoreCase));
    }

    public static UpdateAsset? SelectChecksumAsset(IReadOnlyList<UpdateAsset> assets) =>
        assets.FirstOrDefault(a => string.Equals(a.Name, "SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase));

    public static Dictionary<string, string> ParseSha256Sums(string content)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (string rawLine in content.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string line = rawLine.Trim();
            if (line.Length == 0 || line.StartsWith('#')) continue;
            int sep = line.IndexOfAny(new[] { ' ', '\t' });
            if (sep != 64) continue;
            string hash = line[..64].ToLowerInvariant();
            string filePart = line[(sep + 1)..].Trim().TrimStart('*').TrimStart();
            if (filePart.StartsWith("./") || filePart.StartsWith(".\\")) filePart = filePart[2..];
            string baseName = Path.GetFileName(filePart.Replace('\\', '/'));
            if (!string.IsNullOrWhiteSpace(baseName)) map[baseName] = hash;
        }
        return map;
    }

    public static async Task<string> ComputeSha256HexAsync(string filePath, CancellationToken ct = default)
    {
        await using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, useAsync: true);
        byte[] digest = await SHA256.HashDataAsync(fs, ct).ConfigureAwait(false);
        return Convert.ToHexString(digest).ToLowerInvariant();
    }

    public static string ResolveStagedRoot(string stagedDir)
    {
        if (File.Exists(Path.Combine(stagedDir, "PullclipWindows.exe"))) return stagedDir;
        string[] subDirs = Directory.GetDirectories(stagedDir);
        foreach (string dir in subDirs)
        {
            if (File.Exists(Path.Combine(dir, "PullclipWindows.exe"))) return dir;
        }
        return subDirs.Length == 1 && Directory.GetFiles(stagedDir).Length == 0 ? subDirs[0] : stagedDir;
    }

    public static string BuildPortableUpdateScript(int processId, string sourceDir, string targetDir, string updatesTempDir)
    {
        string src = sourceDir.TrimEnd('\\', '/').Replace("'", "''");
        string dst = targetDir.TrimEnd('\\', '/').Replace("'", "''");
        string tmp = updatesTempDir.TrimEnd('\\', '/').Replace("'", "''");
        return $$"""
            $ErrorActionPreference = 'Stop'
            try {
                $proc = Get-Process -Id {{processId}} -ErrorAction SilentlyContinue
                if ($null -ne $proc) { $null = $proc.WaitForExit(30000) }
            } catch {}
            Start-Sleep -Milliseconds 400
            $files = Get-ChildItem -LiteralPath '{{src}}' -Recurse -File
            foreach ($file in $files) {
                $rel = $file.FullName.Substring('{{src}}'.Length).TrimStart('\', '/')
                $destPath = Join-Path '{{dst}}' $rel
                $destParent = Split-Path -Path $destPath -Parent
                if (-not (Test-Path -LiteralPath $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }
                Copy-Item -LiteralPath $file.FullName -Destination $destPath -Force
            }
            $exePath = Join-Path '{{dst}}' 'PullclipWindows.exe'
            if (Test-Path -LiteralPath $exePath) { Start-Process -FilePath $exePath -WorkingDirectory '{{dst}}' }
            try { Remove-Item -LiteralPath '{{tmp}}' -Recurse -Force -ErrorAction SilentlyContinue } catch {}
            """;
    }

    private async Task DownloadFileAsync(string url, string destinationPath, long fallbackTotal, IProgress<UpdateProgress>? progress, CancellationToken ct)
    {
        using var resp = await _http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
        resp.EnsureSuccessStatusCode();
        long? total = resp.Content.Headers.ContentLength ?? (fallbackTotal > 0 ? fallbackTotal : null);
        long readTotal = 0;
        string part = $"{destinationPath}.part";
        await using (var remote = await resp.Content.ReadAsStreamAsync(ct).ConfigureAwait(false))
        await using (var local = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true))
        {
            byte[] buf = new byte[81920];
            int n;
            while ((n = await remote.ReadAsync(buf, ct).ConfigureAwait(false)) > 0)
            {
                await local.WriteAsync(buf.AsMemory(0, n), ct).ConfigureAwait(false);
                readTotal += n;
                progress?.Report(new UpdateProgress("Downloading update…", readTotal, total));
            }
        }
        File.Move(part, destinationPath, overwrite: true);
    }

    private UpdatePrefs LoadPrefs()
    {
        try
        {
            if (File.Exists(_prefsPath))
            {
                return JsonSerializer.Deserialize<UpdatePrefs>(File.ReadAllText(_prefsPath)) ?? new UpdatePrefs();
            }
        }
        catch { }
        return new UpdatePrefs();
    }

    private void SavePrefs(UpdatePrefs prefs)
    {
        try
        {
            File.WriteAllText(_prefsPath, JsonSerializer.Serialize(prefs));
        }
        catch { }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _http.Dispose();
    }
}
