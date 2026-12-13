import SwiftUI
import WebKit
import AppKit
import AVFoundation
import EventKit
import IOKit
import IOKit.ps
import ServiceManagement
import UniformTypeIdentifiers

// NOTE: this builds with the Command Line Tools, which can't expand SwiftUI's @State macro.
// View-local state therefore lives in the model or in small ObservableObjects (Flag).

// MARK: - Sizes

enum Size {
    static var collapsedW: CGFloat { Prefs.shared.length.width }   // Settings › Theme › Length
    static var activityW: CGFloat { collapsedW + 90 }               // collapsed, but showing music / charging
    static let expandedW: CGFloat = 580     // largest the popup gets (sets the window size)
    static let expandedH: CGFloat = 300
    static let mirrorVideo = CGSize(width: 300, height: 225)   // 4:3 camera picture
    static let mirrorBorder: CGFloat = 14
    static let mirrorControls: CGFloat = 52    // shutter + record buttons under the Mirror
}

enum Page { case home, mirror, media, clipboard, system, timer, apps, weather, volume, nearby, browse, rewind, player, search, claude, notes, colors, speed }

final class Flag: ObservableObject { @Published var on = false }

// MARK: - Clipboard items

enum ClipItem: Hashable {
    case file(URL)
    case text(String)

    var stored: [String: String] {
        switch self {
        case .file(let u): return ["kind": "file", "value": u.path]
        case .text(let t): return ["kind": "text", "value": t]
        }
    }

    init?(stored d: [String: String]) {
        guard let v = d["value"] else { return nil }
        if d["kind"] == "file" {
            guard FileManager.default.fileExists(atPath: v) else { return nil }
            self = .file(URL(fileURLWithPath: v))
        } else {
            self = .text(v)
        }
    }
}

// MARK: - Model

final class NotchModel: ObservableObject {
    @Published var expanded = false
    @Published var closing = false      // the short merge-back animation when the notch closes
    @Published var homePage = 0         // 0 = Mirror/Media/System, 1 = Weather/Volume/Settings
    @Published var navForward = true    // which way pages slide
    /// You left with the Mirror open: the camera stays on as a live activity, and hovering goes back to it.
    @Published var mirrorLive = false
    var holdClosed = false              // after opening an app: stay shut until the mouse leaves
    var openSettings: () -> Void = {}

    /// A quick swell and wobble, like the notch just swallowed something.
    func gulpNow() {
        guard !Prefs.shared.reduceMotion else { return }
        withAnimation(.spring(response: 0.14, dampingFraction: 0.9)) { gulp = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.42)) { self.gulp = 0 }
        }
    }

    func setHomePage(_ n: Int) {
        let target = max(0, min(homePageCount - 1, n))
        guard target != homePage else { return }
        withAnimation(Prefs.shared.reduceMotion ? .easeOut(duration: 0.2)
                                                : .spring(response: 0.42, dampingFraction: 0.82)) {
            homePage = target
        }
    }
    @Published var pinnedApps: [URL] = []
    @Published var page: Page = .home
    @Published var barHeight: CGFloat = 32
    @Published var dropTarget = false
    @Published var entrance: CGFloat = 1     // 0 = up above the screen (locked), 1 = in place
    @Published var gulp: CGFloat = 0         // the notch swallowing a NotchBrowse window

    // Now playing (Music / Spotify only, via AppleScript)
    @Published var player: String? = nil
    /// The last error asking Music / Spotify (-1743 = Notch isn't allowed to control it).
    var lastScriptError = 0
    @Published var title = ""
    @Published var artist = ""
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var volume: Double = 50
    @Published var artwork: NSImage? = nil {
        didSet {
            let c = artwork?.vividColor() ?? .pink
            withAnimation(.easeInOut(duration: 0.5)) { artColor = c }
        }
    }
    /// The standout colour of the song's artwork (the waveform and glow use it).
    @Published var artColor: Color = .pink
    @Published var otherSource = false      // playing in another app (Safari, QuickTime…), not Music/Spotify
    @Published var needsBrowserJS = false   // Safari is playing but its JavaScript setting is off
    var otherBundle: String?
    var safariTab: String?
    var holdOpen = false                    // keep the notch open (e.g. while choosing files)
    /// After play/pause is pressed in the notch for another app: what it should now be, until when.
    /// (Apps keep their sound channel open for several seconds after pausing, so that can't be trusted yet.)
    private var heldPlaying: (playing: Bool, until: Date)?
    var polledAt = Date()
    private var lastTrackKey = ""
    private var mediaInFlight = false
    private var mediaAgain = false
    private var lastMediaRead = Date.distantPast
    private var mediaNudge: DispatchWorkItem?
    private var volumeWork: DispatchWorkItem?
    private var volumeChangedAt = Date.distantPast

    // Battery
    @Published var battery = 100
    @Published var charging = false
    @Published var onPower = false
    @Published var hasBattery = false
    @Published var minutesLeft: Int? = nil      // to empty, or to full when charging
    private var firstBatteryRead = true

    // System
    @Published var cpu: Double = 0
    @Published var gpu: Double? = nil
    @Published var ramUsed: Double = 0
    @Published var ramTotal: Double = 1
    @Published var diskUsed: Double = 0
    @Published var diskTotal: Double = 1
    private var lastTicks: (busy: Double, total: Double)? = nil


    // Clipboard
    @Published var clips: [ClipItem] = [] {
        didSet { UserDefaults.standard.set(clips.map(\.stored), forKey: "clips") }
    }
    @Published var copiedNote: String? = nil

    let camera = Camera()

    // Live activities
    @Published var activity: LiveActivity? = nil
    var queue: [LiveActivity] = []
    var activityDeadline = Date.distantFuture
    @Published var micOn = false
    @Published var micSince: Date? = nil
    @Published var micMuted = false          // call mute: the mic is muted for every app
    @Published var captionsOn = false
    @Published var captionVisible = false    // live captions showing under the notch (the words live in CaptionText)
    @Published var cameraOn = false
    @Published var capsOn = false
    @Published var focusName: String? = nil
    var ownCopyChange = -1
    private var lowWarned = 100
    private var fullShown = false

    // Calendar + Reminders widgets
    let eventStore = EKEventStore()
    @Published var upcoming: [EKEvent] = []
    @Published var openReminders: [EKReminder] = []
    @Published var reminderCount = 0
    @Published var calendarStatus: EKAuthorizationStatus = .notDetermined
    @Published var remindersStatus: EKAuthorizationStatus = .notDetermined

    // Timer page
    @Published var timerMode: TimerMode = .timer
    @Published var countdownEnd: Date? = nil
    @Published var countdownPaused: Double? = nil
    @Published var countdownTotal: Double = 0
    @Published var pomodoroPhase: String? = nil
    @Published var stopwatchStart: Date? = nil
    @Published var stopwatchAccum: Double = 0

    init() {
        let saved = UserDefaults.standard.array(forKey: "clips") as? [[String: String]] ?? []
        var items = saved.compactMap(ClipItem.init(stored:))
        // Bring over files from the old "shelf" once.
        if let old = UserDefaults.standard.stringArray(forKey: "shelf") {
            items += old.filter { FileManager.default.fileExists(atPath: $0) }
                        .map { .file(URL(fileURLWithPath: $0)) }
            UserDefaults.standard.removeObject(forKey: "shelf")
        }
        clips = items
    }


    func open(_ p: Page) {
        // Set the slide direction first, then change page on the next pass so both the old and
        // new page slide the right way.
        navForward = p != .home
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { self.page = p }
        }
        if p == .mirror { camera.start() } else { mirrorLive = false; camera.stop() }
        if p == .system { readSystem() }
        if p == .media { readMedia() }
        if p == .weather { WeatherService.shared.refresh() }
        if p == .volume { AudioManager.shared.wake() }
    }

    /// The open popup is only as big as the page needs.
    var expandedSize: CGSize {
        switch page {
        case .home: return CGSize(width: 580, height: barHeight + 168)
        case .mirror:
            return CGSize(width: Size.mirrorVideo.width + Size.mirrorBorder * 2,
                          height: barHeight + Size.mirrorVideo.height + Size.mirrorControls + Size.mirrorBorder)
        case .volume: return CGSize(width: 580, height: barHeight + 220)
        case .rewind: return CGSize(width: 580, height: barHeight + 240)
        case .search: return CGSize(width: 620, height: barHeight + 340)
        case .claude: return CGSize(width: 620, height: barHeight + (Prefs.shared.aiTool == .wisp ? 300 : 250))
        case .notes: return CGSize(width: 620, height: barHeight + 250)
        case .colors: return CGSize(width: 580, height: barHeight + 200)
        case .speed: return CGSize(width: 580, height: barHeight + (SpeedTest.shared.history.isEmpty ? 150 : 215))
        case .player:
            let np = NotchPlayer.shared
            if np.hasVideo && !np.showLibrary {
                let v = np.videoSize()
                return CGSize(width: max(v.width, 360) + NotchPlayer.border * 2,
                              height: barHeight + v.height + NotchPlayer.controls + NotchPlayer.border)
            }
            return CGSize(width: 580, height: barHeight + 220)
        case .nearby: return CGSize(width: 580, height: barHeight + 240)
        default: return CGSize(width: 580, height: barHeight + 180)
        }
    }

    func collapse() {
        expanded = false
        page = .home
        camera.stop()
    }

    // MARK: Battery

    func readBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let newOnPower = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if !hasBattery { hasBattery = true }
            let pct = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            if battery != pct { battery = pct }
            let ch = d[kIOPSIsChargingKey] as? Bool ?? false
            if charging != ch { charging = ch }
            let mins = charging ? d[kIOPSTimeToFullChargeKey] as? Int : d[kIOPSTimeToEmptyKey] as? Int
            let left = (mins ?? -1) > 0 ? mins : nil
            if minutesLeft != left { minutesLeft = left }
            if !firstBatteryRead && newOnPower != onPower {
                show(LiveActivity(key: "power", icon: newOnPower ? "bolt.fill" : "battery.75percent",
                                  color: newOnPower ? .green : .white,
                                  title: newOnPower ? "Charging" : "On battery", detail: "\(battery)%",
                                  progress: Double(battery) / 100))
            }
            if onPower != newOnPower { onPower = newOnPower }
            // Low battery at 20% and 10%, once each until you charge.
            if onPower { lowWarned = 100 }
            else if battery <= 10 && lowWarned > 10 || battery <= 20 && lowWarned > 20 {
                lowWarned = battery <= 10 ? 10 : 20
                show(LiveActivity(key: "lowbat", style: .banner, icon: "battery.25percent", color: .red,
                                  title: "Low battery: \(battery)%", detail: "Battery",
                                  body: minutesLeft.map { "About \($0 / 60)h \($0 % 60)m left. Plug in soon" } ?? "Plug in soon",
                                  duration: 6))
            }
            // Fully charged
            if onPower && battery >= 100 && !fullShown && !firstBatteryRead {
                fullShown = true
                show(LiveActivity(key: "full", icon: "battery.100percent.bolt", color: .green,
                                  title: "Fully charged", detail: "100% · Unplug", duration: 4))
            }
            if battery < 95 { fullShown = false }
            if firstBatteryRead && battery >= 100 { fullShown = true }
            firstBatteryRead = false
        }
    }

    // MARK: System stats

    func readSystem() {
        // CPU: busy ticks since the last sample, across all cores.
        let t = Self.cpuTicks()
        if let last = lastTicks, t.total > last.total {
            cpu = (t.busy - last.busy) / (t.total - last.total) * 100
        }
        lastTicks = t

        gpu = Self.gpuUtilization()

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if ok == KERN_SUCCESS {
            let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
            ramUsed = Double(pages) * Double(vm_kernel_page_size)
        }
        ramTotal = Double(ProcessInfo.processInfo.physicalMemory)

        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacityForImportantUsage {
            diskTotal = Double(total)
            diskUsed = Double(total) - Double(free)
        }
        readBattery()
    }

    private static func cpuTicks() -> (busy: Double, total: Double) {
        var count: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        var n: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) == KERN_SUCCESS,
              let info else { return (0, 0) }
        var busy = 0.0, total = 0.0
        for i in 0..<Int(n) {
            let b = Int(CPU_STATE_MAX) * i
            let user = Double(info[b + Int(CPU_STATE_USER)])
            let sys = Double(info[b + Int(CPU_STATE_SYSTEM)])
            let nice = Double(info[b + Int(CPU_STATE_NICE)])
            let idle = Double(info[b + Int(CPU_STATE_IDLE)])
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                      vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride))
        return (busy, total)
    }

    private static func gpuUtilization() -> Double? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(it) }
        var entry = IOIteratorNext(it)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(it) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let d = props?.takeRetainedValue() as? [String: Any],
               let perf = d["PerformanceStatistics"] as? [String: Any],
               let u = perf["Device Utilization %"] as? Int {
                return Double(u)
            }
        }
        return nil
    }

    // MARK: Now playing

    private let players: [(bundle: String, name: String)] = [
        ("com.spotify.client", "Spotify"),
        ("com.apple.Music", "Music"),
    ]

    /// Asks Music / Spotify what's playing. The asking happens on a background queue, so a slow
    /// answer can never make the notch stutter; the results are applied here on the main thread.
    func readMedia() {
        guard !mediaInFlight else { mediaAgain = true; return }
        mediaInFlight = true
        lastMediaRead = Date()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let apps = players.filter { running.contains($0.bundle) }.map(\.name)
        let previousKey = lastTrackKey
        Scripts.queue.async { [weak self] in
            var best: (name: String, parts: [String])? = nil
            var err = 0
            for name in apps {
                // Only ask apps that are already open, so this never launches them.
                let durExpr = name == "Spotify" ? "((duration of current track) / 1000) as integer"
                                                : "(duration of current track) as integer"
                let src = """
                tell application "\(name)"
                    set s to player state as string
                    if s is "playing" or s is "paused" then
                        return s & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & ((player position) as integer) & linefeed & (\(durExpr)) & linefeed & (sound volume)
                    end if
                end tell
                return ""
                """
                let (out, e) = Scripts.run(src)
                if e != 0 { err = e }
                guard let text = out?.stringValue, !text.isEmpty else { continue }
                let parts = text.components(separatedBy: "\n")
                guard parts.count >= 6 else { continue }
                if parts[0] == "playing" { best = (name, parts); break }
                if best == nil { best = (name, parts) }
            }
            // Nothing playing in Music or Spotify: maybe another app is (Safari, QuickTime…).
            var other: OtherAudio.Found? = nil
            if best?.parts[0] != "playing", let o = OtherAudio.read() {
                other = o
                best = (o.name, [o.playing ? "playing" : "paused", o.title, o.artist,
                                 String(Int(o.position)), String(Int(o.duration)), ""])
            }
            // A new song: fetch its artwork (and Spotify's song link for Rewind) here too.
            var art: NSImage? = nil
            var artURL: URL? = nil
            var songID = ""
            if let o = other, let b = best, b.name + b.parts[1] + b.parts[2] != previousKey {
                artURL = o.artURL
                if artURL == nil { art = o.icon }       // no artwork: the app's own icon
            } else if let b = best, b.name + b.parts[1] + b.parts[2] != previousKey {
                if b.name == "Music" {
                    let src = """
                    tell application "Music"
                        if (count of artworks of current track) > 0 then return raw data of artwork 1 of current track
                    end tell
                    """
                    if let data = Scripts.run(src).0?.data { art = NSImage(data: data) }
                } else {
                    if let u = Scripts.run("tell application \"Spotify\" to return artwork url of current track").0?.stringValue {
                        artURL = URL(string: u)
                    }
                    songID = Scripts.run("tell application \"Spotify\" to return id of current track").0?.stringValue ?? ""
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastScriptError = err
                let np = NotchPlayer.shared
                if np.active && (np.playing || best?.parts[0] != "playing") {
                    self.applyNotchPlayer()
                    self.mediaInFlight = false
                    if self.mediaAgain { self.mediaAgain = false; self.readMedia() }
                    return
                }
                if self.otherSource != (other != nil) { self.otherSource = other != nil }
                if self.needsBrowserJS != (other?.needsJS ?? false) { self.needsBrowserJS = other?.needsJS ?? false }
                self.otherBundle = other?.bundle
                self.safariTab = other?.tab
                self.applyMedia(best, art: art, artURL: artURL, songID: songID)
                self.mediaInFlight = false
                if self.mediaAgain { self.mediaAgain = false; self.readMedia() }
            }
        }
    }

    private func applyMedia(_ best: (name: String, parts: [String])?, art: NSImage?, artURL: URL?, songID: String) {
        guard let b = best else {
            if player != nil { player = nil; isPlaying = false; artwork = nil; lastTrackKey = "" }
            return
        }
        // Only touch what changed, so the notch isn't redrawn for nothing.
        if player != b.name { player = b.name }
        var playing = b.parts[0] == "playing"
        if otherSource, let h = heldPlaying, Date() < h.until { playing = h.playing }
        if isPlaying != playing { isPlaying = playing }
        if title != b.parts[1] { title = b.parts[1] }
        if artist != b.parts[2] { artist = b.parts[2] }
        let pos = Double(b.parts[3]) ?? 0
        let dur = Double(b.parts[4]) ?? 0
        if duration != dur { duration = dur }
        // The position keeps counting on its own between checks; only correct it if it drifted.
        if !playing || abs(livePosition(at: Date()) - pos) > 1.5 {
            if position != pos { position = pos }
            polledAt = Date()
        }
        // Don't fight the slider while it's being dragged.
        if Date().timeIntervalSince(volumeChangedAt) > 2, let v = Double(b.parts[5]), v != volume { volume = v }
        let key = b.name + title + artist
        guard key != lastTrackKey else { return }
        let first = lastTrackKey.isEmpty
        lastTrackKey = key
        if isPlaying && !otherSource {
            Rewind.shared.add(RewindEntry(kind: .song, title: title, detail: artist,
                                          ref: songID.isEmpty ? key : songID, player: b.name))
        }
        artwork = art
        if let u = artURL {
            URLSession.shared.dataTask(with: u) { data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async { if self.lastTrackKey == key { self.artwork = img } }
            }.resume()
        }
        if !first && isPlaying && !(expanded && page == .media) {
            // Wait a moment so the artwork can arrive.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.lastTrackKey == key else { return }
                self.show(LiveActivity(key: "track", icon: "music.note", color: .pink, image: self.artwork,
                                       title: self.title, detail: self.artist, duration: 3.5))
            }
        }
    }

    /// Music and Spotify announce when something changes, so Notch mostly listens instead of asking.
    func listenForMedia() {
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            dnc.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                // Debounce: a song change sends a few of these at once.
                self?.mediaNudge?.cancel()
                let w = DispatchWorkItem { self?.readMedia() }
                self?.mediaNudge = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
            }
        }
    }

    /// The backup check: often while the notch is open (for the seek bar), rarely otherwise.
    func pollMedia() {
        let gap: Double = expanded ? 1.5 : 10
        if Date().timeIntervalSince(lastMediaRead) >= gap { readMedia() }
    }

    /// Position now, counting time since the last poll while playing.
    func livePosition(at date: Date) -> Double {
        guard isPlaying else { return position }
        return min(duration, position + date.timeIntervalSince(polledAt))
    }

    /// Shows what Notch Player is playing as the notch's media (live activity, Media page).
    func applyNotchPlayer() {
        let np = NotchPlayer.shared
        guard let item = np.current else {
            if player == NotchPlayer.name { player = nil; isPlaying = false; artwork = nil; lastTrackKey = "" }
            return
        }
        // Paused, while another app is playing: that app keeps the notch.
        if !np.playing, isPlaying, let p = player, p != NotchPlayer.name { return }
        if otherSource { otherSource = false }
        if needsBrowserJS { needsBrowserJS = false }
        if player != NotchPlayer.name { player = NotchPlayer.name }
        if isPlaying != np.playing { isPlaying = np.playing }
        if title != item.name { title = item.name }
        if artist != NotchPlayer.name { artist = NotchPlayer.name }
        if duration != item.duration { duration = item.duration }
        position = np.position
        polledAt = Date()
        if artwork !== np.artwork { artwork = np.artwork }
        lastTrackKey = NotchPlayer.name + item.id
    }

    func control(_ command: String) {
        guard let p = player else { return }
        if p == NotchPlayer.name {
            let np = NotchPlayer.shared
            switch command {
            case "playpause": np.toggle()
            case "next track": np.next()
            case "previous track": np.previous()
            default:
                if command.hasPrefix("set player position to "), let n = Double(command.split(separator: " ").last ?? "") {
                    np.seek(to: n)
                }
            }
            return
        }
        if otherSource {
            // Another app: the media keys work for anything; Safari's playing tab is controlled directly
            // when its JavaScript setting allows it.
            let tab = safariTab
            switch command {
            case "playpause":
                if let tab { Scripts.queue.async { OtherAudio.safariRun(tab, OtherAudio.toggleJS) } }
                else { MediaKeys.press(.playPause) }
                isPlaying.toggle()
                heldPlaying = (isPlaying, Date().addingTimeInterval(10))
            case "next track": MediaKeys.press(.next)
            case "previous track": MediaKeys.press(.previous)
            default:
                if command.hasPrefix("set player position to "), let tab,
                   let n = Int(command.split(separator: " ").last ?? "") {
                    Scripts.queue.async { OtherAudio.safariRun(tab, OtherAudio.seekJS(n)) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.readMedia() }
            return
        }
        Scripts.queue.async { _ = Scripts.run("tell application \"\(p)\" to \(command)") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.readMedia() }
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        let target = Int(max(0, min(1, fraction)) * duration)
        position = Double(target)
        polledAt = Date()
        control("set player position to \(target)")
    }

    func setVolume(_ v: Double) {
        volume = v
        volumeChangedAt = Date()
        volumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.player else { return }
            if p == NotchPlayer.name { NotchPlayer.shared.volume = v; return }
            Scripts.queue.async { _ = Scripts.run("tell application \"\(p)\" to set sound volume to \(Int(v))") }
        }
        volumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func openPlayer() {
        if player == NotchPlayer.name { open(.player); return }
        if otherSource, let b = otherBundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return
        }
        guard let p = player,
              let bundle = players.first(where: { $0.name == p })?.bundle,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }


    // MARK: Clipboard

    func add(_ item: ClipItem) {
        if case .text(let t) = item, t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        var list = clips
        list.removeAll { $0 == item }
        list.insert(item, at: 0)
        if list.count > 40 { list = Array(list.prefix(40)) }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) { clips = list }
    }

    func pasteFromSystem() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            urls.forEach { add(.file($0)) }
        } else if let s = pb.string(forType: .string) {
            add(.text(s))
        }
    }

    func copy(_ item: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch item {
        case .text(let t): pb.setString(t, forType: .string)
        case .file(let u): pb.writeObjects([u as NSURL])
        }
        ownCopyChange = pb.changeCount
        copiedNote = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.copiedNote = nil }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { self.add(.file(url)) }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    guard let s else { return }
                    DispatchQueue.main.async { self.add(.text(s)) }
                }
            }
        }
        if page != .clipboard { open(.clipboard) }
        return true
    }

    /// On the Pinned Apps page, dropped apps get pinned instead of going to the clipboard.
    func handleDropOnApps(_ providers: [NSItemProvider]) -> Bool {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { self.pin(url) }
            }
        }
        return true
    }
}

