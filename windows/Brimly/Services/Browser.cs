using Brimly.Notch;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Web.WebView2.Core;

namespace Brimly.Services;

/// NotchBrowse: small browser windows that open from the notch and shrink back into it (Browser.swift).
/// On Windows the pages are drawn by Microsoft Edge WebView2 (built into Windows 11, and installed on
/// almost every Windows 10 PC). Website data is kept in %LOCALAPPDATA%\Brimly\WebView2.
public sealed class Browser
{
    public static Browser Shared { get; } = new();
    public readonly List<BrowserWindow> Windows = new();
    public List<Dictionary<string, string>> History = Store.Load("browse.history", new List<Dictionary<string, string>>());
    public static string DataDir => System.IO.Path.Combine(Log.Dir, "WebView2");

    public static string? WebView2Version()
    {
        try { return CoreWebView2Environment.GetAvailableBrowserVersionString(); } catch { return null; }
    }

    public static Uri? Target(string raw)
    {
        var s = raw.Trim();
        if (s.Length == 0) return null;
        if (Uri.TryCreate(s, UriKind.Absolute, out var u) && u.Scheme is "http" or "https" or "file" or "about") return u;
        if (!s.Contains(' '))
        {
            bool local = s.StartsWith("localhost") || s.StartsWith("127.0.0.1");
            if ((s.Contains('.') || local) && Uri.TryCreate((local ? "http://" : "https://") + s, UriKind.Absolute, out var w) && w.Host.Length > 0) return w;
        }
        var q = Uri.EscapeDataString(s);
        return new Uri(Prefs.S.SearchEngine switch
        {
            SearchEngine.DuckDuckGo => "https://duckduckgo.com/?q=" + q,
            SearchEngine.Bing => "https://www.bing.com/search?q=" + q,
            _ => "https://www.google.com/search?q=" + q,
        });
    }

    /// Opens a link: in a NotchBrowse window, or your usual browser if that's chosen in Settings.
    public static void Open(string url)
    {
        if (Prefs.S.BrowseInDefault || !Prefs.S.IsOn(Feature.Browse)) { Shell.Open(url); return; }
        if (Uri.TryCreate(url, UriKind.Absolute, out var u)) Shared.OpenWindow(u);
    }

    public BrowserWindow OpenWindow(Uri? u)
    {
        if (WebView2Version() == null)
        {
            NotchModel.Shared.Show(new LiveActivity { Key = "browse-missing", Style = LiveActivity.Kind.Banner, Icon = G.Globe, Color = C.Orange, Title = "NotchBrowse needs WebView2",
                                                      Detail = "NotchBrowse", Body = "Install Microsoft Edge WebView2 Runtime, or turn on “Open in your default browser” in Settings.", Duration = 8,
                                                      Tap = () => Shell.Open("https://developer.microsoft.com/microsoft-edge/webview2/") });
            Checks.Set("NotchBrowse", "WebView2 runtime missing");
        }
        var w = new BrowserWindow(Windows.Count(x => !x.Shelved));
        Windows.Insert(0, w);
        w.NewTab(u, true);
        w.Activate();
        NotchModel.Shared.Notify();
        return w;
    }

    /// A tab in a tucked-away window that's playing sound (shown as a card under the open notch).
    public WebTab? PlayingShelved => Windows.Where(w => w.Shelved).SelectMany(w => w.Tabs).FirstOrDefault(t => t.PlayingAudio);

    public void Removed(BrowserWindow w) { Windows.Remove(w); NotchModel.Shared.Notify(); }

    public void Remember(string title, string url)
    {
        if (!url.StartsWith("http")) return;
        History.RemoveAll(h => h.GetValueOrDefault("u") == url);
        History.Insert(0, new() { ["t"] = title, ["u"] = url });
        if (History.Count > 300) History.RemoveRange(300, History.Count - 300);
        Store.Save("browse.history", History);
        var host = Uri.TryCreate(url, UriKind.Absolute, out var u) ? u.Host : url;
        Rewind.Shared.Add("web", string.IsNullOrEmpty(title) ? host : title, host, url);
    }

