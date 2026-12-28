using System.Windows;
using PullclipWindows.Stores;

namespace PullclipWindows;

public partial class App : Application
{
    public static DownloadEngine Engine { get; } = new();

    protected override void OnStartup(StartupEventArgs e)
    {
        if (e.Args.Any(a => a.Equals("--startup-smoke-test", StringComparison.OrdinalIgnoreCase)))
        {
            Engine.RefreshTools();
            Shutdown(0);
            return;
        }
        base.OnStartup(e);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        Engine.Dispose();
        base.OnExit(e);
    }
}
