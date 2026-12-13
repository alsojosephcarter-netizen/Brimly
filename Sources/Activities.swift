import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox
import CoreMediaIO
import Network
import CoreWLAN
import CoreLocation
import IOBluetooth
import EventKit
import ApplicationServices

// MARK: - Live activity

struct ActivityButton {
    let icon: String
    let color: Color
    let action: () -> Void
}

struct LiveActivity {
    enum Style { case pill, banner }
    var key: String
    var style: Style = .pill
    var icon: String
    var color: Color = .white
    var image: NSImage? = nil
    var title: String
    var detail: String = ""
    var body: String = ""
    var progress: Double? = nil
    var file: URL? = nil
    var buttons: [ActivityButton] = []
    var duration: Double = 3
    var sticky = false
    var tap: (() -> Void)? = nil
    /// Shown on the right with a pop-in animation (used for "<App> Opened").
    var trailingImage: NSImage? = nil
}

extension NotchModel {
    func show(_ a: LiveActivity) {
        if let kind = ActivityKind.of(key: a.key), !Prefs.shared.isOn(kind) { return }
        let anim = Animation.spring(response: 0.4, dampingFraction: 0.78)
        if let cur = activity {
            if cur.key == a.key {
                activity = a                       // update in place (volume, brightness…)
            } else if a.sticky {
                queue.insert(cur, at: 0)
                withAnimation(anim) { activity = a }
            } else if cur.sticky || cur.style == .banner {
                if queue.count < 6 { queue.append(a) }
                return
            } else {
                withAnimation(anim) { activity = a }
            }
        } else {
            withAnimation(anim) { activity = a }
        }
        activityDeadline = Date().addingTimeInterval(a.duration)
    }

    func dismiss(key: String) {
        if key == "timer-done" { TimerAlarm.stop() }
        queue.removeAll { $0.key == key }
        if activity?.key == key { advance() }
    }

    func dismissCurrent() { advance() }

    private func advance() {
        if activity?.key == "timer-done" { TimerAlarm.stop() }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            activity = queue.isEmpty ? nil : queue.removeFirst()
        }
        if let a = activity { activityDeadline = Date().addingTimeInterval(a.duration) }
    }

    /// Called ~30×/s. Hovering a banner keeps it up.
    func tickActivity(hovering: Bool) {
        guard let a = activity, !a.sticky else { return }
        if hovering { activityDeadline = max(activityDeadline, Date().addingTimeInterval(1)); return }
        if Date() > activityDeadline { advance() }
    }

    /// Size of the notch when it isn't expanded.
    var collapsedSize: CGSize {
        if let a = activity {
            return a.style == .banner ? CGSize(width: 440, height: barHeight + 66)
                                      : CGSize(width: 360, height: barHeight)
        }
        if captionShown { return CGSize(width: 540, height: barHeight + 50) }
        return CGSize(width: hasStatus ? Size.activityW : Size.collapsedW, height: barHeight)
    }

    /// Live captions are showing (they hide when the notch is open or things go quiet).
    var captionShown: Bool { captionsOn && captionVisible && !expanded }

    var hasStatus: Bool {
        mirrorLive || musicShown || micShown || cameraShown || capsShown || focusShown || micMuted
            || countdownEnd != nil || countdownPaused != nil || stopwatchStart != nil
            || !ClaudeHub.shared.working.isEmpty
            || BlipLink.shared.here
    }
}

// MARK: - Activity views

struct ActivityView: View {
    let a: LiveActivity
    @ObservedObject var model: NotchModel

    var body: some View {
        switch a.style {
        case .pill: pill
        case .banner: banner
        }
    }

    var leading: some View {
        Group {
            if let img = a.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: a.icon).foregroundStyle(a.color).frame(width: 20)
            }
        }
    }

    @ViewBuilder var pill: some View {
        if a.key == "lock-unlock" {
            UnlockPill(a: a, height: model.barHeight)
        } else if let icon = a.trailingImage {
            HStack(spacing: 5) {
                Text(a.title).lineLimit(1)
                Text(a.detail).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 8)
                IconPop(image: icon)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: model.barHeight)
        } else {
            plainPill
        }
    }

    var plainPill: some View {
        HStack(spacing: 8) {
            leading
            Text(a.title).lineLimit(1)
            Spacer(minLength: 8)
            if let p = a.progress {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(a.color).frame(width: 90 * max(0, min(1, p)))
                        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: p)
                }
                .frame(width: 90, height: 5)
            }
            if !a.detail.isEmpty {
                Text(a.detail).foregroundStyle(.white.opacity(0.6)).lineLimit(1).monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: model.barHeight)
    }

    var banner: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: a.icon).foregroundStyle(a.color)
                Text(a.detail).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer()
                if !a.sticky {
                    Button { model.dismissCurrent() } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 18)
            .frame(height: model.barHeight)

            HStack(spacing: 12) {
                bigLeading
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    if !a.body.isEmpty {
                        Text(a.body).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                ForEach(Array(a.buttons.enumerated()), id: \.offset) { _, b in
                    Button {
                        b.action()
                        model.dismiss(key: a.key)
                    } label: {
                        Image(systemName: b.icon).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(b.color))
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 66)
            .contentShape(Rectangle())
            .onTapGesture {
                guard let tap = a.tap else { return }
                tap()
                model.dismiss(key: a.key)
            }
        }
    }

    var bigLeading: some View {
        Group {
            if let img = a.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                Image(systemName: a.icon).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(a.color)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(a.color.opacity(0.2)))
            }
        }
        .onDrag {
            guard let f = a.file else { return NSItemProvider() }
            return NSItemProvider(contentsOf: f) ?? NSItemProvider()
        }
        .help(a.file != nil ? "Drag to use" : "")
    }
}

