using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace Brimly.Notch;

/// Four little bars bouncing to the music. Each bar's loop is baked into a keyframe animation once
/// and then left to the compositor (no work on the UI thread), like the Mac's Core Animation version.
public static class Waveform
{
    public static FrameworkElement Make(Color color, double w = 20, double h = 12)
    {
        var g = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, Width = w, Height = h, VerticalAlignment = VerticalAlignment.Center };
        double bw = (w - 6) / 4;
        for (int i = 0; i < 4; i++)
        {
            var r = new Rectangle { Width = bw, Height = h, RadiusX = bw / 2, RadiusY = bw / 2, Fill = Ui.B(color) };
            g.Children.Add(r);
            int idx = i;
            r.Loaded += (_, _) => Animate(r, idx, h);
        }
        return g;
    }

    static void Animate(Rectangle r, int i, double h)
    {
        try
        {
            var v = ElementCompositionPreview.GetElementVisual(r);
            var comp = v.Compositor;
            v.CenterPoint = new Vector3(0, (float)h / 2, 0);
            var a = comp.CreateScalarKeyFrameAnimation();
            const double length = 6.0;
            const int steps = 120;
            double d = i;
            for (int k = 0; k <= steps; k++)
            {
                double t = length * k / steps;
                double s = 0.55 + 0.25 * Math.Sin(t * (5.1 + d * 0.9) + d) + 0.2 * Math.Sin(t * (8.3 - d * 0.7) + d * 2.1);
                a.InsertKeyFrame((float)k / steps, (float)Math.Clamp(s, 0.18, 1), comp.CreateLinearEasingFunction());
            }
            a.Duration = TimeSpan.FromSeconds(length);
            a.IterationBehavior = AnimationIterationBehavior.Forever;
            v.StartAnimation("Scale.Y", a);
        }
        catch (Exception e) { Log.Warn("Waveform: " + e.Message); }
    }
}

/// Album art (or the app icon), rounded.
public static class Cover
{
    public static FrameworkElement Make(NotchModel m, double size, double radius)
    {
        var b = new Border { Width = size, Height = size, CornerRadius = new CornerRadius(radius), Background = Ui.B(C.A(m.ArtColor, 0.35)) };
        if (m.Artwork != null) b.Child = new Image { Source = m.Artwork, Stretch = Stretch.UniformToFill };
        else { var i = Ui.Icon(G.Music, size * 0.5, C.White); i.HorizontalAlignment = HorizontalAlignment.Center; b.Child = i; }
        return b;
    }
}

/// Two little eyes in the resting notch that follow the pointer, blink, and nod off when you're away.
public sealed class Eyes
{
    public readonly Grid Root = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
    readonly Border[] eye = new Border[2];
    readonly Ellipse[] pupil = new Ellipse[2];
    readonly TextBlock z = Ui.Text("z", 9, Microsoft.UI.Text.FontWeights.Bold);
    readonly Microsoft.UI.Dispatching.DispatcherQueueTimer timer;
    readonly Func<Windows.Foundation.Point> eyeCenter;
    readonly DateTime start = DateTime.Now;

    public Eyes(Func<Windows.Foundation.Point> eyeCenterOnScreen)
    {
        eyeCenter = eyeCenterOnScreen;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        for (int i = 0; i < 2; i++)
        {
            pupil[i] = new Ellipse { Width = 5.5, Height = 5.5, Fill = Ui.B(C.Black) };
            var g = new Grid(); g.Children.Add(pupil[i]);
            eye[i] = new Border { Width = 10, Height = 13, CornerRadius = new CornerRadius(5), Background = Ui.B(C.White), Child = g };
            row.Children.Add(eye[i]);
        }
        Root.Children.Add(row);
        z.HorizontalAlignment = HorizontalAlignment.Right; z.VerticalAlignment = VerticalAlignment.Top;
        z.Margin = new Thickness(0, -4, -12, 0);
        Root.Children.Add(z);
        timer = Ui.Every(1 / 30.0, Tick);
        Root.Unloaded += (_, _) => timer.Stop();
    }

    void Tick()
    {
        double t = (DateTime.Now - start).TotalSeconds;
        bool asleep = Native.IdleSeconds() > 45;
        double open = asleep ? 0.08 : Blink(t);
        Native.GetCursorPos(out var p);
        var c = eyeCenter();
        for (int i = 0; i < 2; i++)
        {
            double ex = c.X + (i == 0 ? -8 : 8), ey = c.Y;
            double dx = p.X - ex, dy = p.Y - ey, dist = Math.Max(1, Math.Sqrt(dx * dx + dy * dy));
            double reach = Math.Min(dist / 160, 1) * 2.6;
            pupil[i].Translation = new Vector3((float)(dx / dist * reach), (float)(dy / dist * reach), 0);
            eye[i].CenterPoint = new Vector3(5, 6.5f, 0);
            eye[i].Scale = new Vector3(1, (float)Math.Max(0.08, open), 1);
        }
        double ph = (t % 2) / 2;
        z.Opacity = asleep ? 1 - ph : 0;
        z.FontSize = 8 + ph * 3;
        z.Translation = new Vector3((float)(ph * 6), (float)(-ph * 8), 0);
    }

    /// 1 = open, 0 = shut. A quick blink about every 4 seconds, sometimes a double blink.
    static double Blink(double t)
    {
        const double cycle = 4.3;
        double k = Math.Floor(t / cycle), phase = t - k * cycle;
        bool dbl = (int)k % 3 == 0;
        double Shut(double at) { double d = Math.Abs(phase - at); return d < 0.07 ? d / 0.07 : 1; }
        return Math.Min(Shut(0.07), dbl ? Shut(0.32) : 1);
    }
}
