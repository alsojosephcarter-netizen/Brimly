namespace Brimly.Notch;

/// One clipboard history entry: some text, or a file.
public sealed record ClipItem(string Kind, string Value)
{
    public bool IsFile => Kind == "file";
}

/// Clipboard history (the Clipboard page). Saved on this PC only, at most 40 items.
public sealed partial class NotchModel
{
    public List<ClipItem> Clips = new();
    public string? CopiedNote;
    /// The clipboard change Brimly made itself (so it isn't added again).
    public uint OwnCopy;

    void LoadClips()
    {
        Clips = Store.Load("clips", new List<ClipItem>())
            .Where(c => !c.IsFile || File.Exists(c.Value) || Directory.Exists(c.Value)).ToList();
    }

    public void AddClip(ClipItem item)
    {
        if (!item.IsFile && string.IsNullOrWhiteSpace(item.Value)) return;
        Clips.RemoveAll(c => c == item);
        Clips.Insert(0, item);
        if (Clips.Count > 40) Clips.RemoveRange(40, Clips.Count - 40);
        Store.Save("clips", Clips);
        Notify();
    }

    public void RemoveClip(ClipItem item)
    {
        Clips.Remove(item);
        Store.Save("clips", Clips);
        Notify();
    }

    public void ClearClips()
    {
        Clips.Clear();
        Store.Save("clips", Clips);
        Notify();
    }

    public void CopyClip(ClipItem item)
    {
        Services.ClipboardWatch.Copy(item);
        CopiedNote = "Copied";
        Notify();
        Ui.Delay(1.2, () => { CopiedNote = null; Notify(); });
    }
}
