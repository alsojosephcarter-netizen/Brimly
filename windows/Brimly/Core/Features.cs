using Windows.UI;

namespace Brimly;

/// Every feature with its own on/off switch, the same list and groups as Features.swift.
public enum Feature
{
    // Home page tiles
    Mirror, Media, System, Weather, Volume, Notes, Colors, Speed, Rewind, Captions, Pet,
    // The row of buttons along the bottom
    Clipboard, Timer, Apps, Browse, Search, Ai, MicMute,
    // Everything else
    Player, Widgets, Gestures, Eyes, Nearby, Breaks,
}

/// Live activity switches (Prefs.swift's ActivityKind).
public enum ActivityKind
{
    Music, Power, Volume, Brightness, MicCamera, Caps, Theme, Network, Bluetooth, Drives,
    Downloads, Screenshots, Clipboard, Displays, Wake, Focus, Calendar, Reminders,
    Notifications, Calls, Timers, Nearby, Browse, Lock, Claude,
}

public enum Page { Home, Mirror, Media, Clipboard, System, Timer, Apps, Weather, Volume, Nearby, Browse, Rewind, Player, Search, Claude, Notes, Colors, Speed }

public static class Features
{
    public static string Key(Feature f) => f switch { Feature.Ai => "ai", Feature.MicMute => "micMute", _ => f.ToString().ToLowerInvariant() };

    public static string Label(Feature f) => f switch
    {
        Feature.Mirror => "Mirror", Feature.Media => "Media", Feature.System => "System", Feature.Weather => "Weather",
        Feature.Volume => "Volume", Feature.Notes => "Quick Notes", Feature.Colors => "Colour Picker", Feature.Speed => "Speed Test",
        Feature.Rewind => "Rewind", Feature.Captions => "Live captions", Feature.Pet => "Notch pet", Feature.Clipboard => "Clipboard",
        Feature.Timer => "Timer", Feature.Apps => "Pinned Apps", Feature.Browse => "NotchBrowse", Feature.Search => "Search",
        Feature.Ai => "AI button", Feature.MicMute => "Mic mute button", Feature.Player => "Notch Player",
        Feature.Widgets => "Side widgets", Feature.Gestures => "Hand gestures", Feature.Eyes => "Notch eyes",
        Feature.Nearby => "Notch to Notch", Feature.Breaks => "Break reminders", _ => f.ToString(),
    };

    public static string Icon(Feature f) => f switch
    {
        Feature.Mirror => G.Camera, Feature.Media => G.Play, Feature.System => G.Cpu, Feature.Weather => G.Cloud,
        Feature.Volume => G.Sliders, Feature.Notes => G.Note, Feature.Colors => G.Eyedropper, Feature.Speed => G.Speed,
        Feature.Rewind => G.History, Feature.Captions => G.Captions, Feature.Pet => "🐾", Feature.Clipboard => G.Clipboard,
        Feature.Timer => G.Timer, Feature.Apps => G.Apps, Feature.Browse => G.Globe, Feature.Search => G.Search,
        Feature.Ai => G.Sparkle, Feature.MicMute => G.MicOff, Feature.Player => G.Film, Feature.Widgets => "▣",
        Feature.Gestures => "✋", Feature.Eyes => "👀", Feature.Nearby => G.Radio, Feature.Breaks => G.Coffee, _ => G.Star,
    };

    public static Color Color(Feature f) => f switch
    {
        Feature.Mirror or Feature.Browse => C.Cyan, Feature.Media => C.Pink, Feature.System => C.Green,
        Feature.Weather => C.Blue, Feature.Volume => C.Indigo, Feature.Notes => C.Yellow, Feature.Colors => C.Pink,
        Feature.Speed => C.Green, Feature.Rewind => C.Teal, Feature.Captions or Feature.Timer => C.Yellow,
        Feature.Pet or Feature.Search => C.Mint, Feature.Clipboard => C.Orange, Feature.Apps => C.Purple,
        Feature.Ai => C.ClaudeOrange, Feature.MicMute => C.Red, Feature.Player => C.Pink, Feature.Widgets => C.Blue,
        Feature.Nearby => C.Cyan, Feature.Breaks => C.Blue, _ => C.White,
    };

