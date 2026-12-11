using System.Numerics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;

namespace Brimly.Pages;

/// One page inside the open notch.
public abstract class NotchPage
{
    protected NotchModel M = null!;
    public void Attach(NotchModel m) => M = m;
    public virtual string Title => "";
    public abstract FrameworkElement Build();
    public virtual void Update() { }
    public virtual void Closed() { }
    /// Mirror and Notch Player draw edge to edge with no frame.
    public virtual bool FullBleed => false;
    /// Pages with a text box take the keyboard while they're open.
    public virtual bool WantsKeyboard => false;
    /// The text box to focus when the page opens.
    public virtual Control? FocusTarget => null;
}

/// Inside the open notch: the page (sliding left/right when it changes), the time and battery on
/// the right, and the row of buttons on the home page (ExpandedView + PageSwitch + PageFrame).
public sealed class PageHost
{
    public readonly Grid Root = new();
    readonly NotchModel m;
    readonly Grid pageArea = new();
    readonly RectangleGeometry pageClip = new();
    readonly InfoPanel info;
    readonly Grid homeRow = new() { Height = 38 };
    readonly Grid framed = new();
    NotchPage? current;
    FrameworkElement? currentEl;
    Page shown = (Page)(-1);
    bool topBar;
    public NotchPage? Current => current;

    public PageHost(NotchModel model)
    {
        m = model;
        info = new InfoPanel(m);
        pageArea.Clip = pageClip;
        pageArea.SizeChanged += (_, e) => pageClip.Rect = new Windows.Foundation.Rect(0, -20, e.NewSize.Width, e.NewSize.Height + 40);
        topBar = Prefs.S.TopBar;
        // Columns: page | divider | time & battery
        framed.RowSpacing = 12;
        framed.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        framed.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var cols = new Grid { ColumnSpacing = 16 };
        cols.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        cols.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        cols.ColumnDefinitions.Add(new ColumnDefinition { Width = topBar ? new GridLength(0) : new GridLength(108) });
        cols.Children.Add(pageArea);
        if (!topBar)
        {
            var d = Ui.Divider(); Grid.SetColumn(d, 1); cols.Children.Add(d);
            Grid.SetColumn(info.Root, 2); cols.Children.Add(info.Root);
        }
        framed.Children.Add(cols);
        Grid.SetRow(homeRow, 1);
        framed.Children.Add(homeRow);
        framed.Padding = topBar ? new Thickness(28, NotchModel.BarHeight + 14, 28, 16) : new Thickness(20, NotchModel.BarHeight + 8, 20, 16);
        Root.Children.Add(framed);
    }

    public void Show(Page p, bool animate)
    {
        if (p == shown) return;
        bool forward = m.NavForward;
        var old = current;
        var oldEl = currentEl;
        shown = p;
        current = Pages.Create(p, m);
        current.Attach(m);
        FrameworkElement el;
        try { el = current.Build(); }
        catch (Exception e)
        {
            Log.Error($"Page {p} failed to build: {e}");
            el = Ui.Text("This page hit a problem. Save a report from Settings and send it in.", 12, null, C.W(0.7), wrap: true);
        }
        currentEl = el;

        if (current.FullBleed && !topBar)
        {
            framed.Visibility = Visibility.Collapsed;
            Root.Children.Clear();
            Root.Children.Add(framed);
            Root.Children.Add(el);
            el.Opacity = 0;
            Ui.Fade(el, 1, 0.2);
        }
        else
        {
            if (Root.Children.Count > 1) { Root.Children.Clear(); Root.Children.Add(framed); }
            framed.Visibility = Visibility.Visible;
            var wrapped = topBar ? TopFrame(current, el) : (p == Page.Home ? el : Frame(current, el));
            pageArea.Children.Add(wrapped);
            homeRow.Visibility = p == Page.Home && !topBar ? Visibility.Visible : Visibility.Collapsed;
            if (p == Page.Home && !topBar) BuildHomeRow();
            if (animate && oldEl != null && pageArea.Children.Count > 1)
            {
                // Pages slide like an iPhone: forward pushes in from the right, back from the left.
                var outgoing = pageArea.Children[0];
                double w = Math.Max(200, pageArea.ActualWidth);
                if (Prefs.S.ReduceMotion)
                {
                    wrapped.Opacity = 0; Ui.Fade(wrapped, 1, 0.2); Ui.Fade(outgoing, 0, 0.15);
                }
                else
                {
                    double dir = forward ? 1 : -1;
                    var s = new Spring(0, v =>
                    {
                        wrapped.Translation = new Vector3((float)(dir * w * (1 - v)), 0, 0);
                        outgoing.Translation = new Vector3((float)(-dir * w * v), 0, 0);
                    });
                    wrapped.Translation = new Vector3((float)(dir * w), 0, 0);
                    wrapped.Opacity = 0;
                    s.To(1, 0.4, 0.86);
                    Ui.Fade(wrapped, 1, 0.25);
                    Ui.Fade(outgoing, 0, 0.25);
                }
                Ui.Delay(0.45, () => { if (pageArea.Children.Contains(outgoing)) pageArea.Children.Remove(outgoing); });
            }
            else while (pageArea.Children.Count > 1) pageArea.Children.RemoveAt(0);
        }
        old?.Closed();
        NotchWindow.Instance?.KeyboardFor(current);
    }

