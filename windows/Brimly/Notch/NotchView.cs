using System.Numerics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.UI;

namespace Brimly.Notch;

/// Draws the notch: the black shape hanging from the top of the screen, what's inside it, the
/// live cards under it and the widgets beside it. The Windows version of NotchView, ExpandedView,
/// LiveStack and the Merge animations, driven by real SwiftUI-style springs (see Spring.cs).
public sealed class NotchView
{
    public readonly Canvas Root = new() { Background = null };
    readonly NotchModel m;
    readonly Border shell = new();
    readonly Grid inner = new();
    readonly RectangleGeometry innerClip = new();
    readonly Grid collapsedHost = new() { VerticalAlignment = VerticalAlignment.Top };
    readonly Grid expandedHost = new() { VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center };
    readonly Grid shadow = new() { IsHitTestVisible = false };
    readonly StackPanel liveStack = new() { Spacing = NotchModel.CardGap };
    readonly Canvas widgetLayer = new();
    readonly Pet pet;

    // The shape's animated size, corner radius and distance from the top of the screen.
    readonly Spring sw, sh, sr, sDrop;
    public double WindowWidth = 1300;
    double Cx => WindowWidth / 2;

    bool shownOpen;                 // what the view last drew (open or closed)
    string collapsedSig = "";
    CollapsedView? collapsed;
    PageHost? pageHost;
    string liveSig = "";
    readonly List<LiveCard> cards = new();
    bool widgetsShown;
    TopBarRow? bar;

    public NotchView(NotchModel model)
    {
        m = model;
        Root.RequestedTheme = ElementTheme.Dark;
        sw = new Spring(NotchModel.CollapsedW, _ => Place());
        sh = new Spring(NotchModel.BarHeight, _ => Place());
        sr = new Spring(12, _ => Place());
        sDrop = new Spring(Prefs.S.Island ? 6 : 0, _ => Place());

        inner.Clip = innerClip;
        inner.Children.Add(collapsedHost);
        inner.Children.Add(expandedHost);
        shell.Child = inner;

        Root.Children.Add(widgetLayer);
        Root.Children.Add(liveStack);
        Root.Children.Add(shadow);
        Root.Children.Add(shell);
        pet = new Pet(m, Root);

        // Right-click the notch: Settings, Save report, Quit (the Mac's context menu).
        var menu = new MenuFlyout();
        void Item(string text, Action a) { var i = new MenuFlyoutItem { Text = text }; i.Click += (_, _) => a(); menu.Items.Add(i); }
        Item("Settings…", () => m.OpenSettings());
        Item("Save report for the tester…", () => Report.SaveToDesktop(showResult: true));
        menu.Items.Add(new MenuFlyoutSeparator());
        Item("Quit Brimly", App.Quit);
        shell.ContextFlyout = menu;

        shell.PointerWheelChanged += OnWheel;
        ApplyTheme();
        Rebuild(force: true);
    }

    // MARK: Shape and theme

    public void ApplyTheme()
    {
        var t = Prefs.S.Theme;
        shell.Background = t switch
        {
            NotchTheme.Frosted => Ui.B(Color.FromArgb(214, 22, 22, 26)),
            NotchTheme.Liquid => new LinearGradientBrush
            {
                StartPoint = new Point(0, 0), EndPoint = new Point(0, 1),
                GradientStops =
                {
                    new GradientStop { Color = Color.FromArgb(150, 70, 70, 80), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(120, 20, 20, 26), Offset = 1 },
                },
            },
            _ => Ui.B(C.Black),
        };
        shell.BorderBrush = Ui.B(t == NotchTheme.Solid ? C.Clear : C.W(t == NotchTheme.Liquid ? 0.28 : 0.12));
        shell.BorderThickness = new Thickness(t == NotchTheme.Solid ? 0 : 0.8);
        foreach (var c in cards) c.ApplyTheme();
    }

    /// Where the notch's shape is now (DIPs, window coordinates).
    public Rect ShapeRect => new(Cx - sw.Value / 2, sDrop.Value, Math.Max(0, sw.Value), Math.Max(0, sh.Value));
    public bool Animating => Animator.Busy;

