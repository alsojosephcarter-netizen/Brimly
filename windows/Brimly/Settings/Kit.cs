using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Brimly.Settings;

/// Small building blocks for the Settings and setup windows: grouped sections with rows,
/// like the grouped forms on the Mac.
public static class Kit
{
    public static readonly SolidColorBrush Card = Ui.B(Windows.UI.Color.FromArgb(255, 43, 43, 45));
    public static readonly SolidColorBrush Line = Ui.B(C.W(0.08));

    /// A normal app window, dark, with the Brimly icon. Mica on Windows 11 (plain dark on Windows 10).
    public static void Dress(Window w, string title, int width, int height)
    {
        w.Title = title;
        try { w.SystemBackdrop = new MicaBackdrop(); } catch { }
        var aw = w.AppWindow;
        try { aw.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Brimly.ico")); } catch { }
        try
        {
            aw.TitleBar.BackgroundColor = Windows.UI.Color.FromArgb(255, 32, 32, 32);
            aw.TitleBar.ButtonBackgroundColor = Colors.Transparent;
            aw.TitleBar.ForegroundColor = Colors.White;
            aw.TitleBar.ButtonForegroundColor = Colors.White;
        }
        catch { }
        double s = 1;
        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(w);
            s = Native.GetDpiForWindow(hwnd) / 96.0;
        }
        catch { }
        if (s <= 0) s = 1;
        var area = DisplayArea.GetFromWindowId(aw.Id, DisplayAreaFallback.Primary).WorkArea;
        int pw = (int)(width * s), ph = (int)(height * s);
        aw.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - pw) / 2, area.Y + (area.Height - ph) / 2, pw, ph));
    }

    public static TextBlock Heading(string s) => new()
    {
        Text = s, FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Ui.B(C.W(0.6)), Margin = new Thickness(4, 18, 0, 6),
    };

    public static TextBlock Note(string s, double opacity = 0.55) => new()
    {
        Text = s, FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Ui.B(C.W(opacity)), Margin = new Thickness(4, 6, 4, 0),
    };

    /// A rounded card holding rows separated by thin lines.
    public static StackPanel Section(string? title, params FrameworkElement[] rows)
    {
        var outer = new StackPanel();
        if (title != null) outer.Children.Add(Heading(title));
        var inner = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            if (i > 0) inner.Children.Add(new Border { Height = 1, Background = Line, Margin = new Thickness(14, 0, 0, 0) });
            inner.Children.Add(rows[i]);
        }
        outer.Children.Add(new Border { Background = Card, CornerRadius = new CornerRadius(10), Child = inner });
        return outer;
    }

    /// One row: label (and an optional small line under it) on the left, a control on the right.
    public static Grid Row(string label, FrameworkElement? control, string? sub = null, string? glyph = null, Windows.UI.Color? tint = null)
    {
        var g = new Grid { Padding = new Thickness(14, 10, 14, 10), MinHeight = 46, ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        if (glyph != null)
        {
            var c = tint ?? C.Blue;
            var badge = new Border
            {
                Width = 26, Height = 26, CornerRadius = new CornerRadius(7), Background = Ui.B(c), VerticalAlignment = VerticalAlignment.Center,
                Child = Ui.Icon(glyph, 13, C.White),
            };
            g.Children.Add(badge);
        }
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        text.Children.Add(new TextBlock { Text = label, FontSize = 14, Foreground = Ui.B(C.White), TextWrapping = TextWrapping.Wrap });
        if (!string.IsNullOrEmpty(sub)) text.Children.Add(new TextBlock { Text = sub, FontSize = 12, Foreground = Ui.B(C.W(0.55)), TextWrapping = TextWrapping.Wrap });
        Grid.SetColumn(text, 1);
        g.Children.Add(text);
        if (control != null)
        {
            control.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(control, 2);
            g.Children.Add(control);
        }
        return g;
    }

    public static ToggleSwitch Switch(bool on, Action<bool> changed, bool enabled = true)
    {
        var t = new ToggleSwitch { IsOn = on, OnContent = "", OffContent = "", MinWidth = 0, IsEnabled = enabled };
        t.Toggled += (_, _) => changed(t.IsOn);
        return t;
    }

    public static ComboBox Choice<T>(T current, IEnumerable<T> options, Func<T, string> name, Action<T> changed) where T : notnull
    {
        var list = options.ToList();
        var c = new ComboBox { MinWidth = 170 };
        foreach (var o in list) c.Items.Add(name(o));
        c.SelectedIndex = Math.Max(0, list.FindIndex(o => o.Equals(current)));
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) changed(list[c.SelectedIndex]); };
        return c;
    }

    public static Button Button(string label, Action click, bool accent = false)
    {
        var b = new Button { Content = label };
        if (accent) b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        b.Click += (_, _) => click();
        return b;
    }

    public static ScrollViewer Page(params FrameworkElement[] parts)
    {
        var s = new StackPanel { Padding = new Thickness(28, 6, 28, 28), MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var p in parts) s.Children.Add(p);
        return new ScrollViewer { Content = s, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }
}
