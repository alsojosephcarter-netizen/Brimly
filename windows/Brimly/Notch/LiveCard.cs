using System.Numerics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Brimly.Notch;

/// One card under the open notch (LiveCard in Activities.swift): what's playing, a timer, the mic,
/// an AI agent, Notch to Notch…
public sealed class LiveCard : IDisposable
{
    public readonly LiveItem Item;
    public readonly Border Root;
    readonly NotchModel m;
    readonly Grid row = new() { Padding = new Thickness(14, 0, 14, 0), ColumnSpacing = 10 };
    readonly Microsoft.UI.Dispatching.DispatcherQueueTimer? ticker;
    TextBlock? clock;
    string sig = "";

    public LiveCard(NotchModel model, LiveItem item, double width)
    {
        m = model; Item = item;
        Root = new Border { Width = width, Height = NotchModel.CardHeight, CornerRadius = new CornerRadius(18), Child = row };
        ApplyTheme();
        if (item.Kind is LiveItemKind.Timer or LiveItemKind.Stopwatch or LiveItemKind.Mic)
            ticker = Ui.Every(item.Kind == LiveItemKind.Stopwatch ? 0.1 : 0.5, Tick);
    }

    public void ApplyTheme()
    {
        var t = Prefs.S.Theme;
        Root.Background = Ui.B(t == NotchTheme.Solid ? C.Black : Windows.UI.Color.FromArgb(214, 22, 22, 26));
        Root.BorderBrush = Ui.B(t == NotchTheme.Solid ? C.Clear : C.W(0.14));
        Root.BorderThickness = new Thickness(t == NotchTheme.Solid ? 0 : 0.8);
    }

    /// Starts tucked behind the notch, then drops into place; each card a little after the one above.
    public void DropIn(int index)
    {
        var el = Root;
        if (Prefs.S.ReduceMotion) { el.Opacity = 0; Ui.Fade(el, 1, 0.2); return; }
        double hidden = -(index + 1) * (NotchModel.CardHeight + NotchModel.CardGap) - 8;
        el.Opacity = 0;
        el.Translation = new Vector3(0, (float)hidden, 0);
        el.CenterPoint = new Vector3((float)el.Width / 2, 0, 0);
        el.Scale = new Vector3(0.85f, 0.85f, 1);
        Ui.Delay(0.12 + index * 0.09, () =>
        {
            var s = new Spring(0, v =>
            {
                el.Translation = new Vector3(0, (float)(hidden * (1 - v)), 0);
                float k = (float)(0.85 + 0.15 * v);
                el.Scale = new Vector3(k, k, 1);
            });
            s.To(1, 0.45, 0.68);
            Ui.Fade(el, 1, 0.18);
        });
    }

    string Signature() => Item.Kind switch
    {
        LiveItemKind.Music => $"{m.Title}|{m.Artist}|{m.IsPlaying}|{m.Artwork?.GetHashCode()}|{m.ArtColor}",
        LiveItemKind.Timer => $"{m.PomodoroPhase}|{m.CountdownEnd != null}",
        LiveItemKind.Stopwatch => $"{m.StopwatchStart != null}",
        LiveItemKind.Mic => $"{m.MicMuted}",
        LiveItemKind.Activity => m.Activity is LiveActivity a ? $"{a.Key}|{a.Title}|{a.Detail}|{a.Body}|{a.Progress:0.00}" : "",
        LiveItemKind.Claude => Services.ClaudeHub.Shared.CardSignature(Item.Id),
        LiveItemKind.BrowseAudio => Services.Browser.Shared.PlayingShelved?.Title ?? "",
        LiveItemKind.Nearby => string.Join(",", Services.Nearby.Shared.Peers.Select(p => p.Name)),
        _ => "",
    };

    public void Update()
    {
        var s = Signature();
        if (s == sig && row.Children.Count > 0) return;
        sig = s;
        row.Children.Clear();
        row.ColumnDefinitions.Clear();
        clock = null;
        foreach (var el in Build()) Add(el.el, el.star);
        Tick();
    }

    void Add(FrameworkElement el, bool star)
    {
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = star ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
        Grid.SetColumn(el, row.ColumnDefinitions.Count - 1);
        el.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(el);
    }

    static (FrameworkElement el, bool star) F(FrameworkElement e) => (e, false);
    static (FrameworkElement el, bool star) S(FrameworkElement e) => (e, true);

    static FrameworkElement TwoLines(string a, string b)
    {
        var v = Ui.V(1, Ui.Text(a, 12));
        if (b != "") v.Children.Add(Ui.Text(b, 10, FontWeights.Normal, C.W(0.55)));
        return v;
    }

