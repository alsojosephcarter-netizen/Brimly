using System.Numerics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace Brimly;

/// Small helpers for building the notch's views in code (the Mac app's SwiftUI views,
/// rebuilt with WinUI elements).
public static class Ui
{
    static readonly Dictionary<Color, SolidColorBrush> brushes = new();
    public static SolidColorBrush B(Color c)
    {
        if (!brushes.TryGetValue(c, out var b)) brushes[c] = b = new SolidColorBrush(c);
        return b;
    }
    public static readonly FontFamily IconFont = new("Segoe Fluent Icons,Segoe MDL2 Assets");
    public static readonly FontFamily EmojiFont = new("Segoe UI Emoji");
    public static readonly FontFamily Mono = new("Cascadia Mono,Consolas");
    public static readonly FontFamily Display = new("Segoe UI Variable Display,Segoe UI");

    public static TextBlock Text(string s, double size = 12, FontWeight? weight = null, Color? color = null,
                                 int lines = 1, bool wrap = false)
    {
        var t = new TextBlock
        {
            Text = s, FontSize = size, FontWeight = weight ?? FontWeights.SemiBold,
            Foreground = B(color ?? C.White), TextTrimming = TextTrimming.CharacterEllipsis,
            TextWrapping = wrap || lines > 1 ? TextWrapping.WrapWholeWords : TextWrapping.NoWrap,
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (lines > 0) t.MaxLines = lines;
        return t;
    }

    static bool IsGlyph(string s) => s.Length == 1 && s[0] >= '' && s[0] <= '';

    /// An icon: a Segoe Fluent glyph, or an emoji / symbol character where Windows has no glyph.
    public static FrameworkElement Icon(string glyph, double size = 14, Color? color = null)
    {
        if (IsGlyph(glyph))
            return new FontIcon { Glyph = glyph, FontFamily = IconFont, FontSize = size, Foreground = B(color ?? C.White),
                                  VerticalAlignment = VerticalAlignment.Center };
        return new TextBlock { Text = glyph, FontFamily = EmojiFont, FontSize = size * 0.95, Foreground = B(color ?? C.White),
                               VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
                               TextAlignment = TextAlignment.Center };
    }

    /// The tinted circle with an icon in it, used all over the Mac app.
    public static Grid CircleIcon(string glyph, Color color, double d = 38, double iconSize = 16, double tint = 0.22)
    {
        var g = new Grid { Width = d, Height = d };
        g.Children.Add(new Ellipse { Fill = B(C.A(color, tint)) });
        var i = Icon(glyph, iconSize, color);
        i.HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(i);
        return g;
    }

    public static StackPanel H(double spacing = 8, params UIElement[] kids)
    {
        var s = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing, VerticalAlignment = VerticalAlignment.Center };
        foreach (var k in kids) s.Children.Add(k);
        return s;
    }

    public static StackPanel V(double spacing = 6, params UIElement[] kids)
    {
        var s = new StackPanel { Orientation = Orientation.Vertical, Spacing = spacing };
        foreach (var k in kids) s.Children.Add(k);
        return s;
    }

    /// A row that pushes its last children to the right (SwiftUI's HStack with a Spacer).
    public static Grid Row(UIElement[] left, UIElement[] right, double spacing = 8)
    {
        var g = new Grid { ColumnSpacing = spacing };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var l = H(spacing, left);
        var r = H(spacing, right);
        Grid.SetColumn(r, 1);
        g.Children.Add(l); g.Children.Add(r);
        return g;
    }

    public static Border Box(UIElement child, Color fill, double radius = 12, Thickness? pad = null)
        => new() { Child = child, Background = B(fill), CornerRadius = new CornerRadius(radius), Padding = pad ?? new Thickness(0) };

    public static Rectangle Divider(bool vertical = true) => vertical
        ? new Rectangle { Width = 1, Fill = B(C.W(0.1)), Margin = new Thickness(0, 4, 0, 4) }
        : new Rectangle { Height = 1, Fill = B(C.W(0.1)) };

