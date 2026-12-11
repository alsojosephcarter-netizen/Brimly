using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.Win32;
using Brimly.Notch;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace Brimly.Services;

/// Starts every background part once the notch window exists.
public static class Boot
{
    public static void StartAll(NotchModel m)
    {
        void Try(string name, Action a)
        {
            try { a(); }
            catch (Exception e) { Checks.Set(name, "FAILED to start: " + e.Message); Log.Error(name + ": " + e); }
        }
        Try("Login item", Startup.FirstRun);
        Try("Battery", () => { SystemStats.ReadBattery(m, first: true); Checks.Set("Battery", m.HasBattery ? $"found, {m.Battery}%" : "no battery (desktop PC)"); });
        Try("System stats", () => SystemStats.Read(m));
        Try("Tray icon", Tray.Start);
        Try("Clipboard", () => ClipboardWatch.Start(m));
        Try("Mic mute", () => MicMute.Shared.Start(m));
        Try("Monitors", () => Monitors.Start(m));
        Try("Media", () => Media.Shared.Start(m));
        Try("Nearby", () => Nearby.Shared.Start());
        Try("AI agents", () => ClaudeHub.Shared.Start(m));
        Try("Rewind", () => Rewind.Shared.Start(m));
        Try("Breaks", () => Breaks.Shared.Start(m));
        Try("Per-app volume", () => AppVolume.Shared.Start());
    }
}

public static class Shutdown
{
    public static void Run()
    {
        try { MicMute.Shared.RestoreOnQuit(); } catch { }      // never leave the mic muted after Brimly quits
        try { Notes.Shared.Flush(); } catch { }
        try { WispEngine.Shared.Flush(); } catch { }
        try { NotchPlayer.Shared.Player.Pause(); } catch { }
        try { Nearby.Shared.Stop(); } catch { }
        try { Tray.Stop(); } catch { }
        try { Nearby.Shared.Stop(); } catch { }
        try { Notch.NotchWindow.Instance?.Shutdown(); } catch { }
    }
}

/// Open at login, via the per-user Run key (no admin needed).
public static class Startup
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public static bool Enabled
    {
        get { using var k = Registry.CurrentUser.OpenSubKey(Key); return k?.GetValue("Brimly") != null; }
        set
        {
            using var k = Registry.CurrentUser.CreateSubKey(Key);
            if (value) k.SetValue("Brimly", $"\"{Environment.ProcessPath}\"");
            else k.DeleteValue("Brimly", false);
            Log.Info("Open at login: " + value);
        }
    }
    /// The first time Brimly runs it turns this on (like the Mac app). After that your choice sticks.
    public static void FirstRun()
    {
        if (Prefs.S.LoginSetUp) { Checks.Set("Login item", Enabled ? "on" : "off"); return; }
        Enabled = true;
        Prefs.S.LoginSetUp = true;
        Prefs.Save();
        Checks.Set("Login item", "turned on (first run)");
    }
}

