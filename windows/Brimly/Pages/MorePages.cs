using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

// ---------------------------------------------------------------- Rewind
public sealed class RewindPage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 6 };
    string sig = "";
    static readonly (string? kind, string label)[] Filters = { (null, "All"), ("song", "Songs"), ("app", "Apps"), ("copy", "Copied"), ("download", "Files"), ("web", "Web") };
    public override string Title => "Rewind";
    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Update();
        return root;
    }

    public override void Update()
    {
        var r = Rewind.Shared;
        var list = r.Shown.ToList();
        var s = r.Filter + "|" + string.Join(",", list.Take(40).Select(e => e.Id));
        if (s == sig) return;
        sig = s;
        root.Children.Clear();
        var chips = Ui.H(4);
        foreach (var (kind, label) in Filters)
        {
            bool on = r.Filter == kind;
            var b = new Border { CornerRadius = new CornerRadius(100), Padding = new Thickness(7, 3, 7, 3), Child = Ui.Text(label, 10, FontWeights.SemiBold, C.W(on ? 1 : 0.6)) };
            var k = kind;
            chips.Children.Add(Ui.Tap(b, () => { r.Filter = k; Update(); }, C.W(on ? 0.22 : 0.06), C.W(on ? 0.22 : 0.12)));
        }
        root.Children.Add(chips);
        FrameworkElement body;
        if (list.Count == 0)
            body = P.Empty(G.History, r.Entries.Count == 0 ? "Nothing yet today" : "Nothing here yet", Prefs.S.Rewind ? "" : "Rewind is off in Settings → General.");
        else
        {
            var col = new StackPanel();
            int i = 0;
            foreach (var e in list.Take(150)) { col.Children.Add(i < 7 ? Ui.PopIn(Row(e, i == 0, i == list.Count - 1), i, 0.03) : Row(e, i == 0, i == list.Count - 1)); i++; }
            body = Ui.Scroll(col);
        }
        Grid.SetRow(body, 1);
        root.Children.Add(body);
    }

    static FrameworkElement Row(RewindEntry e, bool first, bool last)
    {
        var g = new Grid { Height = 34, ColumnSpacing = 8, CornerRadius = new CornerRadius(8) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(48) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(22) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var time = Ui.Text(e.Time.ToShortTimeString(), 9, FontWeights.Medium, C.W(0.45)); time.HorizontalAlignment = HorizontalAlignment.Right; time.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(time);
        var line = new Grid();
        line.RowDefinitions.Add(new RowDefinition()); line.RowDefinitions.Add(new RowDefinition());
        var top = new Rectangle { Width = 1.5, Fill = Ui.B(C.W(first ? 0 : 0.15)) }; var bot = new Rectangle { Width = 1.5, Fill = Ui.B(C.W(last ? 0 : 0.15)) };
        Grid.SetRow(bot, 1); line.Children.Add(top); line.Children.Add(bot);
        var dot = new Border { Width = 20, Height = 20, CornerRadius = new CornerRadius(10), Background = Ui.B(C.A(e.Color, 0.25)), Child = P.Center(Ui.Icon(e.Icon, 10, e.Color)) };
        Grid.SetRowSpan(dot, 2); line.Children.Add(P.Center(dot));
        Grid.SetColumn(line, 1); g.Children.Add(line);
        var t = Ui.Text(e.Title, 11, FontWeights.SemiBold); t.TextTrimming = TextTrimming.CharacterEllipsis;
        var text = e.Detail.Length > 0 && e.Kind != "copy" ? Ui.V(0, t, Ui.Text(e.Detail, 9, FontWeights.Normal, C.W(0.5))) : Ui.V(0, t);
        text.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(text, 2); g.Children.Add(text);
        return Ui.Tap(g, () => Rewind.Shared.Restore(e), C.Clear, C.W(0.06));
    }
}

