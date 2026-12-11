using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// Now playing: artwork, song, seek bar, controls and volume (MediaPage in main.swift).
public sealed class MediaPage : NotchPage
{
    readonly Grid root = new();
    string sig = "";
    SeekBar? seek;
    Slider? volume;
    FrameworkElement? playIcon;
    Border? playBox;

    public override string Title => "Now playing";
    Microsoft.UI.Dispatching.DispatcherQueueTimer? ticker;
    public override FrameworkElement Build()
    {
        Rebuild();
        ticker = Ui.Every(0.5, () => seek?.Set(M.LivePosition(DateTime.Now), M.Duration));
        return root;
    }
    public override void Closed() { ticker?.Stop(); ticker = null; }

    public override void Update()
    {
        var s = $"{M.Player}|{M.Title}|{M.Artist}|{M.Artwork != null}|{M.Duration > 0}|{Prefs.S.TopBar}";
        if (s != sig) Rebuild();
        seek?.Set(M.LivePosition(DateTime.Now), M.Duration);
        if (playBox != null) playBox.Child = PlayGlyph();
        if (volume != null && !dragging) volume.Value = M.Volume;
    }

    bool dragging;

    void Rebuild()
    {
        sig = $"{M.Player}|{M.Title}|{M.Artist}|{M.Artwork != null}|{M.Duration > 0}|{Prefs.S.TopBar}";
        root.Children.Clear();
        seek = null; volume = null;
        if (M.Player == null)
        {
            var empty = Ui.V(6, Ui.Icon(G.Music, 26, C.W(0.4)), Ui.Text("Nothing playing", 13, FontWeights.SemiBold),
                             Ui.Text("Play something in Spotify, a browser or any app", 11, FontWeights.Normal, C.W(0.5)));
            empty.HorizontalAlignment = HorizontalAlignment.Center; empty.VerticalAlignment = VerticalAlignment.Center;
            foreach (var c in empty.Children) if (c is FrameworkElement f) f.HorizontalAlignment = HorizontalAlignment.Center;
            root.Children.Add(empty);
            return;
        }
        bool wide = Prefs.S.TopBar;
        double coverSize = wide ? 84 : 100;
        var cover = Cover.Make(M, coverSize, wide ? 12 : 14);
        var glow = new Border
        {
            Child = cover, CornerRadius = new CornerRadius(14),
            Shadow = new ThemeShadow(),
        };
        Ui.Tap(glow, () => Media.Shared.OpenPlayer(), tooltip: "Open " + M.Player);
        Ui.PopIn(glow);

        var title = Ui.Text(M.Title, wide ? 15 : 14, FontWeights.Bold); title.TextTrimming = TextTrimming.CharacterEllipsis;
        var artist = Ui.Text(M.Artist, 12, FontWeights.Normal, C.W(0.6)); artist.TextTrimming = TextTrimming.CharacterEllipsis;
        var app = Ui.Text(M.Player ?? "", 10, FontWeights.SemiBold, M.ArtColor);

        playBox = new Border { Width = 38, Height = 38, CornerRadius = new CornerRadius(19), Child = PlayGlyph() };
        Ui.Tap(playBox, () => { Media.Shared.PlayPause(); }, C.White, C.W(0.85), 1.08);
        var controls = Ui.H(16, Control(G.Previous, () => Media.Shared.Previous()), playBox, Control(G.Next, () => Media.Shared.Next()));
        controls.HorizontalAlignment = HorizontalAlignment.Center;
        controls.VerticalAlignment = VerticalAlignment.Center;

        if (M.Duration > 0) { seek = new SeekBar(f => Media.Shared.Seek(f), M.CanSeek); seek.Set(M.LivePosition(DateTime.Now), M.Duration); }
        volume = new Slider { Minimum = 0, Maximum = 100, Value = M.Volume, Width = wide ? 140 : double.NaN, StepFrequency = 1, IsThumbToolTipEnabled = false };
        volume.ValueChanged += (_, e) => { if (Math.Abs(e.NewValue - M.Volume) > 0.5) { M.Volume = e.NewValue; SystemVolume.Set(e.NewValue / 100); } };
        volume.PointerCaptureLost += (_, _) => dragging = false;
        volume.ManipulationStarted += (_, _) => dragging = true;
        var vol = new Grid { ColumnSpacing = 6, Opacity = 0.9 };
        vol.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        vol.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        vol.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var lo = Ui.Icon(G.Volume1, 10, C.W(0.5)); lo.VerticalAlignment = VerticalAlignment.Center;
        var hi = Ui.Icon(G.Volume, 10, C.W(0.5)); hi.VerticalAlignment = VerticalAlignment.Center;
        vol.Children.Add(lo); Grid.SetColumn(volume, 1); vol.Children.Add(volume); Grid.SetColumn(hi, 2); vol.Children.Add(hi);

        if (wide)
        {
            var g = new Grid { ColumnSpacing = 22, Margin = new Thickness(0, 0, 110, 0) };
            foreach (var w in new[] { GridLength.Auto, new GridLength(230), GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto })
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
            var text = Ui.V(3, title, artist, app); text.VerticalAlignment = VerticalAlignment.Center;
            Place(g, glow, 0); Place(g, text, 1); Place(g, controls, 2);
            if (seek != null) { seek.VerticalAlignment = VerticalAlignment.Center; Place(g, seek, 3); }
            vol.VerticalAlignment = VerticalAlignment.Center; Place(g, vol, 4);
            root.Children.Add(g);
            return;
        }
        var row = new Grid { ColumnSpacing = 14 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        glow.VerticalAlignment = VerticalAlignment.Center;
        Place(row, glow, 0);
        var col = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        col.Children.Add(title); col.Children.Add(artist);
        if (seek != null) { seek.Margin = new Thickness(0, 2, 0, 0); col.Children.Add(seek); }
        col.Children.Add(controls);
        col.Children.Add(vol);
        Place(row, col, 1);
        root.Children.Add(row);
    }

    FrameworkElement PlayGlyph()
    {
        var i = Ui.Icon(M.IsPlaying ? G.Pause : G.Play, 16, C.Black);
        i.HorizontalAlignment = HorizontalAlignment.Center; i.VerticalAlignment = VerticalAlignment.Center;
        return i;
    }

    static FrameworkElement Control(string glyph, Action a)
    {
        var g = new Grid { Width = 32, Height = 32, CornerRadius = new CornerRadius(16) };
        var i = Ui.Icon(glyph, 15, C.White); i.HorizontalAlignment = HorizontalAlignment.Center; i.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(i);
        return Ui.Tap(g, a, C.Clear, C.W(0.12), 1.1);
    }

    static void Place(Grid g, FrameworkElement el, int col) { Grid.SetColumn(el, col); g.Children.Add(el); }
}


/// A thin seek bar with the time on each side (SeekBar in main.swift). Click to jump.
public sealed class SeekBar : StackPanel
{
    readonly Grid track = new() { Height = 12 };
    readonly Rectangle fill = new() { Height = 5, RadiusX = 2.5, RadiusY = 2.5, HorizontalAlignment = HorizontalAlignment.Left, Fill = Ui.B(C.White) };
    readonly TextBlock left = Ui.Text("0:00", 9, FontWeights.Normal, C.W(0.5));
    readonly TextBlock right = Ui.Text("-0:00", 9, FontWeights.Normal, C.W(0.5));
    double pos, dur;

