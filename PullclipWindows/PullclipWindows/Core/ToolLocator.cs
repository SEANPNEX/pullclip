namespace PullclipWindows.Core;

public static class ToolLocator
{
    public static string AppBinDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Pullclip",
        "bin"
    );

    public static string? FindTool(string name)
    {
        var exe = OperatingSystem.IsWindows() ? name + ".exe" : name;
        var candidates = new List<string>
        {
            Path.Combine(AppBinDir, exe),
            Path.Combine(AppContext.BaseDirectory, "bin", exe),
            Path.Combine(AppContext.BaseDirectory, exe),
        };
        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            candidates.Add(Path.Combine(dir, exe));
        }
        return candidates.FirstOrDefault(File.Exists);
    }

    public static (string Name, string Path)? DetectJsRuntime()
    {
        foreach (var name in new[] { "deno", "node", "bun" })
        {
            var path = FindTool(name);
            if (path is not null) return (name, path);
        }
        return null;
    }
}
