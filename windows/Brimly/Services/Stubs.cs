// TEMPORARY (phase 1 only): placeholders for services that later phases fill in.
using Microsoft.UI.Xaml;
using Brimly.Notch;
using Windows.Foundation;

namespace Brimly.Services;

public sealed class Camera { public static Camera Shared { get; } = new(); public bool Running, Recording; public void Stop() { } }
public static class Monitors { public static void Start(NotchModel m) { } }
public sealed class Rewind { public static Rewind Shared { get; } = new(); public void Start(NotchModel m) { } public void Add(string kind, string title, string detail, string reference) { } public void Clear() { } }
public sealed class Breaks { public static Breaks Shared { get; } = new(); public void Start(NotchModel m) { } }
public sealed class Notes { public static Notes Shared { get; } = new(); public void Flush() { } }
public sealed class AppVolume { public static AppVolume Shared { get; } = new(); public void Refresh() { } public void Start() { } }
public sealed class SpeedTest { public static SpeedTest Shared { get; } = new(); public List<object> History = new(); public void Stop() { } }
public sealed class NotchPlayer
{
    public static NotchPlayer Shared { get; } = new();
    public bool HasVideo, ShowLibrary, Playing;
    public Size VideoSize() => new(360, 200);
    public void Stop() { }
}
public sealed record ClaudeSession(string Id, AITool Tool);
public sealed class ClaudeHub
{
    public static ClaudeHub Shared { get; } = new();
    public IEnumerable<ClaudeSession> Working => Array.Empty<ClaudeSession>();
    public IEnumerable<ClaudeSession> Shown => Array.Empty<ClaudeSession>();
    public List<object> Asks = new();
    public void Start(NotchModel m) { }
    public string CardSignature(string id) => id;
    public IEnumerable<(FrameworkElement el, bool star)> Card(string id, NotchModel m) { yield break; }
}
public static class ClaudeMark { public static FrameworkElement Make(double size, AITool tool, bool spinning) => Ui.Icon(G.Sparkle, size, C.ClaudeOrange); }
public sealed record Peer(string Id, string Name);
public sealed class Nearby { public static Nearby Shared { get; } = new(); public List<Peer> Peers = new(); public void Start() { } public void Stop() { } }
public sealed class Media { public static Media Shared { get; } = new(); public void Start(NotchModel m) { } public void PlayPause() { } public void Next() { } public void Refresh() { } }
public sealed class NotchSearch { public static NotchSearch Shared { get; } = new(); public void Clear() { } }
public sealed class Weather
{
    public static Weather Shared { get; } = new();
    public sealed record Current(double Temp, int Code, bool IsDay);
    public Current? Now; public string Place = ""; public double High, Low; public string? Error = "Weather arrives in the next test build.";
    public void Refresh() { }
    public static string Symbol(int code, bool day) => G.Cloud;
    public static Windows.UI.Color Tint(int code) => C.Blue;
    public static string Describe(int code) => "";
}
