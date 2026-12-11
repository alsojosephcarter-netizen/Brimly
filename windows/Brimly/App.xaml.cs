using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace Brimly;

public static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        // Only one Brimly at a time: a second launch just opens Settings in the first one.
        if (!SingleInstance.TryClaim())
        {
            SingleInstance.PokeFirst();
            return 0;
        }
        // NotchBrowse / WispAI keep their website data with Brimly's other data, not next to the .exe.
        Environment.SetEnvironmentVariable("WEBVIEW2_USER_DATA_FOLDER", Path.Combine(Log.Dir, "WebView2"));
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(p =>
        {
            var ctx = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(ctx);
            _ = new App();
        });
        return 0;
    }
}

public partial class App : Application
{
    public static App Current => (App)Application.Current;
    public static DispatcherQueue UI { get; private set; } = null!;
    public Notch.NotchWindow Notch { get; private set; } = null!;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) =>
        {
            Log.Error("Unhandled: " + e.Exception);
            e.Handled = true;          // keep the notch alive; the report shows what went wrong
        };
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Error("Fatal: " + e.ExceptionObject);
        TaskScheduler.UnobservedTaskException += (_, e) => { Log.Error("Task: " + e.Exception); e.SetObserved(); };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        UI = DispatcherQueue.GetForCurrentThread();
        Log.Info($"Brimly {Report.Version} starting on {Report.WindowsVersion()}");
        Prefs.Load();
        Notch = new Notch.NotchWindow();
        Notch.Start();
        SingleInstance.Listen(() => UI.TryEnqueue(() => Settings.SettingsWindow.Show()));
        if (!Prefs.S.SetupDone)
            UI.TryEnqueue(DispatcherQueuePriority.Low, () => Settings.SetupWindow.Show());
    }

    public static void Quit()
    {
        Log.Info("Quit");
        try { Services.Shutdown.Run(); } catch (Exception e) { Log.Error("Shutdown: " + e.Message); }
        Prefs.SaveNow();
        Current.Exit();
        Environment.Exit(0);
    }
}