// ---------------------------------------------------------------- Volume (per app)
public sealed class VolumePage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 8 };
    string sig = "";
    Slider? master;
    TextBlock? masterPct;
    Microsoft.UI.Dispatching.DispatcherQueueTimer? t;
    public override string Title => "Volume";

    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var top = new Grid { Padding = new Thickness(10, 4, 10, 4), CornerRadius = new CornerRadius(10), Background = Ui.B(C.W(0.07)), ColumnSpacing = 8 };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
        var dev = Ui.H(4, Ui.Icon(G.Volume, 11, C.White), Ui.Text(SystemVolume.DeviceName(), 11, FontWeights.SemiBold));
        dev.VerticalAlignment = VerticalAlignment.Center; dev.MaxWidth = 200;
        ToolTipService.SetToolTip(dev, "Change the speaker in Windows Sound settings");
        top.Children.Add(Ui.Tap(dev, () => { Shell.Open("ms-settings:sound"); M.BeginClose(); }));
        master = new Slider { Minimum = 0, Maximum = 100, Value = SystemVolume.Get() * 100, IsThumbToolTipEnabled = false, VerticalAlignment = VerticalAlignment.Center };
        master.ValueChanged += (_, e) => { SystemVolume.Set(e.NewValue / 100); if (masterPct != null) masterPct.Text = $"{Math.Round(e.NewValue)}%"; };
        Grid.SetColumn(master, 1); top.Children.Add(master);
        masterPct = Ui.Text($"{Math.Round(master.Value)}%", 10, FontWeights.Normal, C.W(0.6)); masterPct.VerticalAlignment = VerticalAlignment.Center; masterPct.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(masterPct, 2); top.Children.Add(masterPct);
        root.Children.Add(top);
        var note = Ui.Text("Boosting past 100%, EQ and choosing a speaker per app are Mac-only.", 9, FontWeights.Normal, C.W(0.35));
        Grid.SetRow(note, 2); root.Children.Add(note);
        Update();
        t = Ui.Every(1.5, Update);
        return root;
    }
    public override void Closed() => t?.Stop();

    public override void Update()
    {
        var av = AppVolume.Shared;
        av.Refresh();
        var s = string.Join("|", av.Apps.Select(a => a.Name + a.Playing + a.Muted));
        if (s == sig) return;
        sig = s;
        var old = root.Children.FirstOrDefault(c => Grid.GetRow((FrameworkElement)c) == 1);
        if (old != null) root.Children.Remove(old);
        FrameworkElement body;
        if (av.Apps.Count == 0) body = P.Empty(G.Mute, "No apps are playing sound", "");
        else
        {
            var col = new StackPanel { Spacing = 6 };
            int i = 0;
            foreach (var a in av.Apps) col.Children.Add(Ui.PopIn(Row(a), i++));
            body = Ui.Scroll(col);
        }
        Grid.SetRow(body, 1);
        root.Children.Add(body);
    }

    static FrameworkElement Row(AudioApp a)
    {
        var g = new Grid { ColumnSpacing = 8, Height = 30 };
        foreach (var w in new[] { new GridLength(22), new GridLength(90), new GridLength(18), new GridLength(1, GridUnitType.Star), new GridLength(32) })
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
        var icon = new Border { Width = 20, Height = 20, Child = P.Center(Ui.Icon(G.Apps, 12, C.W(0.6))) };
        if (a.Path != null) FileIcons.Fill(icon, a.Path);
        var ig = new Grid(); ig.Children.Add(icon);
        if (a.Playing) ig.Children.Add(new Ellipse { Width = 5, Height = 5, Fill = Ui.B(C.Green), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom });
        ig.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(ig);
        var name = Ui.Text(a.Name, 11, FontWeights.SemiBold); name.TextTrimming = TextTrimming.CharacterEllipsis; name.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(name, 1); g.Children.Add(name);
        var pct = Ui.Text($"{Math.Round(a.Volume * 100)}%", 9, FontWeights.Normal, C.W(0.55)); pct.VerticalAlignment = VerticalAlignment.Center; pct.HorizontalAlignment = HorizontalAlignment.Right;
        FrameworkElement? muteBtn = null;
        muteBtn = Ui.Tap(new Border { Child = P.Center(Ui.Icon(a.Muted ? G.Mute : G.Volume, 10, a.Muted ? C.Red : C.W(0.7))) }, () =>
        {
            AppVolume.Shared.SetMute(a, !a.Muted);
            ((Border)muteBtn!).Child = P.Center(Ui.Icon(a.Muted ? G.Mute : G.Volume, 10, a.Muted ? C.Red : C.W(0.7)));
        });
        Grid.SetColumn(muteBtn, 2); g.Children.Add(muteBtn);
        var slider = new Slider { Minimum = 0, Maximum = 100, Value = a.Volume * 100, IsThumbToolTipEnabled = false, VerticalAlignment = VerticalAlignment.Center };
        slider.ValueChanged += (_, e) => { AppVolume.Shared.SetVolume(a, (float)(e.NewValue / 100)); pct.Text = $"{Math.Round(e.NewValue)}%"; };
        Grid.SetColumn(slider, 3); g.Children.Add(slider);
        Grid.SetColumn(pct, 4); g.Children.Add(pct);
        return g;
    }
}

// ---------------------------------------------------------------- Speed test
public sealed class SpeedPage : NotchPage
{
    readonly StackPanel root = new() { Spacing = 10, VerticalAlignment = VerticalAlignment.Center };
    string sig = "";
    public override string Title => "Speed test";
    public override FrameworkElement Build() { Update(); return root; }