    public SeekBar(Action<double> onSeek, bool canSeek)
    {
        Spacing = 3;
        track.Children.Add(new Rectangle { Height = 5, RadiusX = 2.5, RadiusY = 2.5, Fill = Ui.B(C.W(0.15)) });
        track.Children.Add(fill);
        track.Background = Ui.B(C.Clear);
        track.SizeChanged += (_, _) => Draw();
        if (canSeek)
            track.PointerReleased += (_, e) =>
            {
                var x = e.GetCurrentPoint(track).Position.X;
                if (track.ActualWidth > 0) onSeek(x / track.ActualWidth);
                e.Handled = true;
            };
        track.PointerPressed += (_, e) => e.Handled = true;
        Children.Add(track);
        var times = new Grid();
        right.HorizontalAlignment = HorizontalAlignment.Right;
        times.Children.Add(left); times.Children.Add(right);
        Children.Add(times);
    }

    public void Set(double position, double duration)
    {
        pos = position; dur = duration;
        left.Text = Fmt(pos);
        right.Text = "-" + Fmt(Math.Max(0, dur - pos));
        Draw();
    }

    void Draw() => fill.Width = dur > 0 && track.ActualWidth > 0 ? Math.Max(0, track.ActualWidth * Math.Min(1, pos / dur)) : 0;

    static string Fmt(double s) { int t = (int)(double.IsFinite(s) ? s : 0); return $"{t / 60}:{t % 60:00}"; }
}
