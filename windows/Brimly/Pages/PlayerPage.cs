using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// Notch Player: the library, a video screen with size buttons, or an album-art screen for music.
public sealed class PlayerPage : NotchPage
{
    readonly Grid root = new();
    readonly Grid body = new();
    readonly MediaPlayerElement video = new() { AreTransportControlsEnabled = false, Stretch = Stretch.Uniform };
    SeekBar? seek;
    Microsoft.UI.Dispatching.DispatcherQueueTimer? tick;
    string sig = "";
    NotchPlayer Np => NotchPlayer.Shared;
    public override bool FullBleed => true;
    public override string Title => NotchPlayer.Name;

    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(NotchModel.BarHeight) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(body, 1); root.Children.Add(body);
        video.SetMediaPlayer(Np.Player);
        Np.Changed += Rebuild;
        tick = Ui.Every(0.5, () => { if (Np.Current != null) seek?.Set(Np.Position, Np.Current.Duration); });
        Rebuild();
        return root;
    }

    public override void Closed() { Np.Changed -= Rebuild; tick?.Stop(); }

    public override void Update() => Rebuild();

    void Rebuild()
    {
        var s = $"{Np.Current?.Id}|{Np.ShowLibrary}|{Np.Playing}|{Np.Scale}|{Np.Library.Count}|{Np.Message}|{Np.Artwork != null}|{Np.Thumbs.Count}";
        if (s == sig) return;
        sig = s;
        // The top strip: back to Media, library and stop.
        foreach (var old in root.Children.Where(c => Grid.GetRow((FrameworkElement)c) == 0).ToList()) root.Children.Remove(old);
        var strip = new Grid { Padding = new Thickness(16, 0, 16, 0) };
        var back = Ui.H(3, Ui.Icon(G.Back, 10, C.W(0.75)), Ui.Text(NotchPlayer.Name, 12, FontWeights.SemiBold, C.W(0.75)));
        back.VerticalAlignment = VerticalAlignment.Center;
        strip.Children.Add(Ui.Tap(back, () => M.Open(Page.Media)));
        if (Np.Current != null)
        {
            var right = Ui.H(8, StripButton(Np.ShowLibrary ? G.Play : G.Library, Np.ShowLibrary ? "Now playing" : "Library", () => { Np.ShowLibrary = !Np.ShowLibrary; M.Notify(); Rebuild(); }),
                                StripButton(G.Stop, "Stop", Np.Stop));
            right.HorizontalAlignment = HorizontalAlignment.Right; right.VerticalAlignment = VerticalAlignment.Center;
            strip.Children.Add(right);
        }
        root.Children.Add(strip);

        body.Children.Clear();
        if (video.Parent is Panel vp) vp.Children.Remove(video);
        FrameworkElement content = Np.Current == null || Np.ShowLibrary ? Library() : Np.HasVideo ? VideoScreen() : AudioScreen();
        body.Children.Add(content);
        content.Opacity = 0; Ui.Fade(content, 1, 0.2);
    }

    static FrameworkElement StripButton(string glyph, string tip, Action a)
    {
        var b = new Border { Width = 22, Height = 20, CornerRadius = new CornerRadius(10), Child = P.Center(Ui.Icon(glyph, 9, C.W(0.75))) };
        return Ui.Tap(b, a, C.W(0.12), C.W(0.2), tooltip: tip);
    }

    FrameworkElement VideoScreen()
    {
        var size = Np.VideoSize();
        var screen = new Grid { Width = size.Width, Height = size.Height, CornerRadius = new CornerRadius(14), Background = Ui.B(C.Black) };
        screen.Children.Add(video);
        Ui.Tap(screen, Np.Toggle);
        var v = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
        v.Children.Add(screen);
        var c = Controls(true); c.Width = Math.Max(size.Width, 360); c.Height = 52;
        v.Children.Add(c);
        return v;
    }

    FrameworkElement AudioScreen()
    {
        var g = new Grid { ColumnSpacing = 16, Padding = new Thickness(24, 0, 24, 0), VerticalAlignment = VerticalAlignment.Center };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var art = new Border { Width = 112, Height = 112, CornerRadius = new CornerRadius(16), Background = Ui.B(C.W(0.1)) };
        art.Child = Np.Artwork != null ? new Image { Source = Np.Artwork, Stretch = Stretch.UniformToFill } : P.Center(Ui.Icon(G.Music, 34, C.W(0.4)));
        g.Children.Add(art);
        var v = Ui.V(4, Ui.Text(Np.Current?.Name ?? "", 15, FontWeights.Bold), Ui.Text(NotchPlayer.Name, 12, FontWeights.Normal, C.W(0.55)), Controls(false));
        var vol = new Slider { Minimum = 0, Maximum = 100, Value = Np.Volume, Width = 180 };
        vol.ValueChanged += (_, e) => Np.Volume = e.NewValue;
        v.Children.Add(Ui.H(6, Ui.Icon(G.Volume, 9, C.W(0.5)), vol));
        Grid.SetColumn(v, 1); g.Children.Add(v);
        return g;
    }

    StackPanel Controls(bool sizeButtons)
    {
        var v = new StackPanel { Spacing = 4, Padding = new Thickness(sizeButtons ? 4 : 0, 6, sizeButtons ? 4 : 0, 0) };
        seek = new SeekBar(f => Np.Seek(f * (Np.Current?.Duration ?? 0)), true);
        seek.Set(Np.Position, Np.Current?.Duration ?? 0);
        v.Children.Add(seek);
        var row = new Grid();
        var mid = Ui.H(14, Btn(G.Previous, 13, Np.Previous), PlayBtn(), Btn(G.Next, 13, () => Np.Next()));
        mid.HorizontalAlignment = HorizontalAlignment.Center;
        row.Children.Add(mid);
        if (sizeButtons)
        {
            var minus = Btn(G.Shrink, 12, () => Np.Resize(-1)); minus.HorizontalAlignment = HorizontalAlignment.Left; minus.Opacity = Np.CanShrink ? 1 : 0.3;
            var plus = Btn(G.Expand, 12, () => Np.Resize(1)); plus.HorizontalAlignment = HorizontalAlignment.Right; plus.Opacity = Np.CanGrow ? 1 : 0.3;
            ToolTipService.SetToolTip(minus, "Smaller"); ToolTipService.SetToolTip(plus, "Bigger");
            row.Children.Add(minus); row.Children.Add(plus);
        }
        v.Children.Add(row);
        return v;
    }

    static FrameworkElement Btn(string glyph, double size, Action a)
    {
        var b = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Child = P.Center(Ui.Icon(glyph, size, C.White)) };
        return Ui.Tap(b, a, C.Clear, C.W(0.12), 1.1);
    }

    FrameworkElement PlayBtn()
    {
        var b = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(17), Child = P.Center(Ui.Icon(Np.Playing ? G.Pause : G.Play, 16, C.Black)) };
        return Ui.Tap(b, Np.Toggle, C.White, C.W(0.85), 1.08);
    }

    FrameworkElement Library()
    {
        var g = new Grid { RowSpacing = 8, Padding = new Thickness(16, 0, 16, 12) };
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var head = new Grid();
        head.Children.Add(Ui.Text("Your videos and music", 12, FontWeights.SemiBold, C.W(0.8)));
        var add = Ui.Pill("Add files…", G.Add, C.W(0.14), Np.ChooseFiles, null, 11);
        add.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(add);
        g.Children.Add(head);
        FrameworkElement list;
        if (Np.Library.Count == 0)
            list = P.Empty(G.Film, "Add videos or music to play them in the notch", "MP4, MOV, MKV, MP3, M4A, WAV, FLAC and anything else Windows can play");
        else
        {
            var col = new StackPanel { Spacing = 2 };
            if (Np.Message != null) col.Children.Add(Ui.Text(Np.Message, 10, FontWeights.Normal, C.Orange, 2, true));
            foreach (var it in Np.Library)
            {
                var row = new Grid { Height = 38, Padding = new Thickness(6, 0, 6, 0), ColumnSpacing = 10, CornerRadius = new CornerRadius(8) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(52) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var th = new Border { Width = 52, Height = 30, CornerRadius = new CornerRadius(6), Background = Ui.B(C.W(0.08)) };
                th.Child = Np.Thumbs.TryGetValue(it.Id, out var img) ? new Image { Source = img, Stretch = Stretch.UniformToFill } : P.Center(Ui.Icon(it.Video ? G.Film : G.Music, 12, C.W(0.5)));
                row.Children.Add(th);
                bool now = Np.Current?.Id == it.Id;
                var name = Ui.Text(it.Name, 12, FontWeights.SemiBold, now ? C.Mint : C.White); name.TextTrimming = TextTrimming.CharacterEllipsis;
                var v = Ui.V(0, name, Ui.Text(Ui.Clock(it.Duration), 9, FontWeights.Normal, C.W(0.45))); v.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(v, 1); row.Children.Add(v);
                var item = it;
                var del = Ui.SmallIcon(G.Delete, () => Np.Remove(item), C.W(0.6), 10);
                ToolTipService.SetToolTip(del, "Remove from Notch Player");
                Grid.SetColumn(del, 2); row.Children.Add(del);
                col.Children.Add(Ui.Tap(row, () => Np.Play(item), now ? C.A(C.Mint, 0.12) : C.Clear, C.W(0.08)));
            }
            list = Ui.Scroll(col);
        }
        Grid.SetRow(list, 1); g.Children.Add(list);
        return g;
    }
}