// MARK: - Camera (Mirror)

final class Camera: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var denied = false
    @Published var ready = false
    // Photos and videos (see Capture.swift)
    let frameOutput = AVCaptureVideoDataOutput()
    var wantPhoto = false                 // the next camera frame becomes a photo
    var frameCount = 0
    var testHold = false                  // self-test: ignore stop()
    var recorder: VideoRecorder?          // only touched on the camera queue
    var micSession: AVCaptureSession?     // sound for videos, only while recording
    @Published var recording = false
    @Published var recordStart: Date? = nil
    @Published var flash: Double = 0
    @Published var lastSaved: URL? = nil
    var onSaved: ((URL, Bool) -> Void)?
    var onFailed: ((String) -> Void)?
    private var watchingErrors = false
    /// One preview layer for the life of the app, made on the camera queue before the
    /// session first starts, so the session is never changed while it's starting.
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?
    /// The little live "cover" views in the closed notch. They're drawn straight from the camera's
    /// frames: a camera preview that's off screen makes macOS stall the whole camera.
    let coverViews = NSHashTable<CALayer>.weakObjects()
    var coverWanted = false               // read on the camera queue
    private var coverPending = false      // a frame is already on its way to the screen
    private var configured = false
    private var wanted = false
    let queue = DispatchQueue(label: "notch.camera")

    func start() {
        if !watchingErrors {
            watchingErrors = true
            NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { n in
                NSLog("Notch camera runtime error: %@", "\(n.userInfo ?? [:])")
            }
        }
        wanted = true
        GestureEngine.shared.suspend(true)     // Mirror gets the camera to itself
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.run() : (self.denied = true) }
            }
        default: denied = true
        }
    }

    private func run() {
        denied = false
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                if let dev = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: dev),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.addCaptureOutputs()
                self.session.commitConfiguration()
                let layer = AVCaptureVideoPreviewLayer(session: self.session)
                layer.videoGravity = .resizeAspectFill
                if let c = layer.connection, c.isVideoMirroringSupported {
                    c.automaticallyAdjustsVideoMirroring = false
                    c.isVideoMirrored = true
                }
                self.previewLayer = layer
                self.configured = true
            }
            self.attachPreviewNow()
            guard self.wanted else { return }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { if self.wanted { self.ready = true } }
        }
    }

    func stop() {
        if testHold { return }
        if wanted { GestureEngine.shared.suspend(false) }
        wanted = false
        ready = false
        // Finish a video properly before the camera turns off.
        let wasRecording = recording
        if wasRecording { stopRecording() }
        queue.asyncAfter(deadline: .now() + (wasRecording ? 0.6 : 0)) {
            if !self.wanted && self.session.isRunning { self.session.stopRunning() }
        }
    }
}

final class PreviewView: NSView {
    let preview: AVCaptureVideoPreviewLayer
    init(layer preview: AVCaptureVideoPreviewLayer) {
        self.preview = preview
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(preview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
    }
}

extension Camera {
    /// Unplugs the Mirror's big preview while the notch is closed. With it plugged in but off
    /// screen, macOS stops sending camera frames (measured: 16 fps → 0), so the cover froze.
    func detachPreview() {
        queue.async { self.previewLayer?.session = nil }
    }

    /// Plugs it back in (and flips it like a mirror again) when the Mirror opens.
    func attachPreview() { queue.async { self.attachPreviewNow() } }

    /// On the camera queue.
    func attachPreviewNow() {
        guard let l = previewLayer, l.session == nil else { return }
        l.session = session
        if let c = l.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    /// Called for every camera frame (on the camera queue): shows it in the cover views.
    func feedCover(_ buffer: CMSampleBuffer) {
        guard coverWanted, !coverPending, let px = CMSampleBufferGetImageBuffer(buffer) else { return }
        coverPending = true
        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in self.coverViews.allObjects { l.contents = px }
            CATransaction.commit()
            self.queue.async { self.coverPending = false }
        }
    }
}

/// A view that shows the camera's live frames.
struct CameraFrames: NSViewRepresentable {
    let camera: Camera

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = CALayer()
        l.contentsGravity = .resizeAspectFill
        l.masksToBounds = true
        l.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        v.layer = l
        camera.coverViews.add(l)
        camera.queue.async { self.camera.coverWanted = true }
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {}

    final class Coordinator { let camera: Camera; init(_ c: Camera) { camera = c } }
    func makeCoordinator() -> Coordinator { Coordinator(camera) }

    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) {
        let cam = coordinator.camera
        if let l = v.layer { cam.coverViews.remove(l) }
        // Last one gone: stop sending frames to the screen.
        if cam.coverViews.allObjects.isEmpty { cam.queue.async { cam.coverWanted = false } }
    }
}