    void Place()
    {
        double w = Math.Max(0, sw.Value), h = Math.Max(1, sh.Value), r = Math.Max(0, sr.Value), top = sDrop.Value;
        bool topBar = Prefs.S.TopBar;
        if (topBar) w = WindowWidth;
        shell.Width = w;
        shell.Height = h;
        Canvas.SetLeft(shell, Cx - w / 2);
        Canvas.SetTop(shell, top);
        r = Math.Min(r, Math.Min(w, h) / 2);
        shell.CornerRadius = Prefs.S.Island ? new CornerRadius(r) : new CornerRadius(0, 0, r, r);
        innerClip.Rect = new Rect(0, 0, w, h);
        collapsedHost.Width = w;
        // Soft shadow under the open notch: a few faint rings (WinUI has no cheap blurred shadow).
        double so = shownOpen ? 1 : 0;
        shadow.Opacity = so * Math.Clamp((h - NotchModel.BarHeight) / 120, 0, 1);
        shadow.Width = w + 36; shadow.Height = h + 30;
        Canvas.SetLeft(shadow, Cx - w / 2 - 18);
        Canvas.SetTop(shadow, top - 6);
        for (int i = 0; i < shadow.Children.Count; i++)
            if (shadow.Children[i] is Border b) b.CornerRadius = new CornerRadius(r + 18 - i * 3);
        Canvas.SetTop(liveStack, top + h);
        Canvas.SetLeft(liveStack, Cx - liveStack.Width / 2);
        pet.NotchMoved(ShapeRect);
    }

    void BuildShadow()
    {
        shadow.Children.Clear();
        for (int i = 0; i < 6; i++)
            shadow.Children.Add(new Border { Background = Ui.B(Color.FromArgb(14, 0, 0, 0)), Margin = new Thickness(i * 3, 0, i * 3, i * 3 + 6) });
    }

    // MARK: Redraw

    /// Called after the model changes. Moves the springs to the new targets and swaps what's inside.
    public void Rebuild(bool force = false)
    {
        var p = Prefs.S;
        bool open = m.Expanded && !m.Closing;
        bool topBar = p.TopBar;

        if (topBar && bar == null) { bar = new TopBarRow(m); collapsedHost.Children.Clear(); collapsedSig = ""; }
        if (!topBar && bar != null) { bar = null; collapsedHost.Children.Clear(); collapsedSig = ""; }

        // Targets
        double tw, th, tr;
        var cs = m.CollapsedSize;
        var es = m.ExpandedSize;
        if (topBar)
        {
            tw = WindowWidth;
            th = NotchModel.BarHeight + TopBarRow.DrawerHeight(m);
            tr = th > NotchModel.BarHeight + 1 ? 18 : 0;
        }
        else if (open) { tw = es.Width; th = es.Height; tr = p.Island ? 30 : 26; }
        else
        {
            tw = cs.Width; th = cs.Height;
            tr = p.Island ? th / 2 : (th > NotchModel.BarHeight ? 22 : Math.Min(12, NotchModel.BarHeight / 2));
        }
        double drop = p.Island ? 6 : (topBar && p.BarLowered ? NotchModel.BarHeight : 0);
        // Closing: smooth, no bounce (Merge.notchSpring). Otherwise the bouncy open spring.
        double resp = m.Closing ? 0.37 : 0.38, damp = m.Closing ? 1.0 : (open ? 0.8 : 0.82);
        sw.To(tw, resp, damp); sh.To(th, resp, damp); sr.To(tr, resp, damp); sDrop.To(drop, 0.4, 0.82);

        if (open != shownOpen || force) SwapOpen(open);
        if (open) UpdatePage();
        UpdateCollapsed(force);
        UpdateLiveStack();
        UpdateWidgets();
        pet.Sync();
        bar?.Update();
        Place();
    }

    void SwapOpen(bool open)
    {
        shownOpen = open;
        if (open)
        {
            if (shadow.Children.Count == 0) BuildShadow();
            expandedHost.Visibility = Visibility.Visible;
            expandedHost.IsHitTestVisible = true;
            if (pageHost == null)
            {
                pageHost = new PageHost(m);
                expandedHost.Children.Clear();
                expandedHost.Children.Add(pageHost.Root);
            }
            pageHost.Show(m.Page, animate: false);
            var es = m.ExpandedSize;
            expandedHost.Width = Prefs.S.TopBar ? WindowWidth : es.Width;
            expandedHost.Height = Prefs.S.TopBar ? NotchModel.BarHeight + TopBarRow.DrawerHeight(m) : es.Height;
            // Fades in and grows from 92%, anchored to the top, as the shape opens.
            expandedHost.Opacity = 0;
            expandedHost.CenterPoint = new Vector3((float)expandedHost.Width / 2, 0, 0);
            var grow = new Spring(0.92, v => expandedHost.Scale = new Vector3((float)v, (float)v, 1));
            grow.To(1, 0.38, 0.8);
            Ui.Fade(expandedHost, 1, 0.22);
            Ui.Fade(collapsedHost, Prefs.S.TopBar ? 1 : 0, 0.1);
            collapsedHost.IsHitTestVisible = Prefs.S.TopBar;
        }
        else
        {
            expandedHost.IsHitTestVisible = false;
            Ui.Fade(expandedHost, 0, 0.12);
            Ui.Delay(0.15, () =>
            {
                if (shownOpen) return;
                pageHost?.Close();
                pageHost = null;
                expandedHost.Children.Clear();
                expandedHost.Visibility = Visibility.Collapsed;
            });
            // The resting content fades back in while the notch shrinks (Merge.duration × 0.4).
            collapsedHost.IsHitTestVisible = true;
            Ui.Delay(Prefs.S.ReduceMotion ? 0 : 0.58 * 0.4, () => { if (!shownOpen) Ui.Fade(collapsedHost, 1, 0.3); });
        }
    }

