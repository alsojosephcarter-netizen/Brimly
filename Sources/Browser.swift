import SwiftUI
import AppKit
import WebKit

// NotchBrowse: a WebKit browser that lives in the notch. Type in the notch, a big black-framed
// window grows out of it. Each window can hold several tabs. Shrink a window (yellow button,
// ⌘M or the shrink button) and it flies back into the notch, every tab still loaded, until you
// bring it back.

/// The name of the browser macOS opens web links in (e.g. "Safari").
func defaultBrowserName() -> String {
    guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return "your browser" }
    return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
}

enum SearchEngine: String, CaseIterable {
    case google = "Google", duckDuckGo = "DuckDuckGo", bing = "Bing"

    func url(for q: String) -> URL {
        var c: URLComponents
        switch self {
        case .google: c = URLComponents(string: "https://www.google.com/search")!
        case .duckDuckGo: c = URLComponents(string: "https://duckduckgo.com/")!
        case .bing: c = URLComponents(string: "https://www.bing.com/search")!
        }
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        return c.url!
    }
}

// MARK: - One tab = one page

final class WebTab: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let id = UUID()
    let web: WKWebView
    @Published var title = "New Tab" { didSet { if owner?.current === self { owner?.title = title } } }
    @Published var url: URL?
    @Published var canBack = false
    @Published var canForward = false
    @Published var loading = false
    @Published var progress: Double = 0
    @Published var favicon: NSImage?
    @Published var snapshot: NSImage?
    @Published var playing = false
    /// The window this tab is in (the window owns its tabs).
    weak var owner: BrowserWindow?
    private var watch: [NSKeyValueObservation] = []

    init(configuration: WKWebViewConfiguration?) {
        web = WKWebView(frame: .zero, configuration: configuration ?? Browser.configuration())
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        if #available(macOS 13.3, *) { web.isInspectable = true }
        watch = [
            web.observe(\.title) { [weak self] w, _ in
                guard let self else { return }
                let t = w.title ?? ""
                self.title = t.isEmpty ? (w.url?.host ?? "New Tab") : t
            },
            web.observe(\.url) { [weak self] w, _ in self?.url = w.url },
            web.observe(\.canGoBack) { [weak self] w, _ in self?.canBack = w.canGoBack },
            web.observe(\.canGoForward) { [weak self] w, _ in self?.canForward = w.canGoForward },
            web.observe(\.isLoading) { [weak self] w, _ in self?.loading = w.isLoading },
            web.observe(\.estimatedProgress) { [weak self] w, _ in self?.progress = w.estimatedProgress },
        ]
    }

    func load(_ u: URL) { web.load(URLRequest(url: u)) }

    func teardown() {
        watch.forEach { $0.invalidate() }
        watch = []
        web.pauseAllMediaPlayback(completionHandler: nil)
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }

    func takeSnapshot(_ done: (() -> Void)? = nil) {
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 900
        web.takeSnapshot(with: c) { [weak self] img, _ in
            if let img { self?.snapshot = img }
            done?()
        }
    }

    // MARK: Navigation

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        // ⌘‑click a link → a new tab behind this one (⌘⇧‑click → and switch to it).
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command),
           let u = action.request.url {
            owner?.newTab(load: u, select: action.modifierFlags.contains(.shift))
            decisionHandler(.cancel)
            return
        }
        // mailto:, facetime:, zoommtg: … go to the Mac's own apps.
        if let u = action.request.url, let s = u.scheme?.lowercased(),
           !["http", "https", "about", "data", "blob", "file", "javascript"].contains(s) {
            NSWorkspace.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse,
           let cd = h.value(forHTTPHeaderField: "Content-Disposition"), cd.lowercased().hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(r.canShowMIMEType ? .allow : .download)
    }

    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        Browser.shared.remember(self)
        fetchFavicon()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.owner?.current === self else { return }
            self.takeSnapshot()
        }
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(e) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(e) }

    private func failed(_ e: Error) {
        let ns = e as NSError
        if ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 204) { return }   // became a download / plug-in
        let failing = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        let msg = ns.localizedDescription
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let html = """
        <html><head><meta name="color-scheme" content="dark"><style>
        body{background:#0b0b0b;color:#fff;font:15px -apple-system;display:flex;height:100vh;margin:0;
        align-items:center;justify-content:center;text-align:center}
        h1{font-size:22px;margin:0 0 8px} p{color:#999;margin:0}
        </style></head><body><div><h1>Can’t open this page</h1><p>\(msg)</p></div></body></html>
        """
        web.loadHTMLString(html, baseURL: failing)
    }

    private func fetchFavicon() {
        let js = """
        (() => { const l = [...document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"]')].pop();
                 return l ? l.href : location.origin + '/favicon.ico'; })()
        """
        web.evaluateJavaScript(js) { [weak self] r, _ in
            guard let s = r as? String, let u = URL(string: s), u.scheme?.hasPrefix("http") == true else { return }
            URLSession.shared.dataTask(with: u) { d, _, _ in
                guard let d, let img = NSImage(data: d) else { return }
                DispatchQueue.main.async { self?.favicon = img }
            }.resume()
        }
    }

    // MARK: Downloads

    func download(_ d: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        completionHandler(Nearby.unique(Nearby.clean(suggestedFilename)))
    }

    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        Browser.shared.model?.show(LiveActivity(key: "browse-dl", icon: "exclamationmark.triangle.fill",
                                                color: .orange, title: "Download failed", duration: 3))
    }

    // MARK: Pop-ups, alerts, uploads

    /// Links that open a new window (target=_blank, window.open) become a new tab.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction,
                 windowFeatures f: WKWindowFeatures) -> WKWebView? {
        guard let owner else { return nil }
        return owner.newTab(configuration: c, load: nil, select: true).web
    }

    func webViewDidClose(_ w: WKWebView) { owner?.closeTab(self) }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = alert(m, f)
        a.addButton(withTitle: "OK")
        present(a) { _ in completionHandler() }
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = alert(m, f)
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        present(a) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = alert(p, f)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        present(a) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        panel.canChooseFiles = true
        if let win = owner, win.isVisible {
            panel.beginSheetModal(for: win) { completionHandler($0 == .OK ? panel.urls : nil) }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    private func alert(_ text: String, _ f: WKFrameInfo) -> NSAlert {
        let a = NSAlert()
        a.messageText = f.request.url?.host ?? "This page says"
        a.informativeText = text
        return a
    }

    private func present(_ a: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        // A background tab asking for attention comes to the front first.
        if let win = owner { win.select(self) }
        if let win = owner, win.isVisible { a.beginSheetModal(for: win, completionHandler: done) }
        else { done(a.runModal()) }
    }
}