    public void Update()
    {
        info.Update();
        if (shown == Page.Home && !topBar) BuildHomeRow();
        try { current?.Update(); } catch (Exception e) { Log.Error($"Page {shown} update: {e}"); }
    }

    public void Close() { current?.Closed(); current = null; info.Dispose(); }

    /// The back button and the page's name, above the page (PageFrame).
    FrameworkElement Frame(NotchPage page, FrameworkElement content)
    {
        var g = new Grid { RowSpacing = 6 };
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var chevron = Ui.Icon(G.Back, 9, C.W(0.75));
        var title = Ui.Text(page.Title, 12, FontWeights.SemiBold, C.W(0.75));
        var back = Ui.H(4, chevron, title);
        back.HorizontalAlignment = HorizontalAlignment.Left;
        var backBox = new Grid { Background = Ui.B(C.Clear) }; backBox.Children.Add(back);
        backBox.PointerEntered += (_, _) => { title.Foreground = Ui.B(C.White); chevron.Translation = new Vector3(-3, 0, 0); };
        backBox.PointerExited += (_, _) => { title.Foreground = Ui.B(C.W(0.75)); chevron.Translation = Vector3.Zero; };
        Ui.Tap(backBox, () => m.Open(Page.Home));
        backBox.HorizontalAlignment = HorizontalAlignment.Left;
        g.Children.Add(backBox);
        Grid.SetRow(content, 1);
        g.Children.Add(content);
        return g;
    }

    /// Top Bar: the page's name down the left, the page spread across the rest.
    FrameworkElement TopFrame(NotchPage page, FrameworkElement content)
    {
        var look = TopBarRow.Look(m.Page);
        var g = new Grid { ColumnSpacing = 18, MaxWidth = 1320 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var left = Ui.V(5, Ui.CircleIcon(look.icon, look.color, 34, 15), Ui.Text(page.Title, 15, FontWeights.Bold),
                       Ui.Text(look.blurb, 10, FontWeights.Normal, C.W(0.5), lines: 2));
        left.Children.Add(Ui.Pill("Close", G.Up, C.W(0.1), () => m.BeginClose(), null, 10));
        g.Children.Add(left);
        var d = Ui.Divider(); Grid.SetColumn(d, 1); g.Children.Add(d);
        Grid.SetColumn(content, 2); g.Children.Add(content);
        return g;
    }

    /// The buttons along the bottom of the home page.
    string homeSig = "";
    void BuildHomeRow()
    {
        var p = Prefs.S;
        var now = DateTime.Now;
        string sig = $"{p.IsOn(Feature.Clipboard)}{p.IsOn(Feature.Timer)}{p.IsOn(Feature.Apps)}{p.IsOn(Feature.Browse)}{p.IsOn(Feature.Search)}" +
                     $"{p.ShowAIButton}{p.AiTool}{p.IsOn(Feature.MicMute)}{m.MicMuted}{m.Clips.Count}{m.TimerText(now) != null}";
        if (sig == homeSig) { timerDetail?.Invoke(); return; }
        homeSig = sig;
        homeRow.Children.Clear();
        homeRow.ColumnDefinitions.Clear();
        var wide = new List<FrameworkElement>();
        if (p.IsOn(Feature.Clipboard)) wide.Add(WideButton(G.Clipboard, "Clipboard", C.Orange, m.Clips.Count == 0 ? "" : m.Clips.Count.ToString(), () => m.Open(Page.Clipboard)));
        if (p.IsOn(Feature.Timer))
        {
            var b = WideButton(G.Timer, "Timer", C.Yellow, m.TimerText(now) ?? "", () => m.Open(Page.Timer), out var detail);
            timerDetail = () => { if (detail != null) detail.Text = m.TimerText(DateTime.Now) ?? ""; };
            wide.Add(b);
        }
        if (p.IsOn(Feature.Apps)) wide.Add(WideButton(G.Apps, "Pinned Apps", C.Purple, "", () => m.Open(Page.Apps)));
        var squares = new List<FrameworkElement>();
        if (p.IsOn(Feature.Browse)) squares.Add(Square(G.Globe, C.Cyan, "NotchBrowse", () => m.Open(Page.Browse)));
        if (p.IsOn(Feature.Search)) squares.Add(Square(G.Search, C.Mint, "Search this PC", () => { Services.NotchSearch.Shared.Clear(); m.Open(Page.Search); }));
        if (p.ShowAIButton) squares.Add(Square(Services.AiLook.Icon(p.AiTool), Services.AiLook.Color(p.AiTool), Names.Of(p.AiTool), () => m.Open(Page.Claude)));
        if (p.IsOn(Feature.MicMute))
            squares.Add(Square(m.MicMuted ? G.MicOff : G.Mic, m.MicMuted ? C.Red : C.W(0.85),
                               m.MicMuted ? "Unmute microphone" : "Mute microphone for every app", () => Services.MicMute.Shared.Toggle()));
        int col = 0;
        foreach (var w in wide)
        {
            homeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(w, col++); homeRow.Children.Add(w);
        }
        if (wide.Count == 0) { homeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) }); col++; }
        foreach (var s in squares)
        {
            homeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });
            Grid.SetColumn(s, col++); homeRow.Children.Add(s);
        }
        homeRow.ColumnSpacing = 8;
    }
    Action? timerDetail;

    static FrameworkElement WideButton(string icon, string label, Windows.UI.Color color, string detail, Action action)
        => WideButton(icon, label, color, detail, action, out _);

    static FrameworkElement WideButton(string icon, string label, Windows.UI.Color color, string detail, Action action, out TextBlock? detailText)
    {
        var g = new Grid { CornerRadius = new CornerRadius(10), Padding = new Thickness(9, 0, 9, 0), ColumnSpacing = 5 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(Ui.Icon(icon, 11, color));
        var t = Ui.Text(label, 11); Grid.SetColumn(t, 1); g.Children.Add(t);
        detailText = null;
        FrameworkElement right;
        if (detail != "") { detailText = Ui.Text(detail, 11, FontWeights.Medium, color); right = detailText; }
        else right = Ui.Icon(G.Forward, 9, C.W(0.35));
        Grid.SetColumn(right, 2); g.Children.Add(right);
        return Ui.Tap(g, action, C.W(0.06), C.W(0.12));
    }

    static FrameworkElement Square(string icon, Windows.UI.Color color, string help, Action action)
    {
        var g = new Grid { CornerRadius = new CornerRadius(10) };
        var i = Ui.Icon(icon, 13, color); i.HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(i);
        return Ui.Tap(g, action, C.W(0.06), C.W(0.12), 1.06, help);
    }
}

