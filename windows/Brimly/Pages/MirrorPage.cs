using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Brimly.Notch;
using Brimly.Services;

namespace Brimly.Pages;

/// The Mirror: your camera, shown mirrored, with photo and video buttons (MirrorView + CaptureBar).
public sealed class MirrorPage : NotchPage
{
    const double VideoW = 300, VideoH = 225, Border_ = 14;
    readonly Grid root = new();
    readonly Grid video = new() { Width = VideoW, Height = VideoH, CornerRadius = new CornerRadius(16), Background = Ui.B(Windows.UI.Color.FromArgb(255, 20, 20, 20)) };
    readonly Image frame = new() { Stretch = Stretch.UniformToFill, RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5), RenderTransform = new ScaleTransform { ScaleX = -1 } };
    readonly Border redEdge = new() { CornerRadius = new CornerRadius(16), BorderBrush = Ui.B(C.Red), BorderThickness = new Thickness(2.5), Opacity = 0, IsHitTestVisible = false };
    readonly Border flash = new() { Background = Ui.B(C.White), Opacity = 0, IsHitTestVisible = false };
    readonly Grid status = new();
    readonly Grid bar = new() { Width = VideoW, Height = 52 };
    Microsoft.UI.Dispatching.DispatcherQueueTimer? tick;
    Camera Cam => Camera.Shared;

    public override bool FullBleed => true;
    public override string Title => "Mirror";

    public override FrameworkElement Build()
    {
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(NotchModel.BarHeight) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var close = Ui.SmallIcon(G.Close, () => M.Open(Page.Home), C.W(0.7), 9);
        close.Width = 20; close.Height = 20; close.HorizontalAlignment = HorizontalAlignment.Right; close.Margin = new Thickness(0, 0, Border_, 0);
        root.Children.Add(close);
        video.Children.Add(frame); video.Children.Add(status); video.Children.Add(flash); video.Children.Add(redEdge);
        video.HorizontalAlignment = HorizontalAlignment.Center;
        Grid.SetRow(video, 1); root.Children.Add(video);
        bar.HorizontalAlignment = HorizontalAlignment.Center;
        Grid.SetRow(bar, 2); root.Children.Add(bar);
        Cam.Changed += Refresh;
        Cam.Frame += Show;
        Cam.Start();
        Refresh();
        tick = Ui.Every(0.5, BuildBar);
        return root;
    }

    public override void Closed()
    {
        Cam.Changed -= Refresh; Cam.Frame -= Show;
        tick?.Stop();
    }

    void Show(SoftwareBitmapSource s) => frame.Source = s;

    void Refresh()
    {
        status.Children.Clear();
        redEdge.Opacity = Cam.Recording ? 0.9 : 0;
        if (Cam.Denied)
        {
            var v = Ui.V(8, P.Center(Ui.Icon(G.Camera, 22, C.White)), P.Center(Ui.Text("Camera access is off", 12, FontWeights.SemiBold)),
                         P.Center(Ui.Pill("Open privacy settings", null, C.W(0.15), () => { Shell.Open("ms-settings:privacy-webcam"); M.BeginClose(); })));
            status.Children.Add(P.Center(v));
        }
        else if (Cam.Problem != null) status.Children.Add(P.Empty(G.Camera, Cam.Problem, "Is another app using the camera?"));
        else if (!Cam.Ready) status.Children.Add(P.Center(new ProgressRing { Width = 18, Height = 18, IsActive = true, Foreground = Ui.B(C.White) }));
        BuildBar();
    }

    void BuildBar()
    {
        bar.Children.Clear();
        bar.ColumnDefinitions.Clear();
        foreach (var w in new[] { new GridLength(34), new GridLength(1, GridUnitType.Star), GridLength.Auto, new GridLength(22), GridLength.Auto, new GridLength(1, GridUnitType.Star), new GridLength(56) })
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
        if (Cam.LastSaved is string last)
        {
            var thumb = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(8), Background = Ui.B(C.W(0.15)), VerticalAlignment = VerticalAlignment.Center };
            if (last.EndsWith(".jpg")) thumb.Child = new Image { Source = new BitmapImage(new Uri(last)) { DecodePixelWidth = 68 }, Stretch = Stretch.UniformToFill };
            else thumb.Child = P.Center(Ui.Icon(G.Film, 14, C.White));
            ToolTipService.SetToolTip(thumb, "Show in File Explorer");
            bar.Children.Add(Ui.Tap(thumb, () => { Shell.Reveal(last); M.BeginClose(); }));
        }
        // Photo
        var photo = new Grid { Width = 40, Height = 40 };
        photo.Children.Add(new Ellipse { Stroke = Ui.B(C.White), StrokeThickness = 2.5 });
        photo.Children.Add(new Ellipse { Fill = Ui.B(C.White), Margin = new Thickness(5) });
        photo.Opacity = Cam.Recording || !Cam.Ready ? 0.3 : 1;
        ToolTipService.SetToolTip(photo, "Take photo");
        Ui.Tap(photo, () =>
        {
            if (Cam.Recording || !Cam.Ready) return;
            Cam.TakePhoto();
            flash.Opacity = 0.9; Ui.Fade(flash, 0, 0.35);
        }, grow: 1.08);
        Grid.SetColumn(photo, 2); bar.Children.Add(photo);
        // Video
        var vid = new Grid { Width = 40, Height = 40 };
        vid.Children.Add(new Ellipse { Stroke = Ui.B(C.White), StrokeThickness = 2.5 });
        double d = Cam.Recording ? 16 : 26;
        vid.Children.Add(new Rectangle { Width = d, Height = d, RadiusX = Cam.Recording ? 4 : 13, RadiusY = Cam.Recording ? 4 : 13, Fill = Ui.B(C.Red) });
        vid.Opacity = Cam.Ready ? 1 : 0.3;
        ToolTipService.SetToolTip(vid, Cam.Recording ? "Stop recording" : "Record video");
        Ui.Tap(vid, () => { if (Cam.Ready) Cam.ToggleRecording(); }, grow: 1.08);
        Grid.SetColumn(vid, 4); bar.Children.Add(vid);
        if (Cam.RecordStart is DateTime s)
        {
            var secs = (DateTime.Now - s).TotalSeconds;
            var t = Ui.H(4, new Ellipse { Width = 6, Height = 6, Fill = Ui.B(C.Red), Opacity = (int)(secs * 2) % 2 == 0 ? 1 : 0.3 },
                         Ui.Text(NotchModel.Clock(secs), 11, FontWeights.SemiBold));
            t.HorizontalAlignment = HorizontalAlignment.Right; t.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(t, 6); bar.Children.Add(t);
        }
    }
}
