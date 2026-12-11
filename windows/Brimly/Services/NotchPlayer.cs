using Brimly.Notch;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Foundation;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.FileProperties;

namespace Brimly.Services;

public sealed record PlayerItem(string Id, string Name, string File, bool Video, double Duration, double Width, double Height);

/// Notch Player: videos and music you add play right inside the notch (NotchPlayer.swift).
/// Files are copied into %LOCALAPPDATA%\Brimly\Player. Plays whatever Windows' own media
/// engine can play (MP4, MOV, MKV, MP3, M4A, WAV, FLAC and more, depending on installed codecs).
public sealed class NotchPlayer
{
    public static NotchPlayer Shared { get; } = new();
    public const string Name = "Notch Player";
    public static readonly double[] Steps = { 0.55, 0.75, 1.0, 1.3, 1.65, 2.0 };
    public const double BaseWidth = 540;
    public List<PlayerItem> Library = Store.Load("player.library", new List<PlayerItem>());
    public PlayerItem? Current;
    public bool Playing, ShowLibrary;
    public int Scale = 2;
    public string? Message;
    public ImageSource? Artwork;
    public readonly Dictionary<string, ImageSource> Thumbs = new();
    public readonly MediaPlayer Player = new() { AutoPlay = false };
    public static string Folder { get { var d = Path.Combine(Log.Dir, "Player"); Directory.CreateDirectory(d); return d; } }
    public event Action? Changed;

    public bool HasVideo => Current?.Video == true;
    public double Position => Player.PlaybackSession?.Position.TotalSeconds ?? 0;
    public double Volume { get => Player.Volume * 100; set => Player.Volume = Math.Clamp(value / 100, 0, 1); }

    NotchPlayer()
    {
        Library = Library.Where(i => System.IO.File.Exists(PathOf(i))).ToList();
        Player.CommandManager.IsEnabled = false;      // don't take over the keyboard's media keys
        Player.PlaybackSession.PlaybackStateChanged += (s, _) =>
        {
            bool now = s.PlaybackState is MediaPlaybackState.Playing or MediaPlaybackState.Buffering or MediaPlaybackState.Opening;
            Ui.OnUI(() => { if (Playing != now) { Playing = now; Apply(); } });
        };
        Player.MediaEnded += (_, _) => Ui.OnUI(() => Next(false));
        Player.MediaFailed += (_, e) => Ui.OnUI(() => { Message = "Windows couldn't play this file: " + e.ErrorMessage; Log.Warn("Player: " + e.Error); Apply(); });
        foreach (var i in Library) MakeThumb(i);
    }

    public string PathOf(PlayerItem i) => Path.Combine(Folder, i.File);
    void Save() => Store.Save("player.library", Library);
    void Apply() { Changed?.Invoke(); NotchModel.Shared?.ApplyNotchPlayer(); }

