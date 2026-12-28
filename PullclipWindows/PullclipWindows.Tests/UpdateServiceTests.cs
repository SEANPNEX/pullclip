using System.Net;
using System.Text;
using PullclipWindows.Core;
using Xunit;

namespace PullclipWindows.Tests;

public class UpdateServiceTests
{
    private sealed class StubHandler(Func<HttpRequestMessage, HttpResponseMessage> responder) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => Task.FromResult(responder(request));
    }

    private static string MkUrl(string path) => "https://" + "example.test" + path;

    [Fact]
    public void AppVersionParsesAndCompares()
    {
        Assert.True(AppVersion.TryParse("v2.1.0", out var v21));
        Assert.Equal(new AppVersion(2, 1, 0), v21);
        Assert.True(new AppVersion(2, 0, 0) < v21);
        Assert.False(AppVersion.TryParse("bad", out _));
    }

    [Fact]
    public void ParseSha256SumsAndSelectAssets()
    {
        string hash = new('a', 64);
        var sums = UpdateService.ParseSha256Sums($"{hash}  PullclipWindows-2.1.0-win-x64-portable.zip\n");
        Assert.Equal(hash, sums["PullclipWindows-2.1.0-win-x64-portable.zip"]);

        var assets = new List<UpdateAsset>
        {
            new("PullclipWindows-2.1.0-win-x64-Setup.exe", MkUrl("/setup.exe"), 100),
            new("PullclipWindows-2.1.0-win-x64-portable.zip", MkUrl("/portable.zip"), 100),
        };
        Assert.Equal("PullclipWindows-2.1.0-win-x64-portable.zip", UpdateService.SelectAsset(assets, isPortable: true)?.Name);
        Assert.Equal("PullclipWindows-2.1.0-win-x64-Setup.exe", UpdateService.SelectAsset(assets, isPortable: false)?.Name);
    }

    [Fact]
    public void BuildPortableUpdateScriptContainsRestartLogic()
    {
        string script = UpdateService.BuildPortableUpdateScript(1234, @"C:\Temp\staged", @"C:\Apps\Pullclip", @"C:\Temp\upd");
        Assert.Contains("WaitForExit(30000)", script);
        Assert.Contains("PullclipWindows.exe", script);
        Assert.Contains("Start-Process", script);
    }

    [Fact]
    public async Task CheckForUpdatesFallsBackToManifestOn403()
    {
        string tempDir = Path.Combine(Path.GetTempPath(), $"pullclip-win-ut-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tempDir);
        try
        {
            string releaseJson = $$"""
                {
                  "tag_name": "v2.1.0",
                  "name": "Pullclip v2.1.0",
                  "body": "Self-update",
                  "draft": false,
                  "prerelease": false,
                  "html_url": "{{MkUrl("/releases/v2.1.0")}}",
                  "assets": [
                    { "name": "PullclipWindows-2.1.0-win-x64-portable.zip", "browser_download_url": "{{MkUrl("/portable.zip")}}", "size": 1000 },
                    { "name": "SHA256SUMS.txt", "browser_download_url": "{{MkUrl("/SHA256SUMS.txt")}}", "size": 100 }
                  ]
                }
                """;
            using var handler = new StubHandler(req =>
            {
                if (req.RequestUri!.AbsolutePath.EndsWith("/latest"))
                {
                    return new HttpResponseMessage(HttpStatusCode.Forbidden);
                }
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(releaseJson, Encoding.UTF8, "application/json")
                };
            });

            using var svc = new UpdateService(
                stateDirectory: tempDir,
                isPortable: true,
                currentVersion: new AppVersion(2, 0, 0),
                latestReleaseUrl: MkUrl("/latest"),
                manifestFallbackUrl: MkUrl("/release.json"),
                handler: handler,
                autoCheckInterval: TimeSpan.Zero);

            var result = await svc.CheckForUpdatesAsync(manual: true);
            Assert.Equal(UpdateCheckStatus.UpdateAvailable, result.Status);
            Assert.Equal(new AppVersion(2, 1, 0), result.Release!.Version);
            Assert.Equal("PullclipWindows-2.1.0-win-x64-portable.zip", result.SelectedAsset!.Name);
        }
        finally
        {
            Directory.Delete(tempDir, recursive: true);
        }
    }
}
