using System.Diagnostics;
using System.Net.Http;
using Brimly.Notch;
using NAudio.CoreAudioApi;

namespace Brimly.Services;

// ---------------------------------------------------------------- Rewind
public sealed class RewindEntry
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public DateTime Time { get; set; } = DateTime.Now;
    public string Kind { get; set; } = "";       // song, download, screenshot, copy, file, app, web
    public string Title { get; set; } = "";
    public string Detail { get; set; } = "";
    public string Ref { get; set; } = "";
    public string Icon => Kind switch { "song" => G.Music, "download" => G.Download, "screenshot" => G.Screenshot, "copy" => G.Copy, "file" => G.Document, "app" => G.Apps, "web" => G.Globe, _ => G.History };
    public Windows.UI.Color Color => Kind switch { "song" => C.Pink, "download" => C.Blue, "screenshot" => C.White, "copy" or "file" => C.Orange, "app" => C.Purple, "web" => C.Cyan, _ => C.Teal };
}

/// Today's songs, apps, downloads, screenshots, copies and websites (Rewind.swift). Kept on this PC, replaced each day.
public sealed class Rewind
{
    public static Rewind Shared { get; } = new();
    public List<RewindEntry> Entries = Store.Load("rewind", new List<RewindEntry>()).Where(e => e.Time.Date == DateTime.Today).ToList();
    public string? Filter;
    NotchModel? m;
    bool saving;
    IntPtr lastFront;

    public void Start(NotchModel model)
    {
        m = model;
        // Apps you switch to (Windows has no "app activated" broadcast for other apps; check once a second).
        Ui.Every(1, () =>
        {
            var h = Native.GetForegroundWindow();
            if (h == lastFront || h == IntPtr.Zero) return;
            lastFront = h;
            try
            {
                Native.GetWindowThreadProcessId(h, out var pid);
                using var p = Process.GetProcessById((int)pid);
                if (p.Id == Environment.ProcessId) return;
                var path = p.MainModule?.FileName;
                if (path == null || p.MainWindowHandle == IntPtr.Zero) return;
                var name = p.ProcessName.ToLowerInvariant();
                if (name is "explorer" or "searchhost" or "startmenuexperiencehost" or "shellexperiencehost" or "applicationframehost" or "lockapp") return;
                Add("app", PinnedApps.Name(path), "", path);
            }
            catch { }
        });
        Checks.Set("Rewind", Prefs.S.Rewind ? "on" : "off");
    }

    public IEnumerable<RewindEntry> Shown => Filter switch
    {
        null => Entries,
        "download" => Entries.Where(e => e.Kind is "download" or "screenshot" or "file"),
        _ => Entries.Where(e => e.Kind == Filter),
    };

    public void Add(string kind, string title, string detail, string reference)
    {
        if (!Prefs.S.Rewind) return;
        var now = DateTime.Now;
        Entries.RemoveAll(e => e.Time.Date != DateTime.Today);
        if (kind == "app")
        {
            var lastApp = Entries.FirstOrDefault(e => e.Kind == "app");
            if (lastApp != null && lastApp.Ref == reference) return;
            if (Entries.Take(3).Any(e => e.Kind == "app" && e.Ref == reference && (now - e.Time).TotalSeconds < 60)) return;
        }
        int i = Entries.FindIndex(e => e.Kind == kind && e.Ref == reference);
        if (i >= 0 && ((now - Entries[i].Time).TotalSeconds < 120 || kind != "app")) Entries.RemoveAt(i);
        Entries.Insert(0, new RewindEntry { Kind = kind, Title = title, Detail = detail, Ref = reference, Time = now });
        if (Entries.Count > 400) Entries.RemoveRange(400, Entries.Count - 400);
        Save();
        m?.Notify();
    }

    public void Clear() { Entries.Clear(); Store.Delete("rewind"); m?.Notify(); }

