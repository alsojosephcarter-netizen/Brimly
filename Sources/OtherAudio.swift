import AppKit
import CoreAudio

// Media from any other app: Safari, Chrome, Podcasts, QuickTime, VLC, games…
//
// Core Audio says which apps are making sound right now (the same list per-app volume uses).
// Notch shows that app in the media tab and the music live activity, and controls it with the
// Mac's media keys (play/pause, next, previous), which work for whatever is playing.
//
// Safari can also say exactly what's playing (title, artist, artwork, position) and be paused or
// seeked in the right tab, but only once its "Allow JavaScript from Apple Events" setting is on.
// Without it, Safari still shows up and its buttons still work, just without the song name.

enum OtherAudio {
    struct Found {
        var bundle: String
        var name: String            // the app, e.g. "Safari"
        var playing: Bool
        var title: String
        var artist: String
        var position: Double = 0
        var duration: Double = 0    // 0 = unknown (no seek bar)
        var artURL: URL? = nil
        var icon: NSImage? = nil
        var tab: String? = nil      // Safari: "windowID,tabIndex" of the tab that's playing
        var needsJS = false         // Safari is playing, but won't say what until JS is allowed
    }

    static let safari = "com.apple.Safari"

    /// Apps Notch already handles itself, and calls (their sound isn't "media").
    private static let skip: Set<String> = [
        "com.apple.Music", "com.spotify.client",
        "com.apple.FaceTime", "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
        "com.apple.controlcenter", "com.apple.systemsoundserverd",
    ]

    // Only touched on Scripts.queue.
    private static var last: Found?
    private static var lastSeen = Date.distantPast
    private static var playingSince: [String: Date] = [:]

    // MARK: Which apps are making sound

    /// Apps making sound right now, by bundle id. Safe to call off the main thread.
    static func soundingApps() -> [(bundle: String, name: String, icon: NSImage?)] {
        let me = getpid()
        var out: [(String, String, NSImage?)] = []
        for p in CA.ids(CA.system, kAudioHardwarePropertyProcessObjectList) {
            let on: UInt32 = CA.get(p, kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, UInt32(0))
            guard on != 0 else { continue }
            let pid: pid_t = CA.get(p, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, pid_t(0))
            guard pid != me, pid > 0 else { continue }
            let bid = CA.string(p, kAudioProcessPropertyBundleID)
            // Web pages play from WebKit's helper process. NotchBrowse uses WebKit too, so make
            // sure the helper belongs to a browser and not to Notch itself.
            var app = AudioManager.owningApp(pid: pid, bundleID: bid)
            if bid?.hasPrefix("com.apple.WebKit") == true {
                // Which app the web page belongs to: Safari, a web app in the Dock (e.g. "YouTube"),
                // or Notch's own NotchBrowse (skipped).
                let owner = responsible(pid)
                if owner == me { continue }
                if owner != pid, let r = NSRunningApplication(processIdentifier: owner), let b = r.bundleIdentifier {
                    app = (b, r.localizedName ?? app?.name ?? "Browser", r.icon)
                }
            }
            guard let app, !skip.contains(app.id),
                  app.id != Bundle.main.bundleIdentifier, !out.contains(where: { $0.0 == app.id }) else { continue }
            out.append((app.id, app.name, app.icon))
        }
        return out
    }

    /// The app that launched a helper process (e.g. Safari for its WebKit sound process).
    private static let responsibleFn: (@convention(c) (pid_t) -> pid_t)? = {
        guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(s, to: (@convention(c) (pid_t) -> pid_t).self)
    }()
    static func responsible(_ pid: pid_t) -> pid_t { responsibleFn?(pid) ?? pid }

    // MARK: What's playing

    /// What another app is playing, if anything. Runs on Scripts.queue.
    static func read() -> Found? {
        let now = Date()
        let apps = soundingApps()
        // A beep or a notification sound isn't media: only count apps that keep playing (2 s).
        for a in apps where playingSince[a.bundle] == nil { playingSince[a.bundle] = now }
        for k in playingSince.keys where !apps.contains(where: { $0.bundle == k }) { playingSince[k] = nil }
        let steady = apps.filter { now.timeIntervalSince(playingSince[$0.bundle]!) >= 2 }
        // Keep following the same app while it's still playing; otherwise take the first.
        if let a = steady.first(where: { $0.bundle == last?.bundle }) ?? steady.first {
            var f = Found(bundle: a.bundle, name: a.name, playing: true, title: a.name,
                          artist: "Playing audio", icon: a.icon)
            if a.bundle == safari { readSafari(&f) } else { readWindowTitle(&f) }
            last = f
            lastSeen = now
            return f
        }
        // It went quiet: most likely paused. Keep showing it for a while so it can be resumed,
        // as long as the app is still open.
        if var l = last, now.timeIntervalSince(lastSeen) < 30 * 60,
           !NSRunningApplication.runningApplications(withBundleIdentifier: l.bundle).isEmpty {
            l.playing = false
            if l.bundle == safari, l.tab != nil {
                var again = l
                readSafari(&again, onlyTab: true)
                if again.tab != nil { l = again; l.playing = false; last = l }
            }
            return l
        }
        last = nil
        return nil
    }

    // MARK: Other apps