    void UpdatePage()
    {
        if (pageHost == null) return;
        var es = m.ExpandedSize;
        if (Prefs.S.TopBar)
        {
            expandedHost.Width = WindowWidth;
            expandedHost.Height = NotchModel.BarHeight + TopBarRow.DrawerHeight(m);
        }
        else { expandedHost.Width = es.Width; expandedHost.Height = es.Height; }
        pageHost.Show(m.Page, animate: true);
        pageHost.Update();
    }

    void UpdateCollapsed(bool force)
    {
        if (bar != null)
        {
            if (collapsedHost.Children.Count == 0 || collapsedHost.Children[0] != bar.Root)
            {
                collapsedHost.Children.Clear();
                collapsedHost.Children.Add(bar.Root);
            }
            return;
        }
        var sig = CollapsedView.Signature(m);
        if (sig == collapsedSig && !force) { collapsed?.Update(); return; }
        bool sameKind = collapsed != null && collapsedSig.Split('|')[0] == sig.Split('|')[0];
        collapsedSig = sig;
        var old = collapsed;
        collapsed = new CollapsedView(m);
        collapsedHost.Children.Add(collapsed.Root);
        if (old != null)
        {
            var o = old.Root;
            // A new activity: cross-fade with a slight grow (.opacity + .scale(0.95)).
            if (!sameKind)
            {
                collapsed.Root.Opacity = 0;
                Ui.Fade(collapsed.Root, 1, 0.25);
                Ui.Fade(o, 0, 0.12);
                Ui.Delay(0.14, () => { collapsedHost.Children.Remove(o); old.Dispose(); });
            }
            else { collapsedHost.Children.Remove(o); old.Dispose(); }
        }
    }

    // MARK: Live cards under the open notch

    void UpdateLiveStack()
    {
        bool open = m.Expanded && !m.Closing && !Prefs.S.TopBar;
        var items = open ? m.LiveItems : new List<LiveItem>();
        var sig = string.Join(",", items.Select(i => i.Kind + ":" + i.Id));
        double width = m.ExpandedSize.Width;
        liveStack.Width = width;
        if (sig == liveSig) { foreach (var c in cards) c.Update(); return; }
        bool wasEmpty = liveSig == "";
        liveSig = sig;
        if (!open && cards.Count > 0)
        {
            // Closing: every card shrinks into a blob and shoots up into the notch.
            int n = 0;
            foreach (var c in cards.ToList())
            {
                var el = c.Root;
                int index = n++;
                el.CenterPoint = new Vector3((float)width / 2, (float)NotchModel.CardHeight / 2, 0);
                double dy = -(NotchModel.BarHeight / 2 + NotchModel.CardGap + index * (NotchModel.CardHeight + NotchModel.CardGap) + NotchModel.CardHeight / 2);
                var s = new Spring(0, v =>
                {
                    el.Translation = new Vector3(0, (float)(dy * v), 0);
                    float sx = (float)(1 - v * (1 - 70 / width)), sy = (float)(1 - v * (1 - 24 / NotchModel.CardHeight));
                    el.Scale = new Vector3(sx, sy, 1);
                });
                s.To(1, 0.4, 0.8);
                Ui.Fade(el, 0, 0.3);
            }
            Ui.Delay(0.45, () => { if (liveSig == "") { liveStack.Children.Clear(); cards.Clear(); } });
            return;
        }
        // Keep cards that are still there, add new ones dropping out from under the notch.
        var keep = new List<LiveCard>();
        liveStack.Children.Clear();
        int i2 = 0;
        foreach (var it in items)
        {
            var c = cards.FirstOrDefault(x => x.Item == it) ?? new LiveCard(m, it, width);
            c.Update();
            keep.Add(c);
            liveStack.Children.Add(c.Root);
            if (!cards.Contains(c)) c.DropIn(wasEmpty ? i2 : 0);
            i2++;
        }
        foreach (var c in cards.Except(keep)) c.Dispose();
        cards.Clear(); cards.AddRange(keep);
        liveStack.Padding = new Thickness(0, NotchModel.CardGap, 0, 0);
    }

    // MARK: Widgets beside the open notch