    void Save()
    {
        if (saving) return;
        saving = true;
        Ui.Delay(1, () => { saving = false; Store.Save("rewind", Entries); });
    }

    public void Restore(RewindEntry e)
    {
        var model = NotchModel.Shared;
        switch (e.Kind)
        {
            case "song":
                // The Mac can ask Music or Spotify to play a song again. Windows media controls can't
                // pick a song, so Brimly searches for it in the app instead where it can.
                if (e.Ref.Contains("Spotify", StringComparison.OrdinalIgnoreCase)) Shell.Open("spotify:search:" + Uri.EscapeDataString(e.Title + " " + e.Detail));
                else ClipboardWatch.CopyText(e.Title + " – " + e.Detail);
                model.Show(new LiveActivity { Key = "rewind", Icon = G.Music, Color = C.Pink, Title = e.Ref.Contains("Spotify", StringComparison.OrdinalIgnoreCase) ? "Searching Spotify" : "Song name copied", Detail = e.Title, Duration = 2.2 });
                break;
            case "download": case "screenshot": case "file":
                if (File.Exists(e.Ref)) Shell.Reveal(e.Ref);
                else model.Show(new LiveActivity { Key = "rewind", Icon = G.Folder, Color = C.Orange, Title = "File's gone", Detail = "Moved or deleted", Duration = 2 });
                break;
            case "copy":
                ClipboardWatch.CopyText(e.Ref);
                model.Show(new LiveActivity { Key = "rewind", Icon = G.Copy, Color = C.Orange, Title = "Copied again", Detail = e.Title.Length > 28 ? e.Title[..28] : e.Title, Duration = 1.6 });
                break;
            case "app": Shell.Open(e.Ref); break;
            case "web": Browser.Open(e.Ref); break;
        }
    }
}

// ---------------------------------------------------------------- Break reminders
public enum BreakKind { Water, Stand, Eyes }

/// Gentle reminders to drink water, stand up and rest your eyes (Breaks.swift). Only counts time
/// you're at the PC, waits during calls and full-screen video, and starts over after 5 minutes away.
public sealed class Breaks
{
    public static Breaks Shared { get; } = new();
    public static readonly int[] Choices = { 15, 20, 30, 45, 60, 90, 120 };
    public sealed class Setting { public bool On { get; set; } public int Minutes { get; set; } }
    public Dictionary<BreakKind, Setting> S = Store.Load("breaks", new Dictionary<BreakKind, Setting>());
    readonly Dictionary<BreakKind, double> counted = new();
    NotchModel? m;

    public static string Label(BreakKind k) => k switch { BreakKind.Water => "Drink water", BreakKind.Stand => "Stand up and stretch", _ => "Rest your eyes (20-20-20)" };
    public static string Icon(BreakKind k) => k switch { BreakKind.Water => G.Drop, BreakKind.Stand => G.Up, _ => G.Info };
    public static Windows.UI.Color Color(BreakKind k) => k switch { BreakKind.Water => C.Blue, BreakKind.Stand => C.Green, _ => C.Teal };
    static string Title(BreakKind k) => k switch { BreakKind.Water => "Time for some water", BreakKind.Stand => "Time to stand up", _ => "Rest your eyes" };
    static string Line(BreakKind k) => k switch { BreakKind.Water => "Have a drink 💧", BreakKind.Stand => "Stand up, stretch, walk around for a minute", _ => "Look at something 20 feet (6 m) away for 20 seconds" };

    Breaks()
    {
        foreach (var k in Enum.GetValues<BreakKind>())
        {
            if (!S.ContainsKey(k)) S[k] = new Setting { On = k != BreakKind.Eyes, Minutes = k == BreakKind.Eyes ? 20 : 60 };
            counted[k] = 0;
        }
    }

    public void Set(BreakKind k, bool? on = null, int? minutes = null)
    {
        if (on is bool o) S[k].On = o;
        if (minutes is int mm) S[k].Minutes = mm;
        counted[k] = 0;
        Store.Save("breaks", S);
    }