// MARK: - All the windows

final class Browser: ObservableObject {
    static let shared = Browser()
    weak var model: NotchModel?
    /// Every NotchBrowse window, newest first. Holding them here also keeps shrunk (hidden) windows alive.
    @Published private(set) var windows: [BrowserWindow] = []
    @Published private(set) var history: [[String: String]] = []
    private var timer: Timer?

    private init() {
        history = UserDefaults.standard.array(forKey: "browse.history") as? [[String: String]] ?? []
    }

    func start(model: NotchModel) {
        self.model = model
        Self.installMenu()
        // Watch for shrunk windows playing sound, so the notch can offer a pause button.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.pollMedia() }
    }

    static func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        // Look like Safari so sites send their normal pages.
        let v = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "18.0"
        c.applicationNameForUserAgent = "Version/\(v) Safari/605.1.15"
        c.preferences.isElementFullscreenEnabled = true
        c.allowsAirPlayForMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        return c
    }

    /// What you typed → a website, or a search.
    static func target(for raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let u = URL(string: s), let sch = u.scheme?.lowercased(), ["http", "https", "file", "about"].contains(sch) {
            return u
        }
        if !s.contains(" ") {
            let local = s.hasPrefix("localhost") || s.hasPrefix("127.0.0.1")
            if s.contains(".") || local, let u = URL(string: (local ? "http://" : "https://") + s), u.host != nil {
                return u
            }
        }
        return Prefs.shared.searchEngine.url(for: s)
    }

    /// A new window with one tab.
    @discardableResult
    func open(_ u: URL?) -> BrowserWindow {
        let win = BrowserWindow(cascade: windows.filter { !$0.shelved }.count)
        let tab = win.newTab(load: u, select: true)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { windows.insert(win, at: 0) }
        NSApp.activate(ignoringOtherApps: true)
        let show = {
            win.makeKeyAndOrderFront(nil)
            if u == nil { win.browseFocusAddress(nil) } else { win.makeFirstResponder(tab.web) }
        }
        if Prefs.shared.reduceMotion {
            show()
        } else {
            // The window grows out of the notch.
            Flyer.fly(look: WindowLook.of(win), big: win.frame,
                      small: notchRect(for: win.frame), growing: true, then: show)
        }
        return win
    }

    func removed(_ w: BrowserWindow) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { windows.removeAll { $0 === w } }
        model?.objectWillChange.send()
    }

    /// A tiny rect hidden behind the notch, the same shape as the window.
    func notchRect(for big: NSRect) -> NSRect {
        let sf = (NSScreen.screens.first ?? NSScreen.main!).frame
        let bar = model?.barHeight ?? 32
        let drop: CGFloat = Prefs.shared.drop
        let w: CGFloat = 70
        let h = w * big.height / max(big.width, 1)
        return NSRect(x: sf.midX - w / 2, y: sf.maxY - drop - bar / 2 - h / 2, width: w, height: h)
    }

    // MARK: Shrink into the notch / bring back

    func shelve(_ win: BrowserWindow) {
        guard !win.shelved, let t = win.current else { return }
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self.shelve(win) }
            return
        }
        win.savedFrame = win.frame
        t.takeSnapshot { [weak self] in
            guard let self else { return }
            let frame = win.frame
            let hide = { win.orderOut(nil) }
            if Prefs.shared.reduceMotion { hide() }
            let extra = win.tabs.count > 1 ? "+\(win.tabs.count - 1) tabs" : "In the notch"
            // Notch updates wait until the animation is over, so nothing competes with it for frames.
            let done: () -> Void = {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { win.shelved = true }
                self.model?.objectWillChange.send()
                self.model?.show(LiveActivity(key: "browse-shelf", icon: "globe", color: .cyan, title: t.title,
                                              detail: extra, duration: 2.4,
                                              trailingImage: t.favicon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)))
            }
            if Prefs.shared.reduceMotion { done(); return }
            Flyer.fly(look: WindowLook.of(win), big: frame,
                      small: self.notchRect(for: frame), growing: false, begin: hide, then: done)
        }
    }

    func bringBack(_ win: BrowserWindow) {
        model?.holdClosed = true
        model?.beginClose()
        NSApp.activate(ignoringOtherApps: true)
        guard win.shelved else { win.makeKeyAndOrderFront(nil); return }
        let frame = win.savedFrame ?? win.frame
        win.setFrame(frame, display: false)
        let show = {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { win.shelved = false }
            self.model?.objectWillChange.send()
            win.makeKeyAndOrderFront(nil)
            if let t = win.current { win.makeFirstResponder(t.web) }
        }
        if Prefs.shared.reduceMotion { show(); return }
        let t = win.current
        Flyer.fly(look: WindowLook.of(win), big: frame,
                  small: notchRect(for: frame), growing: true, then: show)
    }

    /// Bring back the window a tab is in, showing that tab.
    func show(_ t: WebTab) {
        guard let win = t.owner else { return }
        win.select(t)
        bringBack(win)
    }

    // MARK: Sound from shrunk windows

    /// A tab that's playing sound in a window you've shrunk into the notch.
    var playingShelved: WebTab? {
        windows.filter(\.shelved).flatMap(\.tabs).first { $0.playing }
    }

    private func pollMedia() {
        for t in windows.flatMap(\.tabs) {
            t.web.requestMediaPlaybackState { [weak self] st in
                let p = st == .playing
                if p != t.playing {
                    t.playing = p
                    t.owner?.objectWillChange.send()
                    self?.model?.objectWillChange.send()
                }
            }
        }
    }

    // MARK: History

    func remember(_ t: WebTab) {
        guard let u = t.url, ["http", "https"].contains(u.scheme ?? "") else { return }
        var h = history.filter { $0["u"] != u.absoluteString }
        h.insert(["t": t.title, "u": u.absoluteString], at: 0)
        history = Array(h.prefix(300))
        UserDefaults.standard.set(history, forKey: "browse.history")
        Rewind.shared.add(RewindEntry(kind: .web, title: t.title.isEmpty ? (u.host ?? u.absoluteString) : t.title,
                                      detail: u.host ?? "", ref: u.absoluteString))
    }

    func suggestions(for text: String) -> [[String: String]] {
        let q = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return Array(history.filter {
            ($0["u"] ?? "").lowercased().contains(q) || ($0["t"] ?? "").lowercased().contains(q)
        }.prefix(3))
    }

    func clearData() {
        history = []
        UserDefaults.standard.removeObject(forKey: "browse.history")
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {}
    }

    // MARK: Menu (hidden, but gives ⌘C / ⌘V / ⌘T / ⌘L … in browser and settings windows)

    @objc func newWindow(_ sender: Any?) { open(nil) }

    static func installMenu() {
        let main = NSMenu()
        func top(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            holder.submenu = m
            main.addItem(holder)
        }
        func item(_ t: String, _ sel: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        top("Brimly", [])
        top("File", [
            item("New Tab", #selector(BrowserWindow.browseNewTab(_:)), "t"),
            item("New Window", #selector(Browser.newWindow(_:)), "n", target: Browser.shared),
            item("Open Location", #selector(BrowserWindow.browseFocusAddress(_:)), "l"),
            item("Close Tab", #selector(NSWindow.performClose(_:)), "w"),
            item("Close Window", #selector(BrowserWindow.browseCloseWindow(_:)), "w", [.command, .shift]),
        ])
        top("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        top("View", [
            item("Reload", #selector(BrowserWindow.browseReload(_:)), "r"),
            item("Actual Size", #selector(BrowserWindow.browseZoomReset(_:)), "0"),
            item("Zoom In", #selector(BrowserWindow.browseZoomIn(_:)), "="),
            item("Zoom Out", #selector(BrowserWindow.browseZoomOut(_:)), "-"),
        ])
        top("History", [
            item("Back", #selector(BrowserWindow.browseBack(_:)), "["),
            item("Forward", #selector(BrowserWindow.browseForward(_:)), "]"),
        ])
        var tabKeys = [
            item("Show Next Tab", #selector(BrowserWindow.browseNextTab(_:)), "]", [.command, .shift]),
            item("Show Previous Tab", #selector(BrowserWindow.browsePreviousTab(_:)), "[", [.command, .shift]),
            item("Next Tab", #selector(BrowserWindow.browseNextTab(_:)), "\t", [.control]),
            item("Previous Tab", #selector(BrowserWindow.browsePreviousTab(_:)), "\t", [.control, .shift]),
        ]
        // ⌘1 … ⌘9 jump to a tab (⌘9 = last tab, like Safari).
        for n in 1...9 {
            let i = item("Tab \(n)", #selector(BrowserWindow.browseTabNumber(_:)), "\(n)")
            i.tag = n
            tabKeys.append(i)
        }
        top("Window", [item("Shrink into Brimly", #selector(NSWindow.performMiniaturize(_:)), "m")] + tabKeys)
        NSApp.mainMenu = main
    }
}

// MARK: - The window (holds tabs)

final class BrowserWindow: NSWindow, NSWindowDelegate, ObservableObject {
    @Published private(set) var tabs: [WebTab] = []
    @Published private(set) var current: WebTab?
    @Published var shelved = false
    var savedFrame: NSRect?
    weak var addressField: NSTextField?

    init(cascade: Int) {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = CGSize(width: (vf.width * 0.84).rounded(), height: (vf.height * 0.88).rounded())
        let step = CGFloat(cascade % 6) * 26
        let rect = NSRect(x: vf.midX - size.width / 2 + step, y: vf.midY - size.height / 2 - step,
                          width: size.width, height: size.height)
        super.init(contentRect: rect,
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        title = "NotchBrowse"
        backgroundColor = .black
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        minSize = NSSize(width: 520, height: 340)
        collectionBehavior = [.fullScreenPrimary]
        // An empty toolbar makes the title bar tall, so the window buttons sit in the middle of our bar.
        toolbar = NSToolbar(identifier: "notchbrowse")
        toolbarStyle = .unified
        contentView = NSHostingView(rootView: BrowserChrome(win: self))
        delegate = self
    }

    // MARK: Tabs

    @discardableResult
    func newTab(configuration: WKWebViewConfiguration? = nil, load: URL?, select: Bool) -> WebTab {
        let t = WebTab(configuration: configuration)
        t.owner = self
        // New tabs go right after the current one, like Safari.
        let at = current.flatMap { c in tabs.firstIndex { $0 === c } }.map { $0 + 1 } ?? tabs.count
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { tabs.insert(t, at: at) }
        if let load { t.load(load) }
        if select || current == nil { self.select(t) }
        if load == nil && select { DispatchQueue.main.async { self.browseFocusAddress(nil) } }
        return t
    }

    func select(_ t: WebTab) {
        guard tabs.contains(where: { $0 === t }), current !== t else { return }
        current = t
        title = t.title
        DispatchQueue.main.async {
            if let f = self.addressField, f.currentEditor() != nil { return }   // typing in the address bar
            self.makeFirstResponder(t.web)
        }
    }

    func closeTab(_ t: WebTab) {
        guard let i = tabs.firstIndex(where: { $0 === t }) else { return }
        if tabs.count == 1 { close(); return }
        if current === t {
            let next = i + 1 < tabs.count ? tabs[i + 1] : tabs[i - 1]
            select(next)
        }
        t.teardown()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tabs.remove(at: i) }
    }

    // MARK: Window

    private var melting = false

    /// Closing a visible window melts it into the notch first, then really closes it.
    override func close() {
        guard isVisible, !melting, !Prefs.shared.reduceMotion, let t = current else { super.close(); return }
        melting = true
        let frame = self.frame
        t.takeSnapshot { [weak self] in
            guard let self else { return }
            Flyer.fly(look: WindowLook.of(self), big: frame, small: frame, growing: false,
                      begin: { self.orderOut(nil) }) { self.finishClose() }
        }
    }

    private func finishClose() { super.close() }

    func windowWillClose(_ n: Notification) {
        tabs.forEach { $0.teardown() }
        Browser.shared.removed(self)
    }

    /// ⌘W closes the tab; the red button closes the whole window.
    override func performClose(_ sender: Any?) {
        if NSApp.currentEvent?.type == .keyDown, let t = current, tabs.count > 1 { closeTab(t) }
        else { super.performClose(sender) }
    }

    // The yellow button (and ⌘M) shrinks the window into the notch instead of the Dock.
    override func performMiniaturize(_ sender: Any?) { Browser.shared.shelve(self) }
    override func miniaturize(_ sender: Any?) { Browser.shared.shelve(self) }

    @objc func browseCloseWindow(_ s: Any?) { super.performClose(s) }
    @objc func browseNewTab(_ s: Any?) { newTab(load: nil, select: true) }
    @objc func browseReload(_ s: Any?) { current?.web.reload() }
    @objc func browseBack(_ s: Any?) { current?.web.goBack() }
    @objc func browseForward(_ s: Any?) { current?.web.goForward() }
    @objc func browseZoomIn(_ s: Any?) { if let w = current?.web { w.pageZoom = min(3, w.pageZoom + 0.1) } }
    @objc func browseZoomOut(_ s: Any?) { if let w = current?.web { w.pageZoom = max(0.5, w.pageZoom - 0.1) } }
    @objc func browseZoomReset(_ s: Any?) { current?.web.pageZoom = 1 }
    @objc func browseFocusAddress(_ s: Any?) { if let f = addressField { makeFirstResponder(f) } }
    @objc func browseNextTab(_ s: Any?) { step(1) }
    @objc func browsePreviousTab(_ s: Any?) { step(-1) }
    @objc func browseTabNumber(_ s: Any?) {
        guard let n = (s as? NSMenuItem)?.tag, !tabs.isEmpty else { return }
        select(n == 9 ? tabs[tabs.count - 1] : tabs[min(n - 1, tabs.count - 1)])
    }

    private func step(_ d: Int) {
        guard let c = current, let i = tabs.firstIndex(where: { $0 === c }), tabs.count > 1 else { return }
        select(tabs[(i + d + tabs.count) % tabs.count])
    }
}

// MARK: - Window chrome

struct BrowserChrome: View {
    @ObservedObject var win: BrowserWindow

    var body: some View {
        VStack(spacing: 0) {
            if let t = win.current {
                Toolbar(win: win, tab: t)
            }
            // The tab strip appears once there's more than one tab.
            if win.tabs.count > 1 {
                TabStrip(win: win)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ZStack {
                Color(white: 0.06)
                if let t = win.current {
                    WebViewHost(web: t.web).id(t.id)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding([.horizontal, .bottom], 6)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: win.tabs.count > 1)
        .background(Color.black)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

struct Toolbar: View {
    @ObservedObject var win: BrowserWindow
    @ObservedObject var tab: WebTab

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 70, height: 1)          // window buttons
            ChromeButton(icon: "chevron.left", enabled: tab.canBack, help: "Back") { tab.web.goBack() }
            ChromeButton(icon: "chevron.right", enabled: tab.canForward, help: "Forward") { tab.web.goForward() }
            HStack(spacing: 8) {
                Group {
                    if let f = tab.favicon {
                        Image(nsImage: f).resizable().frame(width: 15, height: 15)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    } else {
                        Image(systemName: tab.url?.scheme == "https" ? "lock.fill" : "globe")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(width: 16)
                AddressField(placeholder: "Search \(Prefs.shared.searchEngine.rawValue) or enter website",
                             text: tab.url?.absoluteString ?? "", fontSize: 13,
                             register: { win.addressField = $0 },
                             onSubmit: { s in
                                 guard let t = win.current else { return }
                                 if let u = Browser.target(for: s) { t.load(u) }
                                 win.makeFirstResponder(t.web)
                             },
                             onCancel: { if let t = win.current { win.makeFirstResponder(t.web) } })
                Button { if tab.loading { tab.web.stopLoading() } else { tab.web.reload() } } label: {
                    Image(systemName: tab.loading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help(tab.loading ? "Stop" : "Reload")
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.09)))
            .frame(maxWidth: 720)
            ChromeButton(icon: "plus", help: "New tab (⌘T)") { win.newTab(load: nil, select: true) }
            ChromeButton(icon: "plus.square.on.square", help: "New window (⌘N)") { Browser.shared.open(nil) }
            ChromeButton(icon: "arrow.up.to.line", help: "Shrink into the notch (⌘M)") { Browser.shared.shelve(win) }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            GeometryReader { g in
                Capsule().fill(Color.cyan)
                    .frame(width: g.size.width * tab.progress, height: 2)
                    .opacity(tab.loading ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: tab.progress)
                    .animation(.easeOut(duration: 0.4), value: tab.loading)
            }
            .frame(height: 2)
        }
    }
}

struct TabStrip: View {
    @ObservedObject var win: BrowserWindow

    var body: some View {
        HStack(spacing: 4) {
            ForEach(win.tabs) { t in
                TabPill(tab: t, win: win)
                    .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
            }
            ChromeButton(icon: "plus", help: "New tab (⌘T)") { win.newTab(load: nil, select: true) }
                .frame(width: 30)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .frame(height: 36)
    }
}

struct TabPill: View {
    @ObservedObject var tab: WebTab
    @ObservedObject var win: BrowserWindow
    @StateObject private var hover = Flag()

    var body: some View {
        let on = win.current === tab
        HStack(spacing: 6) {
            Group {
                if hover.on || on {
                    Button { win.closeTab(tab) } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(Color.white.opacity(hover.on ? 0.12 : 0)))
                    }
                    .buttonStyle(.plain)
                    .help("Close tab (⌘W)")
                } else if let f = tab.favicon {
                    Image(nsImage: f).resizable().frame(width: 14, height: 14)
                } else {
                    Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(width: 16)
            Text(tab.title).font(.system(size: 11, weight: on ? .semibold : .medium))
                .foregroundStyle(.white.opacity(on ? 1 : 0.6)).lineLimit(1)
            Spacer(minLength: 0)
            if tab.playing {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)).foregroundStyle(.cyan)
            }
            if tab.loading {
                ProgressView().controlSize(.mini).scaleEffect(0.7)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 240)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(on ? 0.14 : (hover.on ? 0.07 : 0.03))))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.white.opacity(on ? 0.12 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { win.select(tab) }
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover.on = h } }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
        .help(tab.title)
    }
}

struct ChromeButton: View {
    let icon: String
    var enabled = true
    var help = ""
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? (hover.on ? 1 : 0.75) : 0.25))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(hover.on && enabled ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover.on = h } }
    }
}

struct WebViewHost: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

// MARK: - Address field (AppKit, so ⌘L and auto-focus work)

final class AddressTextField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { DispatchQueue.main.async { self.currentEditor()?.selectAll(nil) } }
        return ok
    }
}

struct AddressField: NSViewRepresentable {
    var placeholder: String
    var text: String = ""
    var fontSize: CGFloat = 13
    var autoFocus = false
    var register: (NSTextField) -> Void = { _ in }
    var onChange: (String) -> Void = { _ in }
    var onSubmit: (String) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> AddressTextField {
        let f = AddressTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: fontSize, weight: .medium)
        f.textColor = .white
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.lineBreakMode = .byTruncatingTail
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.4),
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
        ])
        f.stringValue = text
        f.delegate = context.coordinator
        register(f)
        if autoFocus {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                f.window?.makeKey()
                f.window?.makeFirstResponder(f)
            }
        }
        return f
    }

    func updateNSView(_ f: AddressTextField, context: Context) {
        context.coordinator.parent = self
        if f.currentEditor() == nil && f.stringValue != text { f.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        init(_ p: AddressField) { parent = p }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.onChange(f.stringValue) }
        }

        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(textView.string); return true }
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.onCancel(); return true }
            return false
        }
    }
}

// MARK: - The shrink / grow animation

/// What a browser window looks like mid‑flight. Drawn to match the real window (window buttons,
/// back/forward, address bar, tabs) so there's no jump when the animation takes over.
struct WindowLook: View {
    var image: NSImage? = nil
    var title = ""
    var icon: NSImage? = nil
    var host = ""
    var tabs: [String] = []
    var current = 0

    static func of(_ win: BrowserWindow) -> WindowLook {
        let t = win.current
        return WindowLook(image: t?.snapshot, title: t?.title ?? "", icon: t?.favicon, host: t?.url?.host ?? "",
                          tabs: win.tabs.count > 1 ? win.tabs.map(\.title) : [],
                          current: win.tabs.firstIndex { $0 === t } ?? 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.34))
                    Circle().fill(Color(red: 1, green: 0.74, blue: 0.18))
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25))
                }
                .frame(width: 52, height: 12)
                .padding(.leading, 10)
                .frame(width: 70, alignment: .leading)
                Image(systemName: "chevron.left").frame(width: 30)
                Image(systemName: "chevron.right").frame(width: 30).opacity(0.35)
                HStack(spacing: 8) {
                    if let icon { Image(nsImage: icon).resizable().frame(width: 15, height: 15) }
                    else { Image(systemName: "lock.fill").font(.system(size: 11)).opacity(0.5) }
                    Text(host.isEmpty ? title : host).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.clockwise").font(.system(size: 11)).opacity(0.6)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.09)))
                .frame(maxWidth: 720)
                Image(systemName: "plus").frame(width: 30)
                Image(systemName: "plus.square.on.square").frame(width: 30)
                Image(systemName: "arrow.up.to.line").frame(width: 30)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 10)
            .frame(height: 52)
            if !tabs.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { i, name in
                        Text(name).font(.system(size: 11, weight: i == current ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(i == current ? 1 : 0.6)).lineLimit(1)
                            .padding(.horizontal, 30)
                            .frame(maxWidth: 240, alignment: .leading)
                            .frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(i == current ? 0.14 : 0.03)))
                    }
                    Spacer(minLength: 30)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .frame(height: 36)
            }
            ZStack {
                Color(white: 0.06)
                if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding([.horizontal, .bottom], 6)
        }
        .background(Color.black)
    }
}