    public List<Dictionary<string, string>> Suggestions(string text)
    {
        var q = text.Trim().ToLowerInvariant();
        if (q.Length == 0) return new();
        return History.Where(h => h.GetValueOrDefault("u", "").ToLowerInvariant().Contains(q) || h.GetValueOrDefault("t", "").ToLowerInvariant().Contains(q)).Take(3).ToList();
    }

    public async void ClearData()
    {
        History.Clear(); Store.Delete("browse.history");
        foreach (var w in Windows) foreach (var t in w.Tabs) try { await t.Web.CoreWebView2.Profile.ClearBrowsingDataAsync(); } catch { }
        try { if (Windows.Count == 0 && Directory.Exists(DataDir)) Directory.Delete(DataDir, true); } catch { }
    }
}

/// One tab: one WebView2.
public sealed class WebTab
{
    public readonly WebView2 Web = new();
    public string Title = "New tab";
    public string Url = "";
    public ImageSource? Snapshot;
    public bool Loading;
    readonly BrowserWindow owner;

    public WebTab(BrowserWindow owner, Uri? load)
    {
        this.owner = owner;
        Web.DefaultBackgroundColor = Microsoft.UI.Colors.White;
        Init(load);
    }

    async void Init(Uri? load)
    {
        try
        {
            await Web.EnsureCoreWebView2Async();
            var core = Web.CoreWebView2;
            core.DocumentTitleChanged += (_, _) => { Title = core.DocumentTitle; owner.Changed(); };
            core.SourceChanged += (_, _) => { Url = core.Source; owner.Changed(); };
            core.NavigationStarting += (_, _) => { Loading = true; owner.Changed(); };
            core.NavigationCompleted += (_, e) =>
            {
                Loading = false; owner.Changed();
                if (e.IsSuccess) Browser.Shared.Remember(core.DocumentTitle, core.Source);
            };
            core.NewWindowRequested += (_, e) => { e.Handled = true; owner.NewTab(new Uri(e.Uri), true); };
            core.WindowCloseRequested += (_, _) => owner.CloseTab(this);
            core.IsDocumentPlayingAudioChanged += (_, _) => owner.Changed();
            core.DownloadStarting += (_, e) =>
            {
                // Downloads go to your Downloads folder; the notch shows them when they finish.
                NotchModel.Shared.Show(new LiveActivity { Key = "browse-dl", Icon = G.Download, Color = C.Blue, Title = "Downloading", Detail = System.IO.Path.GetFileName(e.ResultFilePath), Duration = 2.5 });
            };
            Checks.Set("NotchBrowse", "WebView2 " + core.Environment.BrowserVersionString);
            if (load != null) core.Navigate(load.ToString());
            else core.NavigateToString("<html style='background:#1c1c1e;color:#888;font:14px Segoe UI;display:grid;place-items:center;height:100%'><body>New tab · type a website or a search above</body></html>");
        }
        catch (Exception e) { Log.Error("WebView2: " + e.Message); Checks.Set("NotchBrowse", "FAILED: " + e.Message); }
    }

    public bool PlayingAudio => Web.CoreWebView2?.IsDocumentPlayingAudio ?? false;
    public BrowserWindow Owner => owner;

    public async void Pause()
    {
        try { if (Web.CoreWebView2 != null) await Web.CoreWebView2.ExecuteScriptAsync("document.querySelectorAll('video,audio').forEach(m => m.pause())"); } catch { }
    }

    public async Task TakeSnapshot()
    {
        try
        {
            if (Web.CoreWebView2 == null) return;
            using var ms = new global::Windows.Storage.Streams.InMemoryRandomAccessStream();
            await Web.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Jpeg, ms);
            ms.Seek(0);
            var bmp = new BitmapImage { DecodePixelWidth = 184 };
            await bmp.SetSourceAsync(ms);
            Snapshot = bmp;
        }
        catch { }
    }

    public void Close() { try { Web.Close(); } catch { } }
}

/// A browser window: tabs along the top, a toolbar, the page. Minimising it tucks it into the notch.
public sealed class BrowserWindow : Window
{
    public readonly List<WebTab> Tabs = new();
    public WebTab? Current;
    public bool Shelved;
    readonly Grid root = new() { RequestedTheme = ElementTheme.Dark, Background = Ui.B(global::Windows.UI.Color.FromArgb(255, 28, 28, 30)) };
    readonly StackPanel strip = new() { Orientation = Orientation.Horizontal, Spacing = 4 };
    readonly TextBox address = new() { FontSize = 13, BorderThickness = new Thickness(0), Background = Ui.B(C.W(0.08)), CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Center };
    readonly Grid page = new();
    readonly ProgressBar loading = new() { IsIndeterminate = true, Height = 2, Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Bottom };

