using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Brimly.Notch;

/// What the closed notch shows: a live activity (pill or banner), or the resting status row
/// (music, timer, mic, camera, Caps Lock, AI agents). CollapsedView + ActivityView + StatusRow.
public sealed class CollapsedView : IDisposable
{
    public readonly Grid Root = new() { VerticalAlignment = VerticalAlignment.Top };
    readonly NotchModel m;
    TextBlock? timerText, micText;
    readonly Microsoft.UI.Dispatching.DispatcherQueueTimer? ticker;
    public static Func<Windows.Foundation.Point> EyeCenter = () => new(0, 0);

    /// Changes when the inside needs rebuilding (not for ticking clocks).
    public static string Signature(NotchModel m)
    {
        if (m.Activity is LiveActivity a)
            return $"act|{a.Key}|{a.Title}|{a.Detail}|{a.Body}|{a.Progress:0.00}|{a.Image?.GetHashCode()}";
        var hub = Services.ClaudeHub.Shared;
        return $"status|{m.MirrorLive}|{m.MusicShown}|{m.FocusShown}|{m.CapsShown}|{m.MicMuted}|{m.MicShown}|{m.CameraShown}|" +
               $"{m.CountdownEnd != null || m.CountdownPaused != null}|{m.StopwatchStart != null}|{hub.Working.Count()}|{hub.Asks.Count}|" +
               $"{m.Artwork?.GetHashCode()}|{m.ArtColor}|{Prefs.S.NotchEyes}|{m.HasStatus}";
    }

    public CollapsedView(NotchModel model)
    {
        m = model;
        if (m.Activity is LiveActivity a) Root.Children.Add(a.Style == LiveActivity.Kind.Banner ? Banner(a) : Pill(a));
        else
        {
            Root.Children.Add(StatusRow());
            if (timerText != null || micText != null) ticker = Ui.Every(0.5, Update);
        }
    }

    public void Update()
    {
        var now = DateTime.Now;
        if (timerText != null) timerText.Text = m.TimerText(now) ?? "";
        if (micText != null && m.MicSince is DateTime s) micText.Text = Ui.Clock((now - s).TotalSeconds);
    }

    public void Dispose() => ticker?.Stop();

    FrameworkElement Leading(LiveActivity a, double size)
    {
        if (a.Image != null)
            return new Border { Width = size, Height = size, CornerRadius = new CornerRadius(size / 4), Child = new Image { Source = a.Image, Stretch = Stretch.UniformToFill } };
        var i = Ui.Icon(a.Icon, 14, a.Color);
        i.Width = 20;
        return i;
    }

