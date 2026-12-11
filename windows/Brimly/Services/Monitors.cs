using System.Management;
using System.Runtime.InteropServices;
using Brimly.Notch;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Win32;
using Windows.Devices.Bluetooth;
using Windows.Devices.Enumeration;
using Windows.Networking.Connectivity;

namespace Brimly.Services;

/// The watchers behind the small live activities: volume, brightness, mic and camera in use,
/// Caps Lock, dark/light mode, screens, USB drives, network, Bluetooth, downloads, screenshots,
/// waking up and unlocking. The Windows version of Monitors in Activities.swift.
public static class Monitors
{
    static NotchModel m = null!;
    static bool settled;          // ignore what's already true at launch

    public static void Start(NotchModel model)
    {
        m = model;
        void Try(string name, Action a)
        {
            try { a(); }
            catch (Exception e) { Checks.Set(name, "FAILED: " + e.Message); Log.Error(name + ": " + e); }
        }
        Try("Volume", StartVolume);
        Try("Mic/camera in use", StartPrivacy);
        Try("Caps Lock", StartCaps);
        Try("Brightness", StartBrightness);
        Try("Theme", () => { SystemMessages.ThemeChanged += Theme; Checks.Set("Theme", "watching"); });
        Try("Displays", StartDisplays);
        Try("Drives", () => { SystemMessages.DriveChanged += Drive; Checks.Set("Drives", "watching"); });
        Try("Network", StartNetwork);
        Try("Bluetooth", StartBluetooth);
        Try("Downloads", StartDownloads);
        Try("Screenshots", StartScreenshots);
        Try("Wake", () => { SystemMessages.Resumed += Wake; SystemMessages.PowerChanged += () => SystemStats.ReadBattery(m); Checks.Set("Wake", "watching"); });
        Try("Lock", () => { SystemMessages.Unlocked += Unlocked; Checks.Set("Lock", "watching"); });
        Ui.Delay(3, () => settled = true);
    }

    // ---------- Volume ----------
    static double lastVol = -1; static bool lastMute;
    static void StartVolume()
    {
        Ui.Every(0.25, CheckVolume);
        Checks.Set("Volume", "watching " + SystemVolume.DeviceName());
    }
    static void CheckVolume()
    {
        double v; bool mute;
        try { v = SystemVolume.Get(); mute = SystemVolume.Muted(); } catch { return; }
        bool changed = lastVol >= 0 && (Math.Abs(v - lastVol) > 0.004 || mute != lastMute);
        lastVol = v; lastMute = mute;
        m.Volume = v * 100;
        if (!changed) return;
        bool off = mute || v < 0.01;
        m.Show(new LiveActivity
        {
            Key = "volume", Icon = off ? G.Mute : v < 0.34 ? G.Volume1 : G.Volume, Title = "Volume",
            Detail = off ? "Muted" : $"{Math.Round(v * 100)}%", Progress = off ? 0 : v, Duration = 1.6,
        });
    }

    // ---------- Brightness (laptop screens; external monitors don't report it) ----------
    static ManagementEventWatcher? brightWatch;
    static void StartBrightness()
    {
        try
        {
            using var s = new ManagementObjectSearcher(new ManagementScope(@"root\WMI"), new SelectQuery("WmiMonitorBrightness"));
            if (s.Get().Count == 0) { Checks.Set("Brightness", "no built-in screen brightness (normal on desktops)"); return; }
        }
        catch { Checks.Set("Brightness", "not available on this PC"); return; }
        brightWatch = new ManagementEventWatcher(new ManagementScope(@"root\WMI"), new EventQuery("SELECT * FROM WmiMonitorBrightnessEvent"));
        brightWatch.EventArrived += (_, e) =>
        {
            double b = Convert.ToDouble(e.NewEvent["Brightness"]) / 100.0;
            Ui.OnUI(() => m.Show(new LiveActivity
            {
                Key = "brightness", Icon = G.Brightness, Color = C.Yellow, Title = "Brightness",
                Detail = $"{Math.Round(b * 100)}%", Progress = b, Duration = 1.6,
            }));
        };
        brightWatch.Start();
        Checks.Set("Brightness", "watching");
    }

