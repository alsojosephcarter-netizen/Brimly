using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

// ---------------------------------------------------------------- Pinned apps
public sealed class AppsPage : NotchPage
{
    readonly Grid root = new() { ColumnSpacing = 8, RowSpacing = 8, VerticalAlignment = VerticalAlignment.Center };
    string sig = "";
    public override string Title => "Pinned Apps";
    public override FrameworkElement Build() { Update(); return root; }

    public override void Update()
    {
        var s = string.Join("|", PinnedApps.All);
        if (s == sig && root.Children.Count > 0) return;
        sig = s;
        root.Children.Clear(); root.ColumnDefinitions.Clear(); root.RowDefinitions.Clear();
        int cols = Prefs.S.TopBar ? PinnedApps.Slots : 3;
        for (int i = 0; i < cols; i++) root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (int i = 0; i < PinnedApps.Slots / cols; i++) root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        for (int i = 0; i < PinnedApps.Slots; i++)
        {
            var el = i < PinnedApps.All.Count ? Slot(PinnedApps.All[i]) : EmptySlot();
            Grid.SetColumn(el, i % cols); Grid.SetRow(el, i / cols);
            root.Children.Add(Ui.PopIn(el, i));
        }
    }

    FrameworkElement Slot(string path)
    {
        var icon = new Border { Width = 36, Height = 36, HorizontalAlignment = HorizontalAlignment.Center, Child = P.Center(Ui.Icon(G.Apps, 20, C.W(0.6))) };
        FileIcons.Fill(icon, path);
        if (icon.Child is Image) { }
        var name = Ui.Text(PinnedApps.Name(path), 10, FontWeights.Medium); name.HorizontalAlignment = HorizontalAlignment.Center; name.TextTrimming = TextTrimming.CharacterEllipsis;
        var v = Ui.V(4, icon, name); v.VerticalAlignment = VerticalAlignment.Center;
        var g = new Grid { Height = 58, CornerRadius = new CornerRadius(12), Padding = new Thickness(4, 0, 4, 0) };
        g.Children.Add(v);
        var x = Ui.SmallIcon(G.Close, () => PinnedApps.Unpin(path), C.W(0.7), 8);
        x.Width = 18; x.Height = 18; x.HorizontalAlignment = HorizontalAlignment.Right; x.VerticalAlignment = VerticalAlignment.Top; x.Margin = new Thickness(0, 4, 0, 0);
        x.Visibility = Visibility.Collapsed;
        ToolTipService.SetToolTip(x, "Unpin");
        g.Children.Add(x);
        g.PointerEntered += (_, _) => x.Visibility = Visibility.Visible;
        g.PointerExited += (_, _) => x.Visibility = Visibility.Collapsed;
        return Ui.Tap(g, () => PinnedApps.Launch(path), C.W(0.05), C.W(0.12), 1.04);
    }

    static FrameworkElement EmptySlot()
    {
        var g = new Grid { Height = 58 };
        g.Children.Add(new Rectangle { RadiusX = 12, RadiusY = 12, Stroke = Ui.B(C.W(0.18)), StrokeThickness = 1, StrokeDashArray = new DoubleCollection { 4, 4 } });
        g.Children.Add(P.Center(Ui.V(4, P.Center(Ui.Icon(G.Add, 14, C.W(0.35))), P.Center(Ui.Text("Add app", 9, FontWeights.Normal, C.W(0.35))))));
        return Ui.Tap(g, PinnedApps.Choose, C.Clear, C.W(0.05));
    }
}

// ---------------------------------------------------------------- Weather
public sealed class WeatherPage : NotchPage
{
    readonly Grid root = new();
    string sig = "";
    public override string Title => "Weather";
    public override FrameworkElement Build() { Weather.Shared.Refresh(); Update(); return root; }

