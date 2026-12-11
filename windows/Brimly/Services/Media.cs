using System.Diagnostics;
using Brimly.Notch;
using Microsoft.UI.Xaml.Media.Imaging;
using NAudio.CoreAudioApi;
using Windows.Graphics.Imaging;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace Brimly.Services;

/// What's playing, from Windows' own media controls (the same source as the volume flyout and
/// lock screen). Works with Spotify, browsers (YouTube, etc.), the Media Player app and most music apps.
/// On the Mac this came from Music/Spotify AppleScript and Safari JavaScript.
public sealed class Media
{
    public static Media Shared { get; } = new();
    NotchModel m = null!;
    GlobalSystemMediaTransportControlsSessionManager? mgr;
    GlobalSystemMediaTransportControlsSession? session;
    string lastKey = "";
    bool reading, again;

    public async void Start(NotchModel model)
    {
        m = model;
        try
        {
            mgr = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            mgr.CurrentSessionChanged += (_, _) => Ui.OnUI(Hook);
            mgr.SessionsChanged += (_, _) => Ui.OnUI(Hook);
            Hook();
            Checks.Set("Media", "watching Windows media controls");
        }
        catch (Exception e) { Checks.Set("Media", "FAILED: " + e.Message); Log.Error("Media: " + e); }
    }

    void Hook()
    {
        var s = mgr?.GetCurrentSession();
        if (!ReferenceEquals(s, session))
        {
            if (session != null)
            {
                session.MediaPropertiesChanged -= OnProps; session.PlaybackInfoChanged -= OnPlayback; session.TimelinePropertiesChanged -= OnTimeline;
            }
            session = s;
            if (session != null)
            {
                session.MediaPropertiesChanged += OnProps; session.PlaybackInfoChanged += OnPlayback; session.TimelinePropertiesChanged += OnTimeline;
            }
        }
        Refresh();
    }

    void OnProps(GlobalSystemMediaTransportControlsSession s, MediaPropertiesChangedEventArgs e) => Ui.OnUI(Refresh);
    void OnPlayback(GlobalSystemMediaTransportControlsSession s, PlaybackInfoChangedEventArgs e) => Ui.OnUI(Refresh);
    void OnTimeline(GlobalSystemMediaTransportControlsSession s, TimelinePropertiesChangedEventArgs e) => Ui.OnUI(Refresh);

    /// The app's friendly name from its id ("Spotify.exe" → "Spotify", "Chrome", "Microsoft.ZuneMusic_…!App" → "Media Player").
    static string AppName(string id)
    {
        var low = id.ToLowerInvariant();
        if (low.Contains("spotify")) return "Spotify";
        if (low.Contains("chrome")) return "Chrome";
        if (low.Contains("msedge") || low.Contains("microsoftedge")) return "Edge";
        if (low.Contains("firefox")) return "Firefox";
        if (low.Contains("zunemusic") || low.Contains("mediaplayer")) return "Media Player";
        if (low.Contains("applemusic") || low.Contains("apple.music") || low.Contains("appleinc")) return "Apple Music";
        if (low.Contains("vlc")) return "VLC";
        if (low.Contains("brave")) return "Brave";
        if (low.Contains("opera")) return "Opera";
        var n = id.Split('!')[0].Split('\\').Last();
        if (n.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) n = n[..^4];
        if (n.Contains('_')) n = n.Split('_')[0];
        if (n.Contains('.')) n = n.Split('.').Last();
        return n.Length == 0 ? "Media" : char.ToUpper(n[0]) + n[1..];
    }

    public async void Refresh()
    {
        if (m == null) return;
        if (NotchPlayer.Shared.Current != null) return;      // Notch Player owns the media controls while it plays
        if (reading) { again = true; return; }
        reading = true;
        try
        {
            var s = session;
            if (s == null)
            {
                if (m.Player != null) { m.Player = null; m.IsPlaying = false; m.Title = m.Artist = ""; m.Artwork = null; lastKey = ""; m.Notify(); }
                return;
            }
            var info = s.GetPlaybackInfo();
            var tl = s.GetTimelineProperties();
            GlobalSystemMediaTransportControlsSessionMediaProperties? props = null;
            try { props = await s.TryGetMediaPropertiesAsync(); } catch { }
            m.Player = AppName(s.SourceAppUserModelId);
            m.PlayerId = s.SourceAppUserModelId;
            m.IsPlaying = info.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            m.Title = props?.Title ?? "";
            m.Artist = props?.Artist is { Length: > 0 } a ? a : props?.AlbumArtist ?? "";
            if (m.Title.Length == 0) m.Title = m.Player;
            var dur = (tl.EndTime - tl.StartTime).TotalSeconds;
            m.Duration = dur > 1 ? dur : 0;
            m.CanSeek = info.Controls.IsPlaybackPositionEnabled && m.Duration > 0;
            // The position is as of LastUpdatedTime; carry it forward to now while playing.
            var pos = tl.Position.TotalSeconds;
            if (m.IsPlaying && tl.LastUpdatedTime.Year > 2000) pos += Math.Max(0, (DateTimeOffset.Now - tl.LastUpdatedTime).TotalSeconds);
            pos = Math.Clamp(pos, 0, Math.Max(m.Duration, 0));
            if (!m.IsPlaying || Math.Abs(m.LivePosition(DateTime.Now) - pos) > 1.5) { m.Position = pos; m.PolledAt = DateTime.Now; }
            m.Volume = SystemVolume.Get() * 100;

            var key = m.Player + m.Title + m.Artist;
            if (key != lastKey)
            {
                bool first = lastKey.Length == 0;
                lastKey = key;
                m.Artwork = null;
                if (props?.Thumbnail != null) await LoadArt(props.Thumbnail, key);
                if (m.IsPlaying) Rewind.Shared.Add("song", m.Title, m.Artist, key);
                if (!first && m.IsPlaying && !(m.Expanded && m.Page == Page.Media))
                    Ui.Delay(0.4, () =>
                    {
                        if (lastKey != key) return;
                        m.Show(new LiveActivity { Key = "track", Icon = G.Music, Color = C.Pink, Image = m.Artwork, Title = m.Title, Detail = m.Artist, Duration = 3.5 });
                    });
            }
            m.Notify();
        }
        catch (Exception e) { Log.Warn("Media read: " + e.Message); }
        finally
        {
            reading = false;
            if (again) { again = false; Ui.Delay(0.05, Refresh); }
        }
    }

