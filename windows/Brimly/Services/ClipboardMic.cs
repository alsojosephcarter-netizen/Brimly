using Brimly.Notch;
using NAudio.CoreAudioApi;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace Brimly.Services;

/// Watches the clipboard for the Clipboard page and the "Copied" live activity.
public static class ClipboardWatch
{
    static NotchModel m = null!;
    static bool ownCopy;

    public static void Start(NotchModel model)
    {
        m = model;
        SystemMessages.ClipboardChanged += OnChanged;
        Checks.Set("Clipboard", "watching");
    }

    static async void OnChanged()
    {
        if (ownCopy) { ownCopy = false; return; }
        if (!Prefs.S.IsOn(Feature.Clipboard) && !Prefs.S.IsOn(ActivityKind.Clipboard)) return;
        try
        {
            var c = Clipboard.GetContent();
            if (c.Contains(StandardDataFormats.StorageItems))
            {
                var items = await c.GetStorageItemsAsync();
                foreach (var i in items) m.AddClip(new ClipItem("file", i.Path));
                if (items.Count > 0)
                    m.Show(new LiveActivity { Key = "copied", Icon = G.Copy, Color = C.Orange, Title = "Copied",
                                              Detail = items.Count == 1 ? items[0].Name : $"{items.Count} files" });
                Rewind.Shared.Add("copy", items.Count == 1 ? items[0].Name : $"{items.Count} files", "Copied", items.Count > 0 ? items[0].Path : "");
            }
            else if (c.Contains(StandardDataFormats.Text))
            {
                var t = await c.GetTextAsync();
                if (string.IsNullOrWhiteSpace(t)) return;
                m.AddClip(new ClipItem("text", t));
                var flat = t.Replace('\n', ' ').Replace('\r', ' ').Trim();
                m.Show(new LiveActivity { Key = "copied", Icon = G.Copy, Color = C.Orange, Title = "Copied",
                                          Detail = flat.Length > 28 ? flat[..28] + "…" : flat });
                Rewind.Shared.Add("copy", flat.Length > 60 ? flat[..60] + "…" : flat, "Copied text", t);
            }
            else if (c.Contains(StandardDataFormats.Bitmap))
                m.Show(new LiveActivity { Key = "copied", Icon = G.Photo, Color = C.Orange, Title = "Copied", Detail = "Image" });
        }
        catch (Exception e) { Log.Warn("Clipboard read: " + e.Message); }
    }

    public static async void Copy(ClipItem item)
    {
        try
        {
            var p = new DataPackage();
            if (item.IsFile)
            {
                IStorageItem si = Directory.Exists(item.Value) ? await StorageFolder.GetFolderFromPathAsync(item.Value) : await StorageFile.GetFileFromPathAsync(item.Value);
                p.SetStorageItems(new[] { si });
            }
            else p.SetText(item.Value);
            ownCopy = true;
            Clipboard.SetContent(p);
            Clipboard.Flush();
        }
        catch (Exception e) { Log.Warn("Copy: " + e.Message); }
    }

    public static void CopyText(string text)
    {
        try
        {
            var p = new DataPackage(); p.SetText(text);
            ownCopy = true;
            Clipboard.SetContent(p);
            Clipboard.Flush();
        }
        catch (Exception e) { Log.Warn("Copy text: " + e.Message); }
    }
}

/// Mutes the microphone for every app, by muting every recording device (Core Audio). It never
/// listens to the mic. Muted devices are unmuted again when you tap again or quit Brimly.
public sealed class MicMute
{
    public static MicMute Shared { get; } = new();
    NotchModel? m;
    readonly List<string> mutedByUs = new();
    public bool Muted => m?.MicMuted ?? false;

    public void Start(NotchModel model)
    {
        m = model;
        using var en = new MMDeviceEnumerator();
        int n = en.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active).Count;
        Checks.Set("Mic mute", $"{n} microphone(s) found");
    }

    public void Toggle()
    {
        if (m == null) return;
        bool mute = !m.MicMuted;
        int done = 0;
        try
        {
            using var en = new MMDeviceEnumerator();
            foreach (var d in en.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active))
            {
                try
                {
                    if (mute)
                    {
                        if (!d.AudioEndpointVolume.Mute) { d.AudioEndpointVolume.Mute = true; mutedByUs.Add(d.ID); }
                        done++;
                    }
                    else if (mutedByUs.Contains(d.ID) || d.AudioEndpointVolume.Mute) { d.AudioEndpointVolume.Mute = false; done++; }
                }
                finally { d.Dispose(); }
            }
            if (!mute) mutedByUs.Clear();
        }
        catch (Exception e) { Log.Warn("Mic mute: " + e.Message); }
        if (mute && done == 0)
        {
            m.Show(new LiveActivity { Key = "mic-none", Icon = G.MicOff, Color = C.Orange, Title = "No microphone found", Duration = 2.5 });
            return;
        }
        m.MicMuted = mute;
        Log.Info($"Mic mute {(mute ? "on" : "off")} on {done} device(s)");
        m.Show(new LiveActivity { Key = "mic-mute", Icon = mute ? G.MicOff : G.Mic, Color = mute ? C.Red : C.White,
                                  Title = mute ? "Microphone muted" : "Microphone on", Detail = mute ? "Every app" : "", Duration = 2 });
        m.Notify();
    }

    public void RestoreOnQuit()
    {
        if (mutedByUs.Count == 0) return;
        using var en = new MMDeviceEnumerator();
        foreach (var d in en.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.All))
            if (mutedByUs.Contains(d.ID)) try { d.AudioEndpointVolume.Mute = false; } catch { }
        mutedByUs.Clear();
    }
}
