using System.Runtime.InteropServices;
using System.Text;

namespace Brimly;

/// "Save report": a plain text file the tester can send back. It has the app and Windows version,
/// screens and scaling, settings (switches only), which features started, and the recent log.
/// No song titles, messages, clipboard, notes, file names or typed text.
public static class Report
{
    public static string Version => typeof(Report).Assembly.GetName().Version?.ToString(3) ?? "0.0.0";

    public static string WindowsVersion()
    {
        var v = Environment.OSVersion.Version;
        string name = v.Build >= 22000 ? "Windows 11" : "Windows 10";
        return $"{name} (build {v.Build}.{v.Revision}) {RuntimeInformation.OSArchitecture}";
    }

    public static string Build()
    {
        var sb = new StringBuilder();
        sb.AppendLine("Brimly for Windows: tester report");
        sb.AppendLine($"Saved: {DateTime.Now:yyyy-MM-dd HH:mm:ss}");
        sb.AppendLine($"Brimly version: {Version} ({RuntimeInformation.ProcessArchitecture})");
        sb.AppendLine($"Windows: {WindowsVersion()}");
        sb.AppendLine($".NET: {RuntimeInformation.FrameworkDescription}");
        sb.AppendLine($"WebView2: {Services.Browser.WebView2Version() ?? "not installed"}");
        try
        {
            var mem = new Native.MEMORYSTATUSEX { dwLength = (uint)Marshal.SizeOf<Native.MEMORYSTATUSEX>() };
            if (Native.GlobalMemoryStatusEx(ref mem)) sb.AppendLine($"Memory: {mem.ullTotalPhys / 1_073_741_824.0:0.#} GB");
        }
        catch { }
        sb.AppendLine();
        sb.AppendLine("Screens:");
        try
        {
            foreach (var m in Native.Monitors())
                sb.AppendLine($"  {(m.primary ? "main" : "other")}: {m.bounds.Width}x{m.bounds.Height} at {m.bounds.Left},{m.bounds.Top}, scaling {Native.ScaleFor(m.handle) * 100:0}%");
        }
        catch (Exception e) { sb.AppendLine("  (couldn't read: " + e.Message + ")"); }
        if (Notch.NotchWindow.Instance is { } w) sb.AppendLine($"  notch on {w.Monitor}, window scale {w.Scale:0.##}");
        sb.AppendLine();
        sb.AppendLine("Settings: " + Prefs.Summary());
        sb.AppendLine();
        sb.AppendLine("Feature checks:");
        foreach (var c in Checks.All) sb.AppendLine($"  {c.Key}: {c.Value}");
        sb.AppendLine();
        sb.AppendLine("Recent log:");
        foreach (var l in Log.Recent().TakeLast(800)) sb.AppendLine(l);
        return sb.ToString();
    }

    /// Writes the report to the Desktop (or Documents) and returns its path.
    public static string? SaveToDesktop(bool showResult = false)
    {
        string? path = null;
        try
        {
            var dir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) dir = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            path = Path.Combine(dir, $"Brimly-report-{DateTime.Now:yyyy-MM-dd-HHmmss}.txt");
            File.WriteAllText(path, Build(), Encoding.UTF8);
            Log.Info("Report saved");
            if (showResult)
            {
                Notch.NotchModel.Shared?.Show(new Notch.LiveActivity
                {
                    Key = "report", Style = Notch.LiveActivity.Kind.Banner, Icon = G.Save, Color = C.Green,
                    Title = "Report saved", Detail = "Brimly", Body = Path.GetFileName(path) + " is on your Desktop. Tap to show it.",
                    File = path, Duration = 6, Tap = () => Services.Shell.Reveal(path!),
                });
            }
        }
        catch (Exception e) { Log.Error("Report save failed: " + e.Message); }
        return path;
    }
}