/// The live camera as a little cover in the closed notch, like a song's album art.
struct CameraCover: View {
    @ObservedObject var camera: Camera
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            Color(white: 0.15)
            if camera.ready {
                CameraFrames(camera: camera)
            } else {
                Image(systemName: "person.crop.square.fill").font(.system(size: size * 0.55))
                    .foregroundStyle(.cyan)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct CameraPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    func makeNSView(context: Context) -> PreviewView { PreviewView(layer: layer) }
    func updateNSView(_ v: PreviewView, context: Context) { v.needsLayout = true }
}

// MARK: - Root view

struct NotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let p = Prefs.shared
        if p.topBar {
            TopBarView(model: model)
        } else {
            notch
        }
    }

    @ViewBuilder var notch: some View {
        let _ = (Perf.bodies += 1)
        let cs = model.collapsedSize
        let es = model.expandedSize
        let open = model.expanded && !model.closing
        let w: CGFloat = open ? es.width : cs.width
        let h: CGFloat = open ? es.height : cs.height
        let r: CGFloat = open ? 26 : (cs.height > model.barHeight ? 22 : min(12, model.barHeight / 2))
        let island = Prefs.shared.island
        let shape = island
            ? AnyShape(RoundedRectangle(cornerRadius: open ? 30 : h / 2, style: .continuous))
            : AnyShape(UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r, style: .continuous))

        VStack(spacing: 0) {
          ZStack(alignment: .top) {
            // Hidden copy of all the shapes; only shows while closing, to do the clay merge.
            if model.expanded {
                GooLayer(model: model)
            }
            // Calendar (left) and Reminders (right) fly out sideways from behind the notch.
            if model.showsWidgets {
                let side = model.widgetSide
                let travel = side / 2 + w / 2
                HStack(alignment: .top, spacing: WidgetSize.gap) {
                    let inX = 20 + WidgetSize.gap + side / 2
                    let inY = cs.height / 2 - (model.barHeight + WidgetSize.gap + side / 2)
                    let left = Prefs.shared.leftWidget, right = Prefs.shared.rightWidget
                    if left != .none {
                        SideFly(fromLeft: true, distance: travel, delay: 0.1) {
                            WidgetShell(side: side, closing: model.closing, dx: inX, dy: inY) {
                                WidgetBody(kind: left, model: model)
                            }
                        }
                    } else {
                        Color.clear.frame(width: side, height: side)
                    }
                    Color.clear.frame(width: w, height: 1)
                    if right != .none {
                        SideFly(fromLeft: false, distance: travel, delay: 0.16) {
                            WidgetShell(side: side, closing: model.closing, dx: -inX, dy: inY) {
                                WidgetBody(kind: right, model: model)
                            }
                        }
                    } else {
                        Color.clear.frame(width: side, height: side)
                    }
                }
                .padding(.top, model.barHeight + WidgetSize.gap)
                .transition(.asymmetric(insertion: .identity, removal: .identity))
            }
            // Live popups sit behind the notch and drop out from under it.
            if model.expanded {
                LiveStack(model: model, width: w, collapsedHeight: cs.height)
                    .padding(.top, h)
                    .transition(.asymmetric(insertion: .identity, removal: .identity))
            }
            ZStack(alignment: .top) {
                ThemeFill(shape: shape)

                if open && model.page == .mirror {
                    MirrorView(model: model, camera: model.camera)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                } else if open && model.page == .player {
                    PlayerPage(model: model)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                } else if open {
                    ExpandedView(model: model)
                        .padding(.top, model.barHeight)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .top)),
                            removal: .opacity.animation(.easeOut(duration: 0.12))))
                } else if !model.expanded || model.closing {
                    // Fades in while things merge, so the pill is ready the moment they land.
                    // The activity is passed in, not just read from the model: with another app's media
                    // updating, the inside could miss the change and show an empty banner-sized notch.
                    CollapsedView(model: model, activity: model.activity)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.3).delay(Merge.duration * 0.4)),
                            removal: .opacity))
                }
            }
            .frame(width: w, height: h)
            .clipShape(shape)
            .shadow(color: .black.opacity(open ? 0.5 : 0), radius: 18, y: 6)
            // Closing: the notch shrinks smoothly with no bounce.
            .animation(model.closing ? Merge.notchSpring : nil, value: model.closing)
          }
          .padding(.top, Prefs.shared.drop)
          .scaleEffect(x: 1 + model.gulp * 0.07, y: 1 + model.gulp * 0.16, anchor: .top)
          // Lock / unlock: the notch grows down out of the top edge (and shrinks back up into it).
          // Anchored to the top, so it never comes away from the top of the screen; the
          // bounce stretches it taller instead of moving it down.
          .scaleEffect(x: 0.55 + 0.45 * min(1, model.entrance), y: max(0.001, model.entrance), anchor: .top)
          .blur(radius: (1 - min(1, model.entrance)) * 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.expanded)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.collapsedSize)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: model.expandedSize)
        .preferredColorScheme(.dark)
    }
}

struct CollapsedView: View {
    @ObservedObject var model: NotchModel
    let activity: LiveActivity?

    var body: some View {
        if let a = activity {
            ActivityView(a: a, model: model)
                .id(a.key)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        } else if model.captionShown {
            VStack(spacing: 0) {
                StatusRow(model: model).frame(height: model.barHeight)
                CaptionStrip(words: CaptionText.shared)
            }
            .transition(.opacity)
        } else {
            StatusRow(model: model).frame(height: model.barHeight)
        }
    }
}

struct ExpandedView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 12) {
        HStack(alignment: .top, spacing: 16) {
            PageSwitch(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(model.page)
            .transition(.push(forward: model.navForward))
            .clipped()

            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1).padding(.vertical, 4)
            InfoPanel(model: model).frame(width: 108)
        }
        if model.page == .home {
            HomeButtons(model: model).frame(height: 38)
        }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .foregroundStyle(.white)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(model.dropTarget ? 0.5 : 0), lineWidth: 2)
                .padding(6)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL, .plainText], isTargeted: $model.dropTarget) {
            model.page == .apps ? model.handleDropOnApps($0) : model.handleDrop($0)
        }
        .contextMenu {
            Menu("Permissions") {
                Button((MenuStatus.accessibility ? "✓ " : "") + "Notifications & calls (Accessibility)…") {
                    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                    if !AXIsProcessTrustedWithOptions(opts) { openPrivacy("Privacy_Accessibility") }
                }
                Button((MenuStatus.fullDisk ? "✓ " : "") + "Focus (Full Disk Access)…") { openPrivacy("Privacy_AllFiles") }
                Button("Calendar & Reminders…") { openPrivacy("Privacy_Calendars") }
                Button("Wi‑Fi name (Location)…") { openPrivacy("Privacy_LocationServices") }
            }
            Toggle("Open at login", isOn: Binding(
                get: { MenuStatus.login },
                set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    MenuStatus.refresh()
                }
            ))
            Divider()
            Button("Quit Brimly") { NSApp.terminate(nil) }
        }
    }
}

/// The page being shown inside the open notch.
struct PageSwitch: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        switch model.page {
        case .home: HomeView(model: model)
        case .media:
            PageFrame(title: "Media", model: model) { MediaPage(model: model) }
                .overlay(alignment: .topTrailing) {
                    // Notch Player: your own videos and music, played in the notch.
                    if prefs.isOn(Feature.player) { Button { model.open(.player) } label: {
                        Label(NotchPlayer.name, systemImage: "play.rectangle.on.rectangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain) }
                }
        case .clipboard: PageFrame(title: "Clipboard", model: model) { ClipboardPage(model: model) }
        case .system: PageFrame(title: "System", model: model) { SystemPage(model: model) }
        case .timer: PageFrame(title: "Timer", model: model) { TimerPage(model: model) }
        case .apps: PageFrame(title: "Pinned Apps", model: model) { AppsPage(model: model) }
        case .weather: PageFrame(title: "Weather", model: model) { WeatherPage() }
        case .volume: PageFrame(title: "Volume", model: model) { VolumePage() }
        case .nearby: PageFrame(title: "Notch to Notch", model: model) { NearbyPage() }
        case .browse: PageFrame(title: "NotchBrowse", model: model) { BrowsePage(model: model) }
        case .search: PageFrame(title: "Search", model: model) { SearchPage(model: model) }
        case .claude: PageFrame(title: prefs.aiTool.rawValue, model: model) { ClaudePage(model: model) }
        case .rewind: PageFrame(title: "Rewind", model: model) { RewindPage() }
        case .notes: PageFrame(title: "Notes", model: model) { NotesPage(model: model) }
        case .colors: PageFrame(title: "Colour Picker", model: model) { ColorsPage() }
        case .speed: PageFrame(title: "Speed Test", model: model) { SpeedPage() }
        case .mirror, .player: EmptyView()
        }
    }
}

/// The buttons along the bottom of the home page.
struct HomeButtons: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var blip = BlipLink.shared
    var body: some View {
        HStack(spacing: 8) {
            wide
            squares
        }
    }

    @ViewBuilder var wide: some View {
        if prefs.isOn(Feature.clipboard) {
            WideButton(icon: "doc.on.clipboard.fill", label: "Clipboard", color: .orange,
                       detail: model.clips.isEmpty ? "" : "\(model.clips.count)") { model.open(.clipboard) }
        }
        if prefs.isOn(Feature.timer) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                WideButton(icon: "timer", label: "Timer", color: .yellow,
                           detail: model.timerText(at: ctx.date) ?? "") { model.open(.timer) }
            }
        }
        if prefs.isOn(Feature.apps) {
            WideButton(icon: "square.grid.2x2.fill", label: "Pinned Apps", color: .purple,
                       detail: "") { model.open(.apps) }
        }
        if !(prefs.isOn(Feature.clipboard) || prefs.isOn(Feature.timer) || prefs.isOn(Feature.apps)) {
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder var squares: some View {
        if prefs.isOn(Feature.browse) {
            SquareButton(icon: "globe", color: .cyan, help: "NotchBrowse") { model.open(.browse) }
                .frame(width: 34)
        }
        if prefs.isOn(Feature.search) {
            SquareButton(icon: "magnifyingglass", color: .mint, help: "Search this Mac") {
                NotchSearch.shared.clear()
                model.open(.search)
            }
            .frame(width: 34)
        }
        if prefs.showAIButton {
            SquareButton(icon: prefs.aiTool.icon, color: prefs.aiTool.color, help: prefs.aiTool.rawValue) {
                model.open(.claude)
            }
            .frame(width: 34)
        }
        if BlipLink.shared.here {
            SquareButton(icon: "pawprint.fill", color: .yellow, help: "Send \(BlipLink.shared.name) back to the desktop") {
                BlipLink.shared.sendHome()
            }
            .frame(width: 34)
        }
        if prefs.isOn(Feature.micMute) {
            SquareButton(icon: model.micMuted ? "mic.slash.fill" : "mic.fill",
                         color: model.micMuted ? .red : .white.opacity(0.85),
                         help: model.micMuted ? "Unmute microphone" : "Mute microphone for every app") {
                MicMute.shared.toggle()
            }
            .frame(width: 34)
        }
    }
}

/// The right-click menu's ticks. Checking them asks other parts of macOS, which is slow, so
/// they're checked when the notch opens instead of every time it redraws.
enum MenuStatus {
    static var accessibility = false
    static var fullDisk = false
    static var login = false
    static func refresh() {
        accessibility = AXIsProcessTrusted()
        fullDisk = Monitors.focusReadable
        login = SMAppService.mainApp.status == .enabled
    }
}

func openPrivacy(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

// MARK: - Home

struct HomeView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 8) {
            // Page dots above the buttons (click to switch too)
            HStack(spacing: 5) {
                ForEach(0..<model.homePageCount, id: \.self) { i in
                    Capsule()
                        .fill(Color.white.opacity(min(model.homePage, model.homePageCount - 1) == i ? 0.85 : 0.25))
                        .frame(width: min(model.homePage, model.homePageCount - 1) == i ? 14 : 5, height: 5)
                        .onTapGesture { model.setHomePage(i) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
            .frame(height: 5)
            GeometryReader { g in
                let tiles = model.homeTiles
                HStack(spacing: 0) {
                    ForEach(0..<model.homePageCount, id: \.self) { p in
                        HStack(spacing: 10) {
                            ForEach(Array(tiles.dropFirst(p * 3).prefix(3).enumerated()), id: \.element) { i, t in
                                tile(t, index: i)
                            }
                            ForEach(0..<max(0, 3 - tiles.dropFirst(p * 3).prefix(3).count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                        .frame(width: g.size.width)
                    }
                }
                .offset(x: -CGFloat(min(model.homePage, model.homePageCount - 1)) * g.size.width)
            }
            .clipped()

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension HomeView {
    @ViewBuilder func tile(_ t: HomeTileKind, index: Int) -> some View {
        switch t {
        case .mirror: HomeTile(icon: "person.crop.square.fill", label: "Mirror", color: .cyan, index: index) { model.open(.mirror) }
        case .media: HomeTile(icon: "play.fill", label: "Media", color: .pink, index: index) { model.open(.media) }
        case .system: HomeTile(icon: "cpu.fill", label: "System", color: .green, index: index) { model.open(.system) }
        case .weather: HomeTile(icon: "cloud.sun.fill", label: "Weather", color: .blue, index: index) { model.open(.weather) }
        case .volume: HomeTile(icon: "slider.horizontal.3", label: "Volume", color: .indigo, index: index) { model.open(.volume) }
        case .settings: HomeTile(icon: "gearshape.fill", label: "Settings", color: .gray, index: index) { model.openSettings() }
        case .rewind: HomeTile(icon: "clock.arrow.circlepath", label: "Rewind", color: .teal, index: index) { model.open(.rewind) }
        case .notes: HomeTile(icon: "note.text", label: "Notes", color: .yellow, index: index) { model.open(.notes) }
        case .colors: HomeTile(icon: "eyedropper.halffull", label: "Colours", color: .pink, index: index) { model.open(.colors) }
        case .speed: HomeTile(icon: "speedometer", label: "Speed Test", color: .green, index: index) { model.open(.speed) }
        case .captions:
            HomeTile(icon: model.captionsOn ? "captions.bubble.fill" : "captions.bubble",
                     label: model.captionsOn ? "Captions On" : "Captions", color: .yellow, index: index) {
                Captions.shared.toggle()
            }
        case .pet:
            HomeTile(icon: "pawprint.fill", label: Prefs.shared.notchPet ? "Pet Out" : "Pet", color: .mint, index: index) {
                Prefs.shared.notchPet.toggle()
            }
        }
    }
}

/// The home page tiles, in order. Settings is always there.
enum HomeTileKind: CaseIterable {
    case mirror, media, system, weather, volume, settings, notes, colors, speed, rewind, captions, pet
    var feature: Feature? {
        switch self {
        case .mirror: return .mirror
        case .media: return .media
        case .system: return .system
        case .weather: return .weather
        case .volume: return .volume
        case .settings: return nil
        case .rewind: return .rewind
        case .notes: return .notes
        case .colors: return .colors
        case .speed: return .speed
        case .captions: return .captions
        case .pet: return .pet
        }
    }
}

extension NotchModel {
    var homeTiles: [HomeTileKind] { HomeTileKind.allCases.filter { $0.feature.map { Prefs.shared.isOn($0) } ?? true } }
    var homePerPage: Int { 3 }
    var homePageCount: Int { max(1, (homeTiles.count + homePerPage - 1) / homePerPage) }
}

struct HomeTile: View {
    let icon: String
    let label: String
    let color: Color
    var index = 0
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(color.opacity(0.22))
                    Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
                        .symbolEffect(.bounce, value: hover.on)
                }
                .frame(width: 38, height: 38)
                Text(label).font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(hover.on ? 0.12 : 0.06))
            )
            .scaleEffect(hover.on ? 1.04 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover.on = h } }
        .popIn(index, after: 0.12)
    }
}

struct WideButton: View {
    let icon: String
    let label: String
    let color: Color
    var detail = ""
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                Text(label).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(color)
                        .lineLimit(1).fixedSize()
                        .rolling(detail)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    // The arrow makes room for a count or countdown when there is one.
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(hover.on ? 0.12 : 0.06))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover.on = h } }
    }
}