/// What the resting pill shows when nothing is happening: music, mic, camera, timer, caps, focus.
struct StatusRow: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: 8) {
            BlipInNotch(height: max(22, model.barHeight - 3))   // Blip, when he lives in the notch
            if model.mirrorLive {
                CameraCover(camera: model.camera, size: 18, radius: 4)
                    .transition(.scale.combined(with: .opacity))
            } else if model.musicShown {
                CoverView(model: model, size: 18, radius: 4)
            } else if model.focusShown {
                Image(systemName: "moon.fill").foregroundStyle(.indigo)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 7) {
                    if let t = model.timerText(at: ctx.date) {
                        Label(t, systemImage: model.stopwatchStart != nil ? "stopwatch" : "timer")
                            .foregroundStyle(.orange).monospacedDigit()
                    }
                    if model.capsShown {
                        Text("CAPS").font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.7)))
                    }
                    if model.micMuted {
                        Image(systemName: "mic.slash.fill").foregroundStyle(.red)
                            .symbolEffect(.bounce, value: model.micMuted)
                            .transition(.scale.combined(with: .opacity))
                    }
                    if model.micShown && !model.micMuted {
                        HStack(spacing: 3) {
                            Circle().fill(.orange).frame(width: 7, height: 7)
                            if let s = model.micSince {
                                Text(Self.elapsed(ctx.date.timeIntervalSince(s)))
                                    .foregroundStyle(.orange).monospacedDigit()
                            }
                        }
                    }
                    if model.cameraShown { Circle().fill(.green).frame(width: 7, height: 7) }
                    if !ClaudeHub.shared.working.isEmpty {
                        let hub = ClaudeHub.shared
                        HStack(spacing: 3) {
                            if hub.asks.isEmpty { ClaudeMark(size: 11, tool: hub.working.first?.tool ?? .claude) }
                            else { Image(systemName: "hand.raised.fill").foregroundStyle(.yellow) }
                            if hub.working.count > 1 { Text("\(hub.working.count)").foregroundStyle(ClaudeHub.orange) }
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                    if model.musicShown {
                        Waveform(color: model.artColor).frame(width: 20, height: 12)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .transition(.scale.combined(with: .opacity))
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.capsShown)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.micShown)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.micMuted)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.cameraShown)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.musicShown)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .overlay {
            if Prefs.shared.notchEyes && !model.hasStatus {
                NotchEyes(model: model).transition(.scale.combined(with: .opacity))
            }
        }
    }

    static func elapsed(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - Monitors

final class Monitors: NSObject, CLLocationManagerDelegate {
    unowned let model: NotchModel
    private var timers: [Timer] = []
    private let started = Date()
    private let location = CLLocationManager()
    private let path = NWPathMonitor()
    private var store: EKEventStore { model.eventStore }

    init(model: NotchModel) { self.model = model }

    func start() {
        requestPermissionsOnce()
        startAudio()
        startBrightness()
        startCapsLock()
        startCameraWatch()
        startSystemEvents()
        startNetwork()
        startBluetooth()
        startFolders()
        startClipboard()
        startCalendar()
        startFocus()
        startNotifications()
    }

    private func every(_ s: TimeInterval, _ block: @escaping () -> Void) {
        timers.append(Timer.scheduledTimer(withTimeInterval: s, repeats: true) { _ in block() })
    }

    private var settled: Bool { Date().timeIntervalSince(started) > 3 }

    private func requestPermissionsOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "askedPermissions") else { return }
        d.set(true, forKey: "askedPermissions")
        location.requestWhenInUseAuthorization()
        store.requestFullAccessToEvents { _, _ in }
        store.requestFullAccessToReminders { _, _ in }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: Volume + mic

    private var lastVolume: Float32 = -1
    private var lastMuted: UInt32 = 2

    private func startAudio() {
        // macOS says when the volume, mute or speaker changes, so there's no need to keep asking.
        listenAudio()
        every(5) { [weak self] in self?.checkVolume(); self?.checkMic() }    // backup only
    }

    private var listenedOutput = AudioDeviceID(0)
    private var listenedInput = AudioDeviceID(0)
    private lazy var volumeChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.checkVolume() }
    private lazy var micChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.checkMic() }

    private func listenAudio() {
        var dflt = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &dflt, .main) { [weak self] _, _ in
            self?.followDevices(); self?.checkVolume()
        }
        var dIn = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &dIn, .main) { [weak self] _, _ in
            self?.followDevices(); self?.checkMic()
        }
        followDevices()
        checkVolume()
        checkMic()
    }

    /// Listens to the current speaker's volume and mute, and the current mic's in-use flag.
    private func followDevices() {
        let out = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        if out != listenedOutput {
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeOutput,
                                                   mElement: kAudioObjectPropertyElementMain)
                if listenedOutput != 0 { AudioObjectRemovePropertyListenerBlock(listenedOutput, &a, .main, volumeChanged) }
                AudioObjectAddPropertyListenerBlock(out, &a, .main, volumeChanged)
            }
            listenedOutput = out
        }
        let inp = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        if inp != listenedInput {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if listenedInput != 0 { AudioObjectRemovePropertyListenerBlock(listenedInput, &a, .main, micChanged) }
            AudioObjectAddPropertyListenerBlock(inp, &a, .main, micChanged)
            listenedInput = inp
        }
    }

    private func defaultDevice(_ sel: AudioObjectPropertySelector) -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private func checkVolume() {
        let dev = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        var v: Float32 = 0
        var size = UInt32(4)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr else { return }
        var muted: UInt32 = 0
        var msize = UInt32(4)
        var maddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                               mScope: kAudioDevicePropertyScopeOutput,
                                               mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(dev, &maddr, 0, nil, &msize, &muted)

        defer { lastVolume = v; lastMuted = muted }
        guard lastVolume >= 0, abs(v - lastVolume) > 0.004 || muted != lastMuted else { return }
        let off = muted == 1 || v < 0.01
        let icon = off ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        model.show(LiveActivity(key: "volume", icon: icon, title: "Volume",
                                detail: off ? "Muted" : "\(Int((v * 100).rounded()))%",
                                progress: off ? 0 : Double(v), duration: 1.6))
    }

    private func checkMic() {
        let dev = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        var running: UInt32 = 0
        var size = UInt32(4)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &running) == noErr else { return }
        let on = running != 0
        guard on != model.micOn else { return }
        model.micOn = on
        model.micSince = on ? Date() : nil
        if on && settled {
            model.show(LiveActivity(key: "mic", icon: "mic.fill", color: .orange,
                                    title: "Microphone in use", duration: 2))
        }
    }

    // MARK: Camera

    private func startCameraWatch() { every(1.5) { [weak self] in self?.checkCamera() } }

    private func checkCamera() {
        let sys = CMIOObjectID(kCMIOObjectSystemObject)
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == 0 else { return }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        CMIOObjectGetPropertyData(sys, &addr, 0, nil, size, &used, &ids)
        var on = false
        for id in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var v: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, 4, &u, &v) == 0, v != 0 { on = true }
        }
        // Notch's own Mirror doesn't count.
        if (model.expanded && model.page == .mirror) || model.mirrorLive { on = false }
        // …and neither do hand gestures.
        if GestureEngine.shared.running { on = false }
        guard on != model.cameraOn else { return }
        model.cameraOn = on
        if on && settled {
            model.show(LiveActivity(key: "camera", icon: "video.fill", color: .green,
                                    title: "Camera in use", duration: 2))
        }
    }

    // MARK: Brightness (DisplayServices, read-only)

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private var getBrightness: GetBrightness?
    private var lastBrightness: Float = -1

    private func startBrightness() {
        if let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
           let s = dlsym(h, "DisplayServicesGetBrightness") {
            getBrightness = unsafeBitCast(s, to: GetBrightness.self)
        }
        // Brightness can't be listened to, so: check quickly for a moment after a brightness key
        // is pressed, and only once a second the rest of the time (for Control Center and sensors).
        every(1) { [weak self] in self?.checkBrightness() }
        NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            guard e.subtype.rawValue == 8 else { return }
            let key = (e.data1 & 0xFFFF0000) >> 16
            if key == 2 || key == 3 { self?.brightnessBurst() }     // brightness up / down
        }
    }

    private var burstTimer: Timer?
    private var burstUntil = Date.distantPast
    private func brightnessBurst() {
        burstUntil = Date().addingTimeInterval(1.5)
        guard burstTimer == nil else { return }
        burstTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.checkBrightness()
            if Date() > self.burstUntil { t.invalidate(); self.burstTimer = nil }
        }
    }

    private func checkBrightness() {
        guard let get = getBrightness else { return }
        var b: Float = -1
        guard get(CGMainDisplayID(), &b) == 0, b >= 0 else { return }
        defer { lastBrightness = b }
        guard lastBrightness >= 0, abs(b - lastBrightness) > 0.01 else { return }
        model.show(LiveActivity(key: "brightness", icon: b < 0.5 ? "sun.min.fill" : "sun.max.fill",
                                color: .yellow, title: "Brightness",
                                detail: "\(Int((b * 100).rounded()))%", progress: Double(b), duration: 1.6))
    }

    // MARK: Caps Lock

    private func startCapsLock() {
        model.capsOn = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        // Caps Lock is a modifier key, so macOS tells us when it changes. The slow timer is a backup.
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in self?.checkCaps() }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.checkCaps(); return e }
        every(2) { [weak self] in self?.checkCaps() }
    }

    private func checkCaps() {
        do {
            let on = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
            guard on != model.capsOn else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { self.model.capsOn = on }
            self.model.show(LiveActivity(key: "caps", icon: on ? "capslock.fill" : "capslock",
                                         title: on ? "Caps Lock on" : "Caps Lock off", duration: 1.3))
        }
    }

    // MARK: Wake, dark mode, displays, drives

    private var screens: Set<String> = []

    private func startSystemEvents() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let m = self?.model else { return }
                m.readBattery()
                let hour = Calendar.current.component(.hour, from: Date())
                let hello = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
                m.show(LiveActivity(key: "wake", icon: "sun.horizon.fill", color: .orange, title: hello,
                                    detail: Date().formatted(date: .omitted, time: .shortened) + " · \(m.battery)%",
                                    duration: 3))
            }
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
                let dark = (CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString,
                                                       kCFPreferencesAnyApplication) as? String) == "Dark"
                self?.model.show(LiveActivity(key: "theme", icon: dark ? "moon.fill" : "sun.max.fill",
                                              color: dark ? .indigo : .yellow,
                                              title: dark ? "Dark Mode" : "Light Mode", duration: 2))
            }
        }

        screens = Set(NSScreen.screens.map(\.localizedName))
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let now = Set(NSScreen.screens.map(\.localizedName))
            for name in now.subtracting(self.screens) {
                self.model.show(LiveActivity(key: "display", icon: "display", color: .cyan,
                                             title: name, detail: "Connected", duration: 3))
            }
            for name in self.screens.subtracting(now) {
                self.model.show(LiveActivity(key: "display", icon: "display", color: .gray,
                                             title: name, detail: "Disconnected", duration: 3))
            }
            self.screens = now
        }

        ws.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] n in
            guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                  url.path.hasPrefix("/Volumes/") else { return }
            let v = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeTotalCapacityKey])
            let size = v?.volumeTotalCapacity.map {
                ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
            } ?? ""
            self?.model.show(LiveActivity(key: "drive", icon: "externaldrive.fill", color: .blue,
                                          title: v?.volumeLocalizedName ?? url.lastPathComponent,
                                          detail: size, duration: 3, tap: { NSWorkspace.shared.open(url) }))
        }
        ws.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] n in
            guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                  url.path.hasPrefix("/Volumes/") else { return }
            self?.model.show(LiveActivity(key: "drive", icon: "eject.fill", color: .gray,
                                          title: url.lastPathComponent, detail: "Ejected", duration: 2.5))
        }
    }

    // MARK: Network

    private var lastNet: String? = nil

    private func startNetwork() {
        path.pathUpdateHandler = { [weak self] p in
            DispatchQueue.main.async { self?.netChanged(p) }
        }
        path.start(queue: .global(qos: .utility))
    }

    private func netChanged(_ p: NWPath) {
        let online = p.status == .satisfied
        let wifi = p.usesInterfaceType(.wifi)
        let ssid = wifi ? CWWiFiClient.shared().interface()?.ssid() : nil
        let sig = "\(online)-\(wifi)-\(ssid ?? "")"
        defer { lastNet = sig }
        guard let last = lastNet, last != sig else { return }
        if online {
            model.show(LiveActivity(key: "net", icon: wifi ? "wifi" : "network", color: .blue,
                                    title: ssid ?? (wifi ? "Wi‑Fi" : "Network"), detail: "Connected", duration: 2.5))
        } else {
            model.show(LiveActivity(key: "net", icon: "wifi.slash", color: .red,
                                    title: "Offline", detail: "No internet", duration: 3))
        }
    }

    // MARK: Bluetooth

    private var btNote: IOBluetoothUserNotification?

    private func startBluetooth() {
        btNote = IOBluetoothDevice.register(forConnectNotifications: self,
                                            selector: #selector(btConnected(_:device:)))
    }

    private func btIcon(_ d: IOBluetoothDevice) -> String {
        let n = (d.name ?? "").lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        switch d.deviceClassMajor {
        case 0x04: return "headphones"
        case 0x05: return n.contains("keyboard") ? "keyboard" : n.contains("trackpad") ? "rectangle.and.hand.point.up.left" : "computermouse"
        case 0x02: return "iphone"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    @objc private func btConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        device.register(forDisconnectNotification: self, selector: #selector(btDisconnected(_:device:)))
        guard settled else { return }   // ignore devices already connected at launch
        model.show(LiveActivity(key: "bt", icon: btIcon(device), color: .blue,
                                title: device.name ?? "Bluetooth device", detail: "Connected", duration: 3))
    }

    @objc private func btDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        model.show(LiveActivity(key: "bt", icon: btIcon(device), color: .gray,
                                title: device.name ?? "Bluetooth device", detail: "Disconnected", duration: 2.5))
    }

    // MARK: Downloads + screenshots

    private var downloads: FolderWatch!
    private var shots: FolderWatch!

    private func startFolders() {
        let fm = FileManager.default
        let dl = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        downloads = FolderWatch(url: dl, accept: { name in
            let skip = ["download", "crdownload", "part", "partial", "opdownload", "tmp"]
            return !skip.contains((name as NSString).pathExtension.lowercased())
        }) { [weak self] url in
            Rewind.shared.add(RewindEntry(kind: .download, title: url.lastPathComponent, detail: "Downloaded", ref: url.path))
            self?.model.show(LiveActivity(key: "dl-\(url.path)", style: .banner, icon: "arrow.down.circle.fill",
                                          color: .blue, image: NSWorkspace.shared.icon(forFile: url.path),
                                          title: url.lastPathComponent, detail: "Download finished",
                                          body: Self.size(of: url), file: url, duration: 6,
                                          tap: { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
        }

        var shotDir = fm.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            shotDir = URL(fileURLWithPath: (loc as NSString).expandingTildeInPath)
        }
        shots = FolderWatch(url: shotDir, accept: { name in
            name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot") || name.hasPrefix("Screen Recording")
        }) { [weak self] url in
            let video = url.pathExtension.lowercased() == "mov"
            Rewind.shared.add(RewindEntry(kind: .screenshot, title: video ? "Screen recording" : "Screenshot",
                                          detail: url.lastPathComponent, ref: url.path))
            self?.model.show(LiveActivity(key: "shot-\(url.path)", style: .banner,
                                          icon: video ? "record.circle" : "camera.viewfinder", color: .white,
                                          image: video ? NSWorkspace.shared.icon(forFile: url.path) : NSImage(contentsOf: url),
                                          title: video ? "Screen recording saved" : "Screenshot taken",
                                          detail: "Drag the picture to use it", body: url.lastPathComponent,
                                          file: url, duration: 6, tap: { NSWorkspace.shared.open(url) }))
        }
        // The folders say when something in them changes; while a file is still being written,
        // look again shortly until its size settles. The slow timer is a backup.
        downloads.watch()
        shots.watch()
        every(15) { [weak self] in
            self?.downloads.poll()
            self?.shots.poll()
        }
    }

    static func size(of url: URL) -> String {
        let s = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file)
    }

    // MARK: Clipboard

    private var lastChange = NSPasteboard.general.changeCount

    private func startClipboard() {
        every(0.5) { [weak self] in self?.checkClipboard() }
    }

    private func checkClipboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        if pb.changeCount == model.ownCopyChange { return }
        // Skip passwords and other things apps mark as private.
        let types = Set((pb.types ?? []).map(\.rawValue))
        if types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType")
            || types.contains("com.agilebits.onepassword") { return }

        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            urls.forEach { model.add(.file($0)) }
            Rewind.shared.add(RewindEntry(kind: .file, title: first.lastPathComponent,
                                          detail: urls.count > 1 ? "Copied with \(urls.count - 1) more" : "Copied file",
                                          ref: first.path))
            model.show(LiveActivity(key: "copied", icon: "doc.on.doc.fill", color: .orange, title: "Copied",
                                    detail: urls.count > 1 ? "\(urls.count) files" : first.lastPathComponent,
                                    duration: 1.6))
        } else if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.add(.text(s))
            let preview = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            if s.count <= 20_000 {
                Rewind.shared.add(RewindEntry(kind: .copy, title: String(preview.prefix(80)), detail: "Copied", ref: s))
            }
            model.show(LiveActivity(key: "copied", icon: "doc.on.doc.fill", color: .orange, title: "Copied",
                                    detail: String(preview.prefix(32)) + (preview.count > 32 ? "…" : ""),
                                    duration: 1.6))
        } else if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil {
            model.show(LiveActivity(key: "copied", icon: "photo.fill", color: .orange, title: "Copied",
                                    detail: "Image", duration: 1.6))
        }
    }

    // MARK: Calendar + reminders

    private var notifiedEvents: Set<String> = []
    private var notifiedReminders: Set<String> = []

    private func startCalendar() {
        every(20) { [weak self] in
            self?.checkEvents()
            self?.checkReminders()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.checkEvents()
            self?.checkReminders()
        }
    }

    private func checkEvents() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let now = Date()
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-60),
                                            end: now.addingTimeInterval(10 * 60 + 30), calendars: nil)
        for ev in store.events(matching: pred) where !ev.isAllDay {
            let start = ev.startDate ?? now
            guard start > now.addingTimeInterval(-60) else { continue }
            let mins = Int(ceil(start.timeIntervalSince(now) / 60))
            let stage = mins <= 1 ? "now" : "soon"
            let id = (ev.eventIdentifier ?? ev.title ?? "") + stage + "\(start.timeIntervalSince1970)"
            guard !notifiedEvents.contains(id) else { continue }
            notifiedEvents.insert(id)
            let link = Self.meetingLink(ev)
            var buttons: [ActivityButton] = []
            if let link { buttons.append(ActivityButton(icon: "video.fill", color: .green) { NSWorkspace.shared.open(link) }) }
            let color = ev.calendar.map { Color(nsColor: $0.color) } ?? .red
            model.show(LiveActivity(key: "event-\(id)", style: .banner, icon: "calendar", color: color,
                                    title: ev.title ?? "Event",
                                    detail: stage == "now" ? "Starting now" : "In \(mins) min",
                                    body: [start.formatted(date: .omitted, time: .shortened), ev.location ?? ""]
                                        .filter { !$0.isEmpty }.joined(separator: " · "),
                                    buttons: buttons, duration: 12,
                                    tap: { NSWorkspace.shared.open(URL(string: "ical://")!) }))
        }
    }

    static func meetingLink(_ ev: EKEvent) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
                     "facetime.apple.com", "whereby.com", "discord.gg", "discord.com"]
        let text = [ev.url?.absoluteString, ev.location, ev.notes].compactMap { $0 }.joined(separator: " ")
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let links = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        return links.first { u in hosts.contains { u.host?.contains($0) == true } } ?? ev.url
    }

    private func checkReminders() {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return }
        let now = Date()
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: now.addingTimeInterval(-90),
                                                         ending: now, calendars: nil)
        store.fetchReminders(matching: pred) { [weak self] items in
            DispatchQueue.main.async {
                guard let self else { return }
                for r in items ?? [] where !self.notifiedReminders.contains(r.calendarItemIdentifier) {
                    self.notifiedReminders.insert(r.calendarItemIdentifier)
                    let done = ActivityButton(icon: "checkmark", color: .green) { [weak self] in
                        r.isCompleted = true
                        try? self?.store.save(r, commit: true)
                    }
                    self.model.show(LiveActivity(key: "rem-\(r.calendarItemIdentifier)", style: .banner,
                                                 icon: "checklist", color: .orange, title: r.title ?? "Reminder",
                                                 detail: "Reminder", body: r.calendar?.title ?? "",
                                                 buttons: [done], duration: 12,
                                                 tap: { NSWorkspace.shared.open(URL(string: "x-apple-reminderkit://")!) }))
                }
            }
        }
    }

    // MARK: Focus (needs Full Disk Access to read the Focus files)

    private var lastFocus: String?? = .none

    private func startFocus() { every(2) { [weak self] in self?.checkFocus() } }

    static var focusReadable: Bool {
        FileManager.default.isReadableFile(atPath: NSHomeDirectory() + "/Library/DoNotDisturb/DB/Assertions.json")
    }

    private func checkFocus() {
        let dir = NSHomeDirectory() + "/Library/DoNotDisturb/DB/"
        guard let data = FileManager.default.contents(atPath: dir + "Assertions.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["data"] as? [[String: Any]])?.first else { return }
        let records = first["storeAssertionRecords"] as? [[String: Any]] ?? []
        var name: String? = nil
        if let rec = records.last {
            let modeID = (rec["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String
            name = "Focus"
            if let modeID,
               let cfg = FileManager.default.contents(atPath: dir + "ModeConfigurations.json"),
               let cj = try? JSONSerialization.jsonObject(with: cfg) as? [String: Any],
               let modes = ((cj["data"] as? [[String: Any]])?.first?["modeConfigurations"]) as? [String: Any],
               let mode = (modes[modeID] as? [String: Any])?["mode"] as? [String: Any],
               let n = mode["name"] as? String {
                name = n
            } else if modeID?.contains("donotdisturb") == true {
                name = "Do Not Disturb"
            }
        }
        defer { lastFocus = .some(name) }
        // Only set it when it changes: every change redraws the whole notch.
        guard case .some(let previous) = lastFocus, previous != name else {
            if model.focusName != name { model.focusName = name }
            return
        }
        if model.focusName != name { model.focusName = name }
        model.show(LiveActivity(key: "focus", icon: name == nil ? "moon" : "moon.fill", color: .indigo,
                                title: name ?? (previous ?? "Focus"), detail: name == nil ? "Off" : "On",
                                duration: 2.5))
    }

    // MARK: Notifications + calls (Accessibility: reads the banners macOS shows)

    private var visibleBanners: [String: Bool] = [:]   // signature -> isCall

    /// Banners are read through Accessibility, which talks to another app and can be slow, so the
    /// reading happens on a background queue and only the results come back to the main thread.
    private let bannerQueue = DispatchQueue(label: "notch.banners", qos: .utility)
    private var bannerScanning = false

    private func startNotifications() { every(0.5) { [weak self] in self?.scanBanners() } }

    private func scanBanners() {
        guard !bannerScanning, AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return }
        bannerScanning = true
        let pid = nc.processIdentifier
        bannerQueue.async { [weak self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.3)
            var found: [AXBanner] = []
            for w in AX.children(app, kAXWindowsAttribute) { AX.collectBanners(w, depth: 0, into: &found) }
            DispatchQueue.main.async {
                self?.bannerScanning = false
                self?.applyBanners(found)
            }
        }
    }

    private func applyBanners(_ found: [AXBanner]) {

        var now: [String: Bool] = [:]
        for b in found {
            let sig = b.texts.joined(separator: "|")
            guard !sig.isEmpty else { continue }
            now[sig] = b.isCall
            if visibleBanners[sig] != nil { continue }
            show(b, sig: sig)
        }
        for (sig, isCall) in visibleBanners where now[sig] == nil && isCall {
            model.dismiss(key: "call-\(sig)")
        }
        visibleBanners = now
    }

    private func show(_ b: AXBanner, sig: String) {
        let appIcon = b.appName.flatMap { name in
            NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.icon
        }
        if b.isCall {
            var buttons: [ActivityButton] = []
            if let d = b.decline { buttons.append(ActivityButton(icon: "phone.down.fill", color: .red) { AX.press(d) }) }
            if let a = b.accept { buttons.append(ActivityButton(icon: "phone.fill", color: .green) { AX.press(a) }) }
            model.show(LiveActivity(key: "call-\(sig)", style: .banner, icon: "phone.fill", color: .green,
                                    image: appIcon, title: b.texts.first ?? "Incoming call",
                                    detail: b.appName ?? "Incoming call",
                                    body: b.texts.dropFirst().joined(separator: " · "),
                                    buttons: buttons, sticky: true))
        } else {
            let el = b.element
            model.show(LiveActivity(key: "notif-\(sig)", style: .banner, icon: "bell.fill", color: .red,
                                    image: appIcon, title: b.texts.first ?? "Notification",
                                    detail: b.appName ?? "Notification",
                                    body: b.texts.dropFirst().joined(separator: " "),
                                    duration: 5, tap: { AX.press(el) }))
        }
    }
}

// MARK: - Folder watcher

final class FolderWatch {
    let url: URL
    let accept: (String) -> Bool
    let onNew: (URL) -> Void
    private var known: Set<String>? = nil
    private var pending: [String: Int] = [:]

    init(url: URL, accept: @escaping (String) -> Bool, onNew: @escaping (URL) -> Void) {
        self.url = url
        self.accept = accept
        self.onNew = onNew
    }

    private var source: DispatchSourceFileSystemObject?
    private var again: DispatchWorkItem?

    func watch() {
        poll()
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .link], queue: .main)
        src.setEventHandler { [weak self] in self?.poll() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    func poll() {
        defer {
            // A file that's still being written gets another look in a moment.
            again?.cancel()
            if !pending.isEmpty {
                let w = DispatchWorkItem { [weak self] in self?.poll() }
                again = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
            }
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return }
        let visible = Set(names.filter { !$0.hasPrefix(".") })
        guard var k = known else { known = visible; return }   // first look: remember what's there
        for name in visible.subtracting(k) {
            guard accept(name) else { k.insert(name); continue }
            let f = url.appendingPathComponent(name)
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            if let prev = pending[name], prev == size {
                pending[name] = nil
                k.insert(name)
                onNew(f)
            } else {
                pending[name] = size          // wait one more look so the file is finished writing
            }
        }
        known = k.intersection(visible)
        pending = pending.filter { visible.contains($0.key) }
    }
}

// MARK: - Accessibility helpers

struct AXBanner {
    let element: AXUIElement
    let texts: [String]
    let appName: String?
    let accept: AXUIElement?
    let decline: AXUIElement?
    var isCall: Bool { accept != nil && decline != nil }
}

enum AX {
    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func children(_ e: AXUIElement, _ name: String = kAXChildrenAttribute) -> [AXUIElement] {
        attr(e, name) as? [AXUIElement] ?? []
    }

    static func string(_ e: AXUIElement, _ name: String) -> String? {
        (attr(e, name) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func press(_ e: AXUIElement) { AXUIElementPerformAction(e, kAXPressAction as CFString) }

    static func collectBanners(_ e: AXUIElement, depth: Int, into out: inout [AXBanner]) {
        guard depth < 10 else { return }
        let sub = string(e, kAXSubroleAttribute) ?? ""
        if sub.contains("Notification") && !sub.contains("Stack") {
            out.append(parse(e))
            return
        }
        for c in children(e) { collectBanners(c, depth: depth + 1, into: &out) }
    }

    static func parse(_ banner: AXUIElement) -> AXBanner {
        var texts: [String] = []
        var accept: AXUIElement?
        var decline: AXUIElement?
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 8 else { return }
            let role = string(e, kAXRoleAttribute) ?? ""
            if role == kAXStaticTextRole, let v = string(e, kAXValueAttribute) { texts.append(v) }
            if role == kAXButtonRole {
                let t = (string(e, kAXTitleAttribute) ?? string(e, kAXDescriptionAttribute) ?? "").lowercased()
                if t.contains("accept") || t.contains("answer") { accept = e }
                if t.contains("decline") { decline = e }
            }
            for c in children(e) { walk(c, d + 1) }
        }
        walk(banner, 0)
        // The banner's description usually starts with the app name: "Messages, Sam, hey!"
        var app: String? = nil
        if let desc = string(banner, kAXDescriptionAttribute),
           let head = desc.components(separatedBy: ", ").first, head != texts.first, head.count < 40 {
            app = head
        }
        return AXBanner(element: banner, texts: texts, appName: app, accept: accept, decline: decline)
    }
}

// MARK: - Live activities under the open notch

enum LiveItem: Hashable {
    case music, timer, stopwatch, mic, camera, caps, focus, nearby, browseAudio, activity(String), claude(String)
}

enum LiveCardSize {
    static let height: CGFloat = 46
    static let gap: CGFloat = 6
}

extension NotchModel {
    /// What's going on right now, shown as separate popups under the open notch.
    var liveItems: [LiveItem] {
        // NotchBrowse gets the notch to itself.
        if page == .browse || page == .search { return [] }
        var out: [LiveItem] = []
        if page != .claude {
            for s in ClaudeHub.shared.shown.prefix(3) { out.append(.claude(s.id)) }
        }
        if let a = activity, !a.key.hasPrefix("claude-"), !["volume", "brightness", "caps", "copied"].contains(a.key) || a.style == .banner {
            out.append(.activity(a.key))
        }
        if musicShown && page != .media { out.append(.music) }
        if (countdownEnd != nil || countdownPaused != nil) && page != .timer { out.append(.timer) }
        if stopwatchStart != nil && page != .timer { out.append(.stopwatch) }
        if micShown { out.append(.mic) }
        if cameraShown { out.append(.camera) }
        if focusShown { out.append(.focus) }
        if capsShown { out.append(.caps) }
        if Browser.shared.playingShelved != nil { out.append(.browseAudio) }
        if !Nearby.shared.peers.isEmpty && page != .nearby && Prefs.shared.isOn(ActivityKind.nearby) && Prefs.shared.isOn(Feature.nearby) { out.append(.nearby) }
        return Array(out.prefix(5))
    }

    var liveStackHeight: CGFloat {
        let n = CGFloat(liveItems.count)
        return n == 0 ? 0 : LiveCardSize.gap + n * (LiveCardSize.height + LiveCardSize.gap)
    }
}

struct LiveStack: View {
    @ObservedObject var model: NotchModel
    let width: CGFloat
    var collapsedHeight: CGFloat = 32

    var body: some View {
        VStack(spacing: LiveCardSize.gap) {
            ForEach(Array(model.liveItems.enumerated()), id: \.element) { index, item in
                DropIn(index: index) {
                    // On close: shrinks into a blob and shoots up into the middle of the notch.
                    MergeBlob(closing: model.closing,
                              size: CGSize(width: width, height: LiveCardSize.height), radius: 18,
                              end: Merge.cardBlob, dx: 0,
                              dy: -(collapsedHeight / 2 + LiveCardSize.gap
                                    + CGFloat(index) * (LiveCardSize.height + LiveCardSize.gap)
                                    + LiveCardSize.height / 2)) {
                        LiveCard(item: item, model: model)
                    }
                    .shadow(color: .black.opacity(model.closing ? 0 : 0.4), radius: 10, y: 4)
                }
                .transition(.asymmetric(insertion: .identity,
                                        removal: .move(edge: .top).combined(with: .opacity)))
            }
        }
        .padding(.top, LiveCardSize.gap)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: model.liveItems)
    }
}

struct LiveCard: View {
    let item: LiveItem
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
    }

    @ViewBuilder var content: some View {
        switch item {
        case .music:
            CoverView(model: model, size: 30, radius: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).lineLimit(1)
                Text(model.artist).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer()
            Waveform(color: model.artColor).frame(width: 20, height: 12)
            SmallIcon("pause.fill") { model.control("playpause") }
            SmallIcon("forward.fill") { model.control("next track") }

        case .timer:
            Image(systemName: "timer").foregroundStyle(.orange)
            Text(model.pomodoroPhase.map { "Pomodoro · \($0)" } ?? "Timer")
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(model.remaining(at: ctx.date).map { NotchModel.clock($0) } ?? "")
                    .font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.orange)
            }
            SmallIcon(model.countdownEnd != nil ? "pause.fill" : "play.fill") {
                model.countdownEnd != nil ? model.pauseCountdown() : model.resumeCountdown()
            }
            SmallIcon("xmark") { model.cancelCountdown() }

        case .stopwatch:
            Image(systemName: "stopwatch").foregroundStyle(.orange)
            Text("Stopwatch")
            Spacer()
            TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                Text(NotchModel.clock(model.stopwatchTime(at: ctx.date), tenths: true))
                    .font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.orange)
            }
            SmallIcon("pause.fill") { model.toggleStopwatch() }

        case .mic:
            Circle().fill(model.micMuted ? .red : .orange).frame(width: 8, height: 8)
            Text(model.micMuted ? "Microphone muted" : "Microphone in use")
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(model.micSince.map { StatusRow.elapsed(ctx.date.timeIntervalSince($0)) } ?? "")
                    .foregroundStyle(model.micMuted ? .red : .orange).monospacedDigit()
            }
            SmallIcon(model.micMuted ? "mic.slash.fill" : "mic.fill") { MicMute.shared.toggle() }
                .foregroundStyle(model.micMuted ? .red : .white)

        case .camera:
            Circle().fill(.green).frame(width: 8, height: 8)
            Text("Camera in use")
            Spacer()
            Image(systemName: "video.fill").foregroundStyle(.green)

        case .focus:
            Image(systemName: "moon.fill").foregroundStyle(.indigo)
            Text(model.focusName ?? "Focus")
            Spacer()
            Text("On").foregroundStyle(.white.opacity(0.55))

        case .caps:
            Image(systemName: "capslock.fill")
            Text("Caps Lock is on")
            Spacer()

        case .browseAudio:
            if let t = Browser.shared.playingShelved {
                Group {
                    if let f = t.favicon { Image(nsImage: f).resizable().frame(width: 22, height: 22) }
                    else { Image(systemName: "globe").foregroundStyle(.cyan).frame(width: 22) }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).lineLimit(1)
                    Text("Playing in NotchBrowse").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Waveform().frame(width: 20, height: 12)
                SmallIcon("pause.fill") {
                    t.web.pauseAllMediaPlayback { t.playing = false; model.objectWillChange.send() }
                }
                SmallIcon("arrow.down.left.and.arrow.up.right") { Browser.shared.show(t) }
            }

        case .nearby:
            let peers = Nearby.shared.peers
            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 1) {
                Text("Wi‑Fi group chat · \(peers.count + 1) here")
                Text(peers.map(\.name).joined(separator: ", "))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer()
            SmallIcon("arrow.right") { model.open(.nearby) }

        case .claude(let id):
            if let s = ClaudeHub.shared.sessions.first(where: { $0.id == id }) {
                ClaudeCard(s: s, model: model)
            }

        case .activity:
            if let a = model.activity {
                if let img = a.image {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .onDrag {
                            guard let f = a.file else { return NSItemProvider() }
                            return NSItemProvider(contentsOf: f) ?? NSItemProvider()
                        }
                } else {
                    Image(systemName: a.icon).foregroundStyle(a.color).frame(width: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.title).lineLimit(1)
                    let sub = a.style == .banner ? (a.body.isEmpty ? a.detail : a.body) : a.detail
                    if !sub.isEmpty {
                        Text(sub).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer()
                if let p = a.progress {
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(a.color).frame(width: 70 * max(0, min(1, p)))
                    }
                    .frame(width: 70, height: 5)
                }
                ForEach(Array(a.buttons.enumerated()), id: \.offset) { _, b in
                    Button {
                        b.action()
                        model.dismiss(key: a.key)
                    } label: {
                        Image(systemName: b.icon).font(.system(size: 11, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(b.color))
                    }
                    .buttonStyle(.plain)
                }
                if let tap = a.tap {
                    SmallIcon("arrow.up.right") {
                        tap()
                        model.dismiss(key: a.key)
                    }
                }
            }
        }
    }
}

struct SmallIcon: View {
    let icon: String
    let action: () -> Void
    init(_ icon: String, action: @escaping () -> Void) {
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}

/// Starts tucked behind the notch, then drops into place. Each card waits a little
/// longer than the one above it, so they fall out one by one.
struct DropIn<Content: View>: View {
    let index: Int
    @ViewBuilder let content: () -> Content
    @StateObject private var landed = Flag()

    var body: some View {
        let calm = Prefs.shared.reduceMotion
        let hidden = -CGFloat(index + 1) * (LiveCardSize.height + LiveCardSize.gap) - 8
        content()
            .offset(y: landed.on || calm ? 0 : hidden)
            .scaleEffect(landed.on || calm ? 1 : 0.85, anchor: .top)
            .opacity(landed.on ? 1 : 0)
            .onAppear {
                withAnimation(calm ? .easeOut(duration: 0.2)
                                   : .spring(response: 0.45, dampingFraction: 0.68)
                                        .delay(0.12 + Double(index) * 0.09)) {
                    landed.on = true
                }
            }
    }
}