    public void Start(NotchModel model)
    {
        m = model;
        Ui.Every(30, () => Check(30));
        Checks.Set("Breaks", "running");
    }

    void Check(double step)
    {
        if (m == null || !Prefs.S.IsOn(Feature.Breaks)) return;
        if (Native.IdleSeconds() > 300) { foreach (var k in counted.Keys.ToList()) counted[k] = 0; return; }
        if (m.MicOn || m.CameraOn || Notch.NotchWindow.Instance?.FullScreenInFront == true) return;
        BreakKind? due = null;
        foreach (var k in Enum.GetValues<BreakKind>())
        {
            if (!S[k].On) continue;
            counted[k] += step;
            if (due == null && counted[k] >= S[k].Minutes * 60) due = k;
        }
        if (due is BreakKind d) { counted[d] = 0; Remind(d); }
    }

    public void Remind(BreakKind k)
    {
        var key = "break-" + k.ToString().ToLowerInvariant();
        m?.Show(new LiveActivity
        {
            Key = key, Style = LiveActivity.Kind.Banner, Icon = Icon(k), Color = Color(k), Title = Title(k), Detail = "Break reminder", Body = Line(k),
            Duration = 30,
            Buttons =
            {
                new ActivityButton(G.History, C.Orange, () => { counted[k] = Math.Max(0, S[k].Minutes * 60 - 600); m?.Dismiss(key); }),
                new ActivityButton(G.Check, C.Green, () => m?.Dismiss(key)),
            },
        });
    }
}

// ---------------------------------------------------------------- Per-app volume
public sealed class AudioApp
{
    public int Pid; public string Name = ""; public string? Path; public float Volume; public bool Muted; public bool Playing;
}

/// Each app's volume, from Windows' volume mixer (Core Audio sessions). On the Mac Brimly could also
/// boost past 100%, add EQ and send an app to a different speaker; Windows doesn't let other apps
/// do that, so those parts aren't here.
public sealed class AppVolume
{
    public static AppVolume Shared { get; } = new();
    public List<AudioApp> Apps = new();
    MMDeviceEnumerator? en;

    public void Start() { Checks.Set("Per-app volume", "ready"); }

    public void Refresh()
    {
        var list = new List<AudioApp>();
        try
        {
            en ??= new MMDeviceEnumerator();
            using var dev = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            var sessions = dev.AudioSessionManager.Sessions;
            for (int i = 0; i < sessions.Count; i++)
            {
                var s = sessions[i];
                if (s.IsSystemSoundsSession || s.State == NAudio.CoreAudioApi.Interfaces.AudioSessionState.AudioSessionStateExpired) continue;
                int pid = (int)s.GetProcessID;
                if (pid == 0 || pid == Environment.ProcessId) continue;
                string name = s.DisplayName; string? path = null;
                try
                {
                    using var p = Process.GetProcessById(pid);
                    path = p.MainModule?.FileName;
                    if (string.IsNullOrWhiteSpace(name) || name.StartsWith("@")) name = path != null ? PinnedApps.Name(path) : p.ProcessName;
                }
                catch { if (string.IsNullOrWhiteSpace(name)) continue; }
                var existing = list.FirstOrDefault(a => a.Name == name);
                bool playing = s.State == NAudio.CoreAudioApi.Interfaces.AudioSessionState.AudioSessionStateActive && s.AudioMeterInformation.MasterPeakValue > 0.001;
                if (existing != null) { existing.Playing |= playing; continue; }
                list.Add(new AudioApp { Pid = pid, Name = name, Path = path, Volume = s.SimpleAudioVolume.Volume, Muted = s.SimpleAudioVolume.Mute, Playing = playing });
            }
        }
        catch (Exception e) { Log.Warn("App volume: " + e.Message); }
        Apps = list.OrderByDescending(a => a.Playing).ThenBy(a => a.Name).ToList();
    }