    public BrowserWindow(int cascade)
    {
        Settings.Kit.Dress(this, "NotchBrowse", 1100, 760);
        try
        {
            var p = AppWindow.Position;
            AppWindow.Move(new global::Windows.Graphics.PointInt32(p.X + cascade * 30, p.Y + cascade * 30));
            ExtendsContentIntoTitleBar = false;
        }
        catch { }
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        // Tabs
        var tabs = new Grid { Padding = new Thickness(8, 6, 8, 0), ColumnSpacing = 4 };
        tabs.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        tabs.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        tabs.Children.Add(new ScrollViewer { Content = strip, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled });
        var plus = Btn(G.Add, "New tab (Ctrl+T)", () => NewTab(null, true)); Grid.SetColumn(plus, 1); tabs.Children.Add(plus);
        root.Children.Add(tabs);
        // Toolbar
        var bar = new Grid { Padding = new Thickness(8, 6, 8, 6), ColumnSpacing = 6 };
        foreach (var w in new[] { GridLength.Auto, GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto, GridLength.Auto })
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
        var back = Btn(G.Back, "Back (Alt+Left)", () => { if (Current?.Web.CanGoBack == true) Current.Web.GoBack(); });
        var fwd = Btn(G.Forward, "Forward (Alt+Right)", () => { if (Current?.Web.CanGoForward == true) Current.Web.GoForward(); });
        var rel = Btn(G.Refresh, "Reload (Ctrl+R)", () => Current?.Web.Reload());
        Grid.SetColumn(fwd, 1); Grid.SetColumn(rel, 2);
        bar.Children.Add(back); bar.Children.Add(fwd); bar.Children.Add(rel);
        address.PlaceholderText = $"Search {Prefs.S.SearchEngine} or enter website";
        address.KeyDown += (_, e) =>
        {
            if (e.Key == global::Windows.System.VirtualKey.Enter && Browser.Target(address.Text) is Uri u && Current?.Web.CoreWebView2 != null)
            { Current.Web.CoreWebView2.Navigate(u.ToString()); Current.Web.Focus(FocusState.Programmatic); }
        };
        address.GotFocus += (_, _) => address.SelectAll();
        Grid.SetColumn(address, 3); bar.Children.Add(address);
        var ext = Btn(G.Open, "Open in your usual browser", () => { if (Current?.Url is { Length: > 0 } u) Shell.Open(u); });
        var shelf = Btn(G.Up, "Tuck into the notch", Shelve);
        Grid.SetColumn(ext, 4); Grid.SetColumn(shelf, 5);
        bar.Children.Add(ext); bar.Children.Add(shelf);
        bar.Children.Add(loading); Grid.SetColumnSpan(loading, 6);
        Grid.SetRow(bar, 1); root.Children.Add(bar);
        Grid.SetRow(page, 2); root.Children.Add(page);
        Content = root;
        root.KeyDown += Keys;
        AppWindow.Changed += (s, e) =>
        {
            // Minimising tucks the window into the notch, like on the Mac.
            if (e.DidPresenterChange || !e.DidSizeChange) { }
            if (s.Presenter is Microsoft.UI.Windowing.OverlappedPresenter op && op.State == Microsoft.UI.Windowing.OverlappedPresenterState.Minimized && !Shelved)
                DispatcherQueue.TryEnqueue(Shelve);
        };
        Closed += (_, _) => { foreach (var t in Tabs) t.Close(); Browser.Shared.Removed(this); };
    }

