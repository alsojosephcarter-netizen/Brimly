using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Brimly.Notch;

/// Top Bar style: Brimly becomes a bar across the whole top of the screen. Shortcuts sit in the bar;
/// pages and banners open by the bar growing down (TopBar.swift). Windows has no menu bar to cover,
/// so Brimly reserves the strip like the taskbar does: maximised windows sit just below it.
public sealed class TopBarRow
{
    public readonly Grid Root = new() { VerticalAlignment = VerticalAlignment.Top, Padding = new Thickness(12, 0, 12, 0) };
    readonly NotchModel m;
    readonly StackPanel left = Ui.H(4), right = Ui.H(4);
    readonly TextBlock clock = Ui.Text("", 12);
    readonly Grid middle = new() { HorizontalAlignment = HorizontalAlignment.Center };
    string sig = "";
    CollapsedView? live;
    string liveSig = "";

    public TopBarRow(NotchModel model)
    {
        m = model;
        left.Height = right.Height = NotchModel.BarHeight;
        left.VerticalAlignment = right.VerticalAlignment = middle.VerticalAlignment = VerticalAlignment.Top;
        Root.Children.Add(left);
        right.HorizontalAlignment = HorizontalAlignment.Right;
        Root.Children.Add(right);
        Root.Children.Add(middle);
        Ui.Every(1, () => clock.Text = DateTime.Now.ToString("ddd d MMM  t"));
        clock.Text = DateTime.Now.ToString("ddd d MMM  t");
    }

    /// How far the bar has grown down below its normal height.
    public static double DrawerHeight(NotchModel m)
    {
        if (m.Expanded && !m.Closing && m.Page != Page.Home) return PageHeight(m);
        if (m.Expanded) return 0;
        if (m.Activity is LiveActivity a && a.Style == LiveActivity.Kind.Banner) return NotchModel.BarHeight + 70;
        return 0;
    }

    /// Pages are wide and short in Top Bar.
    public static double PageHeight(NotchModel m) => m.Page switch
    {
        Page.Mirror or Page.Player => m.ExpandedSize.Height - NotchModel.BarHeight,
        Page.Media => 150, Page.Clipboard => 180, Page.System => 160, Page.Timer => 130, Page.Apps => 130,
        Page.Weather => 150, Page.Volume => 200, Page.Search => 330, Page.Notes => 280,
        Page.Claude => Prefs.S.AiTool == AITool.Wisp ? 340 : 270, Page.Colors => 160, Page.Speed => 140,
        Page.Browse => 190, Page.Nearby => 260, _ => Math.Max(170, m.ExpandedSize.Height - NotchModel.BarHeight),
    };

    public static (string icon, Windows.UI.Color color, string blurb) Look(Page p) => p switch
    {
        Page.Media => (G.Play, C.Pink, "What's playing, from any app"),
        Page.Clipboard => (G.Clipboard, C.Orange, "Click to copy, drag out to use"),
        Page.System => (G.Cpu, C.Green, "How your PC is doing"),
        Page.Timer => (G.Timer, C.Yellow, "Timer, stopwatch and focus"),
        Page.Apps => (G.Apps, C.Purple, "Your apps, one click away"),
        Page.Weather => (G.Cloud, C.Blue, "Today and the next few days"),
        Page.Volume => (G.Sliders, C.Indigo, "Sound for each app"),
        Page.Nearby => (G.Radio, C.Teal, "Chat with PCs and Macs nearby"),
        Page.Browse => (G.Globe, C.Cyan, "Your NotchBrowse windows"),
        Page.Rewind => (G.History, C.Teal, "Get back anything from today"),
        Page.Search => (G.Search, C.Mint, "Everything on this PC"),
        Page.Claude => (Services.AiLook.Icon(Prefs.S.AiTool), Services.AiLook.Color(Prefs.S.AiTool), Prefs.S.AiTool == AITool.Wisp ? "Chat, on this PC" : "Your AI agents"),
        Page.Notes => (G.Note, C.Yellow, "Saved as you type"),
        Page.Colors => (G.Eyedropper, C.Pink, "Pick any colour on screen"),
        Page.Speed => (G.Speed, C.Green, "Your internet speed"),
        _ => (G.Star, C.White, ""),
    };

    FrameworkElement Item(string icon, Windows.UI.Color color, string label, Action action)
    {
        var g = new Grid { Width = 30, Height = 26, CornerRadius = new CornerRadius(8) };
        var i = Ui.Icon(icon, 13, color); i.HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(i);
        return Ui.Tap(g, action, C.Clear, C.W(0.14), 1.06, label);
    }