/// The timer's alarm: rings again and again until stopped (or after 10 minutes).
public static class TimerAlarm
{
    [System.Runtime.InteropServices.DllImport("winmm.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] static extern bool PlaySound(string file, IntPtr mod, uint flags);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool MessageBeep(uint type);
    static Microsoft.UI.Dispatching.DispatcherQueueTimer? timer;
    static DateTime started;
    public static bool Ringing => timer != null;
    public static void Start()
    {
        Stop();
        started = DateTime.Now;
        RingOnce();
        timer = Ui.Every(1.6, () => { if ((DateTime.Now - started).TotalSeconds > 600) Stop(); else RingOnce(); });
    }
    public static void Stop() { timer?.Stop(); timer = null; }
    public static void RingOnce()
    {
        try
        {
            var f = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media", "Alarm01.wav");
            if (!File.Exists(f) || !PlaySound(f, IntPtr.Zero, 0x20001 /* SND_ASYNC | SND_FILENAME */)) MessageBeep(0x30);
        }
        catch { MessageBeep(0x30); }
    }
}

/// CPU, memory, disk and battery.
public static class SystemStats
{
    static long lastIdle, lastTotal;
    static bool firstBattery = true;
    static int lowWarned = 100;
    static bool fullShown;

    public static void Read(NotchModel m)
    {
        if (Native.GetSystemTimes(out var idle, out var kernel, out var user))
        {
            long total = kernel + user;   // kernel time includes idle
            if (lastTotal > 0 && total > lastTotal) m.Cpu = Math.Clamp(100.0 * (1 - (double)(idle - lastIdle) / (total - lastTotal)), 0, 100);
            lastIdle = idle; lastTotal = total;
        }
        var mem = new Native.MEMORYSTATUSEX { dwLength = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.MEMORYSTATUSEX>() };
        if (Native.GlobalMemoryStatusEx(ref mem)) { m.RamTotal = mem.ullTotalPhys; m.RamUsed = mem.ullTotalPhys - mem.ullAvailPhys; }
        try
        {
            var d = new DriveInfo(Path.GetPathRoot(Environment.SystemDirectory) ?? "C:\\");
            m.DiskTotal = d.TotalSize; m.DiskUsed = d.TotalSize - d.AvailableFreeSpace;
        }
        catch { }
        ReadBattery(m);
    }

    public static void ReadBattery(NotchModel m, bool first = false)
    {
        if (!Native.GetSystemPowerStatus(out var s)) return;
        bool has = (s.BatteryFlag & 128) == 0 && s.BatteryFlag != 255;
        m.HasBattery = has;
        if (!has) return;
        int pct = s.BatteryLifePercent > 100 ? 100 : s.BatteryLifePercent;
        bool onPower = s.ACLineStatus == 1;
        m.Battery = pct;
        m.Charging = (s.BatteryFlag & 8) != 0;
        m.MinutesLeft = !onPower && s.BatteryLifeTime > 0 ? s.BatteryLifeTime / 60 : null;
        if (!firstBattery && onPower != m.OnPower)
            m.Show(new LiveActivity { Key = "power", Icon = onPower ? G.Charging : G.Battery, Color = onPower ? C.Green : C.White,
                                      Title = onPower ? "Charging" : "On battery", Detail = pct + "%", Progress = pct / 100.0 });
        m.OnPower = onPower;
        if (onPower) lowWarned = 100;
        else if ((pct <= 10 && lowWarned > 10) || (pct <= 20 && lowWarned > 20))
        {
            lowWarned = pct <= 10 ? 10 : 20;
            m.Show(new LiveActivity { Key = "lowbat", Style = LiveActivity.Kind.Banner, Icon = G.Battery, Color = C.Red,
                                      Title = $"Low battery: {pct}%", Detail = "Battery",
                                      Body = m.MinutesLeft is int mins ? $"About {mins / 60}h {mins % 60}m left. Plug in soon" : "Plug in soon", Duration = 6 });
        }
        if (onPower && pct >= 100 && !fullShown && !firstBattery)
        {
            fullShown = true;
            m.Show(new LiveActivity { Key = "full", Icon = G.Charging, Color = C.Green, Title = "Fully charged", Detail = "100% · Unplug", Duration = 4 });
        }
        if (pct < 95) fullShown = false;
        if (firstBattery && pct >= 100) fullShown = true;
        firstBattery = false;
    }
}

/// Things in the notch you can drag out (a downloaded file, a photo).
public static class Drag
{
    public static void MakeDraggable(FrameworkElement el, string path)
    {
        el.CanDrag = true;
        el.DragStarting += async (_, e) =>
        {
            var d = e.GetDeferral();
            try
            {
                IStorageItem item = Directory.Exists(path) ? await StorageFolder.GetFolderFromPathAsync(path) : await StorageFile.GetFileFromPathAsync(path);
                e.Data.SetStorageItems(new[] { item });
                e.Data.RequestedOperation = DataPackageOperation.Copy;
            }
            catch (Exception ex) { Log.Warn("Drag: " + ex.Message); }
            d.Complete();
        };
    }
}

/// Opening things with Windows.
public static class Shell
{
    public static void Open(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); }
        catch (Exception e) { Log.Warn("Open failed: " + e.Message); }
    }
    /// Shows a file selected in File Explorer.
    public static void Reveal(string path)
    {
        try { Process.Start("explorer.exe", $"/select,\"{path}\""); } catch (Exception e) { Log.Warn("Reveal: " + e.Message); }
    }
}

/// The AI button's icon and colour for each tool.
public static class AiLook
{
    public static string Icon(AITool t) => t switch { AITool.Codex => G.Code, AITool.Cursor => G.Cursor, AITool.Wisp => "✨", _ => G.Sparkle };
    public static Windows.UI.Color Color(AITool t) => t switch
    {
        AITool.Codex => Windows.UI.Color.FromArgb(255, 235, 235, 235), AITool.Cursor => C.Cyan, AITool.Wisp => C.WispPurple, _ => C.ClaudeOrange,
    };
}

/// Live captions: macOS turns sound into text with Apple's speech recognition. Windows 11 has its
/// own system-wide Live Captions, so Brimly opens that instead. Windows 10 has no equivalent.
public static class Captions
{
    public static bool Available => Environment.OSVersion.Version.Build >= 22621;
    public static void Open()
    {
        var m = NotchModel.Shared;
        if (!Available)
        {
            m.Show(new LiveActivity { Key = "captions", Style = LiveActivity.Kind.Banner, Icon = G.Captions, Color = C.Yellow,
                                      Title = "Live captions need Windows 11", Detail = "Captions",
                                      Body = "Windows 10 doesn't have system-wide live captions.", Duration = 5 });
            return;
        }
        try
        {
            var exe = Path.Combine(Environment.SystemDirectory, "LiveCaptions.exe");
            if (File.Exists(exe)) Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
            else
            {
                // Win + Ctrl + L is the system shortcut for Live Captions.
                Native.keybd_event(0x5B, 0, 0, UIntPtr.Zero); Native.keybd_event(0x11, 0, 0, UIntPtr.Zero);
                Native.keybd_event(0x4C, 0, 0, UIntPtr.Zero); Native.keybd_event(0x4C, 0, 2, UIntPtr.Zero);
                Native.keybd_event(0x11, 0, 2, UIntPtr.Zero); Native.keybd_event(0x5B, 0, 2, UIntPtr.Zero);
            }
            Checks.Set("Live captions", "opened Windows Live Captions");
            m.BeginClose();
        }
        catch (Exception e) { Log.Warn("Live Captions: " + e.Message); }
    }
}
