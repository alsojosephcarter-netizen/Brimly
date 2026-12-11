using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// The AI page: questions waiting for you, every agent session, and a box to start a new task.
/// With WispAI chosen (and nothing waiting), it shows WispAI instead.
public sealed class ClaudePage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 8 };
    readonly TextBox task = new()
    {
        BorderThickness = new Thickness(0), Background = Ui.B(C.Clear), Foreground = Ui.B(C.White), FontSize = 12, VerticalAlignment = VerticalAlignment.Center,
    };
    WispPage? wisp;
    string sig = "";
    ClaudeHub Hub => ClaudeHub.Shared;
    bool ShowWisp => Prefs.S.AiTool == AITool.Wisp && Hub.Asks.Count == 0;
    public override string Title => Names.Of(Prefs.S.AiTool);
    public override bool WantsKeyboard => true;
    public override Control? FocusTarget => ShowWisp ? wisp?.FocusTarget : task;

    public override FrameworkElement Build()
    {
        task.TextChanged += (_, _) => Hub.TaskText = task.Text;
        task.KeyDown += (_, e) =>
        {
            if (e.Key == Windows.System.VirtualKey.Enter) { Hub.StartTask(); task.Text = Hub.TaskText; e.Handled = true; }
            if (e.Key == Windows.System.VirtualKey.Escape) M.Open(Page.Home);
        };
        Update();
        return root;
    }

    public override void Closed() => wisp?.Closed();

    public override void Update()
    {
        var s = $"{Prefs.S.AiTool}|{Hub.Asks.FirstOrDefault()?.Id}|{Hub.Asks.Count}|{Hub.Installed}|{Hub.CursorInstalled}|{Hub.Message}|{Hub.Project}|" +
                string.Join(",", Hub.Shown.Select(x => Hub.CardSignature(x.Id)));
        if (ShowWisp)
        {
            if (wisp == null) { root.Children.Clear(); root.RowDefinitions.Clear(); wisp = new WispPage(); wisp.Attach(M); root.Children.Add(wisp.Build()); sig = ""; }
            else wisp.Update();
            return;
        }
        if (wisp != null) { wisp.Closed(); wisp = null; }
        if (s == sig) return;
        sig = s;
        root.Children.Clear(); root.RowDefinitions.Clear();
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var t = Prefs.S.AiTool;
        FrameworkElement top =
            Hub.Asks.FirstOrDefault() is { } a ? Ask(a)
            : t == AITool.Codex ? Info(ClaudeMark.IconOf(t), ClaudeMark.ColorOf(t), "Start a Codex task in a project",
                                        "Opens Codex in a terminal with your task. Live progress and Allow / Deny in the notch work with Claude Code and Cursor for now.", null)
            : t == AITool.Claude && !Hub.Installed ? Info(G.Sparkle, C.ClaudeOrange, "See and answer Claude Code from the notch",
                                        "Brimly adds a small hook to Claude Code's settings (.claude\\settings.json in your user folder). A backup is saved, and you can disconnect any time in Settings.",
                                        Ui.Pill("Connect Claude Code", G.Link, C.ClaudeOrange, () => Hub.SetConnected(true)))
            : t == AITool.Cursor && !Hub.CursorInstalled ? Info(G.Cursor, C.Cyan, "See Cursor's agent in the notch",
                                        "Brimly adds a small hook to Cursor (.cursor\\hooks.json in your user folder) so each agent chat shows what it's doing and when it's done. A backup is saved, and you can disconnect any time in Settings.",
                                        Ui.Pill("Connect Cursor", G.Link, C.A(C.Cyan, 0.7), () => Hub.SetCursorConnected(true)))
            : List();
        root.Children.Add(top);
        var box = TaskBox(); Grid.SetRow(box, 1); root.Children.Add(box);
        if (Hub.Message is string msg)
        {
            var m = Ui.Text(msg, 10, FontWeights.Normal, C.W(0.55)); m.TextTrimming = TextTrimming.CharacterEllipsis;
            Grid.SetRow(m, 2); root.Children.Add(m);
        }
    }

    static FrameworkElement Info(string glyph, Windows.UI.Color color, string title, string body, FrameworkElement? button)
    {
        var v = Ui.V(6, Ui.H(8, Ui.Icon(glyph, 13, color), Ui.Text(title, 12, FontWeights.SemiBold)), Ui.Text(body, 11, FontWeights.Normal, C.W(0.6), 4, true));
        if (button != null) { button.HorizontalAlignment = HorizontalAlignment.Left; v.Children.Add(button); }
        return v;
    }

    FrameworkElement Ask(ClaudeAsk a)
    {
        var s = Hub.Sessions.FirstOrDefault(x => x.Id == a.Session);
        var g = new Grid { RowSpacing = 6 };
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var head = new Grid();
        head.Children.Add(Ui.H(6, Ui.Icon("✋", 12, C.Yellow), Ui.Text($"{s?.Name ?? "Claude"} wants to: {a.What}", 12, FontWeights.SemiBold)));
        var right = Ui.Text((s?.Project ?? "") + (Hub.Asks.Count > 1 ? $"  +{Hub.Asks.Count - 1} more" : ""), 11, FontWeights.Normal, C.W(0.5));
        right.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(right);
        g.Children.Add(head);
        var full = new TextBlock { Text = a.Full.Length == 0 ? a.Tool : a.Full, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono,Consolas"), FontSize = 11,
                                   Foreground = Ui.B(C.White), IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(8) };
        var box = new Border { CornerRadius = new CornerRadius(8), Background = Ui.B(C.W(0.07)), MaxHeight = 110, Child = Ui.Scroll(full) };
        Grid.SetRow(box, 1); g.Children.Add(box);
        var buttons = new Grid();
        buttons.Children.Add(Ui.H(8, Ui.Pill("Deny", G.Close, C.A(C.Red, 0.8), () => Hub.Answer_(a, ClaudeHub.Answer.Deny)),
                                     Ui.Pill("Allow", G.Check, C.A(C.Green, 0.8), () => Hub.Answer_(a, ClaudeHub.Answer.Allow))));
        var there = Ui.Tap(Ui.Text($"Answer in {s?.HostName ?? "Claude"}", 11, FontWeights.Normal, C.W(0.6)), () => Hub.Answer_(a, ClaudeHub.Answer.There));
        there.HorizontalAlignment = HorizontalAlignment.Right; there.VerticalAlignment = VerticalAlignment.Center;
        buttons.Children.Add(there);
        Grid.SetRow(buttons, 2); g.Children.Add(buttons);
        return g;
    }

    FrameworkElement List()
    {
        var shown = Hub.Shown.ToList();
        if (shown.Count == 0) return Ui.Text($"No {Names.Of(Prefs.S.AiTool)} sessions running right now.", 12, FontWeights.SemiBold, C.W(0.5));
        var col = new StackPanel { Spacing = 4 };
        foreach (var s in shown)
        {
            var row = new Grid { Height = 40, Padding = new Thickness(10, 0, 10, 0), ColumnSpacing = 10, CornerRadius = new CornerRadius(10), Background = Ui.B(C.W(0.06)) };
            int col_ = 0;
            foreach (var (el, star) in Hub.Card(s.Id, M))
            {
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = star ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
                el.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(el, col_++); row.Children.Add(el);
            }
            col.Children.Add(row);
        }
        var sc = Ui.Scroll(col); sc.MaxHeight = 130;
        return sc;
    }

    FrameworkElement TaskBox()
    {
        var t = Prefs.S.AiTool;
        var g = new Grid { Height = 38, Padding = new Thickness(10, 0, 6, 0), ColumnSpacing = 8, CornerRadius = new CornerRadius(12), Background = Ui.B(C.W(0.08)) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        // Project menu
        var label = Ui.H(5, Ui.Icon(G.Folder, 11, C.W(0.8)), Ui.Text(Hub.Project is string p ? Path.GetFileName(p.TrimEnd('\\')) : "Project", 12, FontWeights.SemiBold));
        var flyout = new MenuFlyout();
        foreach (var r in Hub.RecentProjects)
        {
            var it = new MenuFlyoutItem { Text = Path.GetFileName(r.TrimEnd('\\')) };
            ToolTipService.SetToolTip(it, r);
            var rr = r; it.Click += (_, _) => Hub.SetProject(rr);
            flyout.Items.Add(it);
        }
        if (flyout.Items.Count > 0) flyout.Items.Add(new MenuFlyoutSeparator());
        var choose = new MenuFlyoutItem { Text = "Choose folder…" }; choose.Click += (_, _) => Hub.PickProject();
        flyout.Items.Add(choose);
        var proj = Ui.Tap(label, () => { M.HoldOpen = true; flyout.Closed += (_, _) => M.HoldOpen = false; flyout.ShowAt(label); });
        proj.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(proj);
        task.PlaceholderText = $"Ask {(t == AITool.Claude ? "Claude" : t.ToString())} to do something…";
        task.Text = Hub.TaskText;
        if (task.Parent is Panel old) old.Children.Remove(task);
        Grid.SetColumn(task, 1); g.Children.Add(task);
        var go = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Child = P.Center(Ui.Icon(G.Up, 12, C.White)) };
        var goBtn = Ui.Tap(go, () => { Hub.StartTask(); task.Text = Hub.TaskText; }, C.A(ClaudeMark.ColorOf(t), 0.85), ClaudeMark.ColorOf(t), 1.08);
        goBtn.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(goBtn, 2); g.Children.Add(goBtn);
        return g;
    }
}