    FrameworkElement Pill(LiveActivity a)
    {
        var g = new Grid { Height = NotchModel.BarHeight, Padding = new Thickness(14, 0, 14, 0), ColumnSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(Leading(a, 20));
        var title = Ui.Text(a.Title, 12);
        Grid.SetColumn(title, 1); g.Children.Add(title);
        var right = Ui.H(8);
        if (a.Progress is double p)
        {
            var track = new Grid { Width = 90, Height = 5 };
            track.Children.Add(new Rectangle { Fill = Ui.B(C.W(0.2)), RadiusX = 2.5, RadiusY = 2.5 });
            track.Children.Add(new Rectangle { Fill = Ui.B(a.Color), RadiusX = 2.5, RadiusY = 2.5, Width = 90 * Math.Clamp(p, 0, 1), HorizontalAlignment = HorizontalAlignment.Left });
            right.Children.Add(track);
        }
        if (a.Detail != "") right.Children.Add(Ui.Text(a.Detail, 12, null, C.W(0.6)));
        if (a.TrailingImage != null) right.Children.Add(Ui.PopIn(new Image { Source = a.TrailingImage, Width = 20, Height = 20 }));
        Grid.SetColumn(right, 2); g.Children.Add(right);
        if (a.Tap != null) Ui.Tap(g, () => { a.Tap(); m.Dismiss(a.Key); });
        return g;
    }

    FrameworkElement Banner(LiveActivity a)
    {
        var v = new StackPanel();
        var top = new Grid { Height = NotchModel.BarHeight, Padding = new Thickness(18, 0, 18, 0) };
        top.Children.Add(Ui.H(6, Ui.Icon(a.Icon, 11, a.Color), Ui.Text(a.Detail, 11, null, C.W(0.7))));
        if (!a.Sticky)
        {
            var x = Ui.SmallIcon(G.Close, () => m.DismissCurrent(), C.W(0.5), 9);
            x.HorizontalAlignment = HorizontalAlignment.Right;
            top.Children.Add(x);
        }
        v.Children.Add(top);

        var row = new Grid { Height = 66, Padding = new Thickness(18, 0, 18, 0), ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        FrameworkElement big = a.Image != null
            ? new Border { Width = 42, Height = 42, CornerRadius = new CornerRadius(9), Child = new Image { Source = a.Image, Stretch = Stretch.UniformToFill } }
            : Ui.CircleIcon(a.Icon, a.Color, 42, 18, 0.2);
        if (a.File != null) Services.Drag.MakeDraggable(big, a.File);
        row.Children.Add(big);
        var text = Ui.V(2, Ui.Text(a.Title, 13, FontWeights.Bold));
        if (a.Body != "") text.Children.Add(Ui.Text(a.Body, 11, FontWeights.Normal, C.W(0.65), lines: 2));
        text.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(text, 1); row.Children.Add(text);
        var buttons = Ui.H(8);
        foreach (var b in a.Buttons)
        {
            var bb = new Grid { Width = 36, Height = 36, CornerRadius = new CornerRadius(18), Background = Ui.B(b.Color) };
            var ic = Ui.Icon(b.Glyph, 14, C.White); ic.HorizontalAlignment = HorizontalAlignment.Center;
            bb.Children.Add(ic);
            buttons.Children.Add(Ui.Tap(bb, () => { b.Action(); m.Dismiss(a.Key); }, b.Color, C.A(b.Color, 1), 1.08));
        }
        Grid.SetColumn(buttons, 2); row.Children.Add(buttons);
        if (a.Tap != null) Ui.Tap(row, () => { a.Tap(); m.Dismiss(a.Key); });
        v.Children.Add(row);
        return v;
    }

    /// What the resting pill shows when nothing is happening.
    FrameworkElement StatusRow()
    {
        var g = new Grid { Height = NotchModel.BarHeight, Padding = new Thickness(12, 0, 12, 0) };
        var left = Ui.H(8);
        if (m.MirrorLive) left.Children.Add(Ui.Box(Ui.Icon(G.Camera, 10, C.Cyan), C.W(0.12), 4, new Thickness(3)));
        else if (m.MusicShown) left.Children.Add(Cover.Make(m, 18, 4));
        else if (m.FocusShown) left.Children.Add(Ui.Icon(G.Moon, 12, C.Indigo));
        g.Children.Add(left);

        var right = Ui.H(7);
        right.HorizontalAlignment = HorizontalAlignment.Right;
        var now = DateTime.Now;
        if (m.TimerText(now) is string t)
        {
            timerText = Ui.Text(t, 11, null, C.Orange);
            timerText.FontFeatures();
            right.Children.Add(Ui.H(3, Ui.Icon(m.StopwatchStart != null ? G.Stopwatch : G.Timer, 10, C.Orange), timerText));
        }
        if (m.CapsShown)
            right.Children.Add(new Border { BorderBrush = Ui.B(C.W(0.7)), BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(3),
                                            Padding = new Thickness(4, 0, 4, 0), Child = Ui.Text("CAPS", 9, FontWeights.Black) });
        if (m.MicMuted) right.Children.Add(Ui.PopIn(Ui.Icon(G.MicOff, 12, C.Red)));
        if (m.MicShown && !m.MicMuted)
        {
            var row = Ui.H(3, new Ellipse { Width = 7, Height = 7, Fill = Ui.B(C.Orange) });
            if (m.MicSince is DateTime s) { micText = Ui.Text(Ui.Clock((now - s).TotalSeconds), 11, null, C.Orange); row.Children.Add(micText); }
            right.Children.Add(row);
        }
        if (m.CameraShown) right.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = Ui.B(C.Green) });
        var hub = Services.ClaudeHub.Shared;
        var working = hub.Working.ToList();
        if (working.Count > 0)
        {
            var r = Ui.H(3);
            if (hub.Asks.Count == 0) r.Children.Add(Services.ClaudeMark.Make(11, working[0].Tool, true));
            else r.Children.Add(Ui.Icon("✋", 11, C.Yellow));
            if (working.Count > 1) r.Children.Add(Ui.Text(working.Count.ToString(), 11, null, C.ClaudeOrange));
            right.Children.Add(Ui.PopIn(r));
        }
        if (m.MusicShown) right.Children.Add(Waveform.Make(m.ArtColor));
        g.Children.Add(right);
        if (Prefs.S.NotchEyes && !m.HasStatus) g.Children.Add(new Eyes(EyeCenter).Root);
        return g;
    }
}

static class TextExt
{
    /// Digits that don't jiggle as they change (monospacedDigit).
    public static void FontFeatures(this TextBlock t) => t.FontFamily = new FontFamily("Segoe UI Variable Text,Segoe UI");
}
