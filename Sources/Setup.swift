import SwiftUI
import AppKit
import AVFoundation
import EventKit
import CoreLocation
import Speech
import ApplicationServices

// First-launch setup. Says hello, shows what Notch does, then walks through every permission
// one page at a time: why Notch needs it and exactly how to allow it. Each page checks the real
// permission live, and you can't move on until it's allowed. (Full Disk Access is the one
// exception: it only powers Focus, so it can be skipped.)

enum Perm: String, CaseIterable, Identifiable {
    case accessibility, camera, microphone, automation, calendar, reminders, location, audioCapture, speech, fullDisk
    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .automation: return "Music & Spotify"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .location: return "Location"
        case .audioCapture: return "Audio Recording"
        case .speech: return "Speech Recognition"
        case .fullDisk: return "Full Disk Access"
        }
    }

    var icon: String {
        switch self {
        case .accessibility: return "accessibility"
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .automation: return "music.note"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .location: return "location.fill"
        case .audioCapture: return "waveform"
        case .speech: return "captions.bubble.fill"
        case .fullDisk: return "internaldrive.fill"
        }
    }

    var color: Color {
        switch self {
        case .accessibility: return .blue
        case .camera: return .green
        case .microphone: return .orange
        case .automation: return .pink
        case .calendar: return .red
        case .reminders: return .yellow
        case .location: return .cyan
        case .audioCapture: return .indigo
        case .speech: return .purple
        case .fullDisk: return .gray
        }
    }

    var why: String {
        switch self {
        case .accessibility:
            return "Lets notifications and incoming calls pop out of the notch as live activities."
        case .camera:
            return "Powers the Mirror, photos, videos and hand gestures. Nothing is saved unless you press capture."
        case .microphone:
            return "Adds sound to videos from the Mirror, and lets websites in NotchBrowse use your mic when you allow them."
        case .automation:
            return "Shows what's playing in Music and Spotify, with artwork, and lets you play, pause and skip from the notch."
        case .calendar:
            return "Shows your next meeting in the widgets, with a join button."
        case .reminders:
            return "Shows reminders in the widgets and pops them out of the notch when they're due."
        case .location:
            return "Gets your local weather. macOS also needs it to show your Wi‑Fi network's name."
        case .audioCapture:
            return "Lets you set each app's volume, speaker and EQ, and powers Live captions. Sound is never recorded."
        case .speech:
            return "Turns what your Mac plays into Live captions, on this Mac."
        case .fullDisk:
            return "Lets Brimly see your Focus mode (Do Not Disturb, Work…). This is the only one you can skip."
        }
    }

    var required: Bool { self != .fullDisk }

    /// Does the Allow button bring up macOS's own popup, or does it happen in System Settings?
    var usesSettings: Bool { [.accessibility, .fullDisk].contains(self) }

    var settingsPane: String {
        switch self {
        case .accessibility: return "Privacy_Accessibility"
        case .camera: return "Privacy_Camera"
        case .microphone: return "Privacy_Microphone"
        case .automation: return "Privacy_Automation"
        case .calendar: return "Privacy_Calendars"
        case .reminders: return "Privacy_Reminders"
        case .location: return "Privacy_LocationServices"
        case .audioCapture: return "Privacy_AudioCapture"
        case .speech: return "Privacy_SpeechRecognition"
        case .fullDisk: return "Privacy_AllFiles"
        }
    }

    /// The steps, for the normal case.
    var steps: [String] {
        switch self {
        case .accessibility:
            return ["Click “Open System Settings” below.",
                    "Find Brimly in the list and turn its switch on.",
                    "Enter your Mac's password or use Touch ID if it asks.",
                    "Come back here. This page ticks itself off."]
        case .fullDisk:
            return ["Click “Open System Settings” below.",
                    "If Brimly is in the list, turn its switch on.",
                    "If it isn't, click “Show Brimly in Finder”, then drag Brimly into the list.",
                    "Enter your password or use Touch ID if it asks."]
        case .automation:
            return ["Click “Allow” below. Music opens quietly in the background if it isn't already.",
                    "macOS asks if Brimly can control Music. Click “Allow”.",
                    "If you use Spotify, it asks again for Spotify. Click “Allow” again."]
        default:
            return ["Click “Allow” below.",
                    "macOS shows a popup asking about \(title).",
                    "Click “Allow” (or “OK”) in the popup."]
        }
    }

    /// The steps when it was turned off before, so the popup won't come back.
    var deniedSteps: [String] {
        ["It looks like this was turned off before, so macOS won't ask again.",
         "Click “Open System Settings” below.",
         "Find Brimly in the list and turn its switch on.",
         "Come back here. This page ticks itself off."]
    }
}