/// The clay animation.
///  • wind‑up: the window squashes a touch before it goes
///  • it thins out, gets pulled up and stretches toward the notch
///  • a neck of clay reaches out of the notch and the two melt together (blur + alpha threshold)
///  • the page smears along the path (motion blur) and a soft shadow trail follows it
///  • growing plays it backwards, with a little overshoot at the end
struct FlyerView: View {
    let picture: NSImage   // the window, rendered once up front so every frame is cheap
    let big: CGRect        // SwiftUI coordinates (top‑left origin)
    let end: CGRect        // where the blob finishes, tucked under the notch
    let notch: CGRect      // the resting notch, drawn into the goo so the blob joins it
    let notchRadius: CGFloat
    let growing: Bool
    let start: Date
    let duration: Double
    let screen: CGSize

    static let corner: CGFloat = 16

    // MARK: Timing

    func t(_ now: Date, lag: Double = 0) -> Double {
        min(1, max(0, (now.timeIntervalSince(start) - lag) / duration))
    }

    /// 0 = full window, 1 = melted into the notch. Can dip below 0 for the wind‑up / overshoot.
    func curve(_ t: Double) -> Double {
        let c1 = 0.9, c3 = c1 + 1
        if growing {
            let u = t - 1           // ease‑out‑back: pours out and overshoots a little
            return 1 - (1 + c3 * u * u * u + c1 * u * u)
        }
        return c3 * t * t * t - c1 * t * t   // ease‑in‑back: winds up, then shoots in
    }

