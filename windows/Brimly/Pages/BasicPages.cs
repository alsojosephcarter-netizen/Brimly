using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;
using Brimly.Services;
using Windows.ApplicationModel.DataTransfer;

namespace Brimly.Pages;

/// Small helpers the pages share.
static class P
{
    public static FrameworkElement Center(FrameworkElement e)
    {
        e.HorizontalAlignment = HorizontalAlignment.Center; e.VerticalAlignment = VerticalAlignment.Center; return e;
    }
    /// "SmallButton": an icon and a word, no background (main.swift).
    public static FrameworkElement Small(string glyph, string label, Action a, Windows.UI.Color? color = null)
    {
        var row = Ui.H(4, Ui.Icon(glyph, 11, color ?? C.W(0.7)), Ui.Text(label, 11, FontWeights.Medium, color ?? C.W(0.7)));
        var b = new Border { Child = row, Padding = new Thickness(6, 3, 6, 3), CornerRadius = new CornerRadius(6) };
        return Ui.Tap(b, a, C.Clear, C.W(0.1));
    }
    /// "RoundButton" (Timer.swift).
    public static FrameworkElement Round(string glyph, Windows.UI.Color fill, Action a, string? label = null)
    {
        var row = Ui.H(1, Ui.Icon(glyph, 12, C.White));
        if (label != null) row.Children.Add(Ui.Text(label, 10, FontWeights.Bold));
        row.HorizontalAlignment = HorizontalAlignment.Center; row.VerticalAlignment = VerticalAlignment.Center;
        var g = new Border { Width = 38, Height = 38, CornerRadius = new CornerRadius(19), Child = row };
        return Ui.Tap(g, a, fill, C.A(fill, Math.Min(1, fill.A / 255.0 + 0.12)), 1.08);
    }
    public static FrameworkElement Capsule(string text, bool on, Windows.UI.Color onColor, Action a)
    {
        var b = new Border { CornerRadius = new CornerRadius(100), Padding = new Thickness(10, 4, 10, 4),
                             Child = Ui.Text(text, 10, FontWeights.SemiBold, on ? C.Black : C.White) };
        return Ui.Tap(b, a, on ? onColor : C.W(0.1), on ? onColor : C.W(0.16));
    }
    public static FrameworkElement Empty(string glyph, string title, string sub)
    {
        var v = Ui.V(6, Center(Ui.Icon(glyph, 26, C.W(0.4))), Center(Ui.Text(title, 13, FontWeights.SemiBold)),
                     Center(Ui.Text(sub, 11, FontWeights.Normal, C.W(0.5), wrap: true)));
        return Center(v);
    }
    public static Grid Columns(int n, double spacing)
    {
        var g = new Grid { ColumnSpacing = spacing };
        for (int i = 0; i < n; i++) g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        return g;
    }
}