enum PermState { case granted, denied, notAsked }

// MARK: - Checking and asking

final class SetupModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var page = 0
    @Published var forward = true
    @Published var states: [Perm: PermState] = [:]
    @Published var asking: Perm? = nil
    @Published var justGranted: Perm? = nil
    var finish: () -> Void = {}

    private let store = EKEventStore()
    private let location = CLLocationManager()
    private var timer: Timer?

    /// Page order: welcome, what it does, pick your features, permissions list, one page per permission, done.
    let perms = Perm.allCases
    static let firstPerm = 4
    var pageCount: Int { Self.firstPerm + perms.count + 1 }
    func perm(at page: Int) -> Perm? {
        let i = page - Self.firstPerm
        return perms.indices.contains(i) ? perms[i] : nil
    }

    override init() {
        super.init()
        location.delegate = self
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stop() { timer?.invalidate(); timer = nil }

    func refresh() {
        var s: [Perm: PermState] = [:]
        for p in perms { s[p] = Self.state(p, location: location) }
        if s != states {
            // Something just got allowed: celebrate, then move on by itself.
            if let cur = perm(at: page), states[cur] != .granted, s[cur] == .granted {
                justGranted = cur
                bringToFront()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
                    guard let self, self.perm(at: self.page) == cur else { return }
                    self.go(self.page + 1)
                }
            }
            states = s
        }
    }

    func isOK(_ p: Perm) -> Bool { states[p] == .granted }

    var canContinue: Bool {
        guard let p = perm(at: page) else { return true }
        return isOK(p) || !p.required
    }

    func go(_ to: Int) {
        let t = max(0, min(pageCount - 1, to))
        guard t != page else { return }
        forward = t > page
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { self.page = t }
        }
    }

    private func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        SetupWindow.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Ask

    func allow(_ p: Perm) {
        if states[p] == .denied || p.usesSettings {
            if p == .accessibility {
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            openPrivacy(p.settingsPane)
            return
        }
        asking = p
        let done: () -> Void = { DispatchQueue.main.async { self.asking = nil; self.refresh(); self.bringToFront() } }
        switch p {
        case .camera: AVCaptureDevice.requestAccess(for: .video) { _ in done() }
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in done() }
        case .calendar: store.requestFullAccessToEvents { _, _ in done() }
        case .reminders: store.requestFullAccessToReminders { _, _ in done() }
        case .location:
            location.requestWhenInUseAuthorization()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.asking = nil }
        case .speech: SFSpeechRecognizer.requestAuthorization { _ in done() }
        case .audioCapture: Self.requestTCC("kTCCServiceAudioCapture") { done() }
        case .automation: askAutomation(done)
        default: done()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { self.asking = nil; self.refresh() }
    }

    private func askAutomation(_ done: @escaping () -> Void) {
        let apps = Self.musicApps
        // The question can only be asked while the app is open, so open it quietly first.
        var waited = 0.0
        for a in apps where !Self.isRunning(a) {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a) else { continue }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            cfg.hides = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            waited = 2.5
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + waited) {
            DispatchQueue.global().async {
                for a in apps { _ = Self.automation(a, ask: true) }
                done()
            }
        }
    }

    // MARK: Status

    static let musicApps: [String] = ["com.apple.Music", "com.spotify.client"].filter {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
    }

    static func isRunning(_ bundle: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }

    /// noErr = allowed, -1743 = not allowed, -1744 = not asked yet, -600 = app isn't open.
    static func automation(_ bundle: String, ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let desc = target.aeDesc else { return -1 }
        let any = AEEventClass(0x2A2A2A2A)   // '****'
        let r = AEDeterminePermissionToAutomateTarget(desc, any, AEEventID(0x2A2A2A2A), ask)
        if r == noErr { UserDefaults.standard.set(true, forKey: "setup.auto." + bundle) }
        if r == -1743 { UserDefaults.standard.set(false, forKey: "setup.auto." + bundle) }
        return r
    }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW)

    /// 0 = allowed, 1 = not allowed, 2 = not asked yet. nil if macOS won't say.
    static func preflight(_ service: String) -> Int32? {
        guard let s = dlsym(tcc, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(s, to: Preflight.self)(service as CFString, nil)
    }

    static func requestTCC(_ service: String, done: @escaping () -> Void) {
        guard let s = dlsym(tcc, "TCCAccessRequest") else { done(); return }
        unsafeBitCast(s, to: Request.self)(service as CFString, nil) { _ in done() }
    }

    private static func av(_ t: AVMediaType) -> PermState {
        switch AVCaptureDevice.authorizationStatus(for: t) {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    private static func ek(_ t: EKEntityType) -> PermState {
        switch EKEventStore.authorizationStatus(for: t) {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    private static func tccState(_ service: String) -> PermState {
        switch preflight(service) {
        case 0: return .granted
        case 1: return .denied
        default: return .notAsked
        }
    }

    static func state(_ p: Perm, location: CLLocationManager) -> PermState {
        switch p {
        case .accessibility: return AXIsProcessTrusted() ? .granted : .notAsked
        case .camera: return av(.video)
        case .microphone: return av(.audio)
        case .calendar: return ek(.event)
        case .reminders: return ek(.reminder)
        case .location:
            switch location.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .audioCapture: return tccState("kTCCServiceAudioCapture")
        case .fullDisk:
            return tccState("kTCCServiceSystemPolicyAllFiles") == .granted || Monitors.focusReadable ? .granted : .notAsked
        case .automation:
            var all = PermState.granted
            for a in musicApps {
                let r = isRunning(a) ? automation(a, ask: false) : -600
                switch r {
                case noErr: continue
                case -1743: return .denied
                case -600:
                    // Can't check while it's closed: go by what we saw last time.
                    if UserDefaults.standard.object(forKey: "setup.auto." + a) as? Bool != true { all = .notAsked }
                default: all = .notAsked
                }
            }
            return all
        }
    }

    /// True when every required permission is allowed.
    static func allRequiredGranted() -> Bool {
        let l = CLLocationManager()
        return Perm.allCases.filter(\.required).allSatisfy { state($0, location: l) == .granted }
    }
}

// MARK: - Window

final class SetupWindow: NSObject, NSWindowDelegate {
    static var window: NSWindow?
    static let shared = SetupWindow()
    private var model: SetupModel?

    static var needed: Bool { !UserDefaults.standard.bool(forKey: "setup.done") }

    static func show(notch: NotchModel, startAt: Int = 0) {
        if window != nil { window?.makeKeyAndOrderFront(nil); return }
        let m = SetupModel()
        m.page = startAt
        shared.model = m
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                         styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.delegate = shared
        w.contentView = NSHostingView(rootView: SetupView(model: m).preferredColorScheme(.dark))
        w.center()
        m.finish = { [weak notch] in
            UserDefaults.standard.set(true, forKey: "setup.done")
            UserDefaults.standard.set(true, forKey: "askedPermissions")
            m.stop()
            shared.closing = true
            // Fade and shrink away, then the notch says hi.
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                w.animator().alphaValue = 0
            }, completionHandler: {
                w.close()
                window = nil
                shared.model = nil
                guard let n = notch else { return }
                n.gulpNow()
                n.show(LiveActivity(key: "setup-done", icon: "checkmark.circle.fill", color: .green,
                                    title: "Brimly is ready", detail: "Hover the notch to start", duration: 3.5))
            })
        }
        w.setContentSize(NSSize(width: 760, height: 560))
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if ProcessInfo.processInfo.environment["NOTCH_LOG"] != nil {
            NSLog("SETUP window frame=%@ content=%@", NSStringFromRect(w.frame), NSStringFromRect(w.contentLayoutRect))
        }
    }

    private var closing = false
    /// Setup can't be closed until it's finished.
    func windowShouldClose(_ sender: NSWindow) -> Bool { closing }
}

// MARK: - Views

struct SetupView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Group {
                    switch model.page {
                    case 0: WelcomePage()
                    case 1: FeaturesPage()
                    case 2: ChooseFeaturesPage()
                    case 3: PermListPage(model: model)
                    case model.pageCount - 1: DonePage()
                    default:
                        if let p = model.perm(at: model.page) { PermPage(model: model, perm: p) }
                    }
                }
                .id(model.page)
                .transition(.asymmetric(
                    insertion: .move(edge: model.forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: model.forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            SetupFooter(model: model)
        }
        .frame(width: 760, height: 560)
        .background(Color.black)
        .foregroundStyle(.white)
    }
}

struct SetupFooter: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        let last = model.page == model.pageCount - 1
        let p = model.perm(at: model.page)
        HStack(spacing: 14) {
            if model.page > 0 && !last {
                SetupButton(title: "Back", primary: false) { model.go(model.page - 1) }
            } else {
                Color.clear.frame(width: 90, height: 1)
            }
            Spacer()
            // Progress: a dot per page, the current one stretched.
            HStack(spacing: 5) {
                ForEach(0..<model.pageCount, id: \.self) { i in
                    let perm = model.perm(at: i)
                    Capsule()
                        .fill(perm.map { model.isOK($0) ? Color.green : Color.white.opacity(i == model.page ? 0.9 : 0.25) }
                              ?? Color.white.opacity(i == model.page ? 0.9 : 0.25))
                        .frame(width: i == model.page ? 18 : 6, height: 6)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: model.page)
            Spacer()
            if last {
                SetupButton(title: "Start using Brimly", primary: true) { model.finish() }
            } else if let p, !model.isOK(p), !p.required {
                SetupButton(title: "Skip", primary: false) { model.go(model.page + 1) }
            } else {
                SetupButton(title: model.page == 0 ? "Get started" : "Continue", primary: true,
                            enabled: model.canContinue) {
                    // From the list, jump to the first permission that still needs doing.
                    if model.page == 3, let i = model.perms.firstIndex(where: { !model.isOK($0) }) {
                        model.go(SetupModel.firstPerm + i)
                    } else if model.page == 3 {
                        model.go(model.pageCount - 1)
                    } else if p != nil, let next = model.perms.indices.first(where: { $0 + SetupModel.firstPerm > model.page && !model.isOK(model.perms[$0]) }) {
                        model.go(SetupModel.firstPerm + next)
                    } else if p != nil {
                        model.go(model.pageCount - 1)
                    } else {
                        model.go(model.page + 1)
                    }
                }
            }
        }
        .padding(.horizontal, 32)
        .frame(height: 76)
        .background(Color.white.opacity(0.04))
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}

struct SetupButton: View {
    let title: String
    var primary = true
    var enabled = true
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 22)
                .frame(minWidth: 90)
                .frame(height: 38)
                .background(Capsule().fill(primary ? Color.white.opacity(enabled ? 1 : 0.18)
                                                   : Color.white.opacity(hover.on ? 0.16 : 0.09)))
                .foregroundStyle(primary ? Color.black.opacity(enabled ? 1 : 0.5) : .white)
                .scaleEffect(hover.on && enabled ? 1.04 : 1)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { hover.on = h } }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: enabled)
    }
}