    IEnumerable<(FrameworkElement el, bool star)> Build()
    {
        switch (Item.Kind)
        {
            case LiveItemKind.Music:
                yield return F(Cover.Make(m, 30, 7));
                yield return S(TwoLines(m.Title, m.Artist));
                yield return F(Waveform.Make(m.ArtColor));
                yield return F(Ui.SmallIcon(m.IsPlaying ? G.Pause : G.Play, () => Services.Media.Shared.PlayPause()));
                yield return F(Ui.SmallIcon(G.Next, () => Services.Media.Shared.Next()));
                break;
            case LiveItemKind.Timer:
                yield return F(Ui.Icon(G.Timer, 13, C.Orange));
                yield return S(Ui.Text(m.PomodoroPhase != null ? "Pomodoro · " + m.PomodoroPhase : "Timer", 12));
                clock = Ui.Text("", 16, FontWeights.SemiBold, C.Orange);
                yield return F(clock);
                yield return F(Ui.SmallIcon(m.CountdownEnd != null ? G.Pause : G.Play,
                    () => { if (m.CountdownEnd != null) m.PauseCountdown(); else m.ResumeCountdown(); }));
                yield return F(Ui.SmallIcon(G.Close, () => m.CancelCountdown()));
                break;
            case LiveItemKind.Stopwatch:
                yield return F(Ui.Icon(G.Stopwatch, 13, C.Orange));
                yield return S(Ui.Text("Stopwatch", 12));
                clock = Ui.Text("", 16, FontWeights.SemiBold, C.Orange);
                yield return F(clock);
                yield return F(Ui.SmallIcon(G.Pause, () => m.ToggleStopwatch()));
                break;
            case LiveItemKind.Mic:
                yield return F(new Ellipse { Width = 8, Height = 8, Fill = Ui.B(m.MicMuted ? C.Red : C.Orange) });
                yield return S(Ui.Text(m.MicMuted ? "Microphone muted" : "Microphone in use", 12));
                clock = Ui.Text("", 12, null, m.MicMuted ? C.Red : C.Orange);
                yield return F(clock);
                yield return F(Ui.SmallIcon(m.MicMuted ? G.MicOff : G.Mic, () => Services.MicMute.Shared.Toggle(), m.MicMuted ? C.Red : C.White));
                break;
            case LiveItemKind.Camera:
                yield return F(new Ellipse { Width = 8, Height = 8, Fill = Ui.B(C.Green) });
                yield return S(Ui.Text("Camera in use", 12));
                yield return F(Ui.Icon(G.Video, 13, C.Green));
                break;
            case LiveItemKind.Focus:
                yield return F(Ui.Icon(G.Moon, 13, C.Indigo));
                yield return S(Ui.Text(m.FocusName ?? "Focus", 12));
                yield return F(Ui.Text("On", 12, null, C.W(0.55)));
                break;
            case LiveItemKind.BrowseAudio:
                if (Services.Browser.Shared.PlayingShelved is not { } tab) yield break;
                yield return F(Ui.Icon(G.Globe, 16, C.Cyan));
                yield return S(TwoLines(tab.Title, "Playing in NotchBrowse"));
                yield return F(Waveform.Make(C.Cyan));
                yield return F(Ui.SmallIcon(G.Pause, tab.Pause));
                yield return F(Ui.SmallIcon(G.Expand, () => { m.BeginClose(); tab.Owner.BringBack(); }));
                break;
            case LiveItemKind.Caps:
                yield return F(Ui.Text("⇪", 14));
                yield return S(Ui.Text("Caps Lock is on", 12));
                break;
            case LiveItemKind.Nearby:
                var peers = Services.Nearby.Shared.Peers;
                yield return F(Ui.Icon(G.Radio, 13, C.Cyan));
                yield return S(TwoLines($"Wi‑Fi group chat · {peers.Count + 1} here", string.Join(", ", peers.Select(p => p.Name))));
                yield return F(Ui.SmallIcon(G.Forward, () => m.Open(Page.Nearby)));
                break;
            case LiveItemKind.Claude:
                foreach (var e in Services.ClaudeHub.Shared.Card(Item.Id, m)) yield return e;
                break;
            case LiveItemKind.Activity:
                if (m.Activity is not LiveActivity a) yield break;
                FrameworkElement lead = a.Image != null
                    ? new Border { Width = 30, Height = 30, CornerRadius = new CornerRadius(7), Child = new Image { Source = a.Image, Stretch = Stretch.UniformToFill } }
                    : Ui.Icon(a.Icon, 14, a.Color);
                lead.MinWidth = 30;
                if (a.File != null) Services.Drag.MakeDraggable(lead, a.File);
                yield return F(lead);
                var sub = a.Style == LiveActivity.Kind.Banner ? (a.Body == "" ? a.Detail : a.Body) : a.Detail;
                yield return S(TwoLines(a.Title, sub));
                if (a.Progress is double p)
                {
                    var track = new Grid { Width = 70, Height = 5 };
                    track.Children.Add(new Rectangle { Fill = Ui.B(C.W(0.2)), RadiusX = 2.5, RadiusY = 2.5 });
                    track.Children.Add(new Rectangle { Fill = Ui.B(a.Color), RadiusX = 2.5, RadiusY = 2.5, Width = 70 * Math.Clamp(p, 0, 1), HorizontalAlignment = HorizontalAlignment.Left });
                    yield return F(track);
                }
                foreach (var b in a.Buttons)
                {
                    var bb = new Grid { Width = 28, Height = 28, CornerRadius = new CornerRadius(14) };
                    var ic = Ui.Icon(b.Glyph, 11); ic.HorizontalAlignment = HorizontalAlignment.Center; bb.Children.Add(ic);
                    yield return F(Ui.Tap(bb, () => { b.Action(); m.Dismiss(a.Key); }, b.Color, b.Color, 1.08));
                }
                if (a.Tap != null) yield return F(Ui.SmallIcon(G.Open, () => { a.Tap(); m.Dismiss(a.Key); }));
                break;
        }
    }

    void Tick()
    {
        if (clock == null) return;
        var now = DateTime.Now;
        clock.Text = Item.Kind switch
        {
            LiveItemKind.Timer => m.Remaining(now) is double r ? NotchModel.Clock(r) : "",
            LiveItemKind.Stopwatch => NotchModel.Clock(m.StopwatchTime(now), true),
            LiveItemKind.Mic => m.MicSince is DateTime s ? Ui.Clock((now - s).TotalSeconds) : "",
            _ => clock.Text,
        };
    }

    public void Dispose() => ticker?.Stop();
}
