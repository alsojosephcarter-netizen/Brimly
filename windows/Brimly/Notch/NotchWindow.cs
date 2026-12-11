using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;
using static Brimly.Native;

namespace Brimly.Notch;

/// The notch's window: borderless, see-through, always on top, never in the taskbar or Alt+Tab,
/// hanging from the top-centre of the screen. Hover is checked by polling the pointer (like the
/// Mac app's checkHover): fast when the pointer is near the top middle, slow otherwise.
///
/// Clicks: only the notch's own shape takes clicks. Everything else in the window is cut away with
/// a window region (SetWindowRgn), so clicks next to the notch reach the app underneath.
public sealed class NotchWindow
{
    public static NotchWindow? Instance { get; private set; }
    public NotchModel Model { get; private set; } = null!;
    Window win = null!;
    IntPtr hwnd;
    public IntPtr Hwnd => hwnd;
    NotchView view = null!;
    Microsoft.UI.Dispatching.DispatcherQueueTimer? hover;
    bool hot = true;
    DateTime? outsideSince;
    double scale = 1;
    RECT placed, monitorRect;
    IntPtr monitor;
    bool hiddenForFullScreen;
    IntPtr previousForeground;
    bool keyboardTaken;
    RECT lastRegion;
    bool appBar;

    public IntPtr Handle => hwnd;
    public double Scale => scale;
    /// The space the notch can grow into, in screen points (the window's size).
    public double RoomW = 1300, RoomH = 780;
    public RECT Monitor => monitorRect;