    /// The title of the app's window (with Accessibility permission), which is usually what's
    /// playing: the video's name in a YouTube web app, the file name in QuickTime, and so on.
    /// Not used for Safari, whose window could be showing a different tab from the one playing.
    private static func readWindowTitle(_ f: inout Found) {
        guard AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: f.bundle).first?.processIdentifier
        else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var title: String?
        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            var w: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attr as CFString, &w) == .success, let w,
                  CFGetTypeID(w) == AXUIElementGetTypeID() else { continue }
            var t: CFTypeRef?
            if AXUIElementCopyAttributeValue(w as! AXUIElement, kAXTitleAttribute as CFString, &t) == .success,
               let s = t as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { title = s; break }
        }
        guard var t = title else { return }
        // "Song name - YouTube" → "Song name" (the app's name is shown underneath anyway).
        for sep in [" - ", " – ", " — ", " | "] where t.hasSuffix(sep + f.name) {
            t = String(t.dropLast(sep.count + f.name.count))
        }
        // "(337) Video name" → "Video name" (sites put your unread-notification count in front).
        if let r = t.range(of: #"^\(\d+\+?\)\s+"#, options: .regularExpression) { t.removeSubrange(r) }
        if t != f.name {
            f.title = t
            f.artist = f.name
        }
    }

    // MARK: Safari

    /// Looks through Safari's tabs for one that's playing, and reads what it is.
    /// Prefers the page's own Now Playing info (the same title, artist and artwork it gives the
    /// Lock Screen), then the page title and the site's preview image.
    static let js = """
    (function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));\
    var m=ms.find(function(e){return !e.paused})||ms.find(function(e){return e.currentTime>0});\
    if(!m)return '';var md=navigator.mediaSession&&navigator.mediaSession.metadata;var art='';\
    if(md&&md.artwork&&md.artwork.length){art=md.artwork[md.artwork.length-1].src}\
    if(!art){var og=document.querySelector('meta[property="og:image"]');if(og)art=og.content}\
    return JSON.stringify({p:!m.paused,t:(md&&md.title)||document.title,a:(md&&md.artist)||location.hostname.replace(/^www\\./,''),\
    art:art,pos:m.currentTime||0,dur:isFinite(m.duration)?m.duration:0})})()
    """

    private static func readSafari(_ f: inout Found, onlyTab: Bool = false) {
        let quoted = js.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let src: String
        if let tab = last?.tab ?? f.tab, let comma = tab.firstIndex(of: ",") {
            let w = tab[..<comma], t = tab[tab.index(after: comma)...]
            // Check the tab that was playing first; if it isn't any more, look through all of them.
            src = """
            tell application "Safari"
                try
                    set r to do JavaScript "\(quoted)" in tab \(t) of (first window whose id is \(w))
                    if r is not missing value and r is not "" then return "\(tab)" & linefeed & r
                end try
                \(onlyTab ? "return \"\"" : "")
            end tell
            """ + (onlyTab ? "" : "\n" + searchAll(quoted))
        } else {
            if onlyTab { return }
            src = searchAll(quoted)
        }
        let (out, err) = Scripts.run(src)
        if err == 8 || err == -1708 { f.needsJS = true; return }     // "Allow JavaScript from Apple Events" is off
        guard err == 0, let text = out?.stringValue, let nl = text.firstIndex(of: "\n") else {
            if onlyTab { f.tab = nil }
            return
        }
        let tab = String(text[..<nl])
        guard let data = String(text[text.index(after: nl)...]).data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        f.tab = tab
        f.playing = j["p"] as? Bool ?? f.playing
        if let t = j["t"] as? String, !t.isEmpty { f.title = t }
        if let a = j["a"] as? String { f.artist = a }
        f.position = (j["pos"] as? NSNumber)?.doubleValue ?? 0
        f.duration = (j["dur"] as? NSNumber)?.doubleValue ?? 0
        if let s = j["art"] as? String, let u = URL(string: s), u.scheme?.hasPrefix("http") == true { f.artURL = u }
    }

    private static func searchAll(_ quoted: String) -> String {
        """
        tell application "Safari"
            repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                    set i to i + 1
                    set r to do JavaScript "\(quoted)" in t
                    if r is not missing value and r is not "" then return ((id of w) as string) & "," & i & linefeed & r
                end repeat
            end repeat
        end tell
        return ""
        """
    }

    /// Runs JavaScript in the Safari tab that's playing (play/pause and seeking hit the right tab).
    static func safariRun(_ tab: String, _ code: String) {
        guard let comma = tab.firstIndex(of: ",") else { return }
        let w = tab[..<comma], t = tab[tab.index(after: comma)...]
        let quoted = code.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = Scripts.run("tell application \"Safari\" to do JavaScript \"\(quoted)\" in tab \(t) of (first window whose id is \(w))")
    }

    static let toggleJS = "(function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));var m=ms.find(function(e){return !e.paused})||ms.find(function(e){return e.currentTime>0});if(m){m.paused?m.play():m.pause()}})()"
    static func seekJS(_ seconds: Int) -> String {
        "(function(){var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));var m=ms.find(function(e){return !e.paused})||ms.find(function(e){return e.currentTime>0});if(m){m.currentTime=\(seconds)}})()"
    }

    // MARK: Noticing quickly

    /// Checks every 2 seconds (off the main thread) whether the set of apps making sound changed,
    /// so a video starting in Safari shows up in the notch within a couple of seconds.
    static func watch(onChange: @escaping () -> Void) {
        let q = DispatchQueue(label: "notch.otheraudio", qos: .utility)
        var previous: [String] = []
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(400))
        t.setEventHandler {
            guard ScreenState.awake else { return }
            let now = soundingApps().map(\.bundle).sorted()
            if now != previous {
                previous = now
                // Once more after it has played for 2 s, which is when it counts as media.
                DispatchQueue.main.async(execute: onChange)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: onChange)
            }
        }
        t.resume()
        timer = t
    }
    private static var timer: DispatchSourceTimer?
}
