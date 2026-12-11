using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// NotchBrowse's page in the notch: an address box, history suggestions, and windows tucked away here.
public sealed class BrowsePage : NotchPage
{
    readonly StackPanel root = new() { Spacing = 8 };
    readonly TextBox field = new()
    {
        BorderThickness = new Thickness(0), Background = Ui.B(C.Clear), Foreground = Ui.B(C.White), FontSize = 13,
        VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(0, 4, 0, 4),
    };
    readonly StackPanel below = new() { Spacing = 2 };
    string sig = "";
    public override string Title => "NotchBrowse";
    public override bool WantsKeyboard => true;
    public override Control? FocusTarget => field;

    public override FrameworkElement Build()
    {
        field.PlaceholderText = $"Search {Prefs.S.SearchEngine} or enter website";
        var bar = new Grid { Height = 30, Padding = new Thickness(10, 0, 10, 0), ColumnSpacing = 8, CornerRadius = new CornerRadius(9),
                             Background = Ui.B(C.W(0.1)), BorderBrush = Ui.B(C.A(C.Cyan, 0.35)), BorderThickness = new Thickness(1) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var ic = Ui.Icon(G.Search, 12, C.Cyan); ic.VerticalAlignment = VerticalAlignment.Center;
        bar.Children.Add(ic);
        Grid.SetColumn(field, 1); bar.Children.Add(field);
        field.TextChanged += (_, _) => Update();
        field.KeyDown += (_, e) =>
        {
            if (e.Key == Windows.System.VirtualKey.Enter && Browser.Target(field.Text) is Uri u) { Launch(u); e.Handled = true; }
            if (e.Key == Windows.System.VirtualKey.Escape) M.BeginClose();
        };
        root.Children.Add(Ui.PopIn(bar, 0));
        root.Children.Add(below);
        Update();
        return root;
    }

    void Launch(Uri u)
    {
        M.HoldClosed = true;
        M.BeginClose();
        if (Prefs.S.BrowseInDefault && u.Scheme is "http" or "https") Shell.Open(u.ToString());
        else Browser.Shared.OpenWindow(u);
    }

    public override void Update()
    {
        var b = Browser.Shared;
        var sugg = b.Suggestions(field.Text);
        var s = field.Text + "|" + string.Join(",", sugg.Select(h => h["u"])) + "|" + string.Join(",", b.Windows.Select(w => w.GetHashCode() + "" + w.Shelved + w.Tabs.Count + w.Current?.Title));
        if (s == sig) return;
        sig = s;
        below.Children.Clear();
        if (sugg.Count > 0)
        {
            int i = 0;
            foreach (var h in sugg)
            {
                var url = h["u"]; var title = h.GetValueOrDefault("t", "");
                var host = Uri.TryCreate(url, UriKind.Absolute, out var uu) ? uu.Host : "";
                var t = Ui.Text(title.Length == 0 ? url : title, 11, FontWeights.Medium); t.TextTrimming = TextTrimming.CharacterEllipsis; t.MaxWidth = 340;
                var row = Ui.H(8, Ui.Icon(G.History, 10, C.W(0.5)), t, Ui.Text(host, 10, FontWeights.Normal, C.W(0.4)));
                var bd = new Border { Height = 22, Padding = new Thickness(8, 0, 8, 0), CornerRadius = new CornerRadius(6), Child = row };
                row.VerticalAlignment = VerticalAlignment.Center;
                below.Children.Add(Ui.PopIn(Ui.Tap(bd, () => { if (uu != null) Launch(uu); }, C.Clear, C.W(0.1)), i++, 0.03));
            }
            return;
        }
        if (b.Windows.Count == 0)
        {
            below.Children.Add(Ui.PopIn(Ui.Text("Type a website or a search and press Enter. Windows you minimise come back here.", 10, FontWeights.Normal, C.W(0.45), wrap: true), 1));
            return;
        }
        var cards = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        int n = 1;
        foreach (var w in b.Windows)
        {
            var t = w.Current;
            var pic = new Grid { Width = 92, Height = 50, CornerRadius = new CornerRadius(7), Background = Ui.B(C.W(0.06)) };
            if (t?.Snapshot != null) pic.Children.Add(new Image { Source = t.Snapshot, Stretch = Stretch.UniformToFill });
            else pic.Children.Add(P.Center(Ui.Icon(G.Globe, 16, C.W(0.3))));
            if (w.Tabs.Count > 1)
            {
                var badge = new Border { Background = Ui.B(C.A(C.Black, 0.7)), CornerRadius = new CornerRadius(5), Padding = new Thickness(4, 1, 4, 1), Margin = new Thickness(3),
                                         HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Child = Ui.Text(w.Tabs.Count + " tabs", 8, FontWeights.Bold) };
                pic.Children.Add(badge);
            }
            var title = Ui.Text(t?.Title ?? "New tab", 9, FontWeights.Medium, C.W(0.8)); title.TextTrimming = TextTrimming.CharacterEllipsis; title.Width = 92;
            var card = Ui.V(3, pic, title);
            var ww = w;
            cards.Children.Add(Ui.PopIn(Ui.Tap(card, () => { M.BeginClose(); ww.BringBack(); }, grow: 1.05), n++));
        }
        below.Children.Add(new ScrollViewer { Content = cards, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled });
    }
}