    // MARK: Shape

    /// The blob at progress p: it gets thin faster than short, and is pulled up toward the notch.
    func blob(_ p: Double) -> CGRect {
        let q = max(0, p)
        let pw = pow(q, 0.68), ph = pow(q, 1.45), py = pow(q, 1.15)
        var w = big.width + (end.width - big.width) * pw
        var h = big.height + (end.height - big.height) * ph
        let cx = big.midX + (end.midX - big.midX) * pw
        var top = big.minY + (end.minY - big.minY) * py
        if p < 0 {                       // squash: wider and shorter, like pressing on clay
            let s = -p
            w += big.width * s * 0.9
            h -= big.height * s * 0.5
            top += big.height * s * 0.25
        }
        return CGRect(x: cx - w / 2, y: top, width: w, height: max(h, 1))
    }

    func radius(_ r: CGRect) -> CGFloat { min(Self.corner + (1 - r.width / big.width) * 10, r.height / 2, r.width / 2) }

    /// The clay neck between the notch and the blob: wide at both ends, pinched in the middle.
    func neck(_ r: CGRect, _ p: Double) -> Path? {
        let gap = r.minY - notch.maxY
        let reach = 1 - FlyerView.smooth(40, 260, Double(gap))
        guard reach > 0.01, p > 0.05 else { return nil }
        let topW = notch.width * 0.55 * reach
        let botW = min(r.width * 0.7, notch.width * 0.9) * reach
        let pinch = min(topW, botW) * 0.32
        let x = notch.midX, y0 = notch.maxY - 6, y1 = r.minY + 8
        let my = (y0 + y1) / 2
        var path = Path()
        path.move(to: CGPoint(x: x - topW / 2, y: y0))
        path.addQuadCurve(to: CGPoint(x: x - botW / 2, y: y1), control: CGPoint(x: x - pinch, y: my))
        path.addLine(to: CGPoint(x: x + botW / 2, y: y1))
        path.addQuadCurve(to: CGPoint(x: x + topW / 2, y: y0), control: CGPoint(x: x + pinch, y: my))
        path.closeSubpath()
        return path
    }

    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// The clay itself, thresholded so edges stay crisp while shapes melt together.
    /// Drawn at a fraction of full resolution, then scaled up: it's soft by design, so this is
    /// invisible but much cheaper (that's what keeps it at full frame rate).
    func goo(_ now: Date, color: Color, res f: CGFloat = 0.5) -> some View {
        Canvas { c, _ in
            let p = curve(t(now))
            let r = blob(p)
            c.addFilter(.alphaThreshold(min: 0.5, color: color))
            c.addFilter(.blur(radius: (3 + 11 * max(0, p)) * f))
            c.scaleBy(x: f, y: f)
            c.drawLayer { l in
                l.fill(Path(roundedRect: notch, cornerRadius: notchRadius, style: .continuous), with: .color(.black))
                // Trailing blobs that fall behind and catch up: the clay stretching out.
                for k in stride(from: 5, through: 1, by: -1) {
                    let pk = curve(t(now, lag: Double(k) * 0.022))
                    guard pk > 0.08 else { continue }
                    let g = blob(pk)
                    let s = 1 - 0.13 * Double(k)
                    let gr = CGRect(x: g.midX - g.width * s / 2, y: g.minY + g.height * (1 - s) * 0.3,
                                    width: g.width * s, height: g.height * s)
                    l.fill(Path(roundedRect: gr, cornerRadius: radius(gr), style: .continuous), with: .color(.black))
                }
                if let n = neck(r, p) { l.fill(n, with: .color(.black)) }
                l.fill(Path(roundedRect: r, cornerRadius: radius(r), style: .continuous), with: .color(.black))
            }
        }
        .frame(width: screen.width * f, height: screen.height * f)
        .scaleEffect(1 / f, anchor: .topLeading)
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
    }