/// A tiny Mac screen with the notch doing its thing, on a loop.
struct NotchDemo: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6)
            // 0–2 resting, 2–4 open, 4–6 a live activity pill
            let open = t > 2 && t < 4
            let pill = t >= 4
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.2, blue: 0.5), Color(red: 0.1, green: 0.3, blue: 0.45)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.15), lineWidth: 1.5)
                // Menu bar
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 14)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18))
                ZStack {
                    UnevenRoundedRectangle(bottomLeadingRadius: open ? 16 : 7, bottomTrailingRadius: open ? 16 : 7, style: .continuous)
                        .fill(Color.black)
                    if open {
                        HStack(spacing: 6) {
                            ForEach(0..<3, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.12))
                                    .overlay(Circle().fill([Color.cyan, .pink, .green][i].opacity(0.8)).frame(width: 10))
                            }
                        }
                        .padding(10).padding(.top, 8)
                        .transition(.opacity)
                    }
                    if pill {
                        HStack {
                            Image(systemName: "music.note").font(.system(size: 8, weight: .bold)).foregroundStyle(.pink)
                            Spacer()
                            Waveform().frame(width: 12, height: 7)
                        }
                        .padding(.horizontal, 8)
                        .transition(.opacity)
                    }
                }
                .frame(width: open ? 170 : pill ? 120 : 70, height: open ? 70 : 14)
                .animation(.spring(response: 0.42, dampingFraction: 0.68), value: open)
                .animation(.spring(response: 0.42, dampingFraction: 0.68), value: pill)
            }
            .frame(width: 300, height: 170)
        }
    }
}

