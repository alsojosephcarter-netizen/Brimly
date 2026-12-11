using System.Runtime.InteropServices;
using Brimly.Notch;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage.Pickers;

namespace Brimly.Services;

// ---------------------------------------------------------------- Notes
public sealed class Note
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Text { get; set; } = "";
    public DateTime Updated { get; set; } = DateTime.Now;
    public string Title
    {
        get
        {
            var first = Text.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.Length > 0) ?? "";
            return first.Length == 0 ? "New note" : first;
        }
    }
}

/// Quick Notes, saved on this PC as you type (NotesStore in Notes.swift).
public sealed class Notes
{
    public static Notes Shared { get; } = new();
    public List<Note> All { get; private set; }
    public string? Selected;
    bool dirty;

    Notes()
    {
        All = Store.Load("notes", new List<Note>());
        if (All.Count == 0) All.Add(new Note());
        Selected = All[0].Id;
    }

    public Note Current => All.FirstOrDefault(n => n.Id == Selected) ?? All[0];

    public void Update(string id, string text)
    {
        int i = All.FindIndex(n => n.Id == id);
        if (i < 0 || All[i].Text == text) return;
        All[i].Text = text; All[i].Updated = DateTime.Now;
        if (i != 0) { var n = All[i]; All.RemoveAt(i); All.Insert(0, n); }
        Save();
    }
    public void Add()
    {
        var empty = All.FirstOrDefault(n => string.IsNullOrWhiteSpace(n.Text));
        if (empty != null) { Selected = empty.Id; return; }
        var note = new Note();
        All.Insert(0, note); Selected = note.Id; Save();
    }
    public void Delete(string id)
    {
        All.RemoveAll(n => n.Id == id);
        if (All.Count == 0) All.Add(new Note());
        if (Selected == id) Selected = All[0].Id;
        Save();
    }
    void Save()
    {
        if (dirty) return;
        dirty = true;
        Ui.Delay(0.4, Flush);
    }
    public void Flush() { dirty = false; Store.Save("notes", All); }
}

// ---------------------------------------------------------------- Pinned apps
/// Six slots of favourite apps (Apps.swift). On Windows you can pin programs (.exe), Start menu
/// shortcuts (.lnk) or Store apps' shortcuts.
public static class PinnedApps
{
    public const int Slots = 6;
    public static List<string> All = Store.Load("pinned", new List<string>()).Where(p => File.Exists(p)).ToList();
    static void Save() => Store.Save("pinned", All);

    public static string Name(string path)
    {
        try
        {
            var info = System.Diagnostics.FileVersionInfo.GetVersionInfo(path);
            if (Path.GetExtension(path).Equals(".exe", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(info.FileDescription)) return info.FileDescription!;
        }
        catch { }
        return Path.GetFileNameWithoutExtension(path);
    }

    public static void Pin(string path)
    {
        if (All.Contains(path, StringComparer.OrdinalIgnoreCase) || All.Count >= Slots) return;
        All.Add(path); Save(); NotchModel.Shared.Notify();
    }
    public static void Unpin(string path) { All.RemoveAll(p => p.Equals(path, StringComparison.OrdinalIgnoreCase)); Save(); NotchModel.Shared.Notify(); }

    public static async void Choose()
    {
        var m = NotchModel.Shared;
        m.HoldOpen = true;
        try
        {
            var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.ComputerFolder, ViewMode = PickerViewMode.List, CommitButtonText = "Pin" };
            foreach (var e in new[] { ".exe", ".lnk", ".url", ".appref-ms" }) picker.FileTypeFilter.Add(e);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, Notch.NotchWindow.Instance!.Hwnd);
            var files = await picker.PickMultipleFilesAsync();
            foreach (var f in files) Pin(f.Path);
        }
        catch (Exception e) { Log.Warn("Pin picker: " + e.Message); }
        finally { m.HoldOpen = false; }
    }

    public static async void Launch(string path)
    {
        var m = NotchModel.Shared;
        Shell.Open(path);
        m.HoldClosed = true;
        m.BeginClose();
        BitmapImage? icon = null;
        try
        {
            var f = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
            using var t = await f.GetThumbnailAsync(Windows.Storage.FileProperties.ThumbnailMode.SingleItem, 32);
            icon = new BitmapImage(); await icon.SetSourceAsync(t);
        }
        catch { }
        Rewind.Shared.Add("app", Name(path), "Opened", path);
        m.Show(new LiveActivity { Key = "launch", Icon = G.Apps, Title = Name(path), Detail = "Opened", Duration = 2.6, TrailingImage = icon });
    }
}