// ---------------------------------------------------------------- Clipboard
public sealed class ClipboardPage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 6 };
    string sig = "";
    public override string Title => "Clipboard";
    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.AllowDrop = true;
        root.DragOver += (_, e) => { e.AcceptedOperation = DataPackageOperation.Copy; M.DropTarget = true; };
        root.DragLeave += (_, _) => { M.DropTarget = false; };
        root.Drop += async (_, e) =>
        {
            M.DropTarget = false;
            try
            {
                if (e.DataView.Contains(StandardDataFormats.StorageItems))
                    foreach (var i in await e.DataView.GetStorageItemsAsync()) M.AddClip(new ClipItem("file", i.Path));
                else if (e.DataView.Contains(StandardDataFormats.Text)) M.AddClip(new ClipItem("text", await e.DataView.GetTextAsync()));
            }
            catch (Exception ex) { Log.Warn("Clip drop: " + ex.Message); }
        };
        Update();
        return root;
    }

    public override void Update()
    {
        var s = string.Join("|", M.Clips.Select(c => c.Kind + c.Value.GetHashCode())) + M.CopiedNote + M.DropTarget;
        if (s == sig) return;
        sig = s;
        root.Children.Clear();
        if (M.Clips.Count == 0)
        {
            var box = new Rectangle { RadiusX = 14, RadiusY = 14, StrokeThickness = 1, StrokeDashArray = new DoubleCollection { 5, 4 }, Stroke = Ui.B(C.W(M.DropTarget ? 0.6 : 0.2)) };
            var g = new Grid(); g.Children.Add(box);
            g.Children.Add(P.Center(Ui.V(6, P.Center(Ui.Icon(G.Download, 22, C.W(0.5))), P.Center(Ui.Text("Drop files or text here", 12, FontWeights.Medium, C.W(0.5))))));
            root.Children.Add(g);
        }
        else
        {
            int cols = Prefs.S.TopBar ? 4 : 2;
            var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
            for (int i = 0; i < cols; i++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int n = 0;
            foreach (var item in M.Clips)
            {
                if (n % cols == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                var chip = Chip(item);
                Grid.SetRow(chip, n / cols); Grid.SetColumn(chip, n % cols);
                grid.Children.Add(Ui.PopIn(chip, Math.Min(n, 8)));
                n++;
            }
            root.Children.Add(Ui.Scroll(grid));
        }
        var bar = new Grid();
        var left = Ui.H(14, P.Small(G.Clipboard, "Paste", PasteFromSystem));
        if (M.Clips.Count > 0) left.Children.Add(P.Small(G.Delete, "Clear", M.ClearClips));
        bar.Children.Add(left);
        FrameworkElement right = M.CopiedNote != null
            ? Ui.H(4, Ui.Icon(G.Check, 10, C.Green), Ui.Text(M.CopiedNote, 10, FontWeights.SemiBold, C.Green))
            : Ui.Text(M.Clips.Count > 0 ? "Click to copy · drag out to use" : "", 9, FontWeights.Normal, C.W(0.35));
        right.HorizontalAlignment = HorizontalAlignment.Right; right.VerticalAlignment = VerticalAlignment.Center;
        bar.Children.Add(right);
        Grid.SetRow(bar, 1);
        root.Children.Add(bar);
    }

    async void PasteFromSystem()
    {
        try
        {
            var c = Clipboard.GetContent();
            if (c.Contains(StandardDataFormats.StorageItems)) foreach (var i in await c.GetStorageItemsAsync()) M.AddClip(new ClipItem("file", i.Path));
            else if (c.Contains(StandardDataFormats.Text)) M.AddClip(new ClipItem("text", await c.GetTextAsync()));
        }
        catch (Exception e) { Log.Warn("Paste: " + e.Message); }
    }

    FrameworkElement Chip(ClipItem item)
    {
        var g = new Grid { Height = 42, Padding = new Thickness(6), ColumnSpacing = 8, CornerRadius = new CornerRadius(10) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        FrameworkElement icon;
        TextBlock label;
        if (item.IsFile)
        {
            icon = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(6), Background = Ui.B(C.A(C.Blue, 0.25)),
                                Child = P.Center(Ui.Icon(Directory.Exists(item.Value) ? G.Folder : G.Document, 13, C.Blue)) };
            FileIcons.Fill((Border)icon, item.Value);
            label = Ui.Text(Path.GetFileName(item.Value.TrimEnd('\\')), 11, FontWeights.Medium);
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            Drag.MakeDraggable(g, item.Value);
        }
        else
        {
            icon = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(6), Background = Ui.B(C.A(C.Orange, 0.25)), Child = P.Center(Ui.Icon(G.Note, 13, C.Orange)) };
            label = Ui.Text(item.Value.Trim(), 11); label.MaxLines = 2; label.TextWrapping = TextWrapping.Wrap; label.TextTrimming = TextTrimming.CharacterEllipsis;
            g.CanDrag = true;
            g.DragStarting += (_, e) => e.Data.SetText(item.Value);
        }
        label.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(label, 1);
        var x = Ui.SmallIcon(G.Close, () => M.RemoveClip(item), C.W(0.6), 9);
        x.Visibility = Visibility.Collapsed; x.Width = 20; x.Height = 20;
        Grid.SetColumn(x, 2);
        g.Children.Add(icon); g.Children.Add(label); g.Children.Add(x);
        g.PointerEntered += (_, _) => x.Visibility = Visibility.Visible;
        g.PointerExited += (_, _) => x.Visibility = Visibility.Collapsed;
        g.DoubleTapped += (_, _) => { if (item.IsFile) Shell.Open(item.Value); };
        return Ui.Tap(g, () => M.CopyClip(item), C.W(0.06), C.W(0.12));
    }
}

/// The real Windows icon of a file, for chips and lists.
public static class FileIcons
{
    public static async void Fill(Border into, string path)
    {
        try
        {
            Windows.Storage.Streams.IRandomAccessStream? s = null;
            if (Directory.Exists(path))
                s = await (await Windows.Storage.StorageFolder.GetFolderFromPathAsync(path)).GetThumbnailAsync(Windows.Storage.FileProperties.ThumbnailMode.SingleItem, 32);
            else if (File.Exists(path))
                s = await (await Windows.Storage.StorageFile.GetFileFromPathAsync(path)).GetThumbnailAsync(Windows.Storage.FileProperties.ThumbnailMode.SingleItem, 32);
            if (s == null) return;
            var bmp = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            await bmp.SetSourceAsync(s);
            into.Background = Ui.B(C.Clear);
            into.Child = new Image { Source = bmp, Width = 26, Height = 26 };
        }
        catch { }
    }
}

