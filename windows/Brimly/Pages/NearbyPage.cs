using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// Notch to Notch: the group chat with everyone running Brimly on the same network (NearbyPage).
public sealed class NearbyPage : NotchPage
{
    readonly Grid root = new() { RowSpacing = 6 };
    readonly TextBox draft = new()
    {
        PlaceholderText = "Message everyone…", BorderThickness = new Thickness(0), Background = Ui.B(C.W(0.1)), CornerRadius = new CornerRadius(14),
        Foreground = Ui.B(C.White), FontSize = 12, MaxLength = Nearby.MaxText, Padding = new Thickness(10, 5, 10, 5),
    };
    string sig = "";
    public override string Title => "Notch to Notch";
    public override bool WantsKeyboard => Nearby.Shared.Peers.Count > 0;
    public override Control? FocusTarget => draft;

    public override FrameworkElement Build()
    {
        draft.KeyDown += (_, e) =>
        {
            if (e.Key == Windows.System.VirtualKey.Enter) { Nearby.Shared.SendToGroup(draft.Text); draft.Text = ""; e.Handled = true; }
            if (e.Key == Windows.System.VirtualKey.Escape) M.BeginClose();
        };
        Update();
        return root;
    }

    public override void Update()
    {
        var n = Nearby.Shared;
        var s = string.Join(",", n.Peers.Select(p => p.Id)) + "|" + n.Group.Count;
        if (s == sig) return;
        sig = s;
        root.Children.Clear(); root.RowDefinitions.Clear();
        if (n.Peers.Count == 0)
        {
            root.Children.Add(P.Empty(G.Radio, "Looking for other computers running Brimly…", "Everyone running Brimly on the same network joins one group chat, Macs included."));
            return;
        }
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var head = new Grid();
        var names = Ui.Text(string.Join(", ", new[] { "You" }.Concat(n.Peers.Select(p => p.Name))), 9, FontWeights.Normal, C.W(0.5)); names.TextTrimming = TextTrimming.CharacterEllipsis;
        head.Children.Add(Ui.H(8, Ui.Icon(G.Chat, 11, C.Cyan), Ui.V(0, Ui.Text($"Network group · {n.Peers.Count + 1} here", 12, FontWeights.SemiBold), names)));
        var emo = Ui.H(4); emo.HorizontalAlignment = HorizontalAlignment.Right;
        foreach (var e in Nearby.Emoji)
        {
            var b = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Child = P.Center(new TextBlock { Text = e, FontSize = 14, FontFamily = Ui.EmojiFont }) };
            var ee = e;
            emo.Children.Add(Ui.Tap(b, () => n.SendToGroup(ee), C.W(0.08), C.W(0.16), 1.15));
        }
        head.Children.Add(emo);
        root.Children.Add(head);
        var col = new StackPanel { Spacing = 4 };
        if (n.Group.Count == 0) col.Children.Add(P.Center(Ui.Text("Say hi to everyone on this network 👋", 10, FontWeights.Normal, C.W(0.4))));
        foreach (var l in n.Group)
        {
            var bubble = new Border { CornerRadius = new CornerRadius(11), Padding = new Thickness(9, 4, 9, 4), MaxWidth = 380,
                                      Background = Ui.B(l.Mine ? C.A(C.Cyan, 0.35) : C.W(0.1)), Child = Ui.Text(l.Text, 11, FontWeights.Normal, null, 3, true) };
            var v = Ui.V(1);
            if (!l.Mine) v.Children.Add(Ui.Text(l.Name, 8, FontWeights.SemiBold, C.A(C.Cyan, 0.8)));
            v.Children.Add(bubble);
            v.HorizontalAlignment = l.Mine ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            col.Children.Add(v);
        }
        var sc = Ui.Scroll(col);
        sc.Loaded += (_, _) => sc.ChangeView(null, sc.ScrollableHeight, null, true);
        Grid.SetRow(sc, 1); root.Children.Add(sc);
        if (draft.Parent is Panel old) old.Children.Remove(draft);
        Grid.SetRow(draft, 2); root.Children.Add(draft);
    }
}