struct WelcomePage: View {
    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            NotchDemo().popIn(0)
            VStack(spacing: 10) {
                Text("Welcome to Brimly").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("A notch for your MacBook that actually does things: music, calls, timers,\nfiles, a mirror, a browser and more, right at the top of your screen.")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center).lineSpacing(3)
            }
            .popIn(1)
            Spacer(minLength: 0)
        }
        .padding(40)
    }
}

struct FeaturesPage: View {
    static let items: [(String, Color, String, String)] = [
        ("hand.point.up.left.fill", .white, "Hover to open", "Move your pointer to the notch and it opens."),
        ("music.note", .pink, "What's playing", "Artwork, controls and a live waveform."),
        ("bell.badge.fill", .blue, "Live activities", "Calls, notifications, downloads and timers pop out."),
        ("person.crop.square.fill", .cyan, "Mirror", "Check yourself, take photos and record videos."),
        ("globe", .cyan, "NotchBrowse", "A fast browser that lives in the notch."),
        ("clock.arrow.circlepath", .teal, "Rewind", "Tap anything from today to get it back."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("What Brimly does").font(.system(size: 28, weight: .bold, design: .rounded))
                .popIn(0)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 18) {
                ForEach(Array(Self.items.enumerated()), id: \.offset) { i, f in
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            Circle().fill(f.1.opacity(0.2))
                            Image(systemName: f.0).font(.system(size: 15, weight: .semibold)).foregroundStyle(f.1)
                        }
                        .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.2).font(.system(size: 14, weight: .semibold))
                            Text(f.3).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
                    .popIn(i + 1)
                }
            }
        }
        .padding(.horizontal, 48)
        .frame(maxHeight: .infinity)
    }
}