// ---------------------------------------------------------------- System
public sealed class SystemPage : NotchPage
{
    readonly Grid root = P.Columns(5, 4);
    public override string Title => "System";
    Microsoft.UI.Dispatching.DispatcherQueueTimer? t;
    public override FrameworkElement Build()
    {
        Gpu.Start();
        Update();
        t = Ui.Every(2, () => { SystemStats.Read(M); M.Gpu = Gpu.Percent; Update(); });
        return root;
    }
    public override void Closed() { t?.Stop(); Gpu.Stop(); }

    public override void Update()
    {
        root.Children.Clear();
        Add(0, "CPU", M.Cpu / 100, $"{Environment.ProcessorCount} threads", C.Blue);
        Add(1, "GPU", M.Gpu is double g ? g / 100 : null, M.Gpu is null ? "Unavailable" : "Graphics", C.Purple);
        Add(2, "RAM", M.RamUsed / M.RamTotal, $"{M.RamUsed / 1e9:0.0}/{M.RamTotal / 1e9:0} GB", C.Yellow);
        Add(3, "Storage", M.DiskUsed / M.DiskTotal, $"{(M.DiskTotal - M.DiskUsed) / 1e9:0} GB free", C.Cyan);
        if (M.HasBattery) Add(4, "Battery", M.Battery / 100.0, BatteryDetail(), M.Charging || M.OnPower ? C.Green : M.Battery <= 20 ? C.Red : C.White);
        else Add(4, "Battery", null, "No battery", C.White);
    }

    string BatteryDetail()
    {
        if (M.MinutesLeft is int m) return $"{m / 60}:{m % 60:00} left";
        if (M.Charging) return "Charging";
        return M.OnPower ? "On power" : "On battery";
    }

    void Add(int col, string label, double? value, string detail, Windows.UI.Color color)
    {
        var ring = new Grid { Width = 46, Height = 46 };
        ring.Children.Add(new Ellipse { Stroke = Ui.B(C.W(0.1)), StrokeThickness = 5 });
        if (value is double v) ring.Children.Add(Widget.Arc(Math.Clamp(v, 0, 1), color, 46, 5));
        var pct = Ui.Text(value is double vv ? $"{Math.Round(vv * 100)}%" : "–", 11, FontWeights.Bold);
        ring.Children.Add(P.Center(pct));
        var col_ = Ui.V(6, P.Center(ring), P.Center(Ui.Text(label, 11, FontWeights.SemiBold)), P.Center(Ui.Text(detail, 9, FontWeights.Normal, C.W(0.5))));
        col_.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(col_, col);
        root.Children.Add(col_);
    }
}

/// GPU use from Windows' performance counters ("GPU Engine" utilisation, summed over 3D engines).
public static class Gpu
{
    static System.Diagnostics.PerformanceCounterCategory? cat;
    static readonly Dictionary<string, System.Diagnostics.PerformanceCounter> counters = new();
    public static double? Percent { get; private set; }
    static Microsoft.UI.Dispatching.DispatcherQueueTimer? t;

    public static void Start()
    {
        if (t != null) return;
        t = Ui.Every(1.5, () => Task.Run(Read));
        Task.Run(Read);
    }
    public static void Stop() { t?.Stop(); t = null; }

    static void Read()
    {
        try
        {
            cat ??= new System.Diagnostics.PerformanceCounterCategory("GPU Engine");
            var names = cat.GetInstanceNames().Where(n => n.EndsWith("engtype_3D")).ToArray();
            double sum = 0;
            lock (counters)
            {
                foreach (var n in names)
                {
                    if (!counters.TryGetValue(n, out var c)) { c = new System.Diagnostics.PerformanceCounter("GPU Engine", "Utilization Percentage", n, true); c.NextValue(); counters[n] = c; continue; }
                    sum += c.NextValue();
                }
            }
            Percent = Math.Clamp(sum, 0, 100);
        }
        catch { Percent = null; }
    }
}

// ---------------------------------------------------------------- Timer
public sealed class TimerPage : NotchPage
{
    readonly Panel root = new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
    readonly TextBlock big = new() { FontFamily = Ui.Display, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, Foreground = Ui.B(C.White) };
    readonly TextBlock phase = new() { FontSize = 9, FontWeight = FontWeights.Bold, CharacterSpacing = 100, HorizontalAlignment = HorizontalAlignment.Center };
    string sig = "";
    Microsoft.UI.Dispatching.DispatcherQueueTimer? tick;
    public override string Title => "Timer";