    void ForSessions(int pid, string name, Action<AudioSessionControl> act)
    {
        try
        {
            en ??= new MMDeviceEnumerator();
            using var dev = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            var sessions = dev.AudioSessionManager.Sessions;
            for (int i = 0; i < sessions.Count; i++)
            {
                var s = sessions[i];
                int p = (int)s.GetProcessID;
                string n = s.DisplayName;
                try { if (string.IsNullOrWhiteSpace(n) || n.StartsWith("@")) { using var proc = Process.GetProcessById(p); n = proc.MainModule?.FileName is string f ? PinnedApps.Name(f) : proc.ProcessName; } } catch { }
                if (p == pid || n == name) act(s);
            }
        }
        catch (Exception e) { Log.Warn("App volume set: " + e.Message); }
    }

    public void SetVolume(AudioApp a, float v) { a.Volume = v; ForSessions(a.Pid, a.Name, s => s.SimpleAudioVolume.Volume = Math.Clamp(v, 0, 1)); }
    public void SetMute(AudioApp a, bool mute) { a.Muted = mute; ForSessions(a.Pid, a.Name, s => s.SimpleAudioVolume.Mute = mute); }
}

// ---------------------------------------------------------------- Speed test
public sealed record SpeedResult(DateTime Date, double Down, double Up, double? Latency);

/// Internet speed test against Cloudflare's public speed test (speed.cloudflare.com, the same
/// servers its website uses). The Mac uses Apple's built-in networkQuality tool instead.
/// Uses about 100–250 MB of data.
public sealed class SpeedTest
{
    public static SpeedTest Shared { get; } = new();
    public enum State { Idle, Running, Done, Failed }
    public State Now = State.Idle;
    public string? Why;
    public double Down, Up;
    public double? Latency;
    public string Phase = "";
    public List<SpeedResult> History = Store.Load("speed.history", new List<SpeedResult>());
    CancellationTokenSource? cts;
    static readonly HttpClient http = new(new SocketsHttpHandler { MaxConnectionsPerServer = 8, PooledConnectionLifetime = TimeSpan.FromMinutes(1) })
    { Timeout = TimeSpan.FromSeconds(30), DefaultRequestHeaders = { { "User-Agent", "Brimly-Windows" } } };
    const string Base = "https://speed.cloudflare.com";

    public bool Running => Now == State.Running;
    public SpeedResult? Last => History.FirstOrDefault();
    public void Toggle() { if (Running) Stop(); else Start(); }

    public void Stop()
    {
        cts?.Cancel(); cts = null;
        if (Running) Now = State.Idle;
        NotchModel.Shared?.Dismiss("speed-run");
        NotchModel.Shared?.Notify();
    }