    var body: some View {
        TimelineView(.animation) { ctx in
            let now = ctx.date
            let _ = Flyer.frames += 1
            let p = curve(t(now))
            let r = blob(p)
            let prev = blob(curve(t(now, lag: 0.03)))
            let vx = r.midX - prev.midX, vy = r.minY - prev.minY       // how far it moved in ~1 frame pair
            let fade = FlyerView.smooth(0.1, 0.55, p)                   // the page melts away into clay

            ZStack(alignment: .topLeading) {
                // Soft shadow trail (not thresholded): reads as motion blur on any wallpaper.
                Canvas { c, _ in
                    c.addFilter(.blur(radius: 18 * 0.25))
                    c.scaleBy(x: 0.25, y: 0.25)
                    for k in 1...6 {
                        let g = blob(curve(t(now, lag: Double(k) * 0.03)))
                        c.fill(Path(roundedRect: g, cornerRadius: radius(g), style: .continuous),
                               with: .color(.black.opacity(0.10 * (1 - Double(k) / 7) * (1 - FlyerView.smooth(0.85, 1, p)))))
                    }
                }
                .frame(width: screen.width / 4, height: screen.height / 4)
                .scaleEffect(4, anchor: .topLeading)
                .frame(width: screen.width, height: screen.height, alignment: .topLeading)
                // A faint rim of light along the clay's edge, then the clay.
                goo(now, color: .white.opacity(0.16)).offset(y: -1)
                goo(now, color: .black)
                    .shadow(color: .black.opacity(0.45 * (1 - FlyerView.smooth(0.3, 0.9, p))), radius: 24, y: 12)

                // The page, squished into the blob, smeared along its path.
                ZStack(alignment: .topLeading) {
                    ForEach((0..<5).reversed(), id: \.self) { k in
                        Image(nsImage: picture).resizable()
                            .frame(width: big.width, height: big.height)
                            .scaleEffect(x: r.width / big.width, y: r.height / big.height, anchor: .topLeading)
                            .offset(x: r.minX - CGFloat(k) * vx * 0.9, y: r.minY - CGFloat(k) * vy * 0.9)
                            .opacity(k == 0 ? 1 : 0.32 / Double(k) * FlyerView.smooth(0, 0.2, p))
                    }
                }
                .blur(radius: 9 * FlyerView.smooth(0.1, 0.6, p))
                .mask(alignment: .topLeading) {
                    Path(roundedRect: r, cornerRadius: radius(r), style: .continuous)
                }
                .opacity(1 - fade)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

enum Flyer {
    static var live: [NSPanel] = []
    static var frames = 0          // drawn frames, for the self-test

    /// growing = out of the notch into the window; otherwise the window melts into the notch.
    static func fly(look: WindowLook, big: NSRect, small: NSRect, growing: Bool,
                    begin: (() -> Void)? = nil, then done: @escaping () -> Void) {
        guard let screen = NSScreen.screens.first else { done(); return }
        let sf = screen.frame
        func flip(_ r: NSRect) -> CGRect { CGRect(x: r.minX - sf.minX, y: sf.maxY - r.maxY, width: r.width, height: r.height) }
        _ = small

        // The resting notch, in screen coordinates.
        let m = Browser.shared.model
        let island = Prefs.shared.island
        let ns = m?.collapsedSize ?? CGSize(width: 190, height: 32)
        let drop: CGFloat = Prefs.shared.drop
        let notch = NSRect(x: sf.midX - ns.width / 2, y: sf.maxY - drop - ns.height, width: ns.width, height: ns.height)
        // End: a small blob tucked just under the notch's bottom edge.
        let endW = min(110, ns.width * 0.6)
        let end = NSRect(x: sf.midX - endW / 2, y: notch.minY - 2, width: endW, height: min(ns.height, 26))

        let duration = growing ? 0.52 : 0.5
        let panel = NSPanel(contentRect: sf, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // Just under the notch, so the blob disappears *into* it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let scale = screen.backingScaleFactor
        let picture: NSImage = MainActor.assumeIsolated {      // fly() is always called on the main thread
            let renderer = ImageRenderer(content: look.frame(width: big.width, height: big.height)
                .environment(\.colorScheme, .dark))
            renderer.scale = scale
            return renderer.nsImage ?? NSImage(size: big.size)
        }
        panel.contentView = NSHostingView(rootView: FlyerView(
            picture: picture, big: flip(big), end: flip(end), notch: flip(notch),
            notchRadius: island ? ns.height / 2 : min(12, ns.height / 2),
            growing: growing, start: Date().addingTimeInterval(0.016), duration: duration, screen: sf.size))
        panel.setFrame(sf, display: true)
        panel.orderFrontRegardless()
        live.append(panel)
        begin?()        // the flyer now covers the real window, so it can hide

        // The notch swallows the blob (or spits it out).
        DispatchQueue.main.asyncAfter(deadline: .now() + (growing ? 0.02 : duration * 0.86)) { m?.gulpNow() }

        frames = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.03) {
            if ProcessInfo.processInfo.environment["NOTCH_BROWSE_TEST"] != nil {
                NSLog("BROWSE TEST flyer %@ drew %d frames in %.2fs", growing ? "grow" : "shrink", frames, duration)
            }
            done()
            // Leave the flyer up a moment longer so there's no flash between it and the real window.
            DispatchQueue.main.asyncAfter(deadline: .now() + (growing ? 0.06 : 0)) {
                panel.orderOut(nil)
                live.removeAll { $0 === panel }
            }
        }
    }
}

// MARK: - The NotchBrowse page inside the notch

final class TextBox: ObservableObject { @Published var text = "" }

struct BrowsePage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var browser = Browser.shared
    @StateObject private var typed = TextBox()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.cyan)
                AddressField(placeholder: "Search \(Prefs.shared.searchEngine.rawValue) or enter website",
                             fontSize: 13, autoFocus: true,
                             onChange: { s in withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { typed.text = s } },
                             onSubmit: { submit($0) },
                             onCancel: { model.beginClose() })
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.cyan.opacity(0.35)))
            .popIn(0)