    public static string Blurb(Feature f) => f switch
    {
        Feature.Mirror => "Your camera, as a mirror", Feature.Media => "What's playing, with controls",
        Feature.System => "CPU, memory and storage", Feature.Weather => "Today's forecast",
        Feature.Volume => "Volume for each app", Feature.Notes => "A notepad in the notch",
        Feature.Colors => "Copy any colour on screen", Feature.Speed => "Check your internet speed",
        Feature.Rewind => "Get back anything from today", Feature.Captions => "Opens Windows Live Captions",
        Feature.Pet => "A blob that lives in the notch", Feature.Clipboard => "Everything you've copied",
        Feature.Timer => "Countdowns and Pomodoro", Feature.Apps => "Your favourite apps",
        Feature.Browse => "A browser in the notch", Feature.Search => "Find anything on your PC",
        Feature.Ai => "Claude Code, Codex or Cursor", Feature.MicMute => "Mute the mic for every app",
        Feature.Player => "Play your own videos and music", Feature.Widgets => "Squares beside the open notch",
        Feature.Gestures => "Not available on Windows", Feature.Eyes => "Eyes that follow your cursor",
        Feature.Nearby => "Group chat on your Wi‑Fi", Feature.Breaks => "Water, stretch and eye breaks", _ => "",
    };

    /// Features Windows can't do at all. They stay in the list (so it matches the Mac) but can't be turned on.
    public static string? NotOnWindows(Feature f) => f switch
    {
        Feature.Gestures => "Needs Apple's on-device hand tracking (Vision). Windows has no built-in equivalent.",
        _ => null,
    };

    public static readonly (string, Feature[])[] Groups =
    {
        ("Home page", new[] { Feature.Mirror, Feature.Media, Feature.System, Feature.Weather, Feature.Volume, Feature.Notes, Feature.Colors, Feature.Speed, Feature.Rewind, Feature.Captions, Feature.Pet }),
        ("Buttons", new[] { Feature.Clipboard, Feature.Timer, Feature.Apps, Feature.Browse, Feature.Search, Feature.Ai, Feature.MicMute }),
        ("Extras", new[] { Feature.Player, Feature.Widgets, Feature.Gestures, Feature.Eyes, Feature.Nearby, Feature.Breaks }),
    };

    /// Turning something off stops it too, not just its button.
    public static void Apply(Feature f, bool on)
    {
        try
        {
            if (on) { if (f == Feature.Nearby) Services.Nearby.Shared.Start(); return; }
            switch (f)
            {
                case Feature.Pet: Prefs.S.NotchPet = false; break;
                case Feature.Player: Services.NotchPlayer.Shared.Stop(); break;
                case Feature.Nearby: Services.Nearby.Shared.Stop(); break;
                case Feature.Speed: Services.SpeedTest.Shared.Stop(); break;
                case Feature.MicMute: if (Services.MicMute.Shared.Muted) Services.MicMute.Shared.Toggle(); break;
            }
            var m = Notch.NotchModel.Shared;
            if (m != null && m.Page != Page.Home && Of(m.Page) == f) m.Open(Page.Home);
        }
        catch (Exception e) { Log.Warn("Feature apply: " + e.Message); }
    }

    public static Feature? Of(Page p) => p switch
    {
        Page.Mirror => Feature.Mirror, Page.Media => Feature.Media, Page.System => Feature.System, Page.Weather => Feature.Weather,
        Page.Volume => Feature.Volume, Page.Rewind => Feature.Rewind, Page.Clipboard => Feature.Clipboard, Page.Timer => Feature.Timer,
        Page.Apps => Feature.Apps, Page.Browse => Feature.Browse, Page.Search => Feature.Search, Page.Claude => Feature.Ai,
        Page.Player => Feature.Player, Page.Nearby => Feature.Nearby, Page.Notes => Feature.Notes, Page.Colors => Feature.Colors,
        Page.Speed => Feature.Speed, _ => null,
    };
}

public static class Activities
{
    public static string Label(ActivityKind k) => k switch
    {
        ActivityKind.Music => "Music", ActivityKind.Power => "Charging & battery", ActivityKind.Volume => "Volume",
        ActivityKind.Brightness => "Brightness", ActivityKind.MicCamera => "Mic & camera in use", ActivityKind.Caps => "Caps Lock",
        ActivityKind.Theme => "Dark / light mode", ActivityKind.Network => "Wi‑Fi & internet", ActivityKind.Bluetooth => "Bluetooth devices",
        ActivityKind.Drives => "USB drives", ActivityKind.Downloads => "Downloads", ActivityKind.Screenshots => "Screenshots",
        ActivityKind.Clipboard => "Copied", ActivityKind.Displays => "Displays", ActivityKind.Wake => "Wake greeting",
        ActivityKind.Focus => "Focus", ActivityKind.Calendar => "Meetings", ActivityKind.Reminders => "Reminders",
        ActivityKind.Notifications => "Notifications", ActivityKind.Calls => "Calls", ActivityKind.Timers => "Timers",
        ActivityKind.Nearby => "Notch to Notch", ActivityKind.Browse => "NotchBrowse", ActivityKind.Lock => "Lock & unlock",
        ActivityKind.Claude => "AI agents", _ => k.ToString(),
    };