    public override void Update()
    {
        var w = Weather.Shared;
        var s = $"{w.Now}|{w.Error}|{w.Place}|{w.Hours.Count}|{w.Days.Count}|{Prefs.S.TopBar}";
        if (s == sig) return;
        sig = s;
        root.Children.Clear();
        if (w.Now == null)
        {
            if (w.Error != null) root.Children.Add(P.Empty(G.Globe, "No weather", w.Error));
            else root.Children.Add(P.Center(new ProgressRing { Width = 20, Height = 20, IsActive = true, Foreground = Ui.B(C.White) }));
            return;
        }
        var n = w.Now;
        bool wide = Prefs.S.TopBar;
        var g = new Grid { ColumnSpacing = 14 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(120) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var place = Ui.Text(w.Place, 11, FontWeights.SemiBold, C.W(0.7)); place.TextTrimming = TextTrimming.CharacterEllipsis;
        var temp = Ui.Text(Weather.Deg(n.Temp), 34, FontWeights.Medium); temp.FontFamily = Ui.Display;
        var left = Ui.V(2, place, Ui.H(6, Ui.Icon(Weather.Symbol(n.Code, n.IsDay), 24), temp),
                        Ui.Text(Weather.Describe(n.Code), 11, FontWeights.Medium),
                        Ui.Text($"H {Weather.Deg(w.High)}  L {Weather.Deg(w.Low)}", 10, FontWeights.Normal, C.W(0.55)));
        g.Children.Add(left);
        var right = new StackPanel { Orientation = wide ? Orientation.Horizontal : Orientation.Vertical, Spacing = wide ? 28 : 10 };
        var hours = P.Columns(0, 0);
        int i = 0;
        foreach (var h in w.Hours.Take(wide ? 10 : 5))
        {
            hours.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var c = Ui.V(4, P.Center(Ui.Text(h.Time.ToString("h tt").ToLowerInvariant(), 9, FontWeights.Normal, C.W(0.55))), P.Center(Ui.Icon(Weather.Symbol(h.Code, h.Time.Hour is >= 6 and < 20), 13)),
                         P.Center(Ui.Text(Weather.Deg(h.Temp), 11, FontWeights.Medium)));
            Grid.SetColumn(c, i); hours.Children.Add(Ui.PopIn(c, i, 0.15)); i++;
        }
        right.Children.Add(hours);
        var days = P.Columns(0, 0);
        i = 0;
        foreach (var d in w.Days.Skip(1).Take(wide ? 6 : 4))
        {
            days.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var c = Ui.V(2, P.Center(Ui.Text(d.Date.ToString("ddd"), 9, FontWeights.Normal, C.W(0.55))), P.Center(Ui.Icon(Weather.Symbol(d.Code, true), 11)),
                         P.Center(Ui.Text($"{Weather.Deg(d.High)} {Weather.Deg(d.Low)}", 9, FontWeights.Normal, C.W(0.8))));
            Grid.SetColumn(c, i); days.Children.Add(Ui.PopIn(c, i, 0.35)); i++;
        }
        right.Children.Add(days);
        Grid.SetColumn(right, 1);
        g.Children.Add(right);
        root.Children.Add(g);
    }
}

// ---------------------------------------------------------------- Notes
public sealed class NotesPage : NotchPage
{
    readonly Grid root = new() { ColumnSpacing = 10 };
    readonly StackPanel list = new() { Spacing = 2 };
    readonly TextBox editor = new()
    {
        AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, FontSize = 13, BorderThickness = new Thickness(0),
        Background = Ui.B(C.Clear), Foreground = Ui.B(C.White), Padding = new Thickness(8), PlaceholderText = "Type a note…",
    };
    string? shownId;
    public override string Title => "Notes";
    public override bool WantsKeyboard => true;
    public override Control? FocusTarget => editor;

    public override FrameworkElement Build()
    {
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(140) });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var newBtn = new Border { Height = 26, CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 0, 8, 0),
                                  Child = Ui.H(4, Ui.Icon(G.Add, 11, C.Yellow), Ui.Text("New note", 11, FontWeights.SemiBold, C.Yellow)) };
        ((StackPanel)newBtn.Child).VerticalAlignment = VerticalAlignment.Center;
        Ui.Tap(newBtn, () => { Notes.Shared.Add(); Show(); }, C.A(C.Yellow, 0.22), C.A(C.Yellow, 0.3));
        var side = new Grid { RowSpacing = 3 };
        side.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        side.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        side.Children.Add(newBtn);
        var sc = Ui.Scroll(list); Grid.SetRow(sc, 1); side.Children.Add(sc);
        root.Children.Add(side);
        var box = new Border { CornerRadius = new CornerRadius(10), Background = Ui.B(C.W(0.07)), Child = editor };
        Grid.SetColumn(box, 1);
        root.Children.Add(box);
        editor.TextChanged += (_, _) => { if (shownId != null) { Notes.Shared.Update(shownId, editor.Text); BuildList(); } };
        editor.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Escape) M.BeginClose(); };
        Show();
        return root;
    }

    void Show()
    {
        var n = Notes.Shared.Current;
        shownId = null;
        editor.Text = n.Text;
        editor.SelectionStart = editor.Text.Length;
        shownId = n.Id;
        BuildList();
        editor.Focus(FocusState.Programmatic);
    }

    string listSig = "";
    void BuildList()
    {
        var s = string.Join("|", Notes.Shared.All.Select(n => n.Id + n.Title)) + Notes.Shared.Selected;
        if (s == listSig) return;
        listSig = s;
        list.Children.Clear();
        foreach (var n in Notes.Shared.All)
        {
            bool sel = n.Id == Notes.Shared.Current.Id;
            var g = new Grid { Height = 32, Padding = new Thickness(8, 0, 4, 0), CornerRadius = new CornerRadius(7) };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var t = Ui.Text(n.Title, 11, FontWeights.SemiBold); t.TextTrimming = TextTrimming.CharacterEllipsis;
            var v = Ui.V(0, t, Ui.Text(Ago(n.Updated), 9, FontWeights.Normal, C.W(0.45))); v.VerticalAlignment = VerticalAlignment.Center;
            g.Children.Add(v);
            var id = n.Id;
            var del = Ui.SmallIcon(G.Delete, () => { Notes.Shared.Delete(id); Show(); }, C.W(0.6), 9);
            del.Width = 20; del.Height = 20; del.Visibility = Visibility.Collapsed; Grid.SetColumn(del, 1);
            ToolTipService.SetToolTip(del, "Delete note");
            g.Children.Add(del);
            g.PointerEntered += (_, _) => del.Visibility = Visibility.Visible;
            g.PointerExited += (_, _) => del.Visibility = Visibility.Collapsed;
            list.Children.Add(Ui.Tap(g, () => { Notes.Shared.Selected = id; Show(); }, sel ? C.W(0.15) : C.Clear, sel ? C.W(0.15) : C.W(0.07)));
        }
    }

    static string Ago(DateTime d)
    {
        var s = (DateTime.Now - d).TotalSeconds;
        if (s < 60) return "Just now";
        if (s < 3600) return $"{(int)(s / 60)} min ago";
        if (s < 86400) return $"{(int)(s / 3600)} hr ago";
        if (s < 172800) return "Yesterday";
        return d.ToString("d MMM");
    }
}

