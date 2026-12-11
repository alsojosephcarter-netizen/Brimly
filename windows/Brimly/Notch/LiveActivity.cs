using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Brimly.Notch;

public sealed record ActivityButton(string Glyph, Color Color, Action Action);

/// A live activity: a pill that grows out of the closed notch, or a banner that drops below it.
/// Same fields and behaviour as LiveActivity in Activities.swift.
public sealed class LiveActivity
{
    public enum Kind { Pill, Banner }
    public string Key = "";
    public Kind Style = Kind.Pill;
    public string Icon = G.Star;
    public Color Color = C.White;
    public ImageSource? Image;
    public string Title = "";
    public string Detail = "";
    public string Body = "";
    public double? Progress;
    public string? File;
    public List<ActivityButton> Buttons = new();
    public double Duration = 3;
    public bool Sticky;
    public Action? Tap;
    public ImageSource? TrailingImage;
}

public enum LiveItemKind { Music, Timer, Stopwatch, Mic, Camera, Caps, Focus, Nearby, BrowseAudio, Activity, Claude }
public readonly record struct LiveItem(LiveItemKind Kind, string Id = "");