    /// Makes anything clickable with the Mac app's hover look: a lighter fill and an optional
    /// little grow. Clicks fire on release, like a real button.
    public static T Tap<T>(T el, Action action, Color? fill = null, Color? hoverFill = null, double grow = 1.0,
                           string? tooltip = null) where T : FrameworkElement
    {
        if (el is Panel p && p.Background == null) p.Background = B(fill ?? C.Clear);
        if (el is Border b && b.Background == null) b.Background = B(fill ?? C.Clear);
        bool down = false;
        var scale = new Spring(1, v => el.Scale = new Vector3((float)v, (float)v, 1));
        void Hover(bool on)
        {
            if (hoverFill is Color hf)
            {
                if (el is Panel pp) pp.Background = B(on ? hf : fill ?? C.Clear);
                if (el is Border bb) bb.Background = B(on ? hf : fill ?? C.Clear);
            }
            if (grow != 1)
            {
                el.CenterPoint = new Vector3((float)el.ActualWidth / 2, (float)el.ActualHeight / 2, 0);
                scale.To(on ? grow : 1, 0.25, 0.7);
            }
        }
        el.PointerEntered += (_, _) => Hover(true);
        el.PointerExited += (_, _) => { Hover(false); down = false; };
        el.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(el).Properties.IsLeftButtonPressed) return;
            down = true;
            el.CapturePointer(e.Pointer);
            e.Handled = true;
        };
        el.PointerReleased += (_, e) =>
        {
            el.ReleasePointerCapture(e.Pointer);
            if (!down) return;
            down = false;
            var pt = e.GetCurrentPoint(el).Position;
            if (pt.X >= 0 && pt.Y >= 0 && pt.X <= el.ActualWidth && pt.Y <= el.ActualHeight)
            {
                e.Handled = true;
                try { action(); } catch (Exception ex) { Log.Error("Button: " + ex); }
            }
        };
        if (tooltip != null) ToolTipService.SetToolTip(el, tooltip);
        return el;
    }

    /// The small round icon buttons on live cards (SmallIcon in the Mac app).
    public static FrameworkElement SmallIcon(string glyph, Action action, Color? color = null, double size = 12)
    {
        var g = new Grid { Width = 26, Height = 26, CornerRadius = new CornerRadius(13) };
        var i = Icon(glyph, size, color ?? C.White);
        i.HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(i);
        return Tap(g, action, C.W(0.12), C.W(0.2), 1.08);
    }

    /// A capsule with an icon and a word: "Allow", "Connect Claude Code"…
    public static FrameworkElement Pill(string label, string? glyph, Color fill, Action action, Color? text = null, double size = 12)
    {
        var row = H(6);
        if (glyph != null) row.Children.Add(Icon(glyph, size - 1, text ?? C.White));
        row.Children.Add(Text(label, size, FontWeights.SemiBold, text ?? C.White));
        var b = new Border { Child = row, CornerRadius = new CornerRadius(100), Padding = new Thickness(12, 6, 12, 6),
                             HorizontalAlignment = HorizontalAlignment.Left };
        return Tap(b, action, fill, C.A(fill, Math.Min(1, fill.A / 255.0 + 0.15)), 1.03);
    }

    /// Pops a view in: grows from a little smaller, rises a few points and fades in. `index`
    /// staggers a row so they arrive one after another (PopIn in Animations.swift).
    public static T PopIn<T>(T el, int index = 0, double after = 0.06) where T : UIElement
    {
        if (Prefs.S.ReduceMotion) { el.Opacity = 0; Delay(0.01, () => Fade(el, 1, 0.15)); return el; }
        el.Opacity = 0;
        el.Scale = new Vector3(0.8f, 0.8f, 1);
        el.Translation = new Vector3(0, 8, 0);
        Delay(after + index * 0.045, () =>
        {
            if (el is FrameworkElement fe) fe.CenterPoint = new Vector3((float)fe.ActualWidth / 2, (float)fe.ActualHeight / 2, 0);
            var s = new Spring(0, v =>
            {
                float k = (float)(0.8 + 0.2 * v);
                el.Scale = new Vector3(k, k, 1);
                el.Translation = new Vector3(0, (float)(8 * (1 - v)), 0);
            });
            s.To(1, 0.42, 0.68);
            Fade(el, 1, 0.2);
        });
        return el;
    }

    /// Opacity animation (linear-ish ease out).
    public static void Fade(UIElement el, double to, double seconds)
    {
        double from = el.Opacity, t = 0;
        if (seconds <= 0) { el.Opacity = to; return; }
        Animator.Every(dt =>
        {
            t += dt;
            double k = Math.Min(1, t / seconds);
            k = 1 - (1 - k) * (1 - k);
            el.Opacity = from + (to - from) * k;
            return k < 1;
        });
    }

    public static void Delay(double seconds, Action a)
    {
        var t = App.UI.CreateTimer();
        t.Interval = TimeSpan.FromSeconds(Math.Max(0.001, seconds));
        t.IsRepeating = false;
        t.Tick += (_, _) => { try { a(); } catch (Exception e) { Log.Error("Delayed: " + e); } };
        t.Start();
    }

    public static Microsoft.UI.Dispatching.DispatcherQueueTimer Every(double seconds, Action a)
    {
        var t = App.UI.CreateTimer();
        t.Interval = TimeSpan.FromSeconds(seconds);
        t.IsRepeating = true;
        t.Tick += (_, _) => { try { a(); } catch (Exception e) { Log.Error("Timer: " + e); } };
        t.Start();
        return t;
    }

    /// Runs on the UI thread (from any thread).
    public static void OnUI(Action a) => App.UI.TryEnqueue(() => { try { a(); } catch (Exception e) { Log.Error("UI: " + e); } });

    public static ScrollViewer Scroll(UIElement content, bool horizontal = false) => new()
    {
        Content = content,
        HorizontalScrollBarVisibility = horizontal ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled,
        HorizontalScrollMode = horizontal ? ScrollMode.Enabled : ScrollMode.Disabled,
        VerticalScrollBarVisibility = horizontal ? ScrollBarVisibility.Disabled : ScrollBarVisibility.Auto,
        VerticalScrollMode = horizontal ? ScrollMode.Disabled : ScrollMode.Enabled,
    };

    /// A dark text box that fits inside the notch.
    public static TextBox Field(string placeholder, double size = 13)
    {
        var t = new TextBox
        {
            PlaceholderText = placeholder, FontSize = size, Background = B(C.W(0.08)), Foreground = B(C.White),
            BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(10), RequestedTheme = ElementTheme.Dark,
            Padding = new Thickness(10, 6, 10, 6), MinHeight = 30,
        };
        return t;
    }

    public static string Clock(double seconds, bool tenths = false)
    {
        if (seconds < 0) seconds = 0;
        int t = (int)seconds;
        string s = t >= 3600 ? $"{t / 3600}:{t / 60 % 60:00}:{t % 60:00}" : $"{t / 60}:{t % 60:00}";
        return tenths ? s + "." + (int)((seconds - t) * 10) : s;
    }
}