struct PermListPage: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("A few permissions").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("macOS asks before any app can use these. Next, Brimly walks you through each one.\nEverything stays on your Mac.")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineSpacing(2)
            }
            .popIn(0)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                ForEach(Array(model.perms.enumerated()), id: \.element) { i, p in
                    HStack(spacing: 10) {
                        Image(systemName: p.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.color)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(p.color.opacity(0.18)))
                        Text(p.title).font(.system(size: 13, weight: .semibold))
                        if !p.required {
                            Text("Optional").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        StatusDot(ok: model.isOK(p))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                    .popIn(min(i + 1, 8), after: 0.04)
                }
            }
        }
        .padding(.horizontal, 48)
        .frame(maxHeight: .infinity)
    }
}

struct StatusDot: View {
    let ok: Bool
    var body: some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ok ? Color.green : Color.white.opacity(0.35))
            .contentTransition(.symbolEffect(.replace))
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: ok)
    }
}

struct PermPage: View {
    @ObservedObject var model: SetupModel
    let perm: Perm

    var body: some View {
        let state = model.states[perm] ?? .notAsked
        let ok = state == .granted
        let denied = state == .denied
        let steps = denied && !perm.usesSettings ? perm.deniedSteps : perm.steps
        HStack(alignment: .top, spacing: 40) {
            // Left: the big icon and why
            VStack(alignment: .leading, spacing: 16) {
                ZStack {
                    Circle().fill((ok ? Color.green : perm.color).opacity(0.2))
                    Image(systemName: ok ? "checkmark" : perm.icon)
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(ok ? Color.green : perm.color)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: ok)
                }
                .frame(width: 96, height: 96)
                .scaleEffect(model.justGranted == perm ? 1.08 : 1)
                .animation(.spring(response: 0.4, dampingFraction: 0.5), value: ok)
                HStack(spacing: 8) {
                    Text(perm.title).font(.system(size: 28, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if !perm.required {
                        Text("Optional").font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                }
                Text(perm.why).font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                StatusLine(ok: ok, denied: denied, asking: model.asking == perm, required: perm.required)
            }
            .frame(width: 280, alignment: .leading)
            .popIn(0)

            // Right: how to allow it
            VStack(alignment: .leading, spacing: 14) {
                Text("How to allow it").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    .textCase(.uppercase)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .bold, design: .rounded))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(perm.color.opacity(0.25)))
                            Text(s).font(.system(size: 13)).lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 3)
                        }
                        .popIn(i + 1)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))

                if !ok {
                    VStack(alignment: .leading, spacing: 10) {
                        SetupButton(title: denied || perm.usesSettings ? "Open System Settings" : "Allow", primary: true,
                                    enabled: model.asking == nil) { model.allow(perm) }
                        if perm == .fullDisk {
                            SetupButton(title: "Show Brimly in Finder", primary: false) {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                        }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 48)
        .padding(.top, 36)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: ok)
    }
}