    void Open(Page p) { m.NavForward = true; m.Expanded = true; m.Open(p); m.RequestOpen(); }

    public void Update()
    {
        var p = Prefs.S;
        string s = string.Join(",", m.HomeTiles) + $"|{p.IsOn(Feature.Clipboard)}{p.IsOn(Feature.Timer)}{p.IsOn(Feature.Apps)}{p.IsOn(Feature.Browse)}{p.IsOn(Feature.Search)}{p.ShowAIButton}{p.AiTool}{p.IsOn(Feature.MicMute)}{m.MicMuted}{m.HasBattery}{m.Battery}";
        if (s != sig)
        {
            sig = s;
            left.Children.Clear();
            foreach (var t in m.HomeTiles)
            {
                left.Children.Add(t switch
                {
                    NotchModel.Tile.Mirror => Item(G.Camera, C.Cyan, "Mirror", () => Open(Page.Mirror)),
                    NotchModel.Tile.Media => Item(G.Play, C.Pink, "Media", () => Open(Page.Media)),
                    NotchModel.Tile.System => Item(G.Cpu, C.Green, "System", () => Open(Page.System)),
                    NotchModel.Tile.Weather => Item(G.Cloud, C.Blue, "Weather", () => Open(Page.Weather)),
                    NotchModel.Tile.Volume => Item(G.Sliders, C.Indigo, "Volume", () => Open(Page.Volume)),
                    NotchModel.Tile.Settings => Item(G.Settings, C.Gray, "Settings", () => m.OpenSettings()),
                    NotchModel.Tile.Rewind => Item(G.History, C.Teal, "Rewind", () => Open(Page.Rewind)),
                    NotchModel.Tile.Notes => Item(G.Note, C.Yellow, "Notes", () => Open(Page.Notes)),
                    NotchModel.Tile.Colors => Item(G.Eyedropper, C.Pink, "Colour Picker", () => Open(Page.Colors)),
                    NotchModel.Tile.Speed => Item(G.Speed, C.Green, "Speed Test", () => Open(Page.Speed)),
                    NotchModel.Tile.Captions => Item(G.Captions, C.Yellow, "Live captions", Services.Captions.Open),
                    _ => Item("🐾", C.Mint, Prefs.S.NotchPet ? "Put the pet away" : "Let the pet out", () => { Prefs.S.NotchPet = !Prefs.S.NotchPet; Prefs.Save(); }),
                });
            }
            right.Children.Clear();
            if (p.IsOn(Feature.Clipboard)) right.Children.Add(Item(G.Clipboard, C.Orange, "Clipboard", () => Open(Page.Clipboard)));
            if (p.IsOn(Feature.Timer)) right.Children.Add(Item(G.Timer, C.Yellow, "Timer", () => Open(Page.Timer)));
            if (p.IsOn(Feature.Apps)) right.Children.Add(Item(G.Apps, C.Purple, "Pinned Apps", () => Open(Page.Apps)));
            if (p.IsOn(Feature.Browse)) right.Children.Add(Item(G.Globe, C.Cyan, "NotchBrowse", () => Open(Page.Browse)));
            if (p.IsOn(Feature.Search)) right.Children.Add(Item(G.Search, C.Mint, "Search this PC", () => { Services.NotchSearch.Shared.Clear(); Open(Page.Search); }));
            if (p.ShowAIButton) right.Children.Add(Item(Services.AiLook.Icon(p.AiTool), Services.AiLook.Color(p.AiTool), Names.Of(p.AiTool), () => Open(Page.Claude)));
            if (p.IsOn(Feature.MicMute)) right.Children.Add(Item(m.MicMuted ? G.MicOff : G.Mic, m.MicMuted ? C.Red : C.W(0.85), m.MicMuted ? "Unmute microphone" : "Mute microphone for every app", () => Services.MicMute.Shared.Toggle()));
            right.Children.Add(new Border { Width = 8 });
            right.Children.Add(clock);
            if (m.HasBattery) { right.Children.Add(new Border { Width = 6 }); right.Children.Add(Pages.InfoPanel.BatteryIcon(m.Battery, m.Charging || m.OnPower)); }
        }
        // What's live plays in the middle of the bar (a pill), or the status row.
        var ls = CollapsedView.Signature(m);
        if (ls != liveSig && !m.Expanded)
        {
            liveSig = ls;
            live?.Dispose();
            middle.Children.Clear();
            live = new CollapsedView(m);
            live.Root.Width = 420;
            middle.Children.Add(live.Root);
        }
        else live?.Update();
        if (m.Expanded) { middle.Children.Clear(); liveSig = ""; live?.Dispose(); live = null; }
    }
}