struct BackButton: View {
    let title: String
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                    .offset(x: hover.on ? -3 : 0)
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(hover.on ? 1 : 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { hover.on = h } }
    }
}

struct PageFrame<Content: View>: View {
    let title: String
    @ObservedObject var model: NotchModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        if TB.on {
            // Top Bar: the page's name down the left, the page spread across the rest.
            let look = model.page.barLook
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack {
                        Circle().fill(look.color.opacity(0.22))
                        Image(systemName: look.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.color)
                    }
                    .frame(width: 34, height: 34)
                    Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                    Text(look.blurb).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { model.beginClose() } label: {
                        Label("Close", systemImage: "chevron.up").font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: 150, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
                content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                BackButton(title: title) { model.open(.home) }
                content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

// MARK: - Mirror

struct MirrorView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var camera: Camera

    var body: some View {
        VStack(spacing: 0) {
            // The menu-bar strip of the notch stays black, with the close button in it.
            HStack {
                Spacer()
                Button { model.open(.home) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Size.mirrorBorder)
            .frame(height: model.barHeight)

            ZStack {
                Color(white: 0.08)
                if camera.denied {
                    VStack(spacing: 8) {
                        Image(systemName: "video.slash.fill").font(.system(size: 22))
                        Text("Camera access is off").font(.system(size: 12, weight: .semibold))
                        Button("Open Privacy Settings") { openPrivacy("Privacy_Camera") }
                    }
                    .foregroundStyle(.white)
                } else if camera.ready, let layer = camera.previewLayer {
                    CameraPreview(layer: layer)
                        .mask(IrisMask(open: camera.ready))
                    // Shutter flash
                    Color.white.opacity(camera.flash).allowsHitTesting(false)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: Size.mirrorVideo.width, height: Size.mirrorVideo.height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            // A red edge while recording.
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.red.opacity(camera.recording ? 0.9 : 0), lineWidth: 2.5))
            .animation(.easeOut(duration: 0.2), value: camera.recording)

            CaptureBar(camera: camera)
                .frame(width: Size.mirrorVideo.width, height: Size.mirrorControls)
                .padding(.bottom, Size.mirrorBorder)
        }
    }
}

// MARK: - Media

struct MediaPage: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        if model.player != nil && TB.on {
            wide
        } else if model.player == nil {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(.white.opacity(0.4))
                Text("Nothing playing").font(.system(size: 13, weight: .semibold))
                Text("Play something in Music, Spotify, Safari or any app")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 14) {
                CoverView(model: model, size: 100, radius: 14)
                    .id(model.title + (model.artwork == nil ? "" : "art"))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .shadow(color: dominantColor.opacity(0.6), radius: 14)
                    .onTapGesture { model.openPlayer() }
                    .help("Open \(model.player ?? "")")

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        .id("t" + model.title).transition(.push(from: .bottom))
                    Text(model.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        .id("a" + model.artist).transition(.push(from: .bottom))

                    if model.needsBrowserJS {
                        // Safari won't say what's playing until this setting is on.
                        Text("To see what's playing, turn on Safari › Settings › Advanced › Show features for web developers, then Develop › Allow JavaScript from Apple Events.")
                            .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    } else if model.duration > 0 {
                        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                            SeekBar(position: model.livePosition(at: ctx.date), duration: model.duration) {
                                model.seek(to: $0)
                            }
                        }
                        .padding(.top, 2)
                    }

                    HStack(spacing: 16) {
                        ControlButton(icon: "backward.fill") { model.control("previous track") }
                        ControlButton(icon: model.isPlaying ? "pause.fill" : "play.fill", size: 18, filled: true) {
                            model.control("playpause")
                        }
                        ControlButton(icon: "forward.fill") { model.control("next track") }
                    }
                    .frame(maxWidth: .infinity)

                    if !model.otherSource { HStack(spacing: 6) {
                        Image(systemName: "speaker.fill").font(.system(size: 9))
                        Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...100)
                            .controlSize(.mini)
                            .tint(.white)
                        Image(systemName: "speaker.wave.3.fill").font(.system(size: 9))
                    }
                    .foregroundStyle(.white.opacity(0.5)) }
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: model.title)
            .animation(.easeInOut(duration: 0.3), value: model.artwork == nil)
        }
    }

    /// The artwork's colour, for the glow and label.
    var dominantColor: Color { model.artColor }

    /// Top Bar: cover, song, controls, seek bar and volume all in one row.
    var wide: some View {
        HStack(spacing: 22) {
            CoverView(model: model, size: 84, radius: 12)
                .id(model.title + (model.artwork == nil ? "" : "art"))
                .shadow(color: dominantColor.opacity(0.6), radius: 12)
                .onTapGesture { model.openPlayer() }
                .help("Open \(model.player ?? "")")
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(model.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Text(model.player ?? "").font(.system(size: 10, weight: .semibold)).foregroundStyle(dominantColor).lineLimit(1)
            }
            .frame(width: 230, alignment: .leading)
            HStack(spacing: 18) {
                ControlButton(icon: "backward.fill") { model.control("previous track") }
                ControlButton(icon: model.isPlaying ? "pause.fill" : "play.fill", size: 20, filled: true) {
                    model.control("playpause")
                }
                ControlButton(icon: "forward.fill") { model.control("next track") }
            }
            if model.needsBrowserJS {
                Text("To see what's playing, turn on Safari › Settings › Advanced › Show features for web developers, then Develop › Allow JavaScript from Apple Events.")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if model.duration > 0 {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    SeekBar(position: model.livePosition(at: ctx.date), duration: model.duration) { model.seek(to: $0) }
                }
                .frame(maxWidth: .infinity)
            } else {
                Spacer()
            }
            if !model.otherSource {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.fill").font(.system(size: 9))
                    Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...100)
                        .controlSize(.mini).tint(.white)
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 9))
                }
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 170)
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.trailing, 110)        // room for the Notch Player button
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: model.title)
    }
}

struct SeekBar: View {
    let position: Double
    let duration: Double
    let onSeek: (Double) -> Void

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(.white)
                        .frame(width: duration > 0 ? g.size.width * min(1, position / duration) : 0)
                }
                .frame(height: 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                    onSeek(v.location.x / g.size.width)
                })
            }
            .frame(height: 12)
            HStack {
                Text(fmt(position))
                Spacer()
                Text("-" + fmt(max(0, duration - position)))
            }
            .font(.system(size: 9).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
    }

    func fmt(_ s: Double) -> String {
        let t = Int(s.isFinite ? s : 0)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - Clipboard

struct ClipboardPage: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.clips.isEmpty {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(.white.opacity(model.dropTarget ? 0.6 : 0.2))
                    VStack(spacing: 6) {
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 22))
                        Text("Drop files or text here").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.5))
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: TB.on ? [GridItem(.adaptive(minimum: 230), spacing: 8)]
                                             : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                              spacing: 8) {
                        ForEach(Array(model.clips.enumerated()), id: \.element) { i, item in
                            ClipChip(item: item, model: model)
                                .popIn(min(i, 8))
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }
            }
            HStack(spacing: 14) {
                SmallButton(icon: "doc.on.clipboard", label: "Paste") { model.pasteFromSystem() }
                if !model.clips.isEmpty {
                    SmallButton(icon: "trash", label: "Clear") { model.clips.removeAll() }
                }
                Spacer()
                if let note = model.copiedNote {
                    Label(note, systemImage: "checkmark").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                } else if !model.clips.isEmpty {
                    Text("Click to copy · drag out to use")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.35))
                }
            }
        }
    }
}

struct ClipChip: View {
    let item: ClipItem
    @ObservedObject var model: NotchModel
    @StateObject private var hover = Flag()

    var body: some View {
        HStack(spacing: 8) {
            switch item {
            case .file(let url):
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 26, height: 26)
                Text(url.lastPathComponent).font(.system(size: 11, weight: .medium)).lineLimit(1)
            case .text(let t):
                Image(systemName: "text.alignleft").font(.system(size: 13))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.25)))
                    .foregroundStyle(.orange)
                Text(t.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 11)).lineLimit(2)
            }
            Spacer(minLength: 0)
            if hover.on {
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.clips.removeAll { $0 == item } } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(hover.on ? 0.12 : 0.06)))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture(count: 2) { if case .file(let u) = item { NSWorkspace.shared.open(u) } }
        .onTapGesture { model.copy(item) }
        .onDrag {
            switch item {
            case .file(let u): return NSItemProvider(contentsOf: u) ?? NSItemProvider()
            case .text(let t): return NSItemProvider(object: t as NSString)
            }
        }
    }
}

// MARK: - System

struct SystemPage: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: 4) {
            Gauge2(label: "CPU", value: model.cpu / 100, detail: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
                   color: .blue)
            if let g = model.gpu {
                Gauge2(label: "GPU", value: g / 100, detail: "Graphics", color: .purple)
            } else {
                Gauge2(label: "GPU", value: nil, detail: "Unavailable", color: .purple)
            }
            Gauge2(label: "RAM", value: model.ramUsed / model.ramTotal,
                   detail: String(format: "%.1f/%.0f GB", model.ramUsed / 1e9, model.ramTotal / 1e9),
                   color: .yellow)
            Gauge2(label: "Storage", value: model.diskUsed / model.diskTotal,
                   detail: String(format: "%.0f GB free", (model.diskTotal - model.diskUsed) / 1e9),
                   color: .cyan)
            Gauge2(label: "Battery", value: Double(model.battery) / 100, detail: batteryDetail,
                   color: model.charging || model.onPower ? .green : (model.battery <= 20 ? .red : .white))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var batteryDetail: String {
        if let m = model.minutesLeft {
            let t = String(format: "%d:%02d", m / 60, m % 60)
            return model.charging ? "Full in \(t)" : "\(t) left"
        }
        if model.charging { return "Charging" }
        return model.onPower ? "On power" : "On battery"
    }
}

struct Gauge2: View {
    let label: String
    let value: Double?
    let detail: String
    let color: Color
    @StateObject private var filled = Flag()

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: filled.on ? max(0, min(1, value ?? 0)) : 0)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: value)
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .rolling(value.map { Int(($0 * 100).rounded()) } ?? -1)
            }
            .frame(width: 46, height: 46)
            Text(label).font(.system(size: 11, weight: .semibold))
            Text(detail).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.1)) { filled.on = true }
        }
    }
}

// MARK: - Right side (time + battery)

struct InfoPanel: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 0) {
                    Text(ctx.date, format: .dateTime.hour().minute())
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .rolling(ctx.date.formatted(date: .omitted, time: .shortened))
                    Text(ctx.date, format: .dateTime.weekday(.wide).day().month())
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
            }
            if model.hasBattery {
                HStack(spacing: 6) {
                    BatteryIcon(level: model.battery, charging: model.charging || model.onPower)
                    Text("\(model.battery)%").font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .rolling(model.battery)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Small pieces

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct ControlButton: View {
    let icon: String
    var size: CGFloat = 15
    var filled = false
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(filled ? .black : .white)
                .frame(width: filled ? 34 : 28, height: filled ? 34 : 28)
                .background(Circle().fill(filled ? Color.white.opacity(hover.on ? 0.85 : 1)
                                                 : Color.white.opacity(hover.on ? 0.12 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
    }
}

struct SmallButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

struct BatteryIcon: View {
    let level: Int
    let charging: Bool

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.5), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(charging ? Color.green : (level <= 20 ? .red : .white))
                    .frame(width: max(2, 20 * CGFloat(level) / 100))
                    .padding(2)
                if charging {
                    Image(systemName: "bolt.fill").font(.system(size: 7)).foregroundStyle(.black)
                        .symbolEffect(.pulse, isActive: charging)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: 26, height: 12)
            RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.5)).frame(width: 2, height: 5)
        }
    }
}