    public static string Icon(ActivityKind k) => k switch
    {
        ActivityKind.Music => G.Music, ActivityKind.Power => G.Charging, ActivityKind.Volume => G.Volume,
        ActivityKind.Brightness => G.Brightness, ActivityKind.MicCamera => G.Mic, ActivityKind.Caps => "⇪",
        ActivityKind.Theme => "◐", ActivityKind.Network => G.Wifi, ActivityKind.Bluetooth => G.Headphones,
        ActivityKind.Drives => G.Usb, ActivityKind.Downloads => G.Download, ActivityKind.Screenshots => G.Screenshot,
        ActivityKind.Clipboard => G.Copy, ActivityKind.Displays => G.Display, ActivityKind.Wake => "🌅",
        ActivityKind.Focus => G.Moon, ActivityKind.Calendar => G.Calendar, ActivityKind.Reminders => G.Checklist,
        ActivityKind.Notifications => G.Bell, ActivityKind.Calls => G.Phone, ActivityKind.Timers => G.Timer,
        ActivityKind.Nearby => G.Radio, ActivityKind.Browse => G.Globe, ActivityKind.Lock => G.Lock, ActivityKind.Claude => G.Sparkle,
        _ => G.Star,
    };

    /// Live activities Windows can't provide to an app like Brimly. Shown greyed out with the reason.
    public static string? NotOnWindows(ActivityKind k) => k switch
    {
        ActivityKind.Calendar => "Windows only lets Store-installed (packaged) apps read your calendar.",
        ActivityKind.Reminders => "Windows has no shared reminders store for apps (Apple Reminders is Mac-only).",
        ActivityKind.Notifications => "Reading other apps' notifications needs a Store-installed (packaged) app and your permission.",
        ActivityKind.Calls => "Windows doesn't tell apps about incoming calls from other apps.",
        ActivityKind.Focus => "Windows doesn't let apps read whether Focus / Do not disturb is on.",
        _ => null,
    };

    /// Which switch a live activity belongs to. null = always shown.
    public static ActivityKind? Of(string key)
    {
        var exact = new Dictionary<string, ActivityKind>
        {
            ["track"] = ActivityKind.Music, ["power"] = ActivityKind.Power, ["lowbat"] = ActivityKind.Power, ["full"] = ActivityKind.Power,
            ["volume"] = ActivityKind.Volume, ["brightness"] = ActivityKind.Brightness, ["mic"] = ActivityKind.MicCamera,
            ["camera"] = ActivityKind.MicCamera, ["caps"] = ActivityKind.Caps, ["theme"] = ActivityKind.Theme,
            ["net"] = ActivityKind.Network, ["bt"] = ActivityKind.Bluetooth, ["drive"] = ActivityKind.Drives,
            ["copied"] = ActivityKind.Clipboard, ["display"] = ActivityKind.Displays, ["wake"] = ActivityKind.Wake,
            ["focus"] = ActivityKind.Focus, ["timer-done"] = ActivityKind.Timers, ["lock-unlock"] = ActivityKind.Lock,
        };
        if (exact.TryGetValue(key, out var k)) return k;
        var prefixes = new (string, ActivityKind)[]
        {
            ("dl-", ActivityKind.Downloads), ("shot-", ActivityKind.Screenshots), ("event-", ActivityKind.Calendar),
            ("rem-", ActivityKind.Reminders), ("notif-", ActivityKind.Notifications), ("call-", ActivityKind.Calls),
            ("n2n-", ActivityKind.Nearby), ("browse-", ActivityKind.Browse), ("claude-", ActivityKind.Claude),
        };
        foreach (var (p, kind) in prefixes) if (key.StartsWith(p)) return kind;
        return null;
    }

    /// The live activity switches, in the same small groups as Settings → General on the Mac.
    public static readonly (string, ActivityKind[])[] Groups =
    {
        ("Sound & screen", new[] { ActivityKind.Music, ActivityKind.Volume, ActivityKind.Brightness, ActivityKind.Displays, ActivityKind.Theme }),
        ("Status", new[] { ActivityKind.Power, ActivityKind.MicCamera, ActivityKind.Caps, ActivityKind.Focus, ActivityKind.Wake, ActivityKind.Lock, ActivityKind.Claude }),
        ("Connections", new[] { ActivityKind.Network, ActivityKind.Bluetooth, ActivityKind.Drives, ActivityKind.Nearby }),
        ("Files", new[] { ActivityKind.Downloads, ActivityKind.Screenshots, ActivityKind.Clipboard, ActivityKind.Browse }),
        ("Calendar & alerts", new[] { ActivityKind.Calendar, ActivityKind.Reminders, ActivityKind.Notifications, ActivityKind.Calls, ActivityKind.Timers }),
    };
}