    public override FrameworkElement Build()
    {
        big.FontSize = Prefs.S.TopBar ? 46 : 34;
        if (Prefs.S.TopBar) { ((StackPanel)root).Orientation = Orientation.Horizontal; ((StackPanel)root).Spacing = 48; }
        Update();
        tick = Ui.Every(0.1, Tick);
        return root;
    }
    public override void Closed() { tick?.Stop(); }

    void Tick()
    {
        var now = DateTime.Now;
        big.Text = M.TimerMode switch
        {
            TimerMode.Stopwatch => NotchModel.Clock(M.StopwatchTime(now), tenths: true),
            TimerMode.Timer => M.PomodoroPhase == null && M.Remaining(now) is double r ? NotchModel.Clock(r) : "0:00",
            _ => M.PomodoroPhase != null && M.Remaining(now) is double r2 ? NotchModel.Clock(r2) : "25:00",
        };
        var s = $"{M.TimerMode}|{M.CountdownEnd != null}|{M.CountdownPaused != null}|{M.PomodoroPhase}|{M.StopwatchStart != null}";
        if (s != sig) Update();
    }

    public override void Update()
    {
        sig = $"{M.TimerMode}|{M.CountdownEnd != null}|{M.CountdownPaused != null}|{M.PomodoroPhase}|{M.StopwatchStart != null}";
        root.Children.Clear();
        var modes = Ui.H(6);
        foreach (var mode in Enum.GetValues<TimerMode>())
            modes.Children.Add(P.Capsule(mode.ToString(), M.TimerMode == mode, C.Orange, () => { M.TimerMode = mode; M.Notify(); Update(); }));
        modes.HorizontalAlignment = HorizontalAlignment.Center; modes.VerticalAlignment = VerticalAlignment.Center;
        root.Children.Add(modes);
        var clock = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        if (M.TimerMode == TimerMode.Pomodoro && M.PomodoroPhase is string ph)
        {
            phase.Text = ph.ToUpperInvariant(); phase.Foreground = Ui.B(ph == "Focus" ? C.Orange : C.Green);
            clock.Children.Add(phase);
        }
        if (big.Parent is Panel old) old.Children.Remove(big);
        clock.Children.Add(big);
        root.Children.Add(clock);
        var controls = Controls(); controls.HorizontalAlignment = HorizontalAlignment.Center; controls.VerticalAlignment = VerticalAlignment.Center;
        root.Children.Add(controls);
        Tick();
    }

    FrameworkElement Controls()
    {
        bool active = M.CountdownEnd != null || M.CountdownPaused != null;
        var dim = C.W(0.15);
        switch (M.TimerMode)
        {
            case TimerMode.Timer:
                if (active && M.PomodoroPhase == null)
                    return Ui.H(14, P.Round(G.Close, dim, M.CancelCountdown),
                                P.Round(M.CountdownEnd != null ? G.Pause : G.Play, C.Orange, () => { if (M.CountdownEnd != null) M.PauseCountdown(); else M.ResumeCountdown(); }),
                                P.Round(G.Add, dim, M.AddMinute, "1m"));
                var row = Ui.H(6);
                int i = 0;
                foreach (var min in new[] { 1, 3, 5, 10, 15, 30, 60 })
                {
                    var b = new Border { Width = 36, Height = 28, CornerRadius = new CornerRadius(8), Child = P.Center(Ui.Text(min == 60 ? "1h" : $"{min}m", 11, FontWeights.SemiBold)) };
                    row.Children.Add(Ui.PopIn(Ui.Tap(b, () => M.StartCountdown(min * 60), C.W(0.1), C.W(0.18), 1.05), i++));
                }
                return row;
            case TimerMode.Stopwatch:
                return Ui.H(14, P.Round(G.Refresh, dim, M.ResetStopwatch), P.Round(M.StopwatchStart != null ? G.Pause : G.Play, C.Orange, M.ToggleStopwatch));
            default:
                if (M.PomodoroPhase != null)
                    return Ui.H(14, P.Round(G.Stop, dim, M.CancelCountdown),
                                P.Round(M.CountdownEnd != null ? G.Pause : G.Play, C.Orange, () => { if (M.CountdownEnd != null) M.PauseCountdown(); else M.ResumeCountdown(); }),
                                P.Round(G.Forward, dim, M.SkipPomodoro));
                return Ui.Pill("Start 25 min focus", G.Play, C.Orange, () => M.StartCountdown(25 * 60, "Focus"), C.Black, 11);
        }
    }
}
