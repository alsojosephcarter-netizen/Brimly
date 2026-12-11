using System.Text.Json;
using System.Text.Json.Serialization;

namespace Brimly;

public enum NotchStyle { Notch, Island, TopBar }
public enum NotchLength { Short, Standard, Long }
public enum NotchTheme { Solid, Liquid, Frosted }
public enum WidgetKind { Calendar, Reminders, Weather, Battery, System, None }
public enum SearchEngine { Google, DuckDuckGo, Bing }
public enum AITool { Claude, Codex, Cursor, Wisp }
/// Which screen the notch lives on (Windows can have several; the Mac app uses the built-in one).
public enum ScreenChoice { Main, FollowMouse }

public static class Names
{
    public static string Of(NotchStyle s) => s switch { NotchStyle.Island => "Dynamic Island", NotchStyle.TopBar => "Top Bar", _ => "Notch" };
    public static string Of(NotchTheme t) => t switch { NotchTheme.Liquid => "Liquid Glass", NotchTheme.Frosted => "Frosted", _ => "Solid" };
    public static string Of(AITool t) => t switch { AITool.Claude => "Claude Code", AITool.Wisp => "WispAI", _ => t.ToString() };
    public static double Width(NotchLength l) => l switch { NotchLength.Short => 150, NotchLength.Long => 250, _ => 190 };
}

/// Settings, saved as JSON in %LOCALAPPDATA%\Brimly\prefs.json. Same settings and defaults as
/// the Mac app's Prefs.swift, plus a few Windows-only ones at the end.
public sealed class Prefs
{
    public static Prefs S { get; private set; } = new();
    /// Fired (on the UI thread) after any setting changes.
    public static event Action? Changed;
    static string FilePath => Path.Combine(Log.Dir, "prefs.json");
    static Timer? saveTimer;

    public NotchStyle Style { get; set; } = NotchStyle.Notch;
    public NotchTheme Theme { get; set; } = NotchTheme.Solid;
    public bool ReduceMotion { get; set; }
    public WidgetKind LeftWidget { get; set; } = WidgetKind.Weather;      // Mac: Calendar (not available here)
    public WidgetKind RightWidget { get; set; } = WidgetKind.Battery;     // Mac: Reminders (not available here)
    public bool Fahrenheit { get; set; } = System.Globalization.RegionInfo.CurrentRegion.TwoLetterISORegionName == "US";
    public string WeatherCity { get; set; } = "";
    public HashSet<string> Off { get; set; } = new();
    public bool HandGestures { get; set; }
    public bool NotchEyes { get; set; }
    public SearchEngine SearchEngine { get; set; } = SearchEngine.Google;
    public bool NotchPet { get; set; }
    public bool Rewind { get; set; } = true;
    public NotchLength Length { get; set; } = NotchLength.Standard;
    public bool BrowseInDefault { get; set; }
    public AITool AiTool { get; set; } = AITool.Claude;
    public bool ShowAIButton { get; set; } = true;

