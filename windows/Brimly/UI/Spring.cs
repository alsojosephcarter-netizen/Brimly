using System.Diagnostics;
using Microsoft.UI.Xaml.Media;

namespace Brimly;

/// SwiftUI's spring(response:dampingFraction:), so the notch bounces exactly like the Mac one.
/// stiffness = (2π / response)², damping = 4π·dampingFraction / response, mass 1.
public sealed class Spring
{
    public double Value, Velocity, Target;
    public double Response = 0.38, Damping = 0.8;
    public Action<double>? OnChange;
    public bool Moving { get; private set; }

    public Spring(double value, Action<double>? onChange = null) { Value = Target = value; OnChange = onChange; }

    /// Animate to `target` with this spring. Reduce motion swaps the bounce for a quick, calm glide.
    public void To(double target, double response = 0.38, double damping = 0.8)
    {
        if (Prefs.S.ReduceMotion) { response = 0.2; damping = 1; }
        Target = target; Response = response; Damping = damping;
        if (Math.Abs(Value - target) < 0.001 && Math.Abs(Velocity) < 0.001) { Set(target); return; }
        Moving = true;
        Animator.Add(this);
    }

    /// Jump straight there, no animation.
    public void Set(double v)
    {
        Value = Target = v; Velocity = 0;
        if (Moving) { Moving = false; Animator.Remove(this); }
        OnChange?.Invoke(v);
    }

    internal bool Step(double dt)
    {
        double w = 2 * Math.PI / Math.Max(0.02, Response);
        double k = w * w, c = 2 * Damping * w;
        // Small fixed steps keep stiff springs stable at any frame rate.
        int n = Math.Max(1, (int)Math.Ceiling(dt / (1 / 480.0)));
        double h = dt / n;
        for (int i = 0; i < n; i++)
        {
            double a = -k * (Value - Target) - c * Velocity;
            Velocity += a * h;
            Value += Velocity * h;
        }
        bool done = Math.Abs(Value - Target) < 0.01 && Math.Abs(Velocity) < 0.05;
        if (done) { Value = Target; Velocity = 0; Moving = false; }
        OnChange?.Invoke(Value);
        return !done;
    }
}

/// Runs every moving spring once per screen refresh (CompositionTarget.Rendering), and stops
/// listening when nothing moves so an idle notch costs nothing.
public static class Animator
{
    static readonly HashSet<Spring> live = new();
    static readonly List<Action<double>> tickers = new();
    static bool hooked;
    static readonly Stopwatch clock = Stopwatch.StartNew();
    static double last;
    public static event Action? Settled;
    public static bool Busy => live.Count > 0;

    internal static void Add(Spring s)
    {
        live.Add(s);
        Hook();
    }
    internal static void Remove(Spring s) => live.Remove(s);

    /// Something that wants a callback every frame for a while (returns false when finished).
    public static void Every(Func<double, bool> f)
    {
        Action<double>? a = null;
        a = dt => { if (!f(dt)) tickers.Remove(a!); };
        tickers.Add(a);
        Hook();
    }

    static void Hook()
    {
        if (hooked) return;
        hooked = true;
        last = clock.Elapsed.TotalSeconds;
        CompositionTarget.Rendering += Tick;
    }

    static void Tick(object? sender, object e)
    {
        double now = clock.Elapsed.TotalSeconds;
        double dt = Math.Clamp(now - last, 0, 1 / 20.0);
        last = now;
        foreach (var s in live.ToArray())
            if (!s.Step(dt)) live.Remove(s);
        foreach (var t in tickers.ToArray()) t(dt);
        if (live.Count == 0 && tickers.Count == 0)
        {
            CompositionTarget.Rendering -= Tick;
            hooked = false;
            Settled?.Invoke();
        }
    }
}
