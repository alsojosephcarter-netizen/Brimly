using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// WispAI's chat in the notch (WispPage in Wisp.swift).
public sealed class WispPage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 8 };
    readonly Grid middle = new();
    readonly Grid head = new();
    readonly TextBox draft = new()
    {
        BorderThickness = new Thickness(0), Background = Ui.B(C.Clear), Foreground = Ui.B(C.White), FontSize = 12, VerticalAlignment = VerticalAlignment.Center,
    };
    readonly Grid sendSlot = new();
    string sig = "";
    WispEngine W => WispEngine.Shared;
    public override string Title => "WispAI";
    public override bool WantsKeyboard => true;
    public override Control? FocusTarget => draft;

    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.Children.Add(head);
        Grid.SetRow(middle, 1); root.Children.Add(middle);
        var input = new Grid { Height = 30, Padding = new Thickness(10, 0, 6, 0), ColumnSpacing = 8, CornerRadius = new CornerRadius(9),
                               Background = Ui.B(C.W(0.1)), BorderBrush = Ui.B(C.A(C.WispPurple, 0.4)), BorderThickness = new Thickness(1) };
        input.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        input.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        input.Children.Add(draft);
        Grid.SetColumn(sendSlot, 1); input.Children.Add(sendSlot);
        Grid.SetRow(input, 2); root.Children.Add(input);
        draft.KeyDown += (_, e) =>
        {
            if (e.Key == Windows.System.VirtualKey.Enter) { Send(); e.Handled = true; }
            if (e.Key == Windows.System.VirtualKey.Escape) M.BeginClose();
        };
        W.Changed += Refresh;
        W.Prepare();
        Refresh();
        return root;
    }

    public override void Closed() => W.Changed -= Refresh;
    public override void Update() => Refresh();

    void Send()
    {
        if (W.State != WispState.Ready || W.Replying || draft.Text.Trim().Length == 0) return;
        var t = draft.Text; draft.Text = "";
        W.Send(t);
    }

    void Refresh()
    {
        var last = W.Chat?.Messages.LastOrDefault();
        var s = $"{W.State}|{W.Progress:0.00}|{W.Status}|{W.ModelId}|{W.Current}|{W.Chat?.Messages.Count}|{last?.Text.Length}|{W.Replying}|{W.Downloaded.Count}|{W.Chats.Count}";
        if (s == sig) return;
        sig = s;
        draft.PlaceholderText = W.State == WispState.Ready ? "Message WispAI…" : "WispAI isn't ready yet";
        sendSlot.Children.Clear();
        sendSlot.Children.Add(W.Replying ? Ui.SmallIcon(G.Stop, W.Stop) : Ui.SmallIcon(G.Up, Send));
        BuildHead();
        middle.Children.Clear();
        middle.Children.Add(W.State switch
        {
            WispState.Ready => Messages(),
            WispState.Loading => Loading(),
            WispState.NotDownloaded => Download(),
            WispState.Failed => Problem(),
            _ => P.Center(new ProgressRing { Width = 18, Height = 18, IsActive = true, Foreground = Ui.B(C.White) }),
        });
    }

    void BuildHead()
    {
        head.Children.Clear();
        // Chats menu
        var chatLabel = Ui.H(6, Ui.Icon(G.Sparkle, 12, C.WispPurple), Ui.Text(W.Chat?.Title ?? "New chat", 12, FontWeights.SemiBold));
        ((TextBlock)chatLabel.Children[1]).TextTrimming = TextTrimming.CharacterEllipsis; ((TextBlock)chatLabel.Children[1]).MaxWidth = 260;
        var chats = new MenuFlyout();
        foreach (var c in W.Chats.Where(c => c.Messages.Count > 0))
        {
            var it = new MenuFlyoutItem { Text = c.Title.Length > 50 ? c.Title[..50] + "…" : c.Title };
            var id = c.Id; it.Click += (_, _) => { W.Current = id; sig = ""; Refresh(); };
            chats.Items.Add(it);
        }
        if (W.Chats.Count > 0 && W.Current != null)
        {
            chats.Items.Add(new MenuFlyoutSeparator());
            var del = new MenuFlyoutItem { Text = "Delete this chat" }; del.Click += (_, _) => { if (W.Current is string id) W.DeleteChat(id); };
            chats.Items.Add(del);
        }
        var chatBtn = Ui.Tap(chatLabel, () => { if (chats.Items.Count > 0) Show(chats, chatLabel); });
        head.Children.Add(chatBtn);
        // Model menu, grouped by tier. ✓ = already downloaded.
        var spec = W.Spec;
        var tier = new Border { Background = Ui.B(C.A(C.WispPurple, 0.3)), CornerRadius = new CornerRadius(8), Padding = new Thickness(5, 1, 5, 1), Child = Ui.Text(spec.Tier, 9, FontWeights.Bold) };
        var modelLabel = Ui.H(4, Ui.Text(spec.Name, 10, FontWeights.SemiBold), tier);
        var models = new MenuFlyout();
        foreach (var t in WispModel.Tiers)
        {
            var sub = new MenuFlyoutSubItem { Text = t };
            foreach (var m in WispModel.All.Where(m => m.Tier == t))
            {
                var mark = m.Id == W.ModelId ? "● " : W.Downloaded.Contains(m.Id) ? "✓ " : "";
                var it = new MenuFlyoutItem { Text = $"{mark}{m.Name} · {m.Download}{(m.TooBig ? " · may not fit this PC" : "")}" };
                var id = m.Id; it.Click += (_, _) => W.ModelId = id;
                sub.Items.Add(it);
            }
            models.Items.Add(sub);
        }
        var right = Ui.H(8, Ui.Tap(modelLabel, () => { if (!W.Replying) Show(models, modelLabel); }, tooltip: "Choose WispAI's model"),
                            Ui.SmallIcon(G.Add, W.NewChat));
        right.HorizontalAlignment = HorizontalAlignment.Right; right.VerticalAlignment = VerticalAlignment.Center;
        head.Children.Add(right);
    }

    void Show(MenuFlyout f, FrameworkElement at)
    {
        M.HoldOpen = true;
        f.Closed += (_, _) => M.HoldOpen = false;
        f.ShowAt(at);
    }

    FrameworkElement Messages()
    {
        var col = new StackPanel { Spacing = 8, Padding = new Thickness(2, 0, 2, 0) };
        var msgs = W.Chat?.Messages ?? new();
        if (msgs.Count == 0)
            col.Children.Add(new Border { Padding = new Thickness(0, 30, 0, 0), Child = P.Center(Ui.Text("Ask WispAI anything. It runs on this PC, so your chats stay here.", 11, FontWeights.Normal, C.W(0.5))) });
        foreach (var m in msgs)
        {
            bool mine = m.Role == "user";
            var shown = mine ? m.Text : WispEngine.Clean(m.Text);
            FrameworkElement content = !mine && shown.Length == 0 && W.Replying && m == msgs.Last()
                ? Ui.Text("• • •", 12, FontWeights.Bold, C.W(0.7))
                : new TextBlock { Text = shown, FontSize = 12, Foreground = Ui.B(C.White), TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
            var bubble = new Border
            {
                Padding = new Thickness(10, 7, 10, 7), CornerRadius = new CornerRadius(12), MaxWidth = 470,
                Background = Ui.B(mine ? C.A(C.WispPurple, 0.85) : C.W(0.1)), Child = content,
                HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left,
            };
            col.Children.Add(bubble);
        }
        var sc = Ui.Scroll(col);
        sc.Loaded += (_, _) => sc.ChangeView(null, sc.ScrollableHeight, null, true);
        sc.SizeChanged += (_, _) => sc.ChangeView(null, sc.ScrollableHeight, null, true);
        return sc;
    }

    FrameworkElement Loading()
    {
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Value = W.Progress, Width = 300, Foreground = Ui.B(C.WispPurple) };
        var status = Ui.Text(W.Status, 10, FontWeights.Normal, C.W(0.5), 2, true); status.TextAlignment = TextAlignment.Center; status.MaxWidth = 420;
        var v = Ui.V(8, P.Center(Ui.Text((W.Downloaded.Contains(W.ModelId) ? "Starting " : "Downloading ") + W.Spec.Name + "…", 12, FontWeights.SemiBold)), P.Center(bar), P.Center(status));
        return P.Center(v);
    }

    FrameworkElement Download()
    {
        var spec = W.Spec;
        var about = Ui.Text($"{spec.About} Download it once ({spec.Download}); after that it works offline and nothing you type leaves your PC. Pick a different model from the menu above.",
                            11, FontWeights.Normal, C.W(0.6), 4, true);
        about.TextAlignment = TextAlignment.Center; about.MaxWidth = 420;
        var v = Ui.V(8, P.Center(Ui.Text("WispAI runs on this PC", 14, FontWeights.Bold)), P.Center(about));
        if (spec.TooBig)
            v.Children.Add(P.Center(Ui.Text($"⚠️ Needs about {spec.Memory} of memory; this PC has {Math.Round(WispModel.PcMemoryGB)} GB. It may not load.", 10, FontWeights.SemiBold, C.Orange, 2, true)));
        v.Children.Add(P.Center(Ui.Pill("Download " + spec.Name, G.Download, C.WispPurple, W.Load)));
        return P.Center(v);
    }

    FrameworkElement Problem()
    {
        var v = Ui.V(8, P.Center(Ui.Text("⚠️ " + W.Problem, 12, FontWeights.SemiBold, C.Orange, 3, true)), P.Center(Ui.Pill("Try again", G.Refresh, C.W(0.15), W.Load)));
        return P.Center(v);
    }
}
