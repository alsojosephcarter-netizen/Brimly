using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.UI;

namespace Brimly.Notch;

/// Everything the notch shows. The Windows twin of NotchModel in main.swift: the same pages,
/// sizes, live activity queue and rules.
public sealed partial class NotchModel
{
    public static NotchModel Shared { get; private set; } = null!;
    public NotchModel() { Shared = this; LoadClips(); }

    /// Fired once per UI pass after anything changes (many changes in a row are one redraw).
    public event Action? Changed;
    bool dirty;
    public void Notify()
    {
        if (dirty) return;
        dirty = true;
        App.UI.TryEnqueue(() => { dirty = false; try { Changed?.Invoke(); } catch (Exception e) { Log.Error("Redraw: " + e); } });
    }

    public const double BarHeight = 32;          // Windows has no menu bar; the Mac's is about 32–38
    public const double ExpandedW = 580, ExpandedH = 300;
    public static double CollapsedW => Names.Width(Prefs.S.Length);
    public static double ActivityW => CollapsedW + 90;

    public bool Expanded, Closing;
    public int HomePage;
    public bool NavForward = true;
    public Page Page = Page.Home;
    public bool MirrorLive;
    public bool HoldClosed;          // after opening an app: stay shut until the pointer leaves
    public bool HoldOpen;            // keep open (choosing files, recording)
    public bool DropTarget;
    public Action OpenSettings = () => { };
    /// Asks the window to open (set by NotchWindow).
    public Action RequestOpen = () => { };

    // Status flags shown in the resting notch
    public bool MicOn, CameraOn, CapsOn, MicMuted;
    public DateTime? MicSince;
    public string? FocusName;

    // Battery
    public int Battery = 100;
    public bool Charging, OnPower, HasBattery;
    public int? MinutesLeft;

    // System
    public double Cpu, RamUsed, RamTotal = 1, DiskUsed, DiskTotal = 1;
    public double? Gpu;

    // Now playing (filled in by Services.Media)
    public string? Player;           // app name: "Spotify", "Chrome"…
    public string Title = "", Artist = "";
    public bool IsPlaying;
    public double Position, Duration;
    public DateTime PolledAt = DateTime.Now;
    public ImageSource? Artwork;
    public Color ArtColor = C.Pink;
    public bool CanSeek;

    public bool MusicShown => Player != null && IsPlaying && Prefs.S.IsOn(ActivityKind.Music);
    public bool MicShown => MicOn && Prefs.S.IsOn(ActivityKind.MicCamera);
    public bool CameraShown => CameraOn && Prefs.S.IsOn(ActivityKind.MicCamera);
    public bool CapsShown => CapsOn && Prefs.S.IsOn(ActivityKind.Caps);
    public bool FocusShown => FocusName != null && Prefs.S.IsOn(ActivityKind.Focus);

    public double LivePosition(DateTime at) => !IsPlaying ? Position : Math.Min(Duration, Position + (at - PolledAt).TotalSeconds);

    // MARK: Pages

    public void Open(Page p)
    {
        NavForward = p != Page.Home;
        var old = Page;
        Page = p;
        if (old == Page.Mirror && p != Page.Mirror) { MirrorLive = false; Services.Camera.Shared.Stop(); }
        if (p == Page.System) Services.SystemStats.Read(this);
        if (p == Page.Weather) Services.Weather.Shared.Refresh();
        if (p == Page.Volume) Services.AppVolume.Shared.Refresh();
        Notify();
    }

    public void SetHomePage(int n)
    {
        int target = Math.Clamp(n, 0, HomePageCount - 1);
        if (target == HomePage) return;
        HomePage = target;
        Notify();
    }