            let sugg = browser.suggestions(for: typed.text)
            if !sugg.isEmpty {
                VStack(spacing: 2) {
                    ForEach(Array(sugg.enumerated()), id: \.offset) { i, h in
                        SuggestionRow(title: h["t"] ?? "", url: h["u"] ?? "") {
                            if let u = URL(string: h["u"] ?? "") { launch(u) }
                        }
                        .popIn(i, after: 0.03)
                    }
                }
            } else if browser.windows.isEmpty {
                Text("Type a website or a search and press Return. Windows you shrink come back here.")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                    .popIn(1)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(browser.windows.enumerated()), id: \.offset) { i, w in
                            WindowCard(win: w).popIn(i + 1)
                        }
                    }
                }
            }
        }
    }

    private func submit(_ s: String) {
        guard let u = Browser.target(for: s) else { return }
        launch(u)
    }

    private func launch(_ u: URL) {
        model.holdClosed = true
        model.beginClose()
        // Settings › General › NotchBrowse can send what you type to your usual browser instead.
        if Prefs.shared.browseInDefault, ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            let ok = NSWorkspace.shared.open(u)
            if ProcessInfo.processInfo.environment["NOTCH_TYPE_TEST"] != nil { NSLog("TYPE TEST sent %@ to default browser ok=%d", u.absoluteString, ok ? 1 : 0) }
        } else {
            Browser.shared.open(u)
        }
    }
}