    // ---------- Mic and camera in use ----------
    // Windows records, per app, when it last started and stopped using the mic or camera.
    // "LastUsedTimeStop = 0" means the app is using it right now. This is the same record the
    // Windows privacy indicator uses.
    static void StartPrivacy()
    {
        Ui.Every(1.5, CheckPrivacy);
        Checks.Set("Mic/camera in use", "reading Windows privacy records");
    }
    static bool InUse(string capability)
    {
        const string root = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\";
        using var k = Registry.CurrentUser.OpenSubKey(root + capability);
        if (k == null) return false;
        bool Scan(RegistryKey key, bool skipSelf)
        {
            foreach (var name in key.GetSubKeyNames())
            {
                if (name == "NonPackaged") continue;
                if (skipSelf && name.Contains("Brimly", StringComparison.OrdinalIgnoreCase)) continue;
                using var app = key.OpenSubKey(name);
                if (app?.GetValue("LastUsedTimeStop") is long stop && stop == 0 && app.GetValue("LastUsedTimeStart") is long start && start > 0) return true;
            }
            return false;
        }
        if (Scan(k, false)) return true;
        using var np = k.OpenSubKey("NonPackaged");
        return np != null && Scan(np, true);
    }
    static void CheckPrivacy()
    {
        bool mic = false, cam = false;
        try { mic = InUse("microphone"); cam = InUse("webcam"); } catch { return; }
        if ((m.Expanded && m.Page == Page.Mirror) || m.MirrorLive) cam = false;
        if (mic != m.MicOn)
        {
            m.MicOn = mic; m.MicSince = mic ? DateTime.Now : null;
            if (mic && settled) m.Show(new LiveActivity { Key = "mic", Icon = G.Mic, Color = C.Orange, Title = "Microphone in use", Duration = 2 });
            m.Notify();
        }
        if (cam != m.CameraOn)
        {
            m.CameraOn = cam;
            if (cam && settled) m.Show(new LiveActivity { Key = "camera", Icon = G.Video, Color = C.Green, Title = "Camera in use", Duration = 2 });
            m.Notify();
        }
    }

    // ---------- Caps Lock ----------
    static void StartCaps()
    {
        m.CapsOn = (Native.GetKeyState(0x14) & 1) != 0;
        Ui.Every(0.2, () =>
        {
            bool on = (Native.GetKeyState(0x14) & 1) != 0;
            if (on == m.CapsOn) return;
            m.CapsOn = on;
            m.Show(new LiveActivity { Key = "caps", Icon = G.Up, Title = on ? "Caps Lock on" : "Caps Lock off", Duration = 1.3 });
            m.Notify();
        });
        Checks.Set("Caps Lock", "watching");
    }

    // ---------- Dark / light mode ----------
    static bool? lastDark;
    static void Theme()
    {
        using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        bool dark = k?.GetValue("AppsUseLightTheme") is int i && i == 0;
        if (dark == lastDark) return;
        lastDark = dark;
        m.Show(new LiveActivity { Key = "theme", Icon = dark ? G.Moon : G.Brightness, Color = dark ? C.Indigo : C.Yellow, Title = dark ? "Dark mode" : "Light mode", Duration = 2 });
    }

    // ---------- Screens ----------
    static HashSet<string> screens = new();
    static string ScreenName((IntPtr handle, Native.RECT bounds, Native.RECT work, bool primary, string name) s) =>
        $"{s.name.Replace(@"\\.\", "")} ({s.bounds.Width}×{s.bounds.Height})";
    static void StartDisplays()
    {
        screens = Native.Monitors().Select(s => s.name).ToHashSet();
        using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
            lastDark = k?.GetValue("AppsUseLightTheme") is int i && i == 0;
        SystemMessages.DisplayChanged += () => Ui.Delay(1, () =>
        {
            var now = Native.Monitors();
            var names = now.Select(s => s.name).ToHashSet();
            foreach (var s in now.Where(s => !screens.Contains(s.name)))
                m.Show(new LiveActivity { Key = "display", Icon = G.Display, Color = C.Cyan, Title = "Screen connected", Detail = ScreenName(s), Duration = 3 });
            if (screens.Except(names).Any())
                m.Show(new LiveActivity { Key = "display", Icon = G.Display, Color = C.Gray, Title = "Screen disconnected", Detail = $"{now.Length} screen{(now.Length == 1 ? "" : "s")} now", Duration = 3 });
            screens = names;
        });
        Checks.Set("Displays", $"{screens.Count} screen(s)");
    }

    // ---------- USB drives ----------
    static void Drive(char letter, bool arrived)
    {
        var root = letter + @":\";
        if (arrived)
        {
            string title = root, detail = "";
            try
            {
                var d = new DriveInfo(root);
                if (d.IsReady) { title = string.IsNullOrEmpty(d.VolumeLabel) ? $"Drive {letter}:" : d.VolumeLabel; detail = Size(d.TotalSize); }
            }
            catch { }
            m.Show(new LiveActivity { Key = "drive", Icon = G.Usb, Color = C.Blue, Title = title, Detail = detail, Duration = 3, Tap = () => Shell.Open(root) });
        }
        else m.Show(new LiveActivity { Key = "drive", Icon = G.Eject, Color = C.Gray, Title = $"Drive {letter}:", Detail = "Removed", Duration = 2.5 });
    }