    public override void Update()
    {
        var sp = SpeedTest.Shared;
        var s = $"{sp.Now}|{sp.Down:0.0}|{sp.Up:0.0}|{sp.History.Count}|{sp.Phase}";
        if (s == sig) return;
        sig = s;
        root.Children.Clear();
        bool live = sp.Running || sp.Now == SpeedTest.State.Done;
        var row = Ui.H(14,
            Dial("Download", G.Down, live ? sp.Down : sp.Last?.Down ?? 0, C.Green, sp.Running && sp.Phase == "Download"),
            Dial("Upload", G.Up, live ? sp.Up : sp.Last?.Up ?? 0, C.Cyan, sp.Running && sp.Phase == "Upload"));
        var side = new StackPanel { Spacing = 8, Width = 170, VerticalAlignment = VerticalAlignment.Center };
        side.Children.Add(Ui.Pill(sp.Running ? "Stop" : sp.History.Count == 0 ? "Start test" : "Test again", sp.Running ? G.Stop : G.Play,
                                  sp.Running ? C.W(0.15) : C.A(C.Green, 0.8), () => { sp.Toggle(); M.Notify(); }));
        if (sp.Running)
            side.Children.Add(Ui.H(5, new ProgressRing { Width = 10, Height = 10, IsActive = true, Foreground = Ui.B(C.White) }, Ui.Text($"Measuring {sp.Phase.ToLowerInvariant()}… about 20 s", 10, FontWeights.Normal, C.W(0.6))));
        else if (sp.Now == SpeedTest.State.Failed)
            side.Children.Add(Ui.Text(sp.Why ?? "Failed", 10, FontWeights.Normal, C.Orange, wrap: true));
        else if (sp.Last is SpeedResult r)
        {
            if (r.Latency is double l) side.Children.Add(Ui.Text($"Latency {Math.Round(l)} ms", 10, FontWeights.SemiBold));
            side.Children.Add(Ui.Text(Ago(r.Date), 9, FontWeights.Normal, C.W(0.4)));
        }
        else side.Children.Add(Ui.Text("Tests against Cloudflare's speed test servers. Uses about 100–250 MB.", 9, FontWeights.Normal, C.W(0.45), wrap: true));
        row.Children.Add(side);
        row.HorizontalAlignment = HorizontalAlignment.Center;
        root.Children.Add(row);
        if (sp.History.Count > 0)
        {
            var h = Ui.V(3, Ui.Text("Recent", 9, FontWeights.SemiBold, C.W(0.45)));
            foreach (var r2 in sp.History.Take(Prefs.S.TopBar ? 4 : 3))
                h.Children.Add(Ui.H(10, Ui.Text(r2.Date.ToString("d MMM HH:mm"), 9, FontWeights.Normal, C.W(0.5)),
                                    Ui.Text($"↓ {SpeedTest.Nice(r2.Down)}", 10, FontWeights.SemiBold, C.Green),
                                    Ui.Text($"↑ {SpeedTest.Nice(r2.Up)}", 10, FontWeights.SemiBold, C.Cyan),
                                    Ui.Text(r2.Latency is double ll ? $"{Math.Round(ll)} ms" : "", 9, FontWeights.Normal, C.W(0.5))));
            root.Children.Add(h);
        }
    }

    static string Ago(DateTime d)
    {
        var s = (DateTime.Now - d).TotalMinutes;
        return s < 1 ? "Just now" : s < 60 ? $"{(int)s} min ago" : s < 1440 ? $"{(int)(s / 60)} hr ago" : d.ToString("d MMM");
    }

    static FrameworkElement Dial(string label, string glyph, double value, Windows.UI.Color color, bool live)
    {
        double frac = value <= 0 ? 0 : Math.Min(1, Math.Max(0.02, Math.Log10(Math.Max(value, 1)) / 3));
        var g = new Grid { Width = 96, Height = 96 };
        g.Children.Add(Gauge(0.75, C.W(0.1), 96, 7));
        if (frac > 0) g.Children.Add(Gauge(0.75 * frac, color, 96, 7));
        var v = Ui.V(0, P.Center(Ui.Icon(glyph, 9, color)), P.Center(Ui.Text(value > 0 ? SpeedTest.Nice(value) : "–", 20, FontWeights.Bold)),
                     P.Center(Ui.Text("Mbps", 8, FontWeights.Normal, C.W(0.5))), P.Center(Ui.Text(label, 9, FontWeights.SemiBold, C.W(0.7))));
        g.Children.Add(P.Center(v));
        if (live) g.Opacity = 1;
        return g;
    }

    /// An arc starting at the bottom-left (135°) going clockwise, like the Mac's speed dial.
    static FrameworkElement Gauge(double fraction, Windows.UI.Color color, double size, double thickness)
    {
        double r = (size - thickness) / 2, c = size / 2;
        double a0 = 135 * Math.PI / 180, a1 = (135 + 360 * fraction) * Math.PI / 180;
        var fig = new PathFigure { StartPoint = new Windows.Foundation.Point(c + r * Math.Cos(a0), c + r * Math.Sin(a0)) };
        fig.Segments.Add(new ArcSegment
        {
            Point = new Windows.Foundation.Point(c + r * Math.Cos(a1), c + r * Math.Sin(a1)), Size = new Windows.Foundation.Size(r, r),
            SweepDirection = SweepDirection.Clockwise, IsLargeArc = fraction * 360 > 180,
        });
        var geo = new PathGeometry(); geo.Figures.Add(fig);
        return new Microsoft.UI.Xaml.Shapes.Path { Data = geo, Stroke = Ui.B(color), StrokeThickness = thickness, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
    }
}
