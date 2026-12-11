using System.Numerics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;

namespace Brimly.Pages;

/// The home page: tiles three at a time, page dots above them (click or swipe to flip).
public sealed class HomePage : NotchPage
{
    readonly StackPanel dots = new() { Orientation = Orientation.Horizontal, Spacing = 5, Height = 5, Margin = new Thickness(4, 0, 0, 0) };
    readonly Grid viewport = new();
    readonly StackPanel strip = new() { Orientation = Orientation.Horizontal };
    Spring? slide;
    string sig = "";
    int shownPage;

    public override FrameworkElement Build()
    {
        var g = new Grid { RowSpacing = 8 };
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        g.Children.Add(dots);
        viewport.Clip = new Microsoft.UI.Xaml.Media.RectangleGeometry();
        viewport.SizeChanged += (_, e) =>
        {
            ((Microsoft.UI.Xaml.Media.RectangleGeometry)viewport.Clip).Rect = new Windows.Foundation.Rect(-4, -8, e.NewSize.Width + 8, e.NewSize.Height + 16);
            BuildTiles(force: true);
        };
        viewport.Children.Add(strip);
        Grid.SetRow(viewport, 1);
        g.Children.Add(viewport);
        slide = new Spring(0, v => strip.Translation = new Vector3((float)v, 0, 0));
        shownPage = M.HomePage;
        return g;
    }

    public override void Update() => BuildTiles(force: false);

    void BuildTiles(bool force)
    {
        double w = viewport.ActualWidth, h = viewport.ActualHeight;
        if (w <= 0) return;
        var tiles = M.HomeTiles;
        int pages = M.HomePageCount, page = Math.Min(M.HomePage, pages - 1);
        string s = string.Join(",", tiles) + $"|{w}|{h}|{M.MicMuted}|{Prefs.S.NotchPet}";
        if (s != sig || force)
        {
            sig = s;
            strip.Children.Clear();
            for (int p = 0; p < pages; p++)
            {
                var row = new Grid { Width = w, Height = h, ColumnSpacing = 10 };
                for (int c = 0; c < 3; c++) row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                int i = 0;
                foreach (var t in tiles.Skip(p * 3).Take(3))
                {
                    var tile = Tile(t, i);
                    Grid.SetColumn(tile, i++);
                    row.Children.Add(tile);
                }
                strip.Children.Add(row);
            }
            dots.Children.Clear();
            for (int i = 0; i < pages; i++)
            {
                int k = i;
                var d = new Rectangle { Height = 5, RadiusX = 2.5, RadiusY = 2.5 };
                dots.Children.Add(Ui.Tap(new Grid { Children = { d } }, () => M.SetHomePage(k)));
            }
            slide?.Set(-page * w);
            shownPage = page;
        }
        for (int i = 0; i < dots.Children.Count; i++)
            if (dots.Children[i] is Grid dg && dg.Children[0] is Rectangle r)
            {
                r.Width = i == page ? 14 : 5;
                r.Fill = Ui.B(C.W(i == page ? 0.85 : 0.25));
            }
        if (page != shownPage) { shownPage = page; slide?.To(-page * w, 0.42, 0.82); }
    }

    FrameworkElement Tile(NotchModel.Tile t, int index)
    {
        var (icon, label, color, action) = t switch
        {
            NotchModel.Tile.Mirror => (G.Camera, "Mirror", C.Cyan, (Action)(() => M.Open(Page.Mirror))),
            NotchModel.Tile.Media => (G.Play, "Media", C.Pink, () => M.Open(Page.Media)),
            NotchModel.Tile.System => (G.Cpu, "System", C.Green, () => M.Open(Page.System)),
            NotchModel.Tile.Weather => (G.Cloud, "Weather", C.Blue, () => M.Open(Page.Weather)),
            NotchModel.Tile.Volume => (G.Sliders, "Volume", C.Indigo, () => M.Open(Page.Volume)),
            NotchModel.Tile.Settings => (G.Settings, "Settings", C.Gray, () => M.OpenSettings()),
            NotchModel.Tile.Rewind => (G.History, "Rewind", C.Teal, () => M.Open(Page.Rewind)),
            NotchModel.Tile.Notes => (G.Note, "Notes", C.Yellow, () => M.Open(Page.Notes)),
            NotchModel.Tile.Colors => (G.Eyedropper, "Colours", C.Pink, () => M.Open(Page.Colors)),
            NotchModel.Tile.Speed => (G.Speed, "Speed Test", C.Green, () => M.Open(Page.Speed)),
            NotchModel.Tile.Captions => (G.Captions, "Captions", C.Yellow, () => Services.Captions.Open()),
            NotchModel.Tile.Pet => ("🐾", Prefs.S.NotchPet ? "Pet Out" : "Pet", C.Mint, () => { Prefs.S.NotchPet = !Prefs.S.NotchPet; Prefs.Save(); }),
            _ => (G.Star, t.ToString(), C.White, () => { }),
        };
        var v = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        var circle = Ui.CircleIcon(icon, color, 38, 16);
        circle.HorizontalAlignment = HorizontalAlignment.Center;
        v.Children.Add(circle);
        var text = Ui.Text(label, 11); text.HorizontalAlignment = HorizontalAlignment.Center;
        v.Children.Add(text);
        var g = new Grid { CornerRadius = new CornerRadius(14) };
        g.Children.Add(v);
        // A little bounce on the icon when the pointer arrives (symbolEffect(.bounce)).
        g.PointerEntered += (_, _) =>
        {
            circle.CenterPoint = new Vector3(19, 19, 0);
            var s = new Spring(1.18, k => circle.Scale = new Vector3((float)k, (float)k, 1));
            s.To(1, 0.3, 0.45);
        };
        return Ui.PopIn(Ui.Tap(g, action, C.W(0.06), C.W(0.12), 1.04), index, 0.12);
    }
}

/// Shown for anything this build can't open (should never appear once all phases are in).
public sealed class MissingPage : NotchPage
{
    readonly string title;
    public MissingPage(string t) => title = t;
    public override string Title => title;
    public override FrameworkElement Build() =>
        Ui.Text("This page isn't in this test build yet.", 12, FontWeights.Normal, C.W(0.6), wrap: true);
}