    /// The open popup is only as big as the page needs (expandedSize in main.swift).
    public Size ExpandedSize
    {
        get
        {
            double bh = BarHeight;
            switch (Page)
            {
                case Page.Home: return new(580, bh + 168);
                case Page.Mirror: return new(300 + 28, bh + 225 + 52 + 14);
                case Page.Volume: return new(580, bh + 220);
                case Page.Rewind: return new(580, bh + 240);
                case Page.Search: return new(620, bh + 340);
                case Page.Claude: return new(620, bh + (Prefs.S.AiTool == AITool.Wisp ? 300 : 250));
                case Page.Notes: return new(620, bh + 250);
                case Page.Colors: return new(580, bh + 200);
                case Page.Speed: return new(580, bh + (Services.SpeedTest.Shared.History.Count == 0 ? 150 : 215));
                case Page.Player:
                    var np = Services.NotchPlayer.Shared;
                    if (np.HasVideo && !np.ShowLibrary)
                    {
                        var v = np.VideoSize();
                        return new(Math.Max(v.Width, 360) + 28, bh + v.Height + 52 + 14);
                    }
                    return new(580, bh + 220);
                case Page.Nearby: return new(580, bh + 240);
                case Page.Browse: return new(620, bh + 300);
                default: return new(580, bh + 180);
            }
        }
    }

    /// Size of the notch when it isn't open (collapsedSize in Activities.swift).
    public Size CollapsedSize
    {
        get
        {
            if (Activity is LiveActivity a)
                return a.Style == LiveActivity.Kind.Banner ? new(440, BarHeight + 66) : new(360, BarHeight);
            return new(HasStatus ? ActivityW : CollapsedW, BarHeight);
        }
    }

    public bool HasStatus =>
        MirrorLive || MusicShown || MicShown || CameraShown || CapsShown || FocusShown || MicMuted
        || CountdownEnd != null || CountdownPaused != null || StopwatchStart != null
        || Services.ClaudeHub.Shared.Working.Any();

    // MARK: Home tiles

    public enum Tile { Mirror, Media, System, Weather, Volume, Settings, Notes, Colors, Speed, Rewind, Captions, Pet }
    static Feature? FeatureOf(Tile t) => t switch
    {
        Tile.Mirror => Feature.Mirror, Tile.Media => Feature.Media, Tile.System => Feature.System, Tile.Weather => Feature.Weather,
        Tile.Volume => Feature.Volume, Tile.Settings => null, Tile.Rewind => Feature.Rewind, Tile.Notes => Feature.Notes,
        Tile.Colors => Feature.Colors, Tile.Speed => Feature.Speed, Tile.Captions => Feature.Captions, Tile.Pet => Feature.Pet, _ => null,
    };
    public List<Tile> HomeTiles => Enum.GetValues<Tile>().Where(t => FeatureOf(t) is not Feature f || Prefs.S.IsOn(f)).ToList();
    public int HomePageCount => Math.Max(1, (HomeTiles.Count + 2) / 3);

    // MARK: Live activities

    public LiveActivity? Activity;
    readonly List<LiveActivity> queue = new();
    DateTime activityDeadline = DateTime.MaxValue;

    public void Show(LiveActivity a)
    {
        if (Activities.Of(a.Key) is ActivityKind k && !Prefs.S.IsOn(k)) return;
        if (Activity is LiveActivity cur)
        {
            if (cur.Key == a.Key) Activity = a;                     // update in place (volume…)
            else if (a.Sticky) { queue.Insert(0, cur); Activity = a; }
            else if (cur.Sticky || cur.Style == LiveActivity.Kind.Banner) { if (queue.Count < 6) queue.Add(a); return; }
            else Activity = a;
        }
        else Activity = a;
        activityDeadline = DateTime.Now.AddSeconds(a.Duration);
        Notify();
    }

    public void Dismiss(string key)
    {
        if (key == "timer-done") Services.TimerAlarm.Stop();
        queue.RemoveAll(q => q.Key == key);
        if (Activity?.Key == key) Advance();
    }

    public void DismissCurrent() => Advance();

