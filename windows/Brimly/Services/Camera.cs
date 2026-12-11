using Brimly.Notch;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Media.MediaProperties;
using Windows.Storage;

namespace Brimly.Services;

/// The Mirror's camera: live preview, photos and videos (Camera + Capture.swift).
/// Frames come from Windows' MediaCapture; photos go to Pictures › Brimly, videos to Videos › Brimly.
public sealed class Camera
{
    public static Camera Shared { get; } = new();
    public bool Running, Recording, Denied, Ready;
    public string? Problem;
    public DateTime? RecordStart;
    public string? LastSaved;
    public event Action? Changed;
    public event Action<SoftwareBitmapSource>? Frame;

    MediaCapture? cap;
    MediaFrameReader? reader;
    LowLagMediaRecording? rec;
    StorageFile? recFile;
    SoftwareBitmap? latest;
    bool busyFrame, wanted;
    readonly SemaphoreSlim gate = new(1, 1);

    public async void Start()
    {
        wanted = true;
        await gate.WaitAsync();
        try
        {
            if (Running || !wanted) return;
            Denied = false; Problem = null;
            var groups = await MediaFrameSourceGroup.FindAllAsync();
            var group = groups.FirstOrDefault(g => g.SourceInfos.Any(s => s.SourceKind == MediaFrameSourceKind.Color));
            if (group == null) { Problem = "No camera found"; Changed?.Invoke(); return; }
            cap = new MediaCapture();
            try
            {
                await cap.InitializeAsync(new MediaCaptureInitializationSettings
                {
                    SourceGroup = group, SharingMode = MediaCaptureSharingMode.ExclusiveControl,
                    MemoryPreference = MediaCaptureMemoryPreference.Cpu, StreamingCaptureMode = StreamingCaptureMode.AudioAndVideo,
                });
            }
            catch (Exception)
            {
                // No microphone (or mic blocked): the Mirror still works, videos are silent.
                cap.Dispose();
                cap = new MediaCapture();
                await cap.InitializeAsync(new MediaCaptureInitializationSettings
                {
                    SourceGroup = group, SharingMode = MediaCaptureSharingMode.ExclusiveControl,
                    MemoryPreference = MediaCaptureMemoryPreference.Cpu, StreamingCaptureMode = StreamingCaptureMode.Video,
                });
            }
            var source = cap.FrameSources.Values.First(s => s.Info.SourceKind == MediaFrameSourceKind.Color);
            var fmt = source.SupportedFormats.Where(f => f.VideoFormat.Width <= 1280).OrderByDescending(f => f.VideoFormat.Width).FirstOrDefault();
            if (fmt != null) try { await source.SetFormatAsync(fmt); } catch { }
            reader = await cap.CreateFrameReaderAsync(source, MediaEncodingSubtypes.Bgra8);
            reader.FrameArrived += OnFrame;
            await reader.StartAsync();
            Running = true;
            Checks.Set("Mirror", "camera started: " + group.DisplayName);
        }
        catch (UnauthorizedAccessException) { Denied = true; Checks.Set("Mirror", "camera access denied"); Cleanup(); }
        catch (Exception e) { Problem = "Couldn't start the camera"; Checks.Set("Mirror", "FAILED: " + e.Message); Log.Error("Camera: " + e); Cleanup(); }
        finally { gate.Release(); Ui.OnUI(() => Changed?.Invoke()); }
    }

    void OnFrame(MediaFrameReader r, MediaFrameArrivedEventArgs e)
    {
        using var f = r.TryAcquireLatestFrame();
        var sb = f?.VideoMediaFrame?.SoftwareBitmap;
        if (sb == null || busyFrame) return;
        var copy = SoftwareBitmap.Convert(sb, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        var old = Interlocked.Exchange(ref latest, copy);
        busyFrame = true;
        Ui.OnUI(async () =>
        {
            try
            {
                var src = new SoftwareBitmapSource();
                SoftwareBitmap? bmp = latest;
                if (bmp != null) { await src.SetBitmapAsync(SoftwareBitmap.Copy(bmp)); Frame?.Invoke(src); }
                if (!Ready) { Ready = true; Changed?.Invoke(); }
            }
            catch { }
            finally { busyFrame = false; }
        });
        old?.Dispose();
    }

    public async void Stop()
    {
        wanted = false;
        if (Recording) await StopRecording();
        await gate.WaitAsync();
        try { if (reader != null) await reader.StopAsync(); } catch { }
        finally { Cleanup(); gate.Release(); Ui.OnUI(() => Changed?.Invoke()); }
    }

    void Cleanup()
    {
        try { if (reader != null) reader.FrameArrived -= OnFrame; reader?.Dispose(); } catch { }
        try { cap?.Dispose(); } catch { }
        reader = null; cap = null; Running = false; Ready = false;
    }

    static async Task<StorageFolder> Folder(KnownLibraryId lib)
    {
        var root = lib == KnownLibraryId.Pictures ? Environment.GetFolderPath(Environment.SpecialFolder.MyPictures) : Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
        var dir = System.IO.Path.Combine(root, "Brimly");
        Directory.CreateDirectory(dir);
        return await StorageFolder.GetFolderFromPathAsync(dir);
    }

    public async void TakePhoto()
    {
        var bmp = latest;
        if (bmp == null) return;
        try
        {
            var folder = await Folder(KnownLibraryId.Pictures);
            var file = await folder.CreateFileAsync($"Brimly {DateTime.Now:yyyy-MM-dd 'at' HH.mm.ss}.jpg", CreationCollisionOption.GenerateUniqueName);
            using (var s = await file.OpenAsync(FileAccessMode.ReadWrite))
            {
                var enc = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, s);
                enc.SetSoftwareBitmap(SoftwareBitmap.Convert(bmp, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore));
                enc.BitmapTransform.Flip = BitmapFlip.Horizontal;     // save it the way the mirror shows it
                await enc.FlushAsync();
            }
            LastSaved = file.Path;
            Rewind.Shared.Add("file", "Mirror photo", file.Name, file.Path);
            Log.Info("Mirror photo saved");
        }
        catch (Exception e) { Log.Warn("Photo: " + e.Message); }
        Changed?.Invoke();
    }

    public async void ToggleRecording()
    {
        if (Recording) { await StopRecording(); return; }
        if (cap == null) return;
        try
        {
            var folder = await Folder(KnownLibraryId.Videos);
            recFile = await folder.CreateFileAsync($"Brimly {DateTime.Now:yyyy-MM-dd 'at' HH.mm.ss}.mp4", CreationCollisionOption.GenerateUniqueName);
            rec = await cap.PrepareLowLagRecordToStorageFileAsync(MediaEncodingProfile.CreateMp4(VideoEncodingQuality.HD720p), recFile);
            await rec.StartAsync();
            Recording = true; RecordStart = DateTime.Now;
            NotchModel.Shared.HoldOpen = true;
        }
        catch (Exception e) { Log.Warn("Record: " + e.Message); Recording = false; }
        Changed?.Invoke();
    }

    async Task StopRecording()
    {
        try { if (rec != null) { await rec.FinishAsync(); } }
        catch (Exception e) { Log.Warn("Stop record: " + e.Message); }
        rec = null; Recording = false; RecordStart = null;
        NotchModel.Shared.HoldOpen = false;
        if (recFile != null) { LastSaved = recFile.Path; Rewind.Shared.Add("file", "Mirror video", recFile.Name, recFile.Path); }
        Ui.OnUI(() => Changed?.Invoke());
    }
}