    public static string Size(long bytes)
    {
        string[] u = { "bytes", "KB", "MB", "GB", "TB" };
        double v = bytes; int i = 0;
        while (v >= 1000 && i < u.Length - 1) { v /= 1000; i++; }
        return i == 0 ? $"{bytes} bytes" : $"{v:0.#} {u[i]}";
    }

    // ---------- Network ----------
    static string? lastNet;
    static void StartNetwork()
    {
        lastNet = NetSig(out _, out _, out _);
        NetworkInformation.NetworkStatusChanged += _ => Ui.OnUI(() => Ui.Delay(0.8, NetChanged));
        Checks.Set("Network", "watching");
    }
    static string NetSig(out bool online, out bool wifi, out string? name)
    {
        online = false; wifi = false; name = null;
        try
        {
            var p = NetworkInformation.GetInternetConnectionProfile();
            if (p != null)
            {
                var level = p.GetNetworkConnectivityLevel();
                online = level == NetworkConnectivityLevel.InternetAccess || level == NetworkConnectivityLevel.ConstrainedInternetAccess;
                wifi = p.IsWlanConnectionProfile;
                name = wifi ? p.WlanConnectionProfileDetails?.GetConnectedSsid() : p.ProfileName;
            }
        }
        catch { }
        return $"{online}-{wifi}-{name}";
    }
    static void NetChanged()
    {
        var sig = NetSig(out bool online, out bool wifi, out string? name);
        if (sig == lastNet) return;
        lastNet = sig;
        if (online) m.Show(new LiveActivity { Key = "net", Icon = wifi ? G.Wifi : G.Ethernet, Color = C.Blue, Title = name ?? (wifi ? "Wi‑Fi" : "Network"), Detail = "Connected", Duration = 2.5 });
        else m.Show(new LiveActivity { Key = "net", Icon = G.WifiOff, Color = C.Red, Title = "Offline", Detail = "No internet", Duration = 3 });
    }

    // ---------- Bluetooth ----------
    static DeviceWatcher? bt;
    static readonly Dictionary<string, string> btNames = new();
    static void StartBluetooth()
    {
        var sel = BluetoothDevice.GetDeviceSelectorFromConnectionStatus(BluetoothConnectionStatus.Connected);
        bt = DeviceInformation.CreateWatcher(sel, null, DeviceInformationKind.AssociationEndpoint);
        bool ready = false;
        bt.Added += (_, d) =>
        {
            lock (btNames) btNames[d.Id] = d.Name;
            if (ready && !string.IsNullOrEmpty(d.Name))
                Ui.OnUI(() => m.Show(new LiveActivity { Key = "bt", Icon = BtIcon(d.Name), Color = C.Blue, Title = d.Name, Detail = "Connected", Duration = 3 }));
        };
        bt.Removed += (_, u) =>
        {
            string? name; lock (btNames) { btNames.TryGetValue(u.Id, out name); btNames.Remove(u.Id); }
            if (!string.IsNullOrEmpty(name))
                Ui.OnUI(() => m.Show(new LiveActivity { Key = "bt", Icon = BtIcon(name), Color = C.Gray, Title = name, Detail = "Disconnected", Duration = 2.5 }));
        };
        bt.Updated += (_, _) => { };
        bt.EnumerationCompleted += (_, _) => ready = true;
        bt.Start();
        Checks.Set("Bluetooth", "watching");
    }
    static string BtIcon(string name)
    {
        var n = name.ToLowerInvariant();
        if (n.Contains("pods") || n.Contains("buds") || n.Contains("head") || n.Contains("wh-") || n.Contains("wf-") || n.Contains("beats")) return G.Headphones;
        if (n.Contains("phone") || n.Contains("galaxy") || n.Contains("pixel")) return G.Phone;
        return G.Bluetooth;
    }