    public async void Start()
    {
        if (Running) return;
        var m = NotchModel.Shared;
        cts = new CancellationTokenSource();
        var ct = cts.Token;
        Now = State.Running; Down = Up = 0; Latency = null; Why = null;
        ShowLive();
        try
        {
            Phase = "Latency";
            var pings = new List<double>();
            for (int i = 0; i < 8; i++)
            {
                var sw = Stopwatch.StartNew();
                using var r = await http.GetAsync(Base + "/__down?bytes=0", ct);
                sw.Stop();
                if (i > 0) pings.Add(sw.Elapsed.TotalMilliseconds);
            }
            pings.Sort();
            Latency = pings[pings.Count / 2];
            Phase = "Download";
            Down = await Measure(ct, down: true, v => { Down = v; ShowLive(); });
            Phase = "Upload";
            Up = await Measure(ct, down: false, v => { Up = v; ShowLive(); });
            var res = new SpeedResult(DateTime.Now, Down, Up, Latency);
            History.Insert(0, res);
            if (History.Count > 8) History.RemoveRange(8, History.Count - 8);
            Store.Save("speed.history", History);
            Now = State.Done;
            Checks.Set("Speed test", "ran ok");
            m.Dismiss("speed-run");
            if (!(m.Expanded && m.Page == Page.Speed))
                m.Show(new LiveActivity { Key = "speed-done", Style = LiveActivity.Kind.Banner, Icon = G.Speed, Color = C.Green, Title = $"↓ {Nice(Down)}  ↑ {Nice(Up)} Mbps",
                                          Detail = "Speed test", Body = Latency is double l ? $"Latency {Math.Round(l)} ms" : "", Duration = 6, Tap = () => m.Open(Page.Speed) });
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e)
        {
            Now = State.Failed; Why = "Couldn't reach the test servers. Are you online?";
            Checks.Set("Speed test", "failed: " + e.Message);
            m.Dismiss("speed-run");
            m.Show(new LiveActivity { Key = "speed-done", Icon = G.WifiOff, Color = C.Orange, Title = "Speed test failed", Detail = "Check you're online", Duration = 3 });
        }
        finally { cts = null; m.Notify(); }
    }

    /// Several connections at once for about 8 seconds; the speed is the bytes moved in the last 6 s.
    static async Task<double> Measure(CancellationToken outer, bool down, Action<double> progress)
    {
        using var run = CancellationTokenSource.CreateLinkedTokenSource(outer);
        long bytes = 0, warm = 0;
        var start = Stopwatch.StartNew();
        double warmAt = 2;
        var payload = new byte[2_000_000];
        Random.Shared.NextBytes(payload);
        async Task Worker()
        {
            var buf = new byte[64 * 1024];
            while (!run.IsCancellationRequested)
            {
                try
                {
                    if (down)
                    {
                        using var r = await http.GetAsync(Base + "/__down?bytes=25000000", HttpCompletionOption.ResponseHeadersRead, run.Token);
                        using var s = await r.Content.ReadAsStreamAsync(run.Token);
                        int n;
                        while ((n = await s.ReadAsync(buf, run.Token)) > 0) Interlocked.Add(ref bytes, n);
                    }
                    else
                    {
                        using var content = new ByteArrayContent(payload);
                        using var r = await http.PostAsync(Base + "/__up", content, run.Token);
                        Interlocked.Add(ref bytes, payload.Length);
                    }
                }
                catch (OperationCanceledException) { return; }
            }
        }
        var workers = Enumerable.Range(0, down ? 6 : 4).Select(_ => Task.Run(Worker)).ToList();
        double result = 0;
        while (start.Elapsed.TotalSeconds < 8)
        {
            await Task.Delay(250, outer);
            double t = start.Elapsed.TotalSeconds;
            if (t >= warmAt && warm == 0) { warm = Interlocked.Read(ref bytes); warmAt = t; }
            if (warm > 0 && t > warmAt + 0.5)
            {
                result = (Interlocked.Read(ref bytes) - warm) * 8 / 1e6 / (t - warmAt);
                Ui.OnUI(() => progress(result));
            }
        }
        run.Cancel();
        try { await Task.WhenAll(workers); } catch { }
        if (result <= 0) throw new Exception("no data moved");
        return result;
    }

    void ShowLive()
    {
        var m = NotchModel.Shared;
        if (m == null) return;
        if (m.Expanded && m.Page == Page.Speed) { m.Dismiss("speed-run"); m.Notify(); return; }
        m.Show(new LiveActivity { Key = "speed-run", Icon = G.Speed, Color = C.Green, Title = "Speed test", Detail = $"↓ {Nice(Down)}  ↑ {Nice(Up)} Mbps", Sticky = true, Tap = () => m.Open(Page.Speed) });
    }

    public static string Nice(double v) => v >= 100 ? Math.Round(v).ToString() : v >= 10 ? v.ToString("0.0") : v.ToString("0.00");
}
