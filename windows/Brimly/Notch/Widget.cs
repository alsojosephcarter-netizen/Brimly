using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;

namespace Brimly.Notch;

/// The squares that fly out beside the open notch (Widgets.swift).
public sealed class Widget
{
    public readonly Border Root;
    readonly NotchModel m;
    readonly WidgetKind kind;
    readonly Grid inner = new() { Padding = new Thickness(12) };

    public Widget(NotchModel model, WidgetKind k, double side)
    {
        m = model; kind = k;
        var t = Prefs.S.Theme;
        Root = new Border
        {
            Width = side, Height = side, CornerRadius = new CornerRadius(24), Child = inner,
            Background = Ui.B(t == NotchTheme.Solid ? C.Black : Windows.UI.Color.FromArgb(214, 22, 22, 26)),
            BorderBrush = Ui.B(t == NotchTheme.Solid ? C.Clear : C.W(0.14)), BorderThickness = new Thickness(t == NotchTheme.Solid ? 0 : 0.8),
        };
        Update();
    }

    public void Update()
    {
        inner.Children.Clear();
        inner.Children.Add(kind switch
        {
            WidgetKind.Weather => WeatherBody(),
            WidgetKind.Battery => BatteryBody(),
            WidgetKind.System => SystemBody(),
            WidgetKind.Calendar => CalendarBody(),
            WidgetKind.Reminders => Note("Reminders", C.Orange, "Apple Reminders isn't on Windows, so there's nothing to show here."),
            _ => new Grid(),
        });
    }

    static FrameworkElement Note(string title, Windows.UI.Color color, string text)
        => Ui.V(6, Ui.Text(title, 12, FontWeights.Bold, color), Ui.Text(text, 10, FontWeights.Normal, C.W(0.5), lines: 5));

    /// Today's date. Windows doesn't let an app like this read your calendar, so no events.
    FrameworkElement CalendarBody()
    {
        var now = DateTime.Now;
        return Ui.V(2, Ui.Text(now.ToString("ddd").ToUpperInvariant(), 11, FontWeights.Bold, C.Red),
                    Ui.Text(now.Day.ToString(), 30, FontWeights.SemiBold),
                    Ui.Text("Events can't be shown on Windows", 9, FontWeights.Normal, C.W(0.45), lines: 3));
    }

    FrameworkElement WeatherBody()
    {
        var w = Services.Weather.Shared;
        if (w.Now == null) return Note("Weather", C.Blue, w.Error ?? "Getting the forecast…");
        var n = w.Now;
        return Ui.V(4,
            Ui.Text(w.Place, 11, FontWeights.Bold, C.Blue),
            Ui.H(6, Ui.Icon(Services.Weather.Symbol(n.Code, n.IsDay), 22, Services.Weather.Tint(n.Code)),
                 Ui.Text($"{Math.Round(n.Temp)}°", 24, FontWeights.SemiBold)),
            Ui.Text(Services.Weather.Describe(n.Code), 10, FontWeights.Normal, C.W(0.6)),
            Ui.Text($"H {Math.Round(w.High)}°  L {Math.Round(w.Low)}°", 10, FontWeights.Normal, C.W(0.5)));
    }

    FrameworkElement BatteryBody()
    {
        if (!m.HasBattery) return Note("Battery", C.Green, "This PC has no battery.");
        string detail = m.MinutesLeft is int mins
            ? (m.Charging ? $"{mins / 60}h {mins % 60}m to full" : $"{mins / 60}h {mins % 60}m left")
            : (m.OnPower ? (m.Charging ? "Charging" : "Plugged in") : "On battery");
        var ring = new Grid { Width = 64, Height = 64, HorizontalAlignment = HorizontalAlignment.Left };
        ring.Children.Add(new Ellipse { Stroke = Ui.B(C.W(0.15)), StrokeThickness = 6 });
        ring.Children.Add(Arc(m.Battery / 100.0, m.Charging || m.OnPower ? C.Green : (m.Battery <= 20 ? C.Red : C.White), 64, 6));
        var pct = Ui.Text(m.Battery + "%", 16, FontWeights.Bold); pct.HorizontalAlignment = HorizontalAlignment.Center;
        ring.Children.Add(pct);
        return Ui.V(6, Ui.H(4, Ui.Icon(G.Charging, 11, C.Green), Ui.Text("Battery", 11, FontWeights.Bold, C.Green)), ring,
                    Ui.Text(detail, 10, FontWeights.Normal, C.W(0.55)));
    }

    FrameworkElement SystemBody()
    {
        Services.SystemStats.Read(m);
        var v = Ui.V(8, Ui.Text("System", 11, FontWeights.Bold, C.Green));
        void Bar(string label, double f)
        {
            if (!double.IsFinite(f)) f = 0;
            var g = new Grid { Height = 5 };
            g.Children.Add(new Rectangle { Fill = Ui.B(C.W(0.15)), RadiusX = 2.5, RadiusY = 2.5 });
            var fill = new Rectangle { Fill = Ui.B(C.Green), RadiusX = 2.5, RadiusY = 2.5, HorizontalAlignment = HorizontalAlignment.Left };
            g.SizeChanged += (_, e) => fill.Width = e.NewSize.Width * Math.Clamp(f, 0, 1);
            g.Children.Add(fill);
            v.Children.Add(Ui.V(3, Ui.Row(new UIElement[] { Ui.Text(label, 9) }, new UIElement[] { Ui.Text($"{(int)(f * 100)}%", 9, FontWeights.Normal) }), g));
        }
        Bar("CPU", m.Cpu / 100);
        Bar("Memory", m.RamUsed / m.RamTotal);
        Bar("Disk", m.DiskUsed / m.DiskTotal);
        return v;
    }

    /// A ring segment from the top, clockwise (for battery and gauges).
    public static FrameworkElement Arc(double fraction, Windows.UI.Color color, double size, double thickness)
    {
        fraction = Math.Clamp(fraction, 0, 0.9999);
        double r = (size - thickness) / 2, cx = size / 2, cy = size / 2;
        double a = fraction * 2 * Math.PI;
        var start = new Windows.Foundation.Point(cx, cy - r);
        var end = new Windows.Foundation.Point(cx + r * Math.Sin(a), cy - r * Math.Cos(a));
        var fig = new Microsoft.UI.Xaml.Media.PathFigure { StartPoint = start, IsClosed = false };
        fig.Segments.Add(new Microsoft.UI.Xaml.Media.ArcSegment
        {
            Point = end, Size = new Windows.Foundation.Size(r, r), IsLargeArc = a > Math.PI,
            SweepDirection = Microsoft.UI.Xaml.Media.SweepDirection.Clockwise,
        });
        var geo = new Microsoft.UI.Xaml.Media.PathGeometry();
        geo.Figures.Add(fig);
        return new Microsoft.UI.Xaml.Shapes.Path
        {
            Data = geo, Stroke = Ui.B(color), StrokeThickness = thickness, Width = size, Height = size,
            StrokeStartLineCap = Microsoft.UI.Xaml.Media.PenLineCap.Round, StrokeEndLineCap = Microsoft.UI.Xaml.Media.PenLineCap.Round,
        };
    }
}