    void Keys(object sender, KeyRoutedEventArgs e)
    {
        bool ctrl = (Native.GetKeyState(0x11) & 0x8000) != 0, shift = (Native.GetKeyState(0x10) & 0x8000) != 0;
        if (!ctrl) return;
        switch (e.Key)
        {
            case global::Windows.System.VirtualKey.T: NewTab(null, true); break;
            case global::Windows.System.VirtualKey.W: if (Current != null) CloseTab(Current); break;
            case global::Windows.System.VirtualKey.L: address.Focus(FocusState.Keyboard); break;
            case global::Windows.System.VirtualKey.R: Current?.Web.Reload(); break;
            case global::Windows.System.VirtualKey.Tab: Step(shift ? -1 : 1); break;
            default: return;
        }
        e.Handled = true;
    }

    static Button Btn(string glyph, string tip, Action a)
    {
        var b = new Button { Content = new FontIcon { Glyph = glyph, FontFamily = Ui.IconFont, FontSize = 13 }, Padding = new Thickness(8, 6, 8, 6), Background = Ui.B(C.Clear), BorderThickness = new Thickness(0) };
        ToolTipService.SetToolTip(b, tip);
        b.Click += (_, _) => a();
        return b;
    }

    public WebTab NewTab(Uri? u, bool select)
    {
        var t = new WebTab(this, u);
        Tabs.Add(t);
        if (select || Current == null) Select(t);
        Changed();
        if (u == null) address.Focus(FocusState.Programmatic);
        return t;
    }

    public void Select(WebTab t)
    {
        Current = t;
        page.Children.Clear();
        page.Children.Add(t.Web);
        Changed();
    }

    public void CloseTab(WebTab t)
    {
        int i = Tabs.IndexOf(t);
        Tabs.Remove(t);
        t.Close();
        if (Tabs.Count == 0) { Close(); return; }
        if (Current == t) Select(Tabs[Math.Clamp(i, 0, Tabs.Count - 1)]);
        Changed();
    }

    void Step(int d)
    {
        if (Current == null || Tabs.Count < 2) return;
        Select(Tabs[(Tabs.IndexOf(Current) + d + Tabs.Count) % Tabs.Count]);
    }

    public void Changed()
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            Title = Current?.Title is { Length: > 0 } t ? t + " – NotchBrowse" : "NotchBrowse";
            if (FocusManager.GetFocusedElement(root.XamlRoot) != address) address.Text = Current?.Url is { } u && !u.StartsWith("data:") ? u : "";
            loading.Visibility = Current?.Loading == true ? Visibility.Visible : Visibility.Collapsed;
            strip.Children.Clear();
            foreach (var tab in Tabs)
            {
                bool on = tab == Current;
                var g = new Grid { Height = 30, MinWidth = 120, MaxWidth = 220, Padding = new Thickness(10, 0, 4, 0), ColumnSpacing = 6, CornerRadius = new CornerRadius(8, 8, 0, 0) };
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var label = Ui.Text((tab.PlayingAudio ? "🔊 " : "") + tab.Title, 12, on ? FontWeights.SemiBold : FontWeights.Normal, C.W(on ? 1 : 0.65));
                label.TextTrimming = TextTrimming.CharacterEllipsis; label.VerticalAlignment = VerticalAlignment.Center;
                g.Children.Add(label);
                var x = Ui.SmallIcon(G.Close, () => CloseTab(tab), C.W(0.6), 8); x.Width = 18; x.Height = 18; Grid.SetColumn(x, 1);
                g.Children.Add(x);
                var tt = tab;
                strip.Children.Add(Ui.Tap(g, () => Select(tt), on ? C.W(0.12) : C.Clear, on ? C.W(0.12) : C.W(0.06)));
            }
            NotchModel.Shared.Notify();
        });
    }

    /// Hides the window into the notch. It waits there as a card on the NotchBrowse page.
    public async void Shelve()
    {
        if (Current != null) await Current.TakeSnapshot();
        Shelved = true;
        AppWindow.Hide();
        NotchModel.Shared.Show(new LiveActivity { Key = "browse-shelved", Icon = G.Globe, Color = C.Cyan, Title = Current?.Title ?? "NotchBrowse", Detail = "In the notch", Duration = 2, Tap = () => NotchModel.Shared.Open(Page.Browse) });
        NotchModel.Shared.Notify();
    }

    public void BringBack()
    {
        Shelved = false;
        AppWindow.Show();
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter op) op.Restore();
        Activate();
        Native.ForceForeground(WinRT.Interop.WindowNative.GetWindowHandle(this));
        NotchModel.Shared.Notify();
    }
}