struct SuggestionRow: View {
    let title: String
    let url: String
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                Text(title.isEmpty ? url : title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text(URL(string: url)?.host ?? "").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hover.on ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
    }
}

/// A window waiting in the notch: a picture of its current tab, plus how many tabs it has.
struct WindowCard: View {
    @ObservedObject var win: BrowserWindow
    @StateObject private var hover = Flag()

    var body: some View {
        let t = win.current
        Button { Browser.shared.bringBack(win) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    Color.white.opacity(0.06)
                    if let s = t?.snapshot {
                        Image(nsImage: s).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "globe").foregroundStyle(.white.opacity(0.3))
                    }
                }
                .frame(width: 92, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if win.tabs.count > 1 {
                        Text("\(win.tabs.count)").font(.system(size: 9, weight: .bold)).monospacedDigit()
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.black.opacity(0.75)))
                            .padding(3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if win.tabs.contains(where: \.playing) {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 8, weight: .bold))
                            .padding(3).background(Circle().fill(Color.cyan)).padding(3)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    }
                }
                HStack(spacing: 4) {
                    if let f = t?.favicon { Image(nsImage: f).resizable().frame(width: 10, height: 10) }
                    Text(t?.title ?? "New Tab").font(.system(size: 9, weight: .medium)).lineLimit(1)
                }
                .frame(width: 92, alignment: .leading)
            }
            .opacity(win.shelved ? 1 : 0.7)
            .scaleEffect(hover.on ? 1.05 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hover.on {
                Button { win.close() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .help(win.shelved ? "Bring back" : "Show window")
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { hover.on = h } }
        .transition(.scale.combined(with: .opacity))
    }
}

/// The small square NotchBrowse button next to Pinned Apps.
struct SquareButton: View {
    let icon: String
    let color: Color
    var help = ""
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                .rotationEffect(.degrees(hover.on ? 18 : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(hover.on ? 0.12 : 0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { hover.on = h } }
    }
}