    void UpdateWidgets()
    {
        bool want = m.ShowsWidgets && !m.Closing;
        if (want == widgetsShown) { foreach (var w in widgetLayer.Children.OfType<FrameworkElement>()) (w.Tag as Widget)?.Update(); return; }
        widgetsShown = want;
        var es = m.ExpandedSize;
        double side = m.WidgetSide;
        if (want)
        {
            widgetLayer.Children.Clear();
            foreach (var (kind, left) in new[] { (Prefs.S.LeftWidget, true), (Prefs.S.RightWidget, false) })
            {
                if (kind == WidgetKind.None) continue;
                var w = new Widget(m, kind, side);
                var el = w.Root;
                el.Tag = w;
                double x = left ? Cx - es.Width / 2 - NotchModel.WidgetGap - side : Cx + es.Width / 2 + NotchModel.WidgetGap;
                Canvas.SetLeft(el, x);
                Canvas.SetTop(el, NotchModel.BarHeight + NotchModel.WidgetGap + sDrop.Value);
                widgetLayer.Children.Add(el);
                // Flies out sideways from behind the notch (SideFly).
                double travel = (left ? 1 : -1) * (side / 2 + es.Width / 2);
                el.Translation = new Vector3((float)travel, 0, 0);
                el.Opacity = 0;
                Ui.Delay(left ? 0.1 : 0.16, () =>
                {
                    var s = new Spring(1, v => el.Translation = new Vector3((float)(travel * v), 0, 0));
                    s.To(0, 0.42, 0.72);
                    Ui.Fade(el, 1, 0.18);
                });
            }
        }
        else
        {
            // Shrink into blobs and fly back into the notch.
            foreach (var el in widgetLayer.Children.OfType<FrameworkElement>().ToList())
            {
                double x = Canvas.GetLeft(el) + side / 2;
                double dx = (x < Cx ? 1 : -1) * Math.Abs(x - Cx) * 0.8;
                double dy = -(NotchModel.BarHeight + NotchModel.WidgetGap + side / 2 - NotchModel.BarHeight / 2);
                el.CenterPoint = new Vector3((float)side / 2, (float)side / 2, 0);
                var s = new Spring(0, v =>
                {
                    el.Translation = new Vector3((float)(dx * v), (float)(dy * v), 0);
                    float k = (float)(1 - v * 0.8);
                    el.Scale = new Vector3(k, (float)(1 - v * (1 - 26 / side)), 1);
                });
                s.To(1, 0.4, 0.8);
                Ui.Fade(el, 0, 0.3);
            }
            Ui.Delay(0.45, () => { if (!widgetsShown) widgetLayer.Children.Clear(); });
        }
    }

    /// Rectangles that should take the pointer (and keep the notch open), in window DIPs.
    public Rect BigRect()
    {
        var es = m.ExpandedSize;
        double drop = sDrop.Value;
        if (Prefs.S.TopBar)
            return new Rect(0, 0, WindowWidth, drop + NotchModel.BarHeight + TopBarRow.DrawerHeight(m) + 10);
        double tall = es.Height + m.LiveStackHeight + drop;
        double wide = es.Width + (m.ShowsWidgets ? 2 * (m.WidgetSide + NotchModel.WidgetGap) : 0);
        var a = new Rect(Cx - es.Width / 2, 0, es.Width, tall);
        var b = new Rect(Cx - wide / 2, 0, wide, es.Height + drop);
        a.Union(b);
        return new Rect(a.X - 12, a.Y, a.Width + 24, a.Height + 12);
    }

    public Rect PillRect()
    {
        var cs = m.CollapsedSize;
        double drop = sDrop.Value;
        return new Rect(Cx - cs.Width / 2, 0, cs.Width, cs.Height + 2 + drop);
    }

    public Rect? PetRect => pet.Bounds;

    // Two-finger swipe (horizontal scroll) on the home page flips between tile pages.
    double swipe;
    DateTime lastWheel = DateTime.MinValue;
    void OnWheel(object sender, PointerRoutedEventArgs e)
    {
        if (!m.Expanded || m.Closing || m.Page != Page.Home) return;
        var pt = e.GetCurrentPoint(shell);
        int d = pt.Properties.MouseWheelDelta;
        if ((DateTime.Now - lastWheel).TotalSeconds > 0.4) swipe = 0;
        lastWheel = DateTime.Now;
        swipe += pt.Properties.IsHorizontalMouseWheel ? d : -d;
        if (swipe > 100) { m.SetHomePage(m.HomePage + 1); swipe = -1000; }
        if (swipe < -100 && swipe > -900) { m.SetHomePage(m.HomePage - 1); swipe = -1000; }
        e.Handled = true;
    }
}