struct StatusLine: View {
    let ok: Bool
    let denied: Bool
    let asking: Bool
    let required: Bool

    var body: some View {
        HStack(spacing: 8) {
            if ok {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Allowed").foregroundStyle(.green)
            } else if asking {
                ProgressView().controlSize(.small)
                Text("Waiting for you…").foregroundStyle(.white.opacity(0.7))
            } else {
                Image(systemName: required ? "lock.fill" : "circle.dashed").foregroundStyle(.white.opacity(0.5))
                Text(required ? "Needed to continue" : "You can skip this one")
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill((ok ? Color.green : .white).opacity(0.1)))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: ok)
    }
}

struct DonePage: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(Color.green.opacity(0.18)).frame(width: 120, height: 120)
                Image(systemName: "checkmark").font(.system(size: 52, weight: .bold)).foregroundStyle(.green)
                    .symbolEffect(.bounce, options: .nonRepeating, value: true)
            }
            .popIn(0)
            Text("You're all set").font(.system(size: 34, weight: .bold, design: .rounded)).popIn(1)
            Text("Move your pointer to the notch at the top of your screen to open it.\nYou can change anything later in Settings.")
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center).lineSpacing(3)
                .popIn(2)
            Spacer(minLength: 0)
        }
        .padding(40)
    }
}