/// The little bouncing bars for music, in the colour of the song's artwork.
/// The bouncing is a Core Animation animation, so macOS's render server plays it at the
/// display's full frame rate without Notch doing any work per frame.
struct Waveform: NSViewRepresentable {
    var color: Color = .pink

    func makeNSView(context: Context) -> WaveformView { WaveformView() }

    func updateNSView(_ v: WaveformView, context: Context) {
        v.setColor(NSColor(color))
    }
}

final class WaveformView: NSView {
    private var bars: [CALayer] = []
    private var color = NSColor.systemPink

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<4 {
            let b = CALayer()
            b.backgroundColor = color.cgColor
            layer?.addSublayer(b)
            bars.append(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func setColor(_ c: NSColor) {
        guard c != color else { return }
        color = c
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        for b in bars { b.backgroundColor = c.cgColor }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gap: CGFloat = 2
        let w = (bounds.width - gap * 3) / 4
        for (i, b) in bars.enumerated() {
            b.bounds = CGRect(x: 0, y: 0, width: w, height: bounds.height)
            b.position = CGPoint(x: CGFloat(i) * (w + gap) + w / 2, y: bounds.midY)
            b.cornerRadius = w / 2
        }
        CATransaction.commit()
        animate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    /// Each bar gets its own looping bounce: a few waves mixed together, so it looks like music
    /// rather than a metronome. Baked into keyframes once, then left to Core Animation.
    private func animate() {
        guard window != nil, bounds.height > 0 else { return }
        for (i, b) in bars.enumerated() {
            if b.animation(forKey: "bounce") != nil { continue }
            let d = Double(i)
            let length = 6.0                  // seconds before the pattern repeats
            let steps = 180
            var values: [CGFloat] = []
            for k in 0...steps {
                let t = length * Double(k) / Double(steps)
                // Whole cycles over `length` so the loop is seamless.
                let v = 0.5 * abs(sin(.pi * t * 7 / length + d * 1.3))
                      + 0.3 * abs(sin(.pi * t * 11 / length + d * 2.1))
                      + 0.2 * abs(sin(.pi * t * 4 / length + d * 0.7))
                values.append(0.22 + 0.78 * CGFloat(v))
            }
            values[steps] = values[0]
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = values
            a.duration = length
            a.repeatCount = .infinity
            a.calculationMode = .linear
            a.isRemovedOnCompletion = false
            b.add(a, forKey: "bounce")
        }
    }
}

extension NSImage {
    /// The colour that stands out most in the picture: bright, saturated pixels count most.
    /// Dark colours are lifted so they still show up on the black notch.
    func vividColor() -> Color {
        let n = 16
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return .pink }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        // Group pixels by hue and pick the group with the most "vivid" weight.
        var buckets = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        var grey = (w: 0.0, r: 0.0, g: 0.0, b: 0.0)
        for y in 0..<n { for x in 0..<n {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            let s = Double(c.saturationComponent), v = Double(c.brightnessComponent)
            let r = Double(c.redComponent), g = Double(c.greenComponent), b = Double(c.blueComponent)
            if s < 0.2 || v < 0.15 {
                grey.w += 1; grey.r += r; grey.g += g; grey.b += b
                continue
            }
            let w = s * s * v
            let i = min(11, Int(Double(c.hueComponent) * 12))
            buckets[i].w += w; buckets[i].r += r * w; buckets[i].g += g * w; buckets[i].b += b * w
        }}
        let best = buckets.max { $0.w < $1.w }!
        let base: NSColor
        if best.w > 0.6 {
            base = NSColor(red: best.r / best.w, green: best.g / best.w, blue: best.b / best.w, alpha: 1)
        } else if grey.w > 0 {
            // Black-and-white cover: use its light tone.
            base = NSColor(white: max(0.85, (grey.r + grey.g + grey.b) / 3 / grey.w), alpha: 1)
            return Color(nsColor: base)
        } else {
            return .pink
        }
        let h = base.hueComponent, sat = base.saturationComponent, br = base.brightnessComponent
        return Color(nsColor: NSColor(hue: h, saturation: min(1, max(0.55, sat * 1.15)),
                                      brightness: max(0.85, br), alpha: 1))
    }
}

// MARK: - Window

final class NotchPanel: NSPanel {
    weak var model: NotchModel?
    /// Only while you're typing in NotchBrowse. Otherwise, when another window closes, macOS would
    /// hand the keyboard to the notch, and taking it back made the notch flash.
    /// Self-tests only (NOTCH_NO_KEYBOARD): never take the keyboard, so typing elsewhere isn't caught.
    static let noKeyboard = ProcessInfo.processInfo.environment["NOTCH_NO_KEYBOARD"] != nil
    override var canBecomeKey: Bool {
        guard let m = model, !NotchPanel.noKeyboard else { return false }
        return m.expanded && !m.closing && (m.page == .browse || m.page == .search || m.page == .claude || m.page == .notes || m.page == .nearby)
    }
    override var canBecomeMain: Bool { false }
}

final class ClickThroughHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = NotchModel()
    lazy var monitors = Monitors(model: model)
    var panel: NotchPanel!
    var timers: [Timer] = []
    var outsideSince: Date?
    var testMouse: NSPoint?          // self-tests only: pretend the mouse is here
    var swipeAmount: CGFloat = 0
    var swipeDone = false
    var prefsWatch: Any?
    var perfWho: Any?
    var jsTestView: WKWebView?

    func applicationDidFinishLaunching(_ note: Notification) {
        panel = NotchPanel(contentRect: .zero,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.model = model
        panel.contentView = ClickThroughHostingView(rootView: NotchView(model: model))
        panelFull = false
        place()
        watchPanelSize()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(self, selector: #selector(place),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Open at login: turn it on the first time Notch runs. After that the
        // right-click toggle decides, so switching it off sticks.
        if !UserDefaults.standard.bool(forKey: "loginSetUp") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginSetUp")
        }
        NSLog("Notch login item status: %d", SMAppService.mainApp.status.rawValue)

        model.readBattery()
        model.readMedia()
        scheduleHover(hot: true)
        model.listenForMedia()
        NotchPlayer.shared.model = model
        NotchPlayer.shared.makeRoom = { [weak self] in self?.refitPanel() }
        ClaudeHub.shared.model = model
        BlipLink.shared.model = model
        BlipLink.shared.start()
        TopBarActions.open = { [weak self] p in self?.barOpen(p) }
        ColorPicker.shared.model = model
        WispEngine.shared.model = model
        ClaudeHub.shared.openPage = { [weak self] in
            guard let self else { return }
            self.model.navForward = true
            self.model.page = .claude
            self.openNotch()
        }
        ClaudeHub.shared.start()
        OtherAudio.watch { [weak self] in self?.model.readMedia() }
        // Battery: macOS says when the power source or charge changes; the slow timer is a backup.
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<NotchModel>.fromOpaque(ctx).takeUnretainedValue().readBattery()
        }, Unmanaged.passUnretained(model).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        timers = [
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.model.pollMedia() },
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.model.readBattery() },
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let m = self?.model else { return }
                m.checkTimers()
                let p = Prefs.shared
                if m.expanded && (m.page == .system || p.leftWidget == .system || p.rightWidget == .system) {
                    m.readSystem()
                }
            },
        ]
        // First launch: the setup asks for permissions one by one, so don't fire them all at once.
        if SetupWindow.needed { UserDefaults.standard.set(true, forKey: "askedPermissions") }
        monitors.start()
        if (SetupWindow.needed || ProcessInfo.processInfo.environment["NOTCH_SHOW_SETUP"] != nil)
            && ProcessInfo.processInfo.environment["NOTCH_RENDER_SETUP"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SetupWindow.show(notch: self.model, startAt: Int(ProcessInfo.processInfo.environment["NOTCH_SETUP_PAGE"] ?? "") ?? 0) }
        }
        if let out = ProcessInfo.processInfo.environment["NOTCH_RENDER_SETUP"] {
            // Draws each setup page to a PNG, to check the layout.
            let m = SetupModel()
            m.stop()
            // Show the pages the way a new user sees them (nothing allowed yet).
            for p in Perm.allCases { m.states[p] = .notAsked }
            m.states[.camera] = .denied
            for page in [6, 12] {
                m.page = page
                MainActor.assumeIsolated {
                    let r = ImageRenderer(content: SetupView(model: m).environment(\.colorScheme, .dark))
                    r.scale = 1
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: out + "/setup\(page).png"))
                    }
                }
            }
            NSLog("SETUP TEST states=%@", m.states.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: " "))
        }
        model.loadPinned()
        _ = AudioManager.shared          // re-applies any per-app audio you set up before
        GestureEngine.shared.model = model
        GestureEngine.shared.sync()
        Perf.start()
        ScreenState.start()
        if ProcessInfo.processInfo.environment["NOTCH_PERF_WHO"] != nil {
            // Logs what made the notch redraw (debugging only).
            perfWho = model.objectWillChange.sink { _ in
                let st = Thread.callStackSymbols.dropFirst(2).filter { $0.contains("$s5Notch") }.prefix(4)
                    .map { $0.components(separatedBy: " ").filter { $0.hasPrefix("$s5Notch") }.first ?? "" }
                NSLog("WHO %@", st.joined(separator: " | "))
            }
        }
        let env0 = ProcessInfo.processInfo.environment
        MicMute.shared.model = model
        model.camera.onSaved = { [weak self] url, video in
            guard let m = self?.model else { return }
            Rewind.shared.add(RewindEntry(kind: .file, title: video ? "Video" : "Photo",
                                          detail: url.lastPathComponent, ref: url.path))
            m.show(LiveActivity(key: "capture-\(url.path)", style: .banner,
                                icon: video ? "video.fill" : "camera.fill", color: .white,
                                image: video ? NSWorkspace.shared.icon(forFile: url.path) : NSImage(contentsOf: url),
                                title: video ? "Video saved" : "Photo saved",
                                detail: video ? "Movies › Brimly" : "Pictures › Brimly",
                                body: "Drag it anywhere, or tap to show it", file: url, duration: 4,
                                tap: { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
        }
        model.camera.onFailed = { [weak self] text in
            self?.model.show(LiveActivity(key: "capture-fail", icon: "exclamationmark.triangle.fill",
                                          color: .orange, title: text, duration: 2.2))
        }
        if env0["NOTCH_CAPTURE_TEST"] != nil {
            // Opens the Mirror, takes a photo, records 3 seconds of video, and logs the files.
            let c = model.camera
            c.onSaved = { url, video in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                NSLog("CAPTURE TEST saved video=%d bytes=%d %@", video ? 1 : 0, size, url.path)
            }
            c.onFailed = { NSLog("CAPTURE TEST failed %@", $0) }
            for t in [2.0, 3.0, 4.0, 6.0, 8.0, 10.0, 12.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { NSLog("CAPTURE TEST t=%.0f frames=%d running=%d ready=%d", t, c.frameCount, c.session.isRunning ? 1 : 0, c.ready ? 1 : 0) }
            }
            c.testHold = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.openNotch(); self.panel.ignoresMouseEvents = false; self.model.open(.mirror) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { c.testHold = false; self.model.beginClose() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NSLog("CAPTURE TEST ready=%d frames=%d running=%d outputs=%d gestures=%d", c.ready ? 1 : 0, c.frameCount, c.session.isRunning ? 1 : 0, c.session.outputs.count, GestureEngine.shared.running ? 1 : 0); c.takePhoto() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { c.startRecording() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.5) { NSLog("CAPTURE TEST recording=%d", c.recording ? 1 : 0); c.stopRecording() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { c.takePhoto() }   // photos work again after
        }
        Captions.shared.model = model
        Rewind.shared.model = model
        Rewind.shared.start()
        Pet.shared.model = model
        Pet.shared.sync()
        // Self-tests: NOTCH_MUTE_TEST=1 checks the mic goes silent; NOTCH_CAPTION_TEST=1 turns
        // captions on and logs what it hears; NOTCH_PET_TEST=1 logs the pet walking.
        let env = ProcessInfo.processInfo.environment
        if env["NOTCH_MUTE_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MicMute.shared.selfTest() }
        }
        if env["NOTCH_CAPTION_TEST"] != nil {
            var heard = ""
            Captions.shared.test = { heard = $0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Captions.shared.start() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
                p.arguments = [env["NOTCH_CAPTION_TEST"]!]
                try? p.run()
            }
            for t in stride(from: 5.0, through: 20.0, by: 3.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    NSLog("CAPTION TEST t=%.0f on=%d expanded=%d act=%@ shown=%d heard=%@", t, Captions.shared.on ? 1 : 0, self.model.expanded ? 1 : 0, self.model.activity?.key ?? "-",
                          self.model.captionShown ? 1 : 0, heard)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 21) { Captions.shared.stop() }
        }
        if let out = env["NOTCH_RENDER_TEST"] {
            // Draws the open popup for each home page and Rewind to PNGs, to check the layout.
            let shots: [(String, Page, Int)] = [("home0", .home, 0), ("home1", .home, 1), ("home2", .home, 2), ("rewind", .rewind, 0), ("mirror", .mirror, 0)]
            for (i, s) in shots.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(i) * 1.2) {
                    self.model.page = s.1
                    self.model.homePage = s.2
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        MainActor.assumeIsolated {
                            let es = self.model.expandedSize
                            let v = Group {
                                if s.1 == .mirror { MirrorView(model: self.model, camera: self.model.camera) }
                                else { ExpandedView(model: self.model).padding(.top, 0) }
                            }
                                .padding(.top, s.1 == .mirror ? 0 : self.model.barHeight)
                                .frame(width: es.width, height: es.height, alignment: .top)
                                .background(Color.black)
                                .environment(\.colorScheme, .dark)
                            let r = ImageRenderer(content: v)
                            r.scale = 2
                            if let img = r.nsImage, let tiff = img.tiffRepresentation,
                               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                                try? png.write(to: URL(fileURLWithPath: out + "/" + s.0 + ".png"))
                            }
                        }
                    }
                }
            }
        }
        if env["NOTCH_MEDIA_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                NSLog("MEDIA TEST shown=%d", self.model.musicShown ? 1 : 0)
                let c = NSColor(self.model.artColor).usingColorSpace(.deviceRGB)!
                NSLog("MEDIA TEST artColor r=%.2f g=%.2f b=%.2f", c.redComponent, c.greenComponent, c.blueComponent)
                if let art = self.model.artwork, let tiff = art.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "notch-art.png"))
                    NSLog("MEDIA TEST art=%@", NSTemporaryDirectory() + "notch-art.png")
                }
            }
            for t in [2.0, 4.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    self.model.readMedia()
                    NSLog("MEDIA TEST player=%@ playing=%d title=%@ err=%d", self.model.player ?? "nil",
                          self.model.isPlaying ? 1 : 0, self.model.title, self.model.lastScriptError)
                }
            }
        }
        if env["NOTCH_OPEN_TEST"] != nil {
            // Opens the notch, holds it open, then closes it (for screenshots and timing).
            let at = Double(env["NOTCH_OPEN_AT"] ?? "") ?? 2
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                self.model.camera.testHold = true
                MenuStatus.refresh()
                self.openNotch()
                self.setIgnores(false)
                NSLog("OPEN TEST opened panel=%@", NSStringFromRect(self.panel.frame))
                if env["NOTCH_OPEN_PAGE"] == "media" { self.model.open(.media) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + at + 0.5) {
                NSLog("OPEN TEST state expanded=%d closing=%d", self.model.expanded ? 1 : 0, self.model.closing ? 1 : 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + at + 6) {
                NSLog("OPEN TEST closing")
                self.model.camera.testHold = false
                self.model.beginClose()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + at + 8) {
                NSLog("OPEN TEST closed panel=%@", NSStringFromRect(self.panel.frame))
            }
        }
        if env["NOTCH_PET_TEST"] != nil {
            for t in stride(from: 1.0, through: 40.0, by: 1.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    let f = Pet.shared.brain.f
                    NSLog("PET TEST t=%.0f mode=%@ x=%.0f hop=%.1f asleep=%d", t, "\(Pet.shared.brain.mode)",
                          Double(f.x), Double(f.hop), f.asleep ? 1 : 0)
                }
            }
        }
        Nearby.shared.model = model
        Nearby.shared.start()            // Notch to Notch: on in the background unless turned off in Features
        Breaks.shared.model = model
        SpeedTest.shared.model = model
        Breaks.shared.start()            // Break reminders: only count time you're at the Mac
        Browser.shared.start(model: model)
        LockScreen.shared.start(model: model, notchPanel: panel)
        // Self-test: opens Settings and steps through every tab (NOTCH_SETTINGS_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_SETTINGS_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                SettingsWindow.show(model: self.model)
                guard let tabs = SettingsWindow.window?.contentViewController as? NSTabViewController else { return }
                for i in 0..<tabs.tabViewItems.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.8) {
                        tabs.selectedTabViewItemIndex = i
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NSLog("SETTINGS TEST tab=%@ window=%@", tabs.tabViewItems[i].label,
                                  NSStringFromRect(SettingsWindow.window?.frame ?? .zero))
                            if let dir = ProcessInfo.processInfo.environment["NOTCH_SETTINGS_SHOTS"],
                               let v = SettingsWindow.window?.contentView,
                               let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                                v.cacheDisplay(in: v.bounds, to: rep)
                                try? rep.representation(using: .png, properties: [:])?
                                    .write(to: URL(fileURLWithPath: dir + "/settings-\(i).png"))
                            }
                            if i == tabs.tabViewItems.count - 1 { SettingsWindow.window?.close() }
                        }
                    }
                }
            }
        }
        // Self-test of the lock animations, only when launched with NOTCH_LOCK_TEST=1 (open --env …).
        // Doesn't lock the Mac: it plays lock → wrong finger → right finger → unlock on the desktop.
        if ProcessInfo.processInfo.environment["NOTCH_LOCK_TEST"] != nil {
            let L = LockScreen.shared
            let at: [(Double, () -> Void)] = [
                (2, { L.lock() }),
                (3.5, { L.simulate("2026-12-08 01:00:00.000 Df biometrickitd[1:2] [com.apple.BiometricKit:Daemon-Mesa] matchResult:timestamp: NO-MATCH") }),
                (5.5, { L.simulate("2026-12-08 01:00:02.000 Df biometrickitd[1:2] [com.apple.BiometricKit:Daemon-Mesa] matchResult:timestamp: MATCH 501: X") }),
                (5.6, { L.unlock() }),
                (2.1, { NSLog("LOCK TEST mid-hide: entrance=%.2f notchVisible=%d", Double(self.model.entrance), self.panel.isVisible ? 1 : 0) }),
                (3, { NSLog("LOCK TEST while locked: notchVisible=%d", self.panel.isVisible ? 1 : 0) }),
                (8, { NSLog("LOCK TEST end notchVisible=%d locked=%d entrance=%.2f", self.panel.isVisible ? 1 : 0,
                            L.isLocked ? 1 : 0, Double(self.model.entrance)) }),
                (6.6, { NSLog("LOCK TEST popup=%@ title=%@ detail=%@", self.model.activity?.key ?? "-",
                              self.model.activity?.title ?? "-", self.model.activity?.detail ?? "-") }),
            ]
            for (t, f) in at { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        }
        // Self-test: leave the Mirror open, it becomes a live activity (NOTCH_MIRROR_LIVE_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_MIRROR_LIVE_TEST"] != nil {
            let c = self.model.camera
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func log(_ what: String) {
                NSLog("MIRROR LIVE TEST %@ | live=%d page=%@ expanded=%d ready=%d running=%d frames=%d collapsed=%@", what,
                      self.model.mirrorLive ? 1 : 0, "\(self.model.page)", self.model.expanded ? 1 : 0, c.ready ? 1 : 0,
                      c.session.isRunning ? 1 : 0, c.frameCount, NSStringFromSize(self.model.collapsedSize))
                NSLog("MIRROR LIVE TEST   pointer=%@", NSStringFromPoint(NSEvent.mouseLocation))
            }
            at(1.5) { c.testHold = true; self.openNotch(); self.setIgnores(false); self.model.open(.mirror) }
            at(5) { log("mirror open") }
            var last = 0
            for k in 0..<36 {
                at(2.5 + Double(k) * 0.5) {
                    NSLog("MIRROR FPS t=%.1f fps=%d expanded=%d live=%d running=%d previewConn=%d wanted=%d", 2.5 + Double(k) * 0.5, (c.frameCount - last) * 2,
                          self.model.expanded ? 1 : 0, self.model.mirrorLive ? 1 : 0, c.session.isRunning ? 1 : 0,
                          (c.previewLayer?.connection?.isEnabled ?? false) ? 1 : 0, c.ready ? 1 : 0)
                    last = c.frameCount
                }
            }
            at(5.5) { c.testHold = false; self.model.beginClose() }
            at(6.5) { log("closing") }
            at(8) { log("closed") }
            at(13) { log("after hover") }
            at(16) { log("closed again") }
            at(16.5) { self.openNotch(); self.setIgnores(false); c.testHold = true }
            at(17.5) { log("reopened") }
            at(18) { c.testHold = false; self.model.open(.home) }   // the Mirror's ✕
            at(18.6) { self.model.beginClose() }
            at(21) { log("after close button") }
        }
        // Self-test for Claude in the notch (NOTCH_CLAUDE_TEST=1): answers the prompts that the test
        // script sends through notch-hook, the same way the Allow / Deny buttons do.
        if ProcessInfo.processInfo.environment["NOTCH_CLAUDE_TEST"] != nil {
            let hub = ClaudeHub.shared
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func log(_ what: String) {
                NSLog("CLAUDE TEST %@ | sessions=%@ asks=%@ activity=%@ expanded=%d page=%@ collapsed=%@", what,
                      hub.sessions.map { "\($0.project):\($0.state):\($0.title):\($0.step):\($0.hostName ?? "-")" }.joined(separator: " ; "),
                      hub.asks.map { "\($0.what)|\($0.full)" }.joined(separator: " ; "),
                      self.model.activity?.key ?? "-", self.model.expanded ? 1 : 0, "\(self.model.page)",
                      NSStringFromSize(self.model.collapsedSize))
            }
            for t in stride(from: 2.0, through: 40.0, by: 2.0) { at(t) { log("t=\(t)") } }
            if let s = ProcessInfo.processInfo.environment["NOTCH_CLAUDE_ALLOW_AT"], let t = Double(s) {
                at(t) { if let a = hub.asks.first { log("allowing"); hub.answer(a, .allow) } }
            }
            if let s = ProcessInfo.processInfo.environment["NOTCH_CLAUDE_DENY_AT"], let t = Double(s) {
                at(t) { if let a = hub.asks.first { log("denying"); hub.answer(a, .deny) } }
            }
            if ProcessInfo.processInfo.environment["NOTCH_TEST_CURSOR_HOOKS"] != nil {
                at(2) { hub.setCursorConnected(true); NSLog("CLAUDE TEST cursor connect: %d %@", hub.cursorInstalled ? 1 : 0, hub.message ?? "") }
                at(3) { hub.cursorGate = true; NSLog("CLAUDE TEST cursor gate on") }
                at(4) { try? FileManager.default.copyItem(atPath: ClaudeHub.cursorHooksPath, toPath: ClaudeHub.cursorHooksPath + ".gated") }
                at(5) { hub.setCursorConnected(false); hub.cursorGate = false; NSLog("CLAUDE TEST cursor disconnect: %d", hub.cursorInstalled ? 1 : 0) }
            }
            if ProcessInfo.processInfo.environment["NOTCH_TEST_PAGE"] != nil { at(5) { self.model.open(.claude) } }
            if ProcessInfo.processInfo.environment["NOTCH_TEST_SETTINGS"] != nil { at(1) { SettingsWindow.show(model: self.model) }
                if let t = ProcessInfo.processInfo.environment["NOTCH_TEST_TAB"], let i = Int(t) { at(1.5) { (SettingsWindow.window?.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = i } }
                at(2.5) {
                    func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
                    if let w = NSApp.windows.first(where: { $0.title == "General" }), let sv = find(w.contentView!) {
                        sv.contentView.scroll(to: NSPoint(x: 0, y: Double(ProcessInfo.processInfo.environment["NOTCH_TEST_SCROLL"] ?? "500") ?? 500)); sv.reflectScrolledClipView(sv.contentView)
                    }
                } }
            if ProcessInfo.processInfo.environment["NOTCH_TEST_TIMER"] != nil { at(1) { self.model.startCountdown(3599) } }
            for t in (ProcessInfo.processInfo.environment["NOTCH_CLAUDE_OPEN_AT"] ?? "").split(separator: ",").compactMap({ Double($0) }) {
                at(t) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false) }
                at(t + 4) { self.model.camera.testHold = false; self.model.beginClose() }
            }
        }
        // Self-test: types each query into Search, 3 seconds apart (NOTCH_TYPE_SEARCH="a|b|c").
        if let qs = ProcessInfo.processInfo.environment["NOTCH_TYPE_SEARCH"]?.split(separator: "|").map(String.init) {
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            at(1.5) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false) }
            at(2.5) { NotchSearch.shared.clear(); self.model.open(.search) }
            for (i, q) in qs.enumerated() {
                at(4 + Double(i) * 3) {
                    guard let tv = self.panel.firstResponder as? NSTextView else { NSLog("TYPE TEST nothing focused"); return }
                    tv.selectAll(nil); tv.insertText(q, replacementRange: tv.selectedRange())
                }
            }
            at(4 + Double(qs.count) * 3) { self.model.camera.testHold = false; self.model.beginClose() }
        }
        // Self-test for the Top Bar style (NOTCH_STYLE_TEST="home,media,…"): shows a timer
        // pill, opens each page 2.5 seconds apart, closes, then shows a banner.
        if let names = ProcessInfo.processInfo.environment["NOTCH_STYLE_TEST"]?.split(separator: ",").map(String.init) {
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            let pages: [String: Page] = ["home": .home, "mirror": .mirror, "media": .media, "clipboard": .clipboard,
                "system": .system, "timer": .timer, "apps": .apps, "weather": .weather, "volume": .volume,
                "nearby": .nearby, "browse": .browse, "rewind": .rewind, "search": .search, "claude": .claude, "notes": .notes, "colors": .colors]
            at(1) { self.model.show(LiveActivity(key: "style-test", icon: "timer", color: .orange, title: "Timer",
                                                 detail: "4:59", progress: 0.6, sticky: true)) }
            at(3.5) { self.model.camera.testHold = true; if !Prefs.shared.topBar { self.openNotch(); self.setIgnores(false) } }
            let step = Double(ProcessInfo.processInfo.environment["NOTCH_STYLE_STEP"] ?? "") ?? 2.5
            for (i, n) in names.enumerated() {
                at(4 + Double(i) * step) {
                    guard let pg = pages[n] else { return }
                    if Prefs.shared.topBar && i == 0 { self.barOpen(pg) }
                    else if pg == .home { self.model.page = .home } else { self.model.open(pg) }
                }
            }
            let end = 4 + Double(names.count) * step
            at(end) { self.model.camera.testHold = false; self.model.beginClose() }
            at(end + 1.5) { self.model.dismiss(key: "style-test")
                self.model.show(LiveActivity(key: "style-banner", style: .banner, icon: "arrow.down.circle.fill", color: .blue,
                                             title: "holiday-photos.zip", detail: "Downloads", body: "Finished downloading · 24 MB",
                                             duration: 4)) }
        }
        // Self-test for Top Bar's Menus button (NOTCH_TEST_BARCLICK=1): points the hover check at the
        // button, checks the bar takes the click, clicks it, then clicks "Hide menus" in its new place.
        if ProcessInfo.processInfo.environment["NOTCH_TEST_BARCLICK"] != nil {
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func click(_ screenPt: NSPoint) {
                let wp = self.panel.convertPoint(fromScreen: screenPt)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: self.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        self.panel.sendEvent(e)
                    }
                }
            }
            let f = screen.frame, bh = model.barHeight
            let up = NSPoint(x: f.minX + 38, y: f.maxY - bh / 2)
            let down = NSPoint(x: f.minX + 50, y: f.maxY - bh - bh / 2)
            at(2) { self.testMouse = up }
            at(2.5) { NSLog("BAR TEST over Menus: window takes clicks = %d", self.panel.ignoresMouseEvents ? 0 : 1); click(up) }
            at(3.5) { NSLog("BAR TEST after click: lowered = %d", Prefs.shared.barLowered ? 1 : 0); self.testMouse = down }
            at(4) { NSLog("BAR TEST over Hide menus: window takes clicks = %d", self.panel.ignoresMouseEvents ? 0 : 1) }
            at(5.5) { click(down) }
            at(6.5) { NSLog("BAR TEST after second click: lowered = %d", Prefs.shared.barLowered ? 1 : 0)
                self.testMouse = NSPoint(x: f.midX + 300, y: f.midY) }
            at(7) { NSLog("BAR TEST mouse away: window takes clicks = %d", self.panel.ignoresMouseEvents ? 0 : 1); self.testMouse = nil }
        }
        // Self-test for Notes, the calculator and the colour page (NOTCH_NEW_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_NEW_TEST"] != nil {
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func typeText(_ str: String, replace: Bool = true) {
                guard let tv = self.panel.firstResponder as? NSTextView else { NSLog("NEW TEST nothing focused"); return }
                if replace { tv.selectAll(nil) }
                tv.insertText(str, replacementRange: tv.selectedRange())
            }
            let pb = NSPasteboard.general
            let saved = pb.string(forType: .string)
            at(1.5) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false) }
            at(3) { NotchSearch.shared.clear(); self.model.open(.search) }
            at(4) { typeText("20% of 150") }
            at(6) { NSLog("NEW TEST calc shown=%@", Calc.answer(NotchSearch.shared.text)?.text ?? "nil") }
            at(7) { (self.panel.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
            at(8) { NSLog("NEW TEST after Return: pasteboard=%@ expanded=%d", pb.string(forType: .string) ?? "nil", self.model.expanded ? 1 : 0) }
            at(10) { self.openNotch(); self.setIgnores(false); self.model.open(.notes) }
            at(11.5) { typeText("Shopping list\nmilk, eggs") }
            at(13) { NSLog("NEW TEST notes count=%d first=%@ key=%d", NotesStore.shared.notes.count, NotesStore.shared.current?.title ?? "nil", self.panel.isKeyWindow ? 1 : 0) }
            at(15) { NotesStore.shared.add() }
            at(16) { typeText("Second note") }
            at(17.5) { NSLog("NEW TEST notes=%@", NotesStore.shared.notes.map(\.title).joined(separator: " | ")) }
            at(19) { ColorPicker.shared.remember("#FF5A5F"); ColorPicker.shared.remember("#3BA7FF"); ColorPicker.shared.remember("#C2D86B")
                     self.model.open(.colors) }
            at(20.5) { NSLog("NEW TEST rgb=%@ hsl=%@", ColorPicker.text("#3BA7FF", .rgb), ColorPicker.text("#3BA7FF", .hsl)) }
            at(23) { self.model.camera.testHold = false; self.model.beginClose()
                     if let saved { pb.clearContents(); pb.setString(saved, forType: .string) } }
        }
        // Self-test: a real speed test: closed notch, then the page while it runs, then closed for the result.
        if ProcessInfo.processInfo.environment["NOTCH_SPEED_TEST"] != nil {
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            at(2) { SpeedTest.shared.start() }
            at(10) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false); self.model.open(.speed) }
            at(16) { self.model.camera.testHold = false; self.model.beginClose() }
            at(40) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false); self.model.open(.speed) }
            at(45) { self.model.camera.testHold = false; self.model.beginClose() }
        }
        // Self-test: Search showing emoji results, without touching the keyboard (NOTCH_EMOJI_TEST="emoji party").
        if let q = ProcessInfo.processInfo.environment["NOTCH_EMOJI_TEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                NotchSearch.shared.clear(); NotchSearch.shared.type(q)
                self.model.camera.testHold = true
                self.openNotch(); self.setIgnores(false); self.model.open(.search)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.model.camera.testHold = false; self.model.beginClose() }
        }
        // Self-test for Notch Search (NOTCH_SEARCH_TEST=1): types into the real search box.
        if ProcessInfo.processInfo.environment["NOTCH_SEARCH_TEST"] != nil {
            let ns = NotchSearch.shared
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func typeText(_ str: String) {
                guard let tv = self.panel.firstResponder as? NSTextView else { NSLog("SEARCH TEST no field focused"); return }
                tv.selectAll(nil); tv.insertText(str, replacementRange: tv.selectedRange())
            }
            func key(_ sel: Selector) { (self.panel.firstResponder as? NSTextView)?.doCommand(by: sel) }
            func log(_ what: String) {
                NSLog("SEARCH TEST %@ | text=%@ kind=%@ count=%d selected=%d key=%d top=%@", what, ns.text, ns.kind.rawValue,
                      ns.results.count, ns.selected, self.panel.isKeyWindow ? 1 : 0,
                      ns.shown.prefix(5).map { "\($0.name) [\($0.kinds.map(\.rawValue).sorted().joined(separator: ","))] \($0.where_)" }.joined(separator: " ; "))
            }
            at(1.5) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false) }
            at(3) { ns.clear(); self.model.open(.search) }
            at(4) { typeText("safari") }
            at(5) { log("safari") }
            at(5.5) { typeText("notch") }
            at(6.5) { log("notch") }
            at(7) { key(#selector(NSResponder.insertTab(_:))); key(#selector(NSResponder.insertTab(_:))); key(#selector(NSResponder.insertTab(_:))) }
            at(8) { log("notch folders") }
            at(8.5) { ns.pick(.all); typeText("photos 2026") }
            at(9.5) { log("photos all") }
            at(10) { ns.pick(.downloads) }
            at(10.5) { log("photos downloads") }
            at(11) { ns.pick(.all); typeText("zzqqxx nothing") }
            at(12) { log("nothing") }
            at(12.5) { typeText("notch") }
            at(13.5) { for _ in 0..<3 { key(#selector(NSResponder.moveDown(_:))) }; key(#selector(NSResponder.moveUp(_:))) }
            at(14) { log("notch arrows") }
            at(14.5) { key(#selector(NSResponder.insertNewline(_:))) }
            at(15.5) { NSLog("SEARCH TEST after return expanded=%d closing=%d", self.model.expanded ? 1 : 0, self.model.closing ? 1 : 0) }
            at(16) { self.model.camera.testHold = false; self.model.beginClose() }
        }
        // Self-test: Mirror open with one live activity underneath, then closed (NOTCH_MIRROR_CLOSE_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_MIRROR_CLOSE_TEST"] != nil {
            let c = self.model.camera
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.model.startCountdown(120) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                c.testHold = true; self.openNotch(); self.setIgnores(false)
                if ProcessInfo.processInfo.environment["NOTCH_MIRROR_CLOSE_TEST"] == "mirror" { self.model.open(.mirror) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                NSLog("MIRROR TEST closing; live=%d", self.model.liveItems.count)
                c.testHold = false; self.model.beginClose()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { self.model.cancelCountdown() }
        }
        // Self-test: a 3 second timer (NOTCH_TIMER_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_TIMER_TEST"] != nil {
            if let f = ProcessInfo.processInfo.environment["NOTCH_TIMER_MEDIA"] {
                let np = NotchPlayer.shared
                np.volume = 0
                np.add([URL(fileURLWithPath: f)]) { if let i = np.library.last { np.play(i) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 14) {
                    if let i = np.library.last { np.remove(i) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.model.startCountdown(3)
                NSLog("TIMER TEST started; player=%@ playing=%d", self.model.player ?? "nil", self.model.isPlaying ? 1 : 0)
            }
            for t in [5.6, 6.5, 8.0, 17.0, 19.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    NSLog("TIMER TEST t=%.1f activity=%@ collapsed=%@ ringing=%d", t,
                          self.model.activity?.key ?? "nil", NSStringFromSize(self.model.collapsedSize),
                          TimerAlarm.ringing ? 1 : 0)
                }
            }
            // Press the stop button.
            DispatchQueue.main.asyncAfter(deadline: .now() + 18) {
                if let b = self.model.activity?.buttons.first { b.action(); self.model.dismiss(key: "timer-done") }
            }
        }
        // Self-test for Notch Player (NOTCH_PLAYER_TEST=<folder of media files>). Muted.
        if let dir = ProcessInfo.processInfo.environment["NOTCH_PLAYER_TEST"] {
            let np = NotchPlayer.shared
            let before = Set(np.library.map(\.id))
            func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            func item(_ name: String) -> PlayerItem? { np.library.first { $0.name == name && !before.contains($0.id) } }
            func log(_ what: String) {
                NSLog("PLAYER TEST %@ | page=%@ expanded=%d size=%@ player=%@ playing=%d title=%@ panel=%@", what,
                      "\(self.model.page)", self.model.expanded ? 1 : 0, NSStringFromSize(self.model.expandedSize),
                      self.model.player ?? "nil", self.model.isPlaying ? 1 : 0, self.model.title, NSStringFromRect(self.panel.frame))
            }
            at(1.5) {
                np.volume = 0
                let urls = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
                    .map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
                np.add(urls) {
                    NSLog("PLAYER TEST added: %@", np.library.filter { !before.contains($0.id) }
                        .map { "\($0.name) video=\($0.video) \(Int($0.width))x\(Int($0.height)) \(Int($0.duration))s" }.joined(separator: "; "))
                    NSLog("PLAYER TEST message: %@", np.message ?? "none")
                }
            }
            at(3) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false); self.model.open(.media) }
            at(4) { self.model.open(.player) }
            at(5) { log("library") }
            at(6) { if let i = item("Landscape test") { np.play(i) } }
            at(7) { log("landscape") }
            at(8) { np.resize(by: 1); np.resize(by: 1) }
            at(9) { log("bigger") }
            at(10) { np.resize(by: -4) }
            at(11) { log("smallest") }
            at(12) { np.resize(by: 2); if let i = item("Portrait test") { np.play(i) } }
            at(14) { log("portrait") }
            at(15) { if let i = item("Landscape test") { np.play(i) } }
            at(16) { self.model.camera.testHold = false; self.model.beginClose() }
            at(19) { log("closed") }
            at(24) { log("after hover") }
            at(26) { self.model.beginClose() }
            at(27.5) { if let i = item("Spoken test") { np.play(i) } }
            at(28) { self.model.camera.testHold = true; self.openNotch(); self.setIgnores(false) }
            at(29.5) { log("audio") }
            at(31) {
                self.model.camera.testHold = false
                self.model.beginClose()
                for i in np.library where !before.contains(i.id) { np.remove(i) }
                NSLog("PLAYER TEST cleaned up: library=%d current=%@", np.library.count, np.current?.name ?? "nil")
            }
        }
        // Self-test: runs the Safari page-reading JavaScript in a WebKit view playing a test page
        // (NOTCH_JS_TEST=<file URL>), and checks Notch's own web sound isn't taken for Safari's.
        if let page = ProcessInfo.processInfo.environment["NOTCH_JS_TEST"], let url = URL(string: page) {
            let cfg = WKWebViewConfiguration()
            cfg.mediaTypesRequiringUserActionForPlayback = []
            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), configuration: cfg)
            jsTestView = wv
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            func ask(_ label: String, _ code: String, then: @escaping () -> Void) {
                wv.evaluateJavaScript(code) { r, e in
                    NSLog("JS TEST %@ -> %@ %@", label, String(describing: r ?? "nil"), e.map { "\($0)" } ?? "")
                    then()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                let apps = OtherAudio.soundingApps().map(\.name)
                NSLog("JS TEST other apps making sound while NotchBrowse plays: %@", apps.joined(separator: ","))
                ask("probe", "JSON.stringify(Array.prototype.map.call(document.querySelectorAll('audio'), function(a){return [a.paused, a.readyState, a.currentTime, a.error && a.error.code]}))") {
                ask("read", OtherAudio.js) {
                    ask("toggle", OtherAudio.toggleJS) {
                        ask("read after pause", OtherAudio.js) {
                            ask("seek", OtherAudio.seekJS(30)) {
                                ask("read after seek", OtherAudio.js) {}
                            }
                            }
                        }
                    }
                }
            }
        }
        // Self-test: presses the notch's own play/pause button twice (NOTCH_CONTROL_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_CONTROL_TEST"] != nil {
            for (t, press) in [(5.0, true), (9.0, false), (10.0, true), (14.0, false)] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    if press { self.model.control("playpause"); NSLog("CONTROL TEST pressed play/pause") }
                    else { NSLog("CONTROL TEST player=%@ playing=%d other=%d", self.model.player ?? "nil", self.model.isPlaying ? 1 : 0, self.model.otherSource ? 1 : 0) }
                }
            }
        }
        // Self-test: presses the play/pause media key from inside Notch (NOTCH_KEY_TEST=1).
        if ProcessInfo.processInfo.environment["NOTCH_KEY_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MediaKeys.press(.playPause); NSLog("KEY TEST pressed 1") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MediaKeys.press(.playPause); NSLog("KEY TEST pressed 2") }
        }
        // Self-test: types into the notch's NotchBrowse box and presses Return (NOTCH_TYPE_TEST=<text>).
        if let text = ProcessInfo.processInfo.environment["NOTCH_TYPE_TEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.openNotch(); self.setIgnores(false); self.model.open(.browse)
            }
            func attempt(_ n: Int) {
                func find(_ v: NSView) -> NSTextField? {
                    if let t = v as? NSTextField, t.isEditable { return t }
                    for c in v.subviews { if let t = find(c) { return t } }
                    return nil
                }
                guard let root = self.panel.contentView, let tf = find(root) else {
                    if n < 10 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { attempt(n + 1) } }
                    else { NSLog("TYPE TEST no text box") }
                    return
                }
                self.panel.makeKey(); self.panel.makeFirstResponder(tf)
                guard let tv = tf.currentEditor() as? NSTextView else { NSLog("TYPE TEST no editor"); return }
                tv.insertText(text, replacementRange: tv.selectedRange())
                NSLog("TYPE TEST typed %@ defaultBrowserSetting=%d", tv.string, Prefs.shared.browseInDefault ? 1 : 0)
                tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { attempt(0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                NSLog("TYPE TEST notchBrowseWindows=%d frontmost=%@", Browser.shared.windows.count,
                      NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")
            }
        }
        // Self-test, only when launched with NOTCH_BROWSE_TEST=<site> (open --env …).
        if let site = ProcessInfo.processInfo.environment["NOTCH_BROWSE_TEST"] {
            func later(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
            later(2) {
                let w = Browser.shared.open(Browser.target(for: site))
                later(6) {
                    NSLog("BROWSE TEST tab1 title=%@ tabs=%d", w.current?.title ?? "-", w.tabs.count)
                    w.newTab(load: URL(string: "https://example.com"), select: true)
                    later(4) {
                        NSLog("BROWSE TEST tab2 title=%@ tabs=%d current=2:%d", w.current?.title ?? "-", w.tabs.count,
                              w.current === w.tabs.last ? 1 : 0)
                        w.browsePreviousTab(nil)
                        NSLog("BROWSE TEST switched back title=%@", w.current?.title ?? "-")
                        Browser.shared.shelve(w)
                        later(2) {
                            NSLog("BROWSE TEST shelved=%d visible=%d windows=%d", w.shelved ? 1 : 0,
                                  w.isVisible ? 1 : 0, Browser.shared.windows.count)
                            Browser.shared.bringBack(w)
                            later(2) {
                                NSLog("BROWSE TEST back shelved=%d visible=%d tabs=%d", w.shelved ? 1 : 0,
                                      w.isVisible ? 1 : 0, w.tabs.count)
                                if let t = w.current { w.closeTab(t) }
                                later(1) {
                                    NSLog("BROWSE TEST closed one tab: tabs=%d title=%@ windows=%d", w.tabs.count,
                                          w.current?.title ?? "-", Browser.shared.windows.count)
                                    if let t = w.current { w.closeTab(t) }
                                    later(1) { NSLog("BROWSE TEST closed last tab: windows=%d notchIsKey=%d", Browser.shared.windows.count, self.panel.isKeyWindow ? 1 : 0) }
                                }
                            }
                        }
                    }
                }
            }
        }
        model.openSettings = { [weak self] in
            guard let self else { return }
            self.model.holdClosed = true
            self.model.beginClose()
            SettingsWindow.show(model: self.model)
        }
        // Settings changes redraw the notch straight away.
        prefsWatch = Prefs.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                // Bouncy, so changing the notch's length in Settings stretches it into place.
                withAnimation(.spring(response: 0.4, dampingFraction: 0.68)) { self?.model.objectWillChange.send() }
                self?.place()
                GestureEngine.shared.sync()
                Pet.shared.sync()
            }
        }
        // Two-finger swipe left/right on the home buttons flips between button pages.
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            self?.handleSwipe(e)
            return e
        }
        model.refreshWidgets()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: model.eventStore,
                                               queue: .main) { [weak self] _ in self?.model.refreshWidgets() }
    }

    /// Hands the keyboard back without hiding the notch (hiding it was the flash).
    func giveKeyboardBack() {
        panel.makeFirstResponder(nil)
        if NSApp.isActive,
           let w = NSApp.orderedWindows.first(where: { $0 !== panel && $0.isVisible && $0.canBecomeKey && !($0 is NSPanel) }) {
            w.makeKey()
        } else if let app = NSWorkspace.shared.frontmostApplication, app != NSRunningApplication.current {
            app.activate()
        }
        if ProcessInfo.processInfo.environment["NOTCH_BROWSE_TEST"] != nil { NSLog("BROWSE TEST gave keyboard back") }
    }

    func applicationWillTerminate(_ note: Notification) {
        NotesStore.shared.flush()
        WispEngine.shared.flush()
        MicMute.shared.restoreOnQuit()      // never leave the mic muted after Notch quits
        Captions.shared.stop()
        BlipLink.shared.goodbye()           // Blip goes back to the desktop
    }

    var screen: NSScreen { NSScreen.screens.first ?? NSScreen.main! }

    func handleSwipe(_ e: NSEvent) {
        guard model.expanded, !model.closing, model.page == .home, e.momentumPhase.isEmpty else { return }
        if e.phase == .began { swipeAmount = 0; swipeDone = false }
        // Make "fingers move left" negative whatever the scroll-direction setting is.
        let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        if !swipeDone && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) {
            swipeAmount += dx
            if swipeAmount < -28 { model.setHomePage(model.homePage + 1); swipeDone = true }
            if swipeAmount > 28 { model.setHomePage(model.homePage - 1); swipeDone = true }
        }
        if e.phase == .ended || e.phase == .cancelled { swipeAmount = 0; swipeDone = false }
    }

    /// The notch window is only big while the notch is open. Closed, it's just big enough for the
    /// widest pill, banner or captions, so macOS isn't compositing a huge empty window all day.
    var panelFull = true
    var shrinkWork: DispatchWorkItem?
    var expandWatch: Any?

    @objc func place() {
        let f = screen.frame
        let bar = f.maxY - screen.visibleFrame.maxY
        let bh: CGFloat = bar > 10 ? bar : 32
        if model.barHeight != bh { model.barHeight = bh }
        Prefs.barHeight = bh
        var w = panelFull ? Size.expandedW + 2 * (Size.expandedH + WidgetSize.gap) + 60 : 640
        var h = panelFull ? Size.expandedH + 5 * (LiveCardSize.height + LiveCardSize.gap) + 40 : bh + 66 + 6 + 44
        // Notch Player: room for its biggest video size, so changing size never resizes the window
        // (resizing the window mid-animation is what made the notch jump sideways).
        if panelFull && NotchPlayer.shared.hasVideo {
            let v = NotchPlayer.shared.largestVideoSize
            w = max(w, v.width + NotchPlayer.border * 2 + 60)
            h = max(h, bh + v.height + NotchPlayer.controls + NotchPlayer.border + 40)
        }
        var x = (f.midX - w / 2).rounded()
        if Prefs.shared.topBar {
            // Top Bar: the whole width, and room to slide down by one bar.
            x = f.minX
            w = f.width
            h += bh
        }
        let rect = NSRect(x: x, y: f.maxY - h, width: w, height: h)
        if panel.frame != rect { panel.setFrame(rect, display: true) }
    }

    func setPanelFull(_ full: Bool) {
        shrinkWork?.cancel()
        guard full != panelFull else { return }
        panelFull = full
        // The window is resized around the notch's centre, so the notch has to be re-centred in
        // it in the same frame, with no animation. Otherwise SwiftUI animates the re-centring
        // and the notch visibly springs in sideways from where the old window's middle was.
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            place()
            panel.contentView?.layoutSubtreeIfNeeded()
            CATransaction.commit()
        }
    }

    /// Opens the notch. The window grows first and settles, then the opening animation starts,
    /// so nothing but the notch itself moves.
    func openNotch() {
        // While Notch Player is playing, hovering goes straight to it instead of the home page.
        if model.mirrorLive && model.page == .home {
            model.camera.attachPreview()
            model.navForward = true
            model.page = .mirror
        } else if !ClaudeHub.shared.asks.isEmpty && model.page == .home {
            // Claude is waiting for your OK: go straight to it.
            model.navForward = true
            model.page = .claude
        } else if NotchPlayer.shared.playing && model.page == .home {
            model.navForward = true
            model.page = .player
        }
        setPanelFull(true)
        model.expanded = true
    }

    /// Top Bar: open a page by growing the bar down (there's no home page to pass through).
    func barOpen(_ p: Page) {
        model.navForward = true
        model.page = p
        model.open(p)
        setPanelFull(true)
        model.expanded = true
        setIgnores(false)
    }

    /// Re-fits the open window (e.g. a video was picked), before anything starts moving.
    func refitPanel() {
        guard panelFull else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            place()
            panel.contentView?.layoutSubtreeIfNeeded()
            CATransaction.commit()
        }
    }

    /// Grow the window the moment the notch starts opening; shrink it once it has fully closed
    /// and settled (so no animation is ever cut off).
    func watchPanelSize() {
        expandWatch = model.$expanded.sink { [weak self] open in
            guard let self else { return }
            if open {
                self.setPanelFull(true)
            } else {
                self.shrinkWork?.cancel()
                let w = DispatchWorkItem { [weak self] in
                    guard let self, !self.model.expanded, !self.model.closing else { return }
                    self.setPanelFull(false)
                }
                self.shrinkWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
            }
        }
    }

    private var hoverTimer: Timer?
    private var hoverHot = true

    /// Hover is checked 30 times a second only when it matters: the pointer is near the top
    /// middle of the screen, the notch is open or animating, or something is popping out of it.
    /// Otherwise 5 times a second is plenty to notice the pointer heading that way.
    func scheduleHover(hot: Bool) {
        if hoverTimer != nil && hot == hoverHot { return }
        hoverHot = hot
        hoverTimer?.invalidate()
        let t = Timer(timeInterval: hot ? 1.0 / 60 : 0.2, repeats: true) { [weak self] _ in self?.checkHover() }
        t.tolerance = hot ? 0.004 : 0.05
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    func setIgnores(_ v: Bool) {
        if panel.ignoresMouseEvents != v { panel.ignoresMouseEvents = v }
    }

    func checkHover() {
        defer {
            let p = NSEvent.mouseLocation
            let f = screen.frame
            let near = Prefs.shared.topBar ? p.y > f.maxY - 260
                     : p.y > f.maxY - 260 && abs(p.x - f.midX) < 520
            scheduleHover(hot: near || model.expanded || model.closing || model.activity != nil || model.dropTarget)
        }
        // Locked: the notch is hidden and can't be opened until you unlock.
        if LockScreen.shared.isLocked { setIgnores(true); return }
        // The notch takes the keyboard while you type in NotchBrowse; give it back once it closes.
        if panel.isKeyWindow && !panel.canBecomeKey { giveKeyboardBack() }
        let p = testMouse ?? NSEvent.mouseLocation
        let f = screen.frame
        let prefs = Prefs.shared
        var pill: NSRect
        var big: NSRect
        var strip = NSRect.zero          // Top Bar: the bar itself, which takes clicks without opening
        do {
            let cs = model.collapsedSize
            let drop: CGFloat = prefs.drop
            pill = NSRect(x: f.midX - cs.width / 2, y: f.maxY - cs.height - 2 - drop,
                          width: cs.width, height: cs.height + 2 + drop)
            let es = model.expandedSize
            let tall = es.height + model.liveStackHeight + drop
            let wide = es.width + (model.showsWidgets ? 2 * (model.widgetSide + WidgetSize.gap) : 0)
            big = NSRect(x: f.midX - es.width / 2, y: f.maxY - tall,
                         width: es.width, height: tall)
                .union(NSRect(x: f.midX - wide / 2, y: f.maxY - es.height, width: wide, height: es.height))
                .insetBy(dx: -12, dy: -12)
            if prefs.topBar {
                // Top Bar: nothing opens on hover. The bar (and whatever it has grown down to show)
                // takes clicks; leaving it closes an open page.
                let dh = model.expanded ? model.topBarPageHeight : model.barDrawerHeight
                strip = NSRect(x: f.minX, y: f.maxY - drop - model.barHeight - dh, width: f.width, height: model.barHeight + dh)
                pill = .zero
                big = strip.insetBy(dx: 0, dy: -10)
                if model.expanded && !model.closing && model.page == .home {
                    // A page's back button goes "home", and in Top Bar home is just the bar.
                    model.beginClose()
                    setIgnores(true)
                    return
                }
            }
        }

        if model.closing {
            setIgnores(true)
            return
        }
        if model.expanded {
            model.tickActivity(hovering: false)
            // Recording a video: the notch stays open until you press stop.
            if big.contains(p) || model.camera.recording || model.camera.testHold || model.holdOpen {
                outsideSince = nil
            } else if let t = outsideSince {
                if Date().timeIntervalSince(t) > 0.25 {
                    outsideSince = nil
                    model.beginClose()
                    setIgnores(true)
                }
            } else {
                outsideSince = Date()
            }
            return
        }

        let over = pill.contains(p)
        model.tickActivity(hovering: over)
        // Top Bar: the bar takes clicks (its Menus button), but only the middle opens the notch.
        if !over && strip.contains(p) {
            setIgnores(false)
            return
        }
        if model.holdClosed {
            if over { setIgnores(true); return }
            model.holdClosed = false
        }
        // A banner (notification, call, download…) stays clickable instead of opening the notch.
        if model.activity?.style == .banner {
            setIgnores(!over)
            return
        }
        if over {
            MenuStatus.refresh()
            openNotch()
            setIgnores(false)
            model.readMedia()
            model.refreshWidgets()
            let p = Prefs.shared
            if p.leftWidget == .weather || p.rightWidget == .weather { WeatherService.shared.refresh() }
        } else {
            setIgnores(true)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()


/// Runs AppleScripts on one background queue, compiling each script only once.
enum Scripts {
    static let queue = DispatchQueue(label: "notch.scripts", qos: .userInitiated)
    private static var compiled: [String: NSAppleScript] = [:]

    /// Call on `queue` only. Returns the result and the error number (0 = fine).
    static func run(_ source: String) -> (NSAppleEventDescriptor?, Int) {
        let script: NSAppleScript
        if let s = compiled[source] {
            script = s
        } else {
            guard let s = NSAppleScript(source: source) else { return (nil, -1) }
            var e: NSDictionary?
            s.compileAndReturnError(&e)
            // Scripts with values baked in (seek positions, volumes) aren't worth keeping.
            if compiled.count < 40 { compiled[source] = s }
            script = s
        }
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err)
        if let err {
            if ProcessInfo.processInfo.environment["NOTCH_MEDIA_TEST"] != nil { NSLog("MEDIA TEST script error %@", err) }
            return (nil, (err[NSAppleScript.errorNumber] as? Int) ?? -1)
        }
        return (out, 0)
    }
}