    void Advance()
    {
        if (Activity?.Key == "timer-done") Services.TimerAlarm.Stop();
        if (queue.Count > 0) { Activity = queue[0]; queue.RemoveAt(0); } else Activity = null;
        if (Activity != null) activityDeadline = DateTime.Now.AddSeconds(Activity.Duration);
        Notify();
    }

    /// Called many times a second. Hovering a banner keeps it up.
    public void TickActivity(bool hovering)
    {
        if (Activity is not LiveActivity a || a.Sticky) return;
        if (hovering) { if (activityDeadline < DateTime.Now.AddSeconds(1)) activityDeadline = DateTime.Now.AddSeconds(1); return; }
        if (DateTime.Now > activityDeadline) Advance();
    }

    /// What's going on right now, as separate cards under the open notch (liveItems).
    public List<LiveItem> LiveItems
    {
        get
        {
            var out_ = new List<LiveItem>();
            if (Page == Page.Browse || Page == Page.Search) return out_;
            if (Page != Page.Claude)
                foreach (var s in Services.ClaudeHub.Shared.Shown.Take(3)) out_.Add(new(LiveItemKind.Claude, s.Id));
            if (Activity is LiveActivity a && !a.Key.StartsWith("claude-")
                && (!new[] { "volume", "brightness", "caps", "copied" }.Contains(a.Key) || a.Style == LiveActivity.Kind.Banner))
                out_.Add(new(LiveItemKind.Activity, a.Key));
            if (MusicShown && Page != Page.Media) out_.Add(new(LiveItemKind.Music));
            if ((CountdownEnd != null || CountdownPaused != null) && Page != Page.Timer) out_.Add(new(LiveItemKind.Timer));
            if (StopwatchStart != null && Page != Page.Timer) out_.Add(new(LiveItemKind.Stopwatch));
            if (MicShown) out_.Add(new(LiveItemKind.Mic));
            if (CameraShown) out_.Add(new(LiveItemKind.Camera));
            if (FocusShown) out_.Add(new(LiveItemKind.Focus));
            if (CapsShown) out_.Add(new(LiveItemKind.Caps));
            if (Services.Browser.Shared.PlayingShelved != null) out_.Add(new(LiveItemKind.BrowseAudio));
            if (Services.Nearby.Shared.Peers.Count > 0 && Page != Page.Nearby && Prefs.S.IsOn(ActivityKind.Nearby) && Prefs.S.IsOn(Feature.Nearby))
                out_.Add(new(LiveItemKind.Nearby));
            return out_.Take(5).ToList();
        }
    }

    public const double CardHeight = 46, CardGap = 6;
    public double LiveStackHeight { get { int n = LiveItems.Count; return n == 0 ? 0 : CardGap + n * (CardHeight + CardGap); } }

    // MARK: Side widgets

    public bool ShowsWidgets => Expanded && Page == Page.Home && Prefs.S.IsOn(Feature.Widgets) && !Prefs.S.TopBar
        && (Prefs.S.LeftWidget != WidgetKind.None || Prefs.S.RightWidget != WidgetKind.None);
    public double WidgetSide => ExpandedSize.Height - BarHeight - 12;
    public const double WidgetGap = 12;

    // MARK: Closing

    public event Action? CloseRequested;
    /// Starts the close animation (beginClose in Merge.swift). The window does the animation.
    public void BeginClose()
    {
        if (!Expanded || Closing) return;
        bool wasMirror = Page == Page.Mirror;
        bool keepMirror = wasMirror && Services.Camera.Shared.Running;
        if (keepMirror) MirrorLive = true;
        else if (wasMirror) Services.Camera.Shared.Stop();
        Closing = true;
        Notify();
        CloseRequested?.Invoke();
    }

    /// The window calls this once the close animation has finished.
    public void FinishClose()
    {
        Expanded = false;
        Closing = false;
        Page = Page.Home;
        HomePage = 0;
        Notify();
    }
}
