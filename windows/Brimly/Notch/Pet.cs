using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;

namespace Brimly.Notch;

/// Notch pet: a little black blob that lives in the notch. Now and then it climbs out and wanders
/// along the top of the screen, hops, dances when music is playing, walks home, and naps when
/// you're away. The same behaviour as Pet.swift (PetBrain), drawn behind the notch so it vanishes
/// into it when it goes home.
public sealed class Pet
{
    enum Mode { Home, Walking, Idle, Hopping, Sleeping }
    readonly NotchModel m;
    readonly Canvas host;
    readonly Grid body = new() { Width = 24, Height = 18, IsHitTestVisible = false };
    readonly Ellipse blob = new() { Fill = Ui.B(C.Black), Stroke = Ui.B(C.W(0.35)), StrokeThickness = 1 };
    readonly Border[] eyes = new Border[2];
    readonly TextBlock z = Ui.Text("z", 8, Microsoft.UI.Text.FontWeights.Bold);
    Microsoft.UI.Dispatching.DispatcherQueueTimer? timer;
    Mode mode = Mode.Home;
    double x, facing = 1, step, hop, squash, time, target;
    bool blink, asleep;
    DateTime until = DateTime.Now.AddSeconds(4), nextBlink = DateTime.Now.AddSeconds(3), hopStart = DateTime.MinValue, last = DateTime.Now;
    Rect notch;
    static readonly Random rng = new();

    public Pet(NotchModel model, Canvas root)
    {
        m = model; host = root;
        body.Children.Add(blob);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, -2, 0, 0) };
        for (int i = 0; i < 2; i++) { eyes[i] = new Border { Width = 3, Height = 4.5, CornerRadius = new CornerRadius(1.5), Background = Ui.B(C.White) }; row.Children.Add(eyes[i]); }
        body.Children.Add(row);
        z.Margin = new Thickness(18, -10, 0, 0);
        body.Children.Add(z);
        body.Visibility = Visibility.Collapsed;
        root.Children.Insert(0, body);       // behind the notch
    }

    public Rect? Bounds => body.Visibility == Visibility.Visible && mode != Mode.Home
        ? new Rect(Canvas.GetLeft(body) - 4, 0, body.Width + 8, NotchModel.BarHeight + 4) : null;

    public void NotchMoved(Rect r) => notch = r;

    public void Sync()
    {
        bool on = Prefs.S.NotchPet && Prefs.S.IsOn(Feature.Pet) && !Prefs.S.TopBar;
        if (on && timer == null)
        {
            body.Visibility = Visibility.Visible;
            mode = Mode.Home; x = 0; until = DateTime.Now.AddSeconds(3);
            last = DateTime.Now;
            timer = Ui.Every(1 / 30.0, Tick);
        }
        else if (!on && timer != null)
        {
            timer.Stop(); timer = null;
            body.Visibility = Visibility.Collapsed;
        }
    }

    double R(double a, double b) => a + rng.NextDouble() * (b - a);

    void PickTarget(double from, double side)
    {
        double half = host.ActualWidth / 2, notchHalf = Math.Max(60, notch.Width / 2);
        double lo = notchHalf + 30, hi = Math.Max(lo + 40, half - 30);
        double t = R(lo, hi) * side;
        if (Math.Abs(t - from) < 60) t = -t;
        target = t;
    }

    void Tick()
    {
        var now = DateTime.Now;
        double dt = Math.Min(0.1, (now - last).TotalSeconds);
        last = now;
        time += dt;
        double idle = Native.IdleSeconds();
        bool music = m.MusicShown;
        if (idle > 90 && mode != Mode.Home && mode != Mode.Sleeping) mode = Mode.Sleeping;
        if (mode == Mode.Sleeping && idle < 2) { mode = Mode.Hopping; hopStart = now; until = now.AddSeconds(1.5); }
        asleep = mode == Mode.Sleeping;
        bool dancing = false;
        switch (mode)
        {
            case Mode.Home:
                hop = 0;
                if (now > until && idle < 60 && !m.Expanded)
                {
                    facing = rng.Next(2) == 0 ? 1 : -1;
                    x = 0;
                    PickTarget(0, facing);
                    mode = Mode.Walking;
                }
                break;
            case Mode.Walking:
                double dir = target > x ? 1 : -1;
                facing = dir;
                x += dir * 46 * dt;
                step += dt * 9;
                hop = Math.Abs(Math.Sin(step)) * 1.6;
                if ((dir > 0 && x >= target) || (dir < 0 && x <= target))
                {
                    x = target; hop = 0;
                    if (target == 0) { mode = Mode.Home; until = now.AddSeconds(R(25, 70)); }
                    else { mode = Mode.Idle; until = now.AddSeconds(R(3, 8)); }
                }
                break;
            case Mode.Idle:
                dancing = music;
                if (music)
                {
                    hop = Math.Abs(Math.Sin(time * 2 * Math.PI * 1.05)) * 3;
                    squash = Math.Sin(time * 2 * Math.PI * 2.1) * 0.25;
                }
                else { hop = 0; squash = Math.Sin(time * 1.6) * 0.06; }
                if (now > until)
                {
                    double roll = rng.NextDouble();
                    if (roll < 0.25) { mode = Mode.Hopping; hopStart = now; until = now.AddSeconds(0.8); }
                    else if (roll < 0.6) { PickTarget(x, rng.Next(2) == 0 ? 1 : -1); mode = Mode.Walking; }
                    else { target = 0; mode = Mode.Walking; }
                }
                break;
            case Mode.Hopping:
                double p = Math.Min(1, (now - hopStart).TotalSeconds / 0.55);
                hop = Math.Sin(p * Math.PI) * 7;
                squash = p < 0.12 ? 0.35 : p > 0.92 ? 0.3 : -0.15;
                if (now > until) { hop = 0; squash = 0; mode = Mode.Idle; until = now.AddSeconds(R(2, 5)); }
                break;
            case Mode.Sleeping:
                hop = 0;
                squash = Math.Sin(time * 0.9) * 0.1;
                break;
        }
        if (now > nextBlink) { blink = true; if (now > nextBlink.AddSeconds(0.12)) { blink = false; nextBlink = now.AddSeconds(R(2.5, 6)); } }

        double cx = host.ActualWidth / 2 + x;
        Canvas.SetLeft(body, cx - body.Width / 2);
        Canvas.SetTop(body, NotchModel.BarHeight - body.Height - hop + 2);
        body.CenterPoint = new Vector3(12, 18, 0);
        body.Scale = new Vector3((float)(facing * (1 + squash * 0.3)), (float)(1 - squash * 0.3), 1);
        foreach (var e in eyes)
        {
            e.Height = asleep || blink ? 1 : 4.5;
            e.Translation = new Vector3(dancing ? (float)Math.Sin(time * 6) : 1, 0, 0);
        }
        z.Opacity = asleep ? 1 - (time % 2) / 2 : 0;
        body.Opacity = mode == Mode.Home ? 0 : 1;
    }
}