    // ---------- Downloads and screenshots ----------
    static FolderWatch? downloads, shots;
    [DllImport("shell32.dll")] static extern int SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid id, uint flags, IntPtr token, out IntPtr path);
    public static string KnownFolder(Guid id, string fallback)
    {
        try
        {
            if (SHGetKnownFolderPath(id, 0, IntPtr.Zero, out var p) == 0)
            {
                var s = Marshal.PtrToStringUni(p); Marshal.FreeCoTaskMem(p);
                if (!string.IsNullOrEmpty(s)) return s;
            }
        }
        catch { }
        return fallback;
    }
    public static string DownloadsDir => KnownFolder(new Guid("374DE290-123F-4565-9164-39C4925E467B"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads"));
    public static string ScreenshotsDir => KnownFolder(new Guid("b7bede81-df94-4682-a7d8-57a52620b86f"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Screenshots"));

    static void StartDownloads()
    {
        var skip = new[] { ".crdownload", ".part", ".partial", ".tmp", ".download", ".opdownload" };
        downloads = new FolderWatch(DownloadsDir, n => !skip.Contains(Path.GetExtension(n).ToLowerInvariant()) && !n.StartsWith("~$") && !n.StartsWith(".") , path =>
        {
            var name = Path.GetFileName(path);
            Rewind.Shared.Add("download", name, "Downloaded", path);
            m.Show(new LiveActivity
            {
                Key = "dl-" + path, Style = LiveActivity.Kind.Banner, Icon = G.Download, Color = C.Blue, Title = name,
                Detail = "Download finished", Body = Size(new FileInfo(path).Length), File = path, Duration = 6, Tap = () => Shell.Reveal(path),
            });
        });
        Checks.Set("Downloads", downloads.Ok ? "watching" : "folder not found");
    }

    static void StartScreenshots()
    {
        var exts = new[] { ".png", ".jpg", ".jpeg", ".mp4" };
        shots = new FolderWatch(ScreenshotsDir, n => exts.Contains(Path.GetExtension(n).ToLowerInvariant()), path =>
        {
            bool video = Path.GetExtension(path).Equals(".mp4", StringComparison.OrdinalIgnoreCase);
            Rewind.Shared.Add("screenshot", video ? "Screen recording" : "Screenshot", Path.GetFileName(path), path);
            BitmapImage? img = null;
            if (!video) try { img = new BitmapImage(new Uri(path)) { DecodePixelHeight = 120 }; } catch { }
            m.Show(new LiveActivity
            {
                Key = "shot-" + path, Style = LiveActivity.Kind.Banner, Icon = video ? G.Record : G.Screenshot, Color = C.White, Image = img,
                Title = video ? "Screen recording saved" : "Screenshot taken", Detail = "Drag the picture to use it",
                Body = Path.GetFileName(path), File = path, Duration = 6, Tap = () => Shell.Open(path),
            });
        });
        Checks.Set("Screenshots", shots.Ok ? "watching " + ScreenshotsDir.Replace(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "~") : "folder not found yet");
    }

    // ---------- Wake / unlock ----------
    static void Wake() => Ui.Delay(1.5, () =>
    {
        SystemStats.ReadBattery(m);
        int h = DateTime.Now.Hour;
        var hello = h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening";
        m.Show(new LiveActivity { Key = "wake", Icon = G.Brightness, Color = C.Orange, Title = hello,
                                  Detail = DateTime.Now.ToShortTimeString() + (m.HasBattery ? $" · {m.Battery}%" : ""), Duration = 3 });
    });

    /// The Mac plays a lock-opening animation when Touch ID unlocks. Windows Hello can't be
    /// watched like that, so Brimly shows an "Unlocked" activity after you sign back in.
    static void Unlocked() => Ui.Delay(0.6, () =>
        m.Show(new LiveActivity { Key = "lock-unlock", Icon = G.Unlock, Color = C.Green, Title = "Unlocked", Detail = "Welcome back", Duration = 2 }));
}

/// Watches a folder for new files that have finished being written (FolderWatch in Activities.swift).
public sealed class FolderWatch
{
    readonly FileSystemWatcher? w;
    readonly Func<string, bool> accept;
    readonly Action<string> found;
    readonly HashSet<string> seen = new(StringComparer.OrdinalIgnoreCase);
    public bool Ok => w != null;

    public FolderWatch(string dir, Func<string, bool> accept, Action<string> found)
    {
        this.accept = accept; this.found = found;
        if (!Directory.Exists(dir)) return;
        foreach (var f in Directory.EnumerateFiles(dir)) seen.Add(f);
        w = new FileSystemWatcher(dir) { IncludeSubdirectories = false, EnableRaisingEvents = true, NotifyFilter = NotifyFilters.FileName | NotifyFilters.Size };
        w.Created += (_, e) => Consider(e.FullPath);
        w.Renamed += (_, e) => Consider(e.FullPath);
    }

    void Consider(string path)
    {
        var name = Path.GetFileName(path);
        if (!accept(name)) return;
        lock (seen) { if (!seen.Add(path)) return; }
        // Wait until the file stops growing and can be opened.
        Task.Run(async () =>
        {
            long last = -1;
            for (int i = 0; i < 120; i++)
            {
                await Task.Delay(500);
                try
                {
                    if (!File.Exists(path)) return;
                    var len = new FileInfo(path).Length;
                    if (len == last && len > 0)
                    {
                        using (File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) { }
                        Ui.OnUI(() => found(path));
                        return;
                    }
                    last = len;
                }
                catch { }
            }
        });
    }
}