    public async void ChooseFiles()
    {
        var m = NotchModel.Shared;
        m.HoldOpen = true;
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.VideosLibrary };
            foreach (var e in new[] { ".mp4", ".m4v", ".mov", ".mkv", ".avi", ".wmv", ".webm", ".mp3", ".m4a", ".aac", ".wav", ".flac", ".wma", ".ogg", ".aiff", ".aif" })
                picker.FileTypeFilter.Add(e);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, NotchWindow.Instance!.Hwnd);
            var files = await picker.PickMultipleFilesAsync();
            if (files.Count > 0) await Add(files.Select(f => f.Path).ToList());
        }
        catch (Exception e) { Log.Warn("Player picker: " + e.Message); }
        finally { m.HoldOpen = false; }
    }

    /// Checks each file, copies it into the Player folder and adds it to the library.
    public async Task Add(List<string> paths)
    {
        var refused = new List<string>();
        foreach (var p in paths)
        {
            try
            {
                var f = await StorageFile.GetFileFromPathAsync(p);
                bool video = f.ContentType.StartsWith("video");
                double dur = 0, w = 0, h = 0;
                if (video) { var vp = await f.Properties.GetVideoPropertiesAsync(); dur = vp.Duration.TotalSeconds; w = vp.Width; h = vp.Height; if (vp.Orientation is VideoOrientation.Rotate90 or VideoOrientation.Rotate270) (w, h) = (h, w); }
                else if (f.ContentType.StartsWith("audio")) { var mp = await f.Properties.GetMusicPropertiesAsync(); dur = mp.Duration.TotalSeconds; }
                else { refused.Add(Path.GetExtension(p).TrimStart('.').ToUpperInvariant()); continue; }
                var id = Guid.NewGuid().ToString();
                var file = id + Path.GetExtension(p).ToLowerInvariant();
                await Task.Run(() => System.IO.File.Copy(p, Path.Combine(Folder, file)));
                var item = new PlayerItem(id, Path.GetFileNameWithoutExtension(p), file, video && w > 0, dur, w, h);
                Library.Add(item);
                MakeThumb(item);
            }
            catch { refused.Add(Path.GetFileName(p)); }
        }
        Save();
        Message = refused.Count == 0 ? null : $"Couldn't add {refused.Count} file{(refused.Count == 1 ? "" : "s")}: {string.Join(", ", refused.Distinct().OrderBy(x => x))}.";
        Apply();
    }

    public void Remove(PlayerItem i)
    {
        if (Current?.Id == i.Id) Stop();
        try { System.IO.File.Delete(PathOf(i)); } catch { }
        Library.RemoveAll(x => x.Id == i.Id);
        Thumbs.Remove(i.Id);
        Save(); Apply();
    }

    public void Play(PlayerItem i)
    {
        bool wasVideo = HasVideo;
        Current = i;
        if (i.Video && !wasVideo) Scale = 2;
        Message = null;
        Player.Source = MediaSource.CreateFromUri(new Uri(PathOf(i)));
        Player.Play();
        ShowLibrary = false;
        Artwork = Thumbs.GetValueOrDefault(i.Id);
        if (!i.Video) LoadArtwork(i);
        Apply();
    }

    public void Toggle()
    {
        if (Current == null) return;
        if (Playing) Player.Pause();
        else
        {
            if (Current.Duration > 0 && Position >= Current.Duration - 0.25) Player.PlaybackSession.Position = TimeSpan.Zero;
            Player.Play();
        }
    }

    public void Next(bool wrap = true)
    {
        if (Current == null) return;
        int i = Library.FindIndex(x => x.Id == Current.Id);
        if (i >= 0 && i + 1 < Library.Count) Play(Library[i + 1]);
        else if (wrap && Library.Count > 0) Play(Library[0]);
        else { Player.Pause(); Apply(); }
    }

    public void Previous()
    {
        if (Current == null) return;
        int i = Library.FindIndex(x => x.Id == Current.Id);
        if (Position > 3 || i <= 0) Seek(0); else Play(Library[i - 1]);
    }

    public void Seek(double seconds) { Player.PlaybackSession.Position = TimeSpan.FromSeconds(Math.Max(0, seconds)); Ui.Delay(0.1, Apply); }

    /// Stops and unloads, so the notch goes back to showing other apps' media.
    public void Stop()
    {
        Player.Pause();
        Player.Source = null;
        Current = null; Artwork = null; Playing = false;
        Apply();
        Media.Shared.Refresh();
    }

    public Size VideoSize(int? step = null)
    {
        double aspect = Current is { Width: > 0, Height: > 0 } c ? c.Width / c.Height : 16.0 / 9;
        var win = NotchWindow.Instance;
        double roomW = win?.RoomW ?? 1300, roomH = win?.RoomH ?? 780;
        double bar = NotchModel.BarHeight;
        double maxW = roomW - 80, maxH = roomH - 40 - bar - 52 - 10;
        double w = BaseWidth * Steps[Math.Clamp(step ?? Scale, 0, Steps.Length - 1)];
        if (w > maxW) w = maxW;
        if (w / aspect > maxH) w = maxH * aspect;
        return new Size(Math.Round(w), Math.Round(w / aspect));
    }
    public bool CanShrink => Scale > 0;
    public bool CanGrow => Scale < Steps.Length - 1 && VideoSize(Scale + 1).Width > VideoSize().Width + 1;
    public void Resize(int d)
    {
        int s = Math.Clamp(Scale + d, 0, Steps.Length - 1);
        if (s == Scale) return;
        Scale = s; Apply();
    }

    async void MakeThumb(PlayerItem i)
    {
        if (!i.Video) return;
        try
        {
            var f = await StorageFile.GetFileFromPathAsync(PathOf(i));
            using var t = await f.GetThumbnailAsync(ThumbnailMode.VideosView, 320);
            if (t == null) return;
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(t);
            Thumbs[i.Id] = bmp;
            if (Current?.Id == i.Id) { Artwork = bmp; Apply(); }
            else Changed?.Invoke();
        }
        catch { }
    }

    /// Album art from a music file's tags.
    async void LoadArtwork(PlayerItem i)
    {
        try
        {
            var f = await StorageFile.GetFileFromPathAsync(PathOf(i));
            using var t = await f.GetThumbnailAsync(ThumbnailMode.MusicView, 300);
            if (t == null || t.Type != ThumbnailType.Image || Current?.Id != i.Id) return;
            var bmp = new BitmapImage();
            await bmp.SetSourceAsync(t);
            Artwork = bmp; Apply();
        }
        catch { }
    }
}