// ---------------------------------------------------------------- Colour picker
public enum ColorFormat { Hex, RGB, HSL }

/// Pick any colour on screen (ScreenColorPicker in Colors.swift). macOS has a built-in magnifier for
/// this; on Windows Brimly shows its own small loupe beside the pointer. Click to pick, Esc or
/// right-click to cancel.
public sealed class ScreenColorPicker
{
    public static ScreenColorPicker Shared { get; } = new();
    public List<string> Recent = Store.Load("colors.recent", new List<string>());
    public ColorFormat Format = Store.Load("colors.format", ColorFormat.Hex);
    public bool Picking { get; private set; }

    Window? loupe;
    Border? swatch;
    TextBlock? label;
    IntPtr hook, loupeHwnd;
    Native.HookProc? proc;
    Microsoft.UI.Dispatching.DispatcherQueueTimer? follow;

    public void SetFormat(ColorFormat f) { Format = f; Store.Save("colors.format", f); }

    public void Pick()
    {
        if (Picking) return;
        var m = NotchModel.Shared;
        m.BeginClose();
        Ui.Delay(0.4, Begin);
    }

    void Begin()
    {
        Picking = true;
        swatch = new Border { Width = 44, Height = 44, CornerRadius = new CornerRadius(22), BorderThickness = new Thickness(3), BorderBrush = Ui.B(C.White) };
        label = Ui.Text("#000000", 11, Microsoft.UI.Text.FontWeights.SemiBold);
        label.FontFamily = Ui.Mono;
        var row = Ui.H(8, swatch, Ui.V(0, label, Ui.Text("Click to pick · Esc to cancel", 9, Microsoft.UI.Text.FontWeights.Normal, C.W(0.6))));
        row.VerticalAlignment = VerticalAlignment.Center;
        var root = new Border { Background = Ui.B(C.Black), CornerRadius = new CornerRadius(16), Padding = new Thickness(8), Child = row, RequestedTheme = ElementTheme.Dark };
        loupe = new Window { Content = root };
        loupeHwnd = WinRT.Interop.WindowNative.GetWindowHandle(loupe);
        long style = Native.GetWindowLongPtr(loupeHwnd, -16).ToInt64();
        Native.SetWindowLongPtr(loupeHwnd, -16, new IntPtr((style & ~0x00CF0000L) | unchecked((long)0x80000000)));   // WS_POPUP, no frame
        Native.SetWindowLongPtr(loupeHwnd, -20, new IntPtr(0x80 | 0x8 | 0x08000000));                                     // tool, topmost, no-activate
        try { var p = loupe.AppWindow.Presenter as Microsoft.UI.Windowing.OverlappedPresenter; p?.SetBorderAndTitleBar(false, false); } catch { }
        Move();
        Native.ShowWindow(loupeHwnd, 4);   // SW_SHOWNOACTIVATE
        proc = Hook;
        hook = Native.SetWindowsHookEx(14 /* WH_MOUSE_LL */, proc, Native.GetModuleHandle(null), 0);
        follow = Ui.Every(0.03, Move);
        Log.Info("Colour picker opened");
    }