// ---------------------------------------------------------------- Colours
public sealed class ColorsPage : NotchPage
{
    readonly StackPanel root = new() { Spacing = 10 };
    string sig = "";
    public override string Title => "Colour picker";
    public override FrameworkElement Build() { Update(); return root; }

    public override void Update()
    {
        var cp = ScreenColorPicker.Shared;
        var s = string.Join(",", cp.Recent) + cp.Format + Prefs.S.TopBar;
        if (s == sig) return;
        sig = s;
        root.Children.Clear();
        var top = new Grid();
        var pickRow = Ui.H(6, Ui.Icon(G.Eyedropper, 12, C.White), Ui.Text("Pick a colour", 12, FontWeights.SemiBold));
        pickRow.VerticalAlignment = VerticalAlignment.Center;
        var pick = new Border
        {
            Height = 30, CornerRadius = new CornerRadius(15), Padding = new Thickness(14, 0, 14, 0), Child = pickRow, HorizontalAlignment = HorizontalAlignment.Left,
            Background = new LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0, 0.5), EndPoint = new Windows.Foundation.Point(1, 0.5), Opacity = 0.85,
                GradientStops = { new GradientStop { Color = C.Pink, Offset = 0 }, new GradientStop { Color = C.Orange, Offset = 0.2 }, new GradientStop { Color = C.Yellow, Offset = 0.4 },
                                  new GradientStop { Color = C.Green, Offset = 0.6 }, new GradientStop { Color = C.Cyan, Offset = 0.8 }, new GradientStop { Color = C.Purple, Offset = 1 } },
            },
        };
        top.Children.Add(Ui.Tap(pick, cp.Pick, grow: 1.04));
        var fmts = Ui.H(4);
        foreach (var f in Enum.GetValues<ColorFormat>())
            fmts.Children.Add(P.Capsule(f.ToString(), cp.Format == f, C.White, () => { cp.SetFormat(f); Update(); }));
        fmts.HorizontalAlignment = HorizontalAlignment.Right; fmts.VerticalAlignment = VerticalAlignment.Center;
        top.Children.Add(fmts);
        root.Children.Add(top);
        if (cp.Recent.Count == 0)
        {
            var t = Ui.Text("Click anywhere on screen to pick its colour. The code is copied for you.", 11, FontWeights.Normal, C.W(0.55), wrap: true);
            t.Margin = new Thickness(0, 30, 0, 0); t.HorizontalAlignment = HorizontalAlignment.Center;
            root.Children.Add(t);
            return;
        }
        var head = new Grid();
        head.Children.Add(Ui.Text("Recent · click to copy", 10, FontWeights.SemiBold, C.W(0.45)));
        var clear = P.Small(G.Delete, "Clear", cp.Clear, C.W(0.45)); clear.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(clear);
        root.Children.Add(head);
        int cols = Prefs.S.TopBar ? 12 : 6;
        var grid = P.Columns(cols, 8); grid.RowSpacing = 8;
        int i = 0;
        foreach (var hex in cp.Recent)
        {
            if (i % cols == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var sw = new Border { Height = 30, CornerRadius = new CornerRadius(8), Background = Ui.B(C.Hex(hex)), BorderBrush = Ui.B(C.W(0.15)), BorderThickness = new Thickness(1) };
            var label = Ui.Text(hex, 9, FontWeights.Medium, C.W(0.7)); label.FontFamily = Ui.Mono; label.HorizontalAlignment = HorizontalAlignment.Center;
            var v = Ui.V(3, sw, label);
            var h = hex;
            ToolTipService.SetToolTip(v, ScreenColorPicker.Text(hex, cp.Format));
            var cell = Ui.Tap(v, () =>
            {
                cp.Copy(h);
                sw.Child = P.Center(Ui.Icon(G.Check, 12, C.White));
                Ui.Delay(1, () => sw.Child = null);
            }, grow: 1.06);
            Grid.SetRow(cell, i / cols); Grid.SetColumn(cell, i % cols);
            grid.Children.Add(cell);
            i++;
        }
        root.Children.Add(grid);
    }
}