    // Windows only
    public bool SetupDone { get; set; }
    public ScreenChoice Screen { get; set; } = ScreenChoice.Main;
    public bool HideInFullScreen { get; set; } = true;
    public bool OpenAtLogin { get; set; } = true;
    public bool LoginSetUp { get; set; }
    /// Install id for Notch to Notch (same role as the Mac's n2n.id).
    public string NearbyId { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();

    [JsonIgnore] public bool Island => Style == NotchStyle.Island;
    [JsonIgnore] public bool TopBar => Style == NotchStyle.TopBar;
    /// Top Bar slid down: not saved, like the Mac.
    [JsonIgnore] public bool BarLowered { get; set; }

    public bool IsOn(ActivityKind k) => !Off.Contains(k.ToString().ToLowerInvariant());
    public void Set(ActivityKind k, bool on)
    {
        var key = k.ToString().ToLowerInvariant();
        if (on) Off.Remove(key); else Off.Add(key);
        Save();
    }

    public bool IsOn(Feature f) => f switch
    {
        Feature.Gestures => HandGestures,
        Feature.Eyes => NotchEyes,
        Feature.Rewind => Rewind,
        Feature.Ai => ShowAIButton,
        _ => !Off.Contains("f." + Features.Key(f)),
    };

    public void Set(Feature f, bool on)
    {
        switch (f)
        {
            case Feature.Gestures: HandGestures = on; break;
            case Feature.Eyes: NotchEyes = on; break;
            case Feature.Rewind: Rewind = on; break;
            case Feature.Ai: ShowAIButton = on; break;
            default:
                if (on) Off.Remove("f." + Features.Key(f)); else Off.Add("f." + Features.Key(f));
                break;
        }
        Features.Apply(f, on);
        Save();
    }

    public void SetAll(bool on)
    {
        foreach (var f in Enum.GetValues<Feature>()) Set(f, on);
        if (on) Off = Off.Where(k => k.StartsWith("f.")).ToHashSet();
        else foreach (var k in Enum.GetValues<ActivityKind>()) Off.Add(k.ToString().ToLowerInvariant());
        Save();
    }

    static readonly JsonSerializerOptions json = new() { WriteIndented = true, Converters = { new JsonStringEnumConverter() } };

    public static void Load()
    {
        try
        {
            if (File.Exists(FilePath)) S = JsonSerializer.Deserialize<Prefs>(File.ReadAllText(FilePath), json) ?? new();
        }
        catch (Exception e) { Log.Warn("Prefs unreadable, using defaults: " + e.Message); S = new(); }
        Save();
    }

    /// Saves soon (several quick changes are written once) and tells everything to redraw.
    public static void Save()
    {
        saveTimer?.Dispose();
        saveTimer = new Timer(_ => SaveNow(), null, 400, Timeout.Infinite);
        if (App.UI != null) App.UI.TryEnqueue(() => Changed?.Invoke());
    }

    public static void SaveNow()
    {
        try
        {
            Directory.CreateDirectory(Log.Dir);
            var tmp = FilePath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(S, json));
            File.Move(tmp, FilePath, true);
        }
        catch (Exception e) { Log.Warn("Prefs save failed: " + e.Message); }
    }

    /// Settings in the report: only the switches and choices, nothing typed in (no city).
    public static string Summary()
    {
        var p = S;
        return $"style={p.Style} theme={p.Theme} length={p.Length} reduceMotion={p.ReduceMotion} screen={p.Screen} " +
               $"hideFullScreen={p.HideInFullScreen} widgets={p.LeftWidget}/{p.RightWidget} ai={p.AiTool} " +
               $"pet={p.NotchPet} eyes={p.NotchEyes} rewind={p.Rewind} off=[{string.Join(",", p.Off.OrderBy(x => x))}]";
    }
}

/// A tiny key/value store for things that aren't settings (clipboard, notes, pinned apps…).
public static class Store
{
    static readonly JsonSerializerOptions json = new() { WriteIndented = false };
    static string PathOf(string name) => Path.Combine(Log.Dir, name + ".json");

    public static T Load<T>(string name, T fallback)
    {
        try
        {
            var p = PathOf(name);
            if (File.Exists(p)) return JsonSerializer.Deserialize<T>(File.ReadAllText(p), json) ?? fallback;
        }
        catch (Exception e) { Log.Warn($"Store {name} unreadable: {e.Message}"); }
        return fallback;
    }

    public static void Save<T>(string name, T value)
    {
        try
        {
            Directory.CreateDirectory(Log.Dir);
            var p = PathOf(name);
            File.WriteAllText(p + ".tmp", JsonSerializer.Serialize(value, json));
            File.Move(p + ".tmp", p, true);
        }
        catch (Exception e) { Log.Warn($"Store {name} save failed: {e.Message}"); }
    }

    public static void Delete(string name) { try { File.Delete(PathOf(name)); } catch { } }
}