    void Move()
    {
        if (loupe == null) return;
        if ((Native.GetKeyState(0x1B) & 0x8000) != 0) { End(null); return; }     // Esc
        Native.GetCursorPos(out var p);
        var hex = HexAt(p.X, p.Y);
        if (swatch != null) swatch.Background = Ui.B(C.Hex(hex));
        if (label != null) label.Text = Text(hex, Format);
        double s = Native.GetDpiForWindow(loupeHwnd) / 96.0; if (s <= 0) s = 1;
        int w = (int)(210 * s), h = (int)(62 * s);
        Native.SetWindowPos(loupeHwnd, new IntPtr(-1), p.X + (int)(22 * s), p.Y + (int)(22 * s), w, h, 0x10 | 0x40);
    }

    IntPtr Hook(int code, IntPtr w, IntPtr l)
    {
        if (code >= 0 && Picking)
        {
            int msg = w.ToInt32();
            if (msg == 0x201) { Native.GetCursorPos(out var p); var hex = HexAt(p.X, p.Y); Ui.OnUI(() => End(hex)); return new IntPtr(1); }   // left down: pick
            if (msg == 0x202) return new IntPtr(1);                                                                                         // swallow left up
            if (msg == 0x204) { Ui.OnUI(() => End(null)); return new IntPtr(1); }                                                         // right down: cancel
            if (msg == 0x205) return new IntPtr(1);
        }
        return Native.CallNextHookEx(hook, code, w, l);
    }

    void End(string? hex)
    {
        if (!Picking) return;
        Picking = false;
        follow?.Stop(); follow = null;
        if (hook != IntPtr.Zero) { Native.UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
        try { loupe?.Close(); } catch { }
        loupe = null;
        if (hex == null) return;
        Remember(hex);
        Copy(hex, announce: true);
    }

    static string HexAt(int x, int y)
    {
        var dc = Native.GetDC(IntPtr.Zero);
        uint c = Native.GetPixel(dc, x, y);
        Native.ReleaseDC(IntPtr.Zero, dc);
        int r = (int)(c & 0xFF), g = (int)((c >> 8) & 0xFF), b = (int)((c >> 16) & 0xFF);
        return $"#{r:X2}{g:X2}{b:X2}";
    }

    public void Remember(string hex)
    {
        Recent.RemoveAll(h => h == hex);
        Recent.Insert(0, hex);
        if (Recent.Count > 12) Recent.RemoveRange(12, Recent.Count - 12);
        Store.Save("colors.recent", Recent);
        NotchModel.Shared.Notify();
    }
    public void Clear() { Recent.Clear(); Store.Delete("colors.recent"); NotchModel.Shared.Notify(); }

    public void Copy(string hex, bool announce = false)
    {
        var text = Text(hex, Format);
        ClipboardWatch.CopyText(text);
        if (announce) NotchModel.Shared.Show(new LiveActivity { Key = "color-picked", Icon = G.Eyedropper, Color = C.Hex(hex), Title = "Copied " + text, Duration = 2.5 });
    }

    public static (int r, int g, int b) Rgb(string hex)
    {
        int v = Convert.ToInt32(hex.TrimStart('#'), 16);
        return ((v >> 16) & 255, (v >> 8) & 255, v & 255);
    }

    public static string Text(string hex, ColorFormat f)
    {
        var (r, g, b) = Rgb(hex);
        switch (f)
        {
            case ColorFormat.RGB: return $"rgb({r}, {g}, {b})";
            case ColorFormat.HSL:
                double rf = r / 255.0, gf = g / 255.0, bf = b / 255.0;
                double mx = Math.Max(rf, Math.Max(gf, bf)), mn = Math.Min(rf, Math.Min(gf, bf)), l = (mx + mn) / 2, d = mx - mn, h = 0, s = 0;
                if (d > 0)
                {
                    s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
                    if (mx == rf) h = (gf - bf) / d + (gf < bf ? 6 : 0);
                    else if (mx == gf) h = (bf - rf) / d + 2;
                    else h = (rf - gf) / d + 4;
                    h *= 60;
                }
                return $"hsl({Math.Round(h)}, {Math.Round(s * 100)}%, {Math.Round(l * 100)}%)";
            default: return hex;
        }
    }
}