/// The time, date and battery on the right of the open notch.
public sealed class InfoPanel : IDisposable
{
    public readonly StackPanel Root = new() { Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
    readonly NotchModel m;
    readonly TextBlock time = Ui.Text("", 24, FontWeights.SemiBold);
    readonly TextBlock date = Ui.Text("", 11, FontWeights.Normal, C.W(0.55));
    readonly StackPanel battery = Ui.H(6);
    readonly Microsoft.UI.Dispatching.DispatcherQueueTimer timer;

    public InfoPanel(NotchModel model)
    {
        m = model;
        time.FontFamily = Ui.Display;
        Root.Children.Add(Ui.V(0, time, date));
        battery.Margin = new Thickness(0, 4, 0, 0);
        Root.Children.Add(battery);
        Update();
        timer = Ui.Every(1, Update);
    }

    public void Update()
    {
        var now = DateTime.Now;
        time.Text = now.ToString("t");
        date.Text = now.ToString("dddd d MMM");
        battery.Children.Clear();
        battery.Visibility = m.HasBattery ? Visibility.Visible : Visibility.Collapsed;
        if (m.HasBattery)
        {
            battery.Children.Add(BatteryIcon(m.Battery, m.Charging || m.OnPower));
            battery.Children.Add(Ui.Text(m.Battery + "%", 12, FontWeights.Medium));
        }
    }

    public static FrameworkElement BatteryIcon(int level, bool charging)
    {
        var body = new Grid { Width = 24, Height = 12 };
        body.Children.Add(new Rectangle { Stroke = Ui.B(C.W(0.5)), StrokeThickness = 1, RadiusX = 3, RadiusY = 3 });
        body.Children.Add(new Rectangle
        {
            Fill = Ui.B(charging ? C.Green : (level <= 20 ? C.Red : C.White)), RadiusX = 1.5, RadiusY = 1.5,
            Width = Math.Max(2, 20 * level / 100.0), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(2),
        });
        var tip = new Rectangle { Width = 2, Height = 4, Fill = Ui.B(C.W(0.5)), RadiusX = 1, RadiusY = 1 };
        return Ui.H(1, body, tip);
    }

    public void Dispose() => timer.Stop();
}