    public void Start()
    {
        Instance = this;
        Model = new NotchModel();
        win = new Window { Title = "Brimly" };
        try { win.SystemBackdrop = new WinUIEx.TransparentTintBackdrop(); Checks.Set("Window transparency", "TransparentTintBackdrop set"); }
        catch (Exception e) { Checks.Set("Window transparency", "FAILED: " + e.Message); }
        view = new NotchView(Model);
        var root = new Grid { Background = null };
        root.Children.Add(view.Root);
        win.Content = root;
        hwnd = WinRT.Interop.WindowNative.GetWindowHandle(win);

        var aw = win.AppWindow;
        if (aw.Presenter is OverlappedPresenter p)
        {
            p.SetBorderAndTitleBar(false, false);
            p.IsResizable = false; p.IsMaximizable = false; p.IsMinimizable = false;
            p.IsAlwaysOnTop = true;
        }
        aw.IsShownInSwitchers = false;
        // A plain pop-up: no frame, no rounded Windows 11 corners or border, no taskbar button,
        // never takes the keyboard unless a page with a text box is open.
        SetWindowLongPtr(hwnd, GWL_STYLE, new IntPtr(unchecked((int)(WS_POPUP | WS_VISIBLE))));
        var ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
        ex = (ex | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST) & ~WS_EX_APPWINDOW;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(ex));
        int v = DWMWCP_DONOTROUND; DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref v, 4);
        int none = unchecked((int)0xFFFFFFFE); DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref none, 4);
        int off = 1; DwmSetWindowAttribute(hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, ref off, 4);

        Model.Changed += OnModelChanged;
        Model.CloseRequested += OnCloseRequested;
        Model.OpenSettings = () => { Model.HoldClosed = true; Model.BeginClose(); Settings.SettingsWindow.Show(); };
        Model.RequestOpen = () => OpenNotch(fromBar: true);
        CollapsedView.EyeCenter = () => new Point(placed.Left + view.WindowWidth / 2 * scale, placed.Top + (Prefs.S.Island ? 6 : 0) * scale + NotchModel.BarHeight / 2 * scale);
        Prefs.Changed += OnPrefsChanged;

        Place();
        win.Activate();                 // WinUI needs this once to draw; the notch then gives focus back
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        UpdateRegion(force: true);
        Checks.Set("Notch window", $"created, monitor {monitorRect} scale {scale:0.##}");

        Services.SystemMessages.Start();
        Services.SystemMessages.DisplayChanged += () => Ui.OnUI(() => { Place(); UpdateRegion(force: true); });
        Services.Boot.StartAll(Model);
        hover = App.UI.CreateTimer();
        hover.Tick += (_, _) => { try { CheckHover(); } catch (Exception e) { Log.Error("Hover: " + e); } };
        SetHot(true);
        Ui.Every(1, EverySecond);
        Animator.Settled += () => UpdateRegion();
        SyncAppBar();
    }

    // MARK: Placement (screens, scaling)

    /// Picks the screen, works out its scaling (125%, 150%…) and puts the window at its top centre.
    public void Place()
    {
        IntPtr mon;
        if (Prefs.S.Screen == ScreenChoice.FollowMouse && !Model.Expanded)
        {
            GetCursorPos(out var c);
            mon = MonitorFromPoint(c, MONITOR_DEFAULTTONEAREST);
        }
        else mon = MonitorFromPoint(new POINT { X = 0, Y = 0 }, MONITOR_DEFAULTTOPRIMARY);
        var mi = new MONITORINFOEX { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<MONITORINFOEX>() };
        if (!GetMonitorInfo(mon, ref mi)) return;
        double s = ScaleFor(mon);
        var r = mi.rcMonitor;
        double dipW = Prefs.S.TopBar ? r.Width / s : Math.Min(1300, r.Width / s);
        double dipH = Math.Min(780, r.Height / s);
        RoomW = dipW; RoomH = dipH;
        int pw = (int)Math.Round(dipW * s), ph = (int)Math.Round(dipH * s);
        int x = r.Left + (r.Width - pw) / 2, y = r.Top;
        bool moved = monitor != mon || Math.Abs(scale - s) > 0.001 || placed.Left != x || placed.Width != pw || placed.Height != ph;
        monitor = mon; monitorRect = r; scale = s;
        if (!moved) return;
        placed = new RECT { Left = x, Top = y, Right = x + pw, Bottom = y + ph };
        SetWindowPos(hwnd, HWND_TOPMOST, x, y, pw, ph, SWP_NOACTIVATE);
        // The window's own scale can lag a moment behind after moving to another screen.
        uint wd = GetDpiForWindow(hwnd);
        if (wd > 0) scale = wd / 96.0;
        view.WindowWidth = pw / scale;
        view.Root.Width = pw / scale;
        view.Root.Height = ph / scale;
        view.Rebuild();
        Log.Info($"Placed on {mi.szDevice} {r} scale {scale:0.##} window {placed}");
        SyncAppBar();
    }

    // MARK: Hover

    void SetHot(bool h)
    {
        if (hover == null || (hover.IsRunning && h == hot)) return;
        hot = h;
        hover.Stop();
        hover.Interval = TimeSpan.FromMilliseconds(h ? 16 : 200);
        hover.Start();
    }

    /// Where the pointer is, in the window's own units (DIPs).
    Point PointerLocal()
    {
        GetCursorPos(out var c);
        return new Point((c.X - placed.Left) / scale, (c.Y - placed.Top) / scale);
    }

    void CheckHover()
    {
        var p = PointerLocal();
        var m = Model;
        var prefs = Prefs.S;
        double cx = view.WindowWidth / 2;
        bool near = p.Y < 260 && p.Y > -20 && (prefs.TopBar || Math.Abs(p.X - cx) < 520) && p.X > -50 && p.X < view.WindowWidth + 50;
        SetHot(near || m.Expanded || m.Closing || m.Activity != null || view.Animating);
        UpdateRegion();
        if (hiddenForFullScreen) return;

        var pill = view.PillRect();
        var big = view.BigRect();
        if (m.Closing) return;
        if (m.Expanded)
        {
            m.TickActivity(false);
            // Recording a video or choosing files: the notch stays open.
            if (big.Contains(p) || m.HoldOpen || Services.Camera.Shared.Recording) outsideSince = null;
            else if (outsideSince is DateTime t)
            {
                if ((DateTime.Now - t).TotalSeconds > 0.25) { outsideSince = null; m.BeginClose(); }
            }
            else outsideSince = DateTime.Now;
            return;
        }
        bool over = !prefs.TopBar && pill.Contains(p);
        m.TickActivity(over || (prefs.TopBar && big.Contains(p)));
        if (prefs.TopBar) return;                      // Top Bar: nothing opens on hover; its buttons do
        if (m.HoldClosed) { if (over) return; m.HoldClosed = false; }
        if (m.Activity?.Style == LiveActivity.Kind.Banner) return;     // banners stay clickable
        if (over) OpenNotch();
    }

    /// Opens the notch (openNotch in main.swift).
    public void OpenNotch(bool fromBar = false)
    {
        var m = Model;
        if (!fromBar)
        {
            if (m.MirrorLive && m.Page == Page.Home) { m.NavForward = true; m.Page = Page.Mirror; }
            else if (Services.ClaudeHub.Shared.Asks.Count > 0 && m.Page == Page.Home) { m.NavForward = true; m.Page = Page.Claude; }
            else if (Services.NotchPlayer.Shared.Playing && m.Page == Page.Home) { m.NavForward = true; m.Page = Page.Player; }
        }
        m.Expanded = true;
        outsideSince = null;
        UpdateRegion(force: true);
        m.Notify();
        Services.Media.Shared.Refresh();
        if (prefsWantsWeather()) Services.Weather.Shared.Refresh();
        static bool prefsWantsWeather() => Prefs.S.LeftWidget == WidgetKind.Weather || Prefs.S.RightWidget == WidgetKind.Weather;
    }

    void OnCloseRequested()
    {
        double d = Prefs.S.ReduceMotion ? 0.2 : 0.58;
        GiveKeyboardBack();
        Ui.Delay(d, () => { if (Model.Closing) Model.FinishClose(); });
    }

    void OnModelChanged()
    {
        view.Rebuild();
        UpdateRegion();
        if (!Model.Expanded || Model.Closing) GiveKeyboardBack();
    }

    void OnPrefsChanged()
    {
        view.ApplyTheme();
        Place();
        SyncAppBar();
        // Bouncy, so changing the length stretches the notch into place.
        view.Rebuild();
        UpdateRegion(force: true);
    }

    // MARK: Click-through (window region)

    void UpdateRegion(bool force = false)
    {
        var m = Model;
        Rect r;
        var shape = view.ShapeRect;
        if (Prefs.S.TopBar)
        {
            r = view.BigRect();
        }
        else if (m.Expanded || m.Closing)
        {
            r = view.BigRect();
            r.Union(shape);
            r = new Rect(r.X - 30, r.Y, r.Width + 60, r.Height + 40);      // room for the shadow
        }
        else
        {
            r = view.PillRect();
            r.Union(shape);
            if (view.Animating && lastRegion.Width > 0)
                r.Union(new Rect((lastRegion.Left) / scale, lastRegion.Top / scale, lastRegion.Width / scale, lastRegion.Height / scale));
        }
        if (view.PetRect is Rect pet) r.Union(pet);
        var px = new RECT
        {
            Left = (int)Math.Floor(Math.Max(0, r.X) * scale), Top = 0,
            Right = (int)Math.Ceiling(Math.Min(view.WindowWidth, r.Right) * scale), Bottom = (int)Math.Ceiling(r.Bottom * scale) + 1,
        };
        if (!force && px.Left == lastRegion.Left && px.Right == lastRegion.Right && px.Bottom == lastRegion.Bottom) return;
        lastRegion = px;
        var rgn = CreateRectRgn(px.Left, px.Top, px.Right, px.Bottom);
        if (SetWindowRgn(hwnd, rgn, true) == 0) { DeleteObject(rgn); Log.Warn("SetWindowRgn failed"); }
    }

    // MARK: Keyboard

    /// Pages with a text box (Search, NotchBrowse, AI, Notes, Notch to Notch) take the keyboard
    /// while they're open; otherwise the notch never steals it from the app you're using.
    public void KeyboardFor(Pages.NotchPage? page)
    {
        if (page != null && page.WantsKeyboard && Model.Expanded && !Model.Closing) TakeKeyboard(page.FocusTarget);
        else GiveKeyboardBack();
    }

    void TakeKeyboard(Control? focus)
    {
        if (!keyboardTaken)
        {
            var fg = GetForegroundWindow();
            if (fg != hwnd) previousForeground = fg;
            var ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64() & ~WS_EX_NOACTIVATE;
            SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(ex));
            ForceForeground(hwnd);
            win.Activate();
            keyboardTaken = true;
        }
        if (focus != null) Ui.Delay(0.05, () => focus.Focus(FocusState.Programmatic));
    }

    public void GiveKeyboardBack()
    {
        if (!keyboardTaken) return;
        keyboardTaken = false;
        var ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64() | WS_EX_NOACTIVATE;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(ex));
        if (previousForeground != IntPtr.Zero && IsWindowVisible(previousForeground)) SetForegroundWindow(previousForeground);
        previousForeground = IntPtr.Zero;
    }

    // MARK: Every second: timers, screens, full-screen apps, staying on top

    void EverySecond()
    {
        Model.CheckTimers();
        if (Model.Expanded && (Model.Page == Page.System || Prefs.S.LeftWidget == WidgetKind.System || Prefs.S.RightWidget == WidgetKind.System))
        {
            Services.SystemStats.Read(Model);
            Model.Notify();
        }
        if (!Model.Expanded) Place();
        CheckFullScreen();
        if (!hiddenForFullScreen) SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    }

    /// Whether a game, video or slideshow fills the notch's screen right now (used by break reminders too).
    public bool FullScreenInFront
    {
        get
        {
            if (SHQueryUserNotificationState(out int st) == 0 && (st == QUNS_RUNNING_D3D_FULL_SCREEN || st == QUNS_PRESENTATION_MODE)) return true;
            var fg = GetForegroundWindow();
            if (fg == IntPtr.Zero || fg == hwnd || fg == GetShellWindow() || fg == GetDesktopWindow()) return false;
            var cls = ClassName(fg);
            if (cls is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd" || !GetWindowRect(fg, out var wr)) return false;
            var mr = monitorRect;
            return wr.Left <= mr.Left && wr.Top <= mr.Top && wr.Right >= mr.Right && wr.Bottom >= mr.Bottom;
        }
    }

    /// Hides the notch while a game, video or slideshow fills the screen it's on.
    void CheckFullScreen()
    {
        bool fs = false;
        if (Prefs.S.HideInFullScreen && !Model.Expanded)
        {
            if (SHQueryUserNotificationState(out int st) == 0 && (st == QUNS_RUNNING_D3D_FULL_SCREEN || st == QUNS_PRESENTATION_MODE)) fs = true;
            var fg = GetForegroundWindow();
            if (!fs && fg != IntPtr.Zero && fg != hwnd && fg != GetShellWindow() && fg != GetDesktopWindow())
            {
                var cls = ClassName(fg);
                if (cls is not ("Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd") && GetWindowRect(fg, out var wr))
                {
                    var mr = monitorRect;
                    fs = wr.Left <= mr.Left && wr.Top <= mr.Top && wr.Right >= mr.Right && wr.Bottom >= mr.Bottom;
                }
            }
        }
        if (fs == hiddenForFullScreen) return;
        hiddenForFullScreen = fs;
        ShowWindow(hwnd, fs ? SW_HIDE : SW_SHOWNOACTIVATE);
        Log.Info(fs ? "Full screen app: notch hidden" : "Full screen ended: notch back");
    }

    // MARK: Top Bar reserves the top strip (like the taskbar)

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct APPBARDATA { public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge; public RECT rc; public IntPtr lParam; }
    [System.Runtime.InteropServices.DllImport("shell32.dll")] static extern uint SHAppBarMessage(uint msg, ref APPBARDATA d);

    void SyncAppBar()
    {
        bool want = Prefs.S.TopBar;
        var d = new APPBARDATA { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<APPBARDATA>(), hWnd = hwnd, uEdge = 1 };
        try
        {
            if (want)
            {
                if (!appBar) { d.uCallbackMessage = RegisterWindowMessage("BrimlyAppBar"); SHAppBarMessage(0, ref d); appBar = true; }
                d.rc = new RECT { Left = monitorRect.Left, Top = monitorRect.Top, Right = monitorRect.Right, Bottom = monitorRect.Top + (int)Math.Round(NotchModel.BarHeight * scale) };
                SHAppBarMessage(2, ref d);
                d.rc.Bottom = d.rc.Top + (int)Math.Round(NotchModel.BarHeight * scale);
                SHAppBarMessage(3, ref d);
                Checks.Set("Top Bar space", "reserved " + d.rc);
            }
            else if (appBar) { SHAppBarMessage(1, ref d); appBar = false; }
        }
        catch (Exception e) { Log.Warn("AppBar: " + e.Message); }
    }

    public void Shutdown()
    {
        if (appBar) { var d = new APPBARDATA { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<APPBARDATA>(), hWnd = hwnd }; SHAppBarMessage(1, ref d); }
    }
}
