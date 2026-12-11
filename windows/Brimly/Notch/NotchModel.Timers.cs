namespace Brimly.Notch;

public enum TimerMode { Timer, Stopwatch, Pomodoro }

/// Timer, stopwatch and Pomodoro: the same rules as Timer.swift.
public sealed partial class NotchModel
{
    public TimerMode TimerMode = TimerMode.Timer;
    public DateTime? CountdownEnd;
    public double? CountdownPaused;
    public double CountdownTotal;
    public string? PomodoroPhase;
    public DateTime? StopwatchStart;
    public double StopwatchAccum;

    public void StartCountdown(double seconds, string? phase = null)
    {
        Services.TimerAlarm.Stop();
        CountdownTotal = seconds;
        CountdownEnd = DateTime.Now.AddSeconds(seconds);
        CountdownPaused = null;
        PomodoroPhase = phase;
        Notify();
    }

    public void PauseCountdown()
    {
        if (CountdownEnd is not DateTime e) return;
        CountdownPaused = Math.Max(0, (e - DateTime.Now).TotalSeconds);
        CountdownEnd = null;
        Notify();
    }

    public void ResumeCountdown()
    {
        if (CountdownPaused is not double p) return;
        CountdownEnd = DateTime.Now.AddSeconds(p);
        CountdownPaused = null;
        Notify();
    }

    public void CancelCountdown()
    {
        CountdownEnd = null; CountdownPaused = null; PomodoroPhase = null;
        Notify();
    }

    public void AddMinute()
    {
        if (CountdownEnd is DateTime e) CountdownEnd = e.AddSeconds(60);
        if (CountdownPaused is double p) CountdownPaused = p + 60;
        CountdownTotal += 60;
        Notify();
    }

    public double? Remaining(DateTime d)
    {
        if (CountdownEnd is DateTime e) return Math.Max(0, (e - d).TotalSeconds);
        return CountdownPaused;
    }

    public void ToggleStopwatch()
    {
        if (StopwatchStart is DateTime s) { StopwatchAccum += (DateTime.Now - s).TotalSeconds; StopwatchStart = null; }
        else StopwatchStart = DateTime.Now;
        Notify();
    }

    public void ResetStopwatch() { StopwatchStart = null; StopwatchAccum = 0; Notify(); }

    public double StopwatchTime(DateTime d) => StopwatchAccum + (StopwatchStart is DateTime s ? (d - s).TotalSeconds : 0);

    /// Text for the resting pill.
    public string? TimerText(DateTime d)
    {
        if (Remaining(d) is double r) return Clock(r);
        if (StopwatchStart != null) return Clock(StopwatchTime(d));
        return null;
    }

    public static string Clock(double s, bool tenths = false)
    {
        int t = (int)(tenths ? Math.Floor(s) : Math.Ceiling(s - 0.0001));
        if (t < 0) t = 0;
        string o = t >= 3600 ? $"{t / 3600}:{t / 60 % 60:00}:{t % 60:00}" : $"{t / 60}:{t % 60:00}";
        if (tenths) o += "." + (int)((s - Math.Floor(s)) * 10);
        return o;
    }

    public void SkipPomodoro()
    {
        CountdownEnd = DateTime.Now;
        CountdownPaused = null;
        CheckTimers();
    }

    /// Called every second.
    public void CheckTimers()
    {
        if (CountdownEnd is not DateTime e || e > DateTime.Now) return;
        CountdownEnd = null;
        if (PomodoroPhase is string phase)
        {
            // Pomodoro carries straight on into the next part, so it rings just once.
            Services.TimerAlarm.RingOnce();
            var next = phase == "Focus" ? "Break" : "Focus";
            Show(new LiveActivity
            {
                Key = "timer-done", Style = LiveActivity.Kind.Banner, Icon = G.Timer, Color = C.Orange,
                Title = phase == "Focus" ? "Focus done. Take a break" : "Break's over. Back to it",
                Detail = "Pomodoro", Body = next == "Break" ? "5 minute break started" : "25 minute focus started", Duration = 8,
            });
            StartCountdown(next == "Focus" ? 25 * 60 : 5 * 60, next);
        }
        else
        {
            var total = CountdownTotal;
            Services.TimerAlarm.Start();
            Show(new LiveActivity
            {
                Key = "timer-done", Style = LiveActivity.Kind.Banner, Icon = G.Timer, Color = C.Orange,
                Title = "Time's up!", Detail = "Timer", Body = Clock(total) + " timer finished", Sticky = true,
                Buttons =
                {
                    new ActivityButton(G.Stop, C.W(0.18), () => Services.TimerAlarm.Stop()),
                    new ActivityButton(G.Refresh, C.Orange, () => StartCountdown(total)),
                },
            });
        }
        Notify();
    }
}
