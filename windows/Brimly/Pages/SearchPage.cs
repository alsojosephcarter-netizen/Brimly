using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Brimly.Notch;
using Brimly.Services;
using Windows.System;

namespace Brimly.Pages;

/// Search: files, apps and folders, plus sums, unit and currency conversion and emoji (SearchPage in Search.swift).
public sealed class SearchPage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 8 };
    readonly TextBox field = new()
    {
        PlaceholderText = "Search apps, files, folders, downloads…", BorderThickness = new Thickness(0), Background = Ui.B(C.Clear),
        Foreground = Ui.B(C.White), FontSize = 13, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(0, 4, 0, 4),
    };
    readonly ProgressRing spin = new() { Width = 12, Height = 12, IsActive = false, Foreground = Ui.B(C.White) };
    readonly StackPanel chips = new() { Orientation = Orientation.Horizontal, Spacing = 5 };
    readonly Grid body = new();
    string sig = "";
    NotchSearch S => NotchSearch.Shared;
    public override string Title => "Search";
    public override bool WantsKeyboard => true;
    public override Control? FocusTarget => field;

    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new Grid { Height = 30, Padding = new Thickness(10, 0, 10, 0), ColumnSpacing = 8, CornerRadius = new CornerRadius(9),
                             Background = Ui.B(C.W(0.1)), BorderBrush = Ui.B(C.A(C.Mint, 0.35)), BorderThickness = new Thickness(1) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var ic = Ui.Icon(G.Search, 12, C.Mint); ic.VerticalAlignment = VerticalAlignment.Center;
        bar.Children.Add(ic);
        Grid.SetColumn(field, 1); bar.Children.Add(field);
        Grid.SetColumn(spin, 2); bar.Children.Add(spin);
        field.Text = S.Text;
        field.TextChanged += (_, _) => { S.Type(field.Text); Update(); };
        field.PreviewKeyDown += Key;
        root.Children.Add(Ui.PopIn(bar, 0));
        var chipScroll = new ScrollViewer { Content = chips, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled };
        Grid.SetRow(chipScroll, 1); root.Children.Add(Ui.PopIn(chipScroll, 1));
        Grid.SetRow(body, 2); root.Children.Add(body);
        if (S.Text.Length > 0) S.Type(S.Text);
        Update();
        return root;
    }

    void Key(object sender, KeyRoutedEventArgs e)
    {
        switch (e.Key)
        {
            case VirtualKey.Down: S.Move(1); e.Handled = true; break;
            case VirtualKey.Up: S.Move(-1); e.Handled = true; break;
            case VirtualKey.Tab:
                bool shift = (Native.GetKeyState(0x10) & 0x8000) != 0;
                S.NextKind(shift ? -1 : 1); e.Handled = true; break;
            case VirtualKey.Enter: OpenSelected(); e.Handled = true; break;
            case VirtualKey.Escape: M.BeginClose(); e.Handled = true; break;
        }
    }

    static readonly Dictionary<SearchKind, string> KindIcon = new()
    {
        [SearchKind.All] = G.Apps, [SearchKind.Apps] = G.Apps, [SearchKind.Files] = G.Document, [SearchKind.Folders] = G.Folder,
        [SearchKind.Downloads] = G.Download, [SearchKind.Images] = G.Photo, [SearchKind.Videos] = G.Film, [SearchKind.Music] = G.Music, [SearchKind.System] = G.Settings,
    };

    public override void Update()
    {
        spin.IsActive = S.Searching;
        var emojiQ = EmojiSearch.Query(S.Text);
        var answer = emojiQ == null ? Calc.Of(S.Text) : null;
        var s = $"{S.Text}|{S.Kind}|{S.Selected}|{S.Searching}|{S.Results.Count}|{answer?.Text}|{Prefs.S.TopBar}";
        if (s == sig) return;
        sig = s;
        chips.Children.Clear();
        foreach (var k in Enum.GetValues<SearchKind>())
        {
            bool on = S.Kind == k;
            var row = Ui.H(4, Ui.Icon(KindIcon[k], 10, on ? C.Black : C.W(0.85)), Ui.Text(k.ToString(), 10, FontWeights.SemiBold, on ? C.Black : C.W(0.85)));
            var b = new Border { CornerRadius = new CornerRadius(100), Padding = new Thickness(8, 4, 8, 4), Child = row };
            var kk = k;
            chips.Children.Add(Ui.Tap(b, () => S.Pick(kk), on ? C.Mint : C.W(0.1), on ? C.Mint : C.W(0.16)));
        }
        body.Children.Clear();
        if (emojiQ != null) { body.Children.Add(Emoji(emojiQ)); return; }
        var stack = new Grid { RowSpacing = 8 };
        stack.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        stack.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        if (answer != null) stack.Children.Add(AnswerCard(answer));
        var res = Results(answer != null); Grid.SetRow(res, 1); stack.Children.Add(res);
        body.Children.Add(stack);
    }

    FrameworkElement Results(bool hasAnswer)
    {
        var list = S.Shown.ToList();
        if (S.Text.Trim().Length == 0) return Hint("Type to search everything on this PC", "↑↓ to choose · Enter to open · Tab to change filter");
        if (list.Count == 0 && !S.Searching && hasAnswer) return new Grid();
        if (list.Count == 0 && !S.Searching)
            return Hint("Nothing found" + (S.Kind is SearchKind.All or SearchKind.System ? "" : $" in {S.Kind}"),
                        S.Kind == SearchKind.System ? "Windows Search only covers indexed folders" : "Try “All”, or “System” to include hidden system files");
        int cols = Prefs.S.TopBar ? 2 : 1;
        var grid = P.Columns(cols, 10); grid.RowSpacing = 1;
        for (int i = 0; i < list.Count; i++)
        {
            if (i % cols == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var row = Row(list[i], i == S.Selected, i);
            Grid.SetRow(row, i / cols); Grid.SetColumn(row, i % cols);
            grid.Children.Add(row);
        }
        var sc = Ui.Scroll(grid);
        // Keep the chosen row in view.
        sc.Loaded += (_, _) => { if (S.Selected > 3) sc.ChangeView(null, (S.Selected / cols - 2) * 36.0, null, true); };
        return sc;
    }

    FrameworkElement Row(SearchResult r, bool selected, int index)
    {
        var g = new Grid { Height = 35, Padding = new Thickness(6, 0, 8, 0), ColumnSpacing = 8, CornerRadius = new CornerRadius(8) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = new Border { Width = 22, Height = 22, Child = P.Center(Ui.Icon(KindIcon[r.Kinds.FirstOrDefault()], 12, C.W(0.6))) };
        FileIcons.Fill(icon, r.Path);
        icon.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(icon);
        var name = Ui.Text(r.Name, 12, FontWeights.SemiBold); name.TextTrimming = TextTrimming.CharacterEllipsis;
        var where = Ui.Text(r.Where, 9, FontWeights.Normal, C.W(0.45)); where.TextTrimming = TextTrimming.CharacterEllipsis;
        var v = Ui.V(0, name, where); v.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(v, 1); g.Children.Add(v);
        var reveal = Ui.SmallIcon(G.Folder, () => { Shell.Reveal(r.Path); M.BeginClose(); }, C.W(0.7), 10);
        reveal.Width = 22; reveal.Height = 22;
        ToolTipService.SetToolTip(reveal, "Show in File Explorer");
        reveal.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        Grid.SetColumn(reveal, 2); g.Children.Add(reveal);
        g.PointerEntered += (_, _) => reveal.Visibility = Visibility.Visible;
        g.PointerExited += (_, _) => reveal.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        Drag.MakeDraggable(g, r.Path);
        return Ui.Tap(g, () => { S.Selected = index; OpenSelected(); }, selected ? C.A(C.Mint, 0.22) : C.Clear, selected ? C.A(C.Mint, 0.22) : C.W(0.07));
    }

    static FrameworkElement Hint(string a, string b)
    {
        var v = Ui.V(4, P.Center(Ui.Text(a, 12, FontWeights.SemiBold, C.W(0.6))), P.Center(Ui.Text(b, 10, FontWeights.Normal, C.W(0.4))));
        return P.Center(v);
    }

    FrameworkElement AnswerCard(Calc.Answer a)
    {
        var g = new Grid { Padding = new Thickness(10, 8, 10, 8), ColumnSpacing = 10, CornerRadius = new CornerRadius(10) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var ic = Ui.Icon(a.Note?.Contains("ECB") == true ? "💱" : "🟰", 18, C.Mint); ic.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(ic);
        var big = Ui.Text(a.Text, 20, FontWeights.SemiBold); big.FontFamily = Ui.Display; big.IsTextSelectionEnabled = true; big.TextTrimming = TextTrimming.CharacterEllipsis;
        var v = Ui.V(0, Ui.Text(a.Detail, 10, FontWeights.Normal, C.W(0.5)), big);
        if (a.Note != null) v.Children.Add(Ui.Text(a.Note, 9, FontWeights.Normal, C.W(0.45)));
        Grid.SetColumn(v, 1); g.Children.Add(v);
        if (a.Copy.Length > 0)
        {
            var hint = Ui.Text("Enter to copy", 9, FontWeights.Normal, C.W(0.4)); hint.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(hint, 2); g.Children.Add(hint);
        }
        return Ui.Tap(g, () => CopyAnswer(a), C.A(C.Mint, 0.1), C.A(C.Mint, 0.16));
    }

    FrameworkElement Emoji(string q)
    {
        var items = EmojiSearch.Find(q, Prefs.S.TopBar ? 72 : 48);
        var g = new Grid { Padding = new Thickness(10), RowSpacing = 6, CornerRadius = new CornerRadius(10), Background = Ui.B(C.A(C.Yellow, 0.07)) };
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var head = new Grid();
        head.Children.Add(Ui.H(6, Ui.Icon("😀", 12), Ui.Text(q.Length == 0 ? "Recent emoji" : $"Emoji for “{q}”", 11, FontWeights.SemiBold)));
        var tip = Ui.Text("Click to copy · Enter copies the first", 9, FontWeights.Normal, C.W(0.4)); tip.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(tip);
        g.Children.Add(head);
        FrameworkElement content;
        if (items.Count == 0)
            content = Ui.Text(q.Length == 0 ? "Emoji you copy will show up here. Try “emoji party”." : "No emoji found. Try another word, like “happy” or “cat”.", 10, FontWeights.Normal, C.W(0.45));
        else
        {
            var wrap = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 44, ItemHeight = 40 };
            int i = 0;
            foreach (var it in items)
            {
                var cell = new Border { Width = 40, Height = 38, CornerRadius = new CornerRadius(9), Child = P.Center(new TextBlock { Text = it.Id, FontSize = 24, FontFamily = Ui.EmojiFont }) };
                if (it.Name.Length > 0) ToolTipService.SetToolTip(cell, System.Globalization.CultureInfo.CurrentCulture.TextInfo.ToTitleCase(it.Name));
                var e = it.Id;
                wrap.Children.Add(Ui.Tap(cell, () => PickEmoji(e), i == 0 ? C.W(0.09) : C.Clear, C.W(0.16), 1.12));
                i++;
            }
            content = Ui.Scroll(wrap);
        }
        Grid.SetRow(content, 1); g.Children.Add(content);
        return g;
    }

    void CopyAnswer(Calc.Answer a)
    {
        if (a.Copy.Length == 0) return;
        ClipboardWatch.CopyText(a.Copy);
        M.BeginClose();
        Ui.Delay(0.35, () => M.Show(new LiveActivity { Key = "calc-copied", Icon = G.Check, Color = C.Mint, Title = "Copied " + a.Copy, Duration = 2 }));
    }

    void PickEmoji(string e)
    {
        EmojiSearch.Used(e);
        ClipboardWatch.CopyText(e);
        M.BeginClose();
        Ui.Delay(0.35, () => M.Show(new LiveActivity { Key = "calc-copied", Icon = e, Color = C.Yellow, Title = "Copied " + e, Duration = 2 }));
    }

    void OpenSelected()
    {
        if (EmojiSearch.Query(S.Text) is string q) { if (EmojiSearch.Find(q).FirstOrDefault() is { } f) PickEmoji(f.Id); return; }
        if (Calc.Of(S.Text) is { } a) { CopyAnswer(a); return; }
        var list = S.Shown.ToList();
        if (S.Selected >= list.Count) return;
        S.Open(list[S.Selected]);
        M.BeginClose();
    }
}