    async Task LoadArt(IRandomAccessStreamReference thumb, string key)
    {
        try
        {
            using var stream = await thumb.OpenReadAsync();
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(stream);
            if (lastKey != key) return;
            m.Artwork = bmp;
            stream.Seek(0);
            m.ArtColor = await Dominant(stream);
        }
        catch (Exception e) { Log.Warn("Artwork: " + e.Message); }
    }

    /// The artwork's main colour (average of the brighter, more colourful pixels), for the glow.
    static async Task<Windows.UI.Color> Dominant(IRandomAccessStream stream)
    {
        var dec = await BitmapDecoder.CreateAsync(stream);
        var t = new BitmapTransform { ScaledWidth = 24, ScaledHeight = 24, InterpolationMode = BitmapInterpolationMode.Linear };
        var px = await dec.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, t, ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage);
        var b = px.DetachPixelData();
        double r = 0, g = 0, bl = 0, w = 0;
        for (int i = 0; i + 3 < b.Length; i += 4)
        {
            double B = b[i], G_ = b[i + 1], R = b[i + 2];
            double max = Math.Max(R, Math.Max(G_, B)), min = Math.Min(R, Math.Min(G_, B));
            double weight = (max - min) / 255.0 * (max / 255.0) + 0.02;
            r += R * weight; g += G_ * weight; bl += B * weight; w += weight;
        }
        if (w <= 0) return C.Pink;
        // Brighten a little so it glows on black.
        double rr = r / w, gg = g / w, bb = bl / w, top = Math.Max(rr, Math.Max(gg, bb));
        double k = top < 160 && top > 0 ? 160 / top : 1;
        return Windows.UI.Color.FromArgb(255, (byte)Math.Min(255, rr * k), (byte)Math.Min(255, gg * k), (byte)Math.Min(255, bb * k));
    }

    public async void PlayPause() { if (NotchPlayer.Shared.Current != null) { NotchPlayer.Shared.Toggle(); return; } try { if (session != null) await session.TryTogglePlayPauseAsync(); else Native.PressKey(0xB3); } catch { } }
    public async void Next() { if (NotchPlayer.Shared.Current != null) { NotchPlayer.Shared.Next(); return; } try { if (session != null) await session.TrySkipNextAsync(); else Native.PressKey(0xB0); } catch { } }
    public async void Previous() { if (NotchPlayer.Shared.Current != null) { NotchPlayer.Shared.Previous(); return; } try { if (session != null) await session.TrySkipPreviousAsync(); else Native.PressKey(0xB1); } catch { } }

    public async void Seek(double fraction)
    {
        if (NotchPlayer.Shared.Current is { } np) { NotchPlayer.Shared.Seek(Math.Clamp(fraction, 0, 1) * np.Duration); return; }
        if (session == null || m.Duration <= 0) return;
        var to = Math.Clamp(fraction, 0, 1) * m.Duration;
        try
        {
            var tl = session.GetTimelineProperties();
            await session.TryChangePlaybackPositionAsync((tl.StartTime + TimeSpan.FromSeconds(to)).Ticks);
            m.Position = to; m.PolledAt = DateTime.Now; m.Notify();
        }
        catch (Exception e) { Log.Warn("Seek: " + e.Message); }
    }

    /// Brings the playing app to the front.
    public void OpenPlayer()
    {
        if (NotchPlayer.Shared.Current != null) { m.Open(Page.Player); return; }
        var id = m.PlayerId ?? "";
        try
        {
            if (id.Contains('!')) { Shell.Open("shell:AppsFolder\\" + id); return; }
            var name = Path.GetFileNameWithoutExtension(id.Split('\\').Last());
            foreach (var p in Process.GetProcessesByName(name))
                if (p.MainWindowHandle != IntPtr.Zero) { Native.ForceForeground(p.MainWindowHandle); m.BeginClose(); return; }
        }
        catch (Exception e) { Log.Warn("Open player: " + e.Message); }
    }
}

/// The PC's main volume (Core Audio), used by the media page slider and the volume live activity.
public static class SystemVolume
{
    static MMDeviceEnumerator? en;
    static MMDevice? Device()
    {
        try { en ??= new MMDeviceEnumerator(); return en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia); }
        catch { return null; }
    }
    public static double Get() { using var d = Device(); return d?.AudioEndpointVolume.MasterVolumeLevelScalar ?? 0.5; }
    public static bool Muted() { using var d = Device(); return d?.AudioEndpointVolume.Mute ?? false; }
    public static void Set(double v)
    {
        using var d = Device();
        if (d == null) return;
        d.AudioEndpointVolume.MasterVolumeLevelScalar = (float)Math.Clamp(v, 0, 1);
        if (v > 0 && d.AudioEndpointVolume.Mute) d.AudioEndpointVolume.Mute = false;
    }
    public static string DeviceName() { using var d = Device(); return d?.FriendlyName ?? ""; }
}
