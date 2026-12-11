using System.Runtime.InteropServices;
using Brimly.Notch;
using static Brimly.Native;

namespace Brimly.Services;

/// A hidden window that receives Windows' system messages: screens changing, sleep and wake,
/// lock and unlock, dark/light mode, USB drives, the clipboard, and clicks on the tray icon.
public static class SystemMessages
{
    public static IntPtr Hwnd { get; private set; }
    public static event Action? DisplayChanged, Resumed, PowerChanged, Locked, Unlocked, ThemeChanged, ClipboardChanged;
    public static event Action<char, bool>? DriveChanged;     // letter, arrived
    static WndProc? proc;            // kept alive: Windows calls it
    public const uint WM_TRAY = 0x8001;

    public static void Start()
    {
        if (Hwnd != IntPtr.Zero) return;
        proc = Proc;
        var wc = new WNDCLASSEX
        {
            cbSize = (uint)Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = GetModuleHandle(null), lpszClassName = "BrimlySystemMessages",
        };
        RegisterClassEx(ref wc);
        // A real (never shown) top-level window: message-only windows don't get broadcasts.
        Hwnd = CreateWindowEx((uint)WS_EX_TOOLWINDOW, "BrimlySystemMessages", "Brimly", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, wc.hInstance, IntPtr.Zero);
        if (Hwnd == IntPtr.Zero) { Checks.Set("System messages", "FAILED to create window"); return; }
        bool clip = AddClipboardFormatListener(Hwnd);
        bool wts = WTSRegisterSessionNotification(Hwnd, 0);
        Checks.Set("System messages", $"ok (clipboard listener {clip}, lock/unlock {wts})");
    }

    static IntPtr Proc(IntPtr h, uint msg, IntPtr w, IntPtr l)
    {
        try
        {
            switch (msg)
            {
                case 0x7E: Raise(DisplayChanged); break;                                  // WM_DISPLAYCHANGE
                case 0x218:                                                                // WM_POWERBROADCAST
                    if (w == 0x12 || w == 0x7) Raise(Resumed);
                    if (w == 0xA) Raise(PowerChanged);
                    break;
                case 0x1A:                                                                 // WM_SETTINGCHANGE
                    if (l != IntPtr.Zero && Marshal.PtrToStringUni(l) == "ImmersiveColorSet") Raise(ThemeChanged);
                    break;
                case 0x2B1:                                                                // WM_WTSSESSION_CHANGE
                    if (w == 7) Raise(Locked);
                    if (w == 8) Raise(Unlocked);
                    break;
                case 0x31D: Raise(ClipboardChanged); break;                               // WM_CLIPBOARDUPDATE
                case 0x219:                                                                // WM_DEVICECHANGE
                    if ((w == 0x8000 || w == 0x8004) && l != IntPtr.Zero && Marshal.ReadInt32(l, 4) == 2)   // DBT_DEVTYP_VOLUME
                    {
                        uint mask = (uint)Marshal.ReadInt32(l, 12);
                        for (int i = 0; i < 26; i++)
                            if ((mask & (1u << i)) != 0) { char c = (char)('A' + i); bool arrived = w == 0x8000; Ui.OnUI(() => DriveChanged?.Invoke(c, arrived)); }
                    }
                    break;
                case WM_TRAY:
                    int ev = (int)(l.ToInt64() & 0xFFFF);
                    if (ev == 0x202) Ui.OnUI(Tray.LeftClick);         // WM_LBUTTONUP
                    if (ev == 0x205 || ev == 0x7B) Tray.ShowMenu();      // WM_RBUTTONUP / WM_CONTEXTMENU
                    break;
            }
        }
        catch (Exception e) { Log.Error("Message: " + e.Message); }
        return DefWindowProc(h, msg, w, l);
    }

    static void Raise(Action? a) { if (a != null) Ui.OnUI(a); }
}

/// The icon in the notification area: the Windows way to reach Settings or quit an app that has no window.
public static class Tray
{
    static NOTIFYICONDATA data;
    static bool added;

    public static void Start()
    {
        SystemMessages.Start();
        var icoPath = Path.Combine(AppContext.BaseDirectory, "Assets", "Brimly.ico");
        var icon = LoadImage(IntPtr.Zero, icoPath, 1, 16, 16, 0x10);     // IMAGE_ICON, LR_LOADFROMFILE
        data = new NOTIFYICONDATA
        {
            cbSize = Marshal.SizeOf<NOTIFYICONDATA>(), hWnd = SystemMessages.Hwnd, uID = 1,
            uFlags = 0x1 | 0x2 | 0x4, uCallbackMessage = (int)SystemMessages.WM_TRAY, hIcon = icon, szTip = "Brimly",
            szInfo = "", szInfoTitle = "",
        };
        added = Shell_NotifyIcon(0, ref data);
        Checks.Set("Tray icon", added ? "shown" : "FAILED");
    }

    public static void Stop() { if (added) Shell_NotifyIcon(2, ref data); added = false; }

    public static void LeftClick() => Settings.SettingsWindow.Show();

    public static void ShowMenu()
    {
        var menu = CreatePopupMenu();
        AppendMenu(menu, 0, (UIntPtr)1, "Settings…");
        AppendMenu(menu, 0, (UIntPtr)2, "Save report for the tester");
        AppendMenu(menu, 0, (UIntPtr)3, "Run setup again…");
        AppendMenu(menu, 0x800, UIntPtr.Zero, null);
        AppendMenu(menu, 0, (UIntPtr)4, "Quit Brimly");
        GetCursorPos(out var p);
        SetForegroundWindow(SystemMessages.Hwnd);
        int cmd = TrackPopupMenu(menu, 0x100 | 0x8, p.X, p.Y, 0, SystemMessages.Hwnd, IntPtr.Zero);   // TPM_RETURNCMD | TPM_BOTTOMALIGN
        DestroyMenu(menu);
        Ui.OnUI(() =>
        {
            switch (cmd)
            {
                case 1: Settings.SettingsWindow.Show(); break;
                case 2: Report.SaveToDesktop(showResult: true); break;
                case 3: Settings.SetupWindow.Show(); break;
                case 4: App.Quit(); break;
            }
        });
    }
}
