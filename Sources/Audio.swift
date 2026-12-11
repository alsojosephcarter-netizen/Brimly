import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox

// Per-app audio: volume, mute, which speaker, and EQ for each app.
//
// How it works (macOS 14.2+ "process taps"): for an app you've changed, Notch taps that app's
// audio, mutes the original, and plays the tapped sound itself through the speaker you picked,
// with your volume and EQ applied. Apps left at their defaults are not touched at all.
// macOS asks for "System Audio Recording" permission the first time.

// MARK: - Core Audio helpers

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ fallback: T) -> T {
        var a = addr(sel, scope)
        var v = fallback
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : fallback
    }

    @discardableResult
    static func set<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: T) -> OSStatus {
        var a = addr(sel, scope)
        var v = value
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var a = addr(sel)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &out)
        return out
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = addr(sel)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &s) == noErr, let s else { return nil }
        return s.takeRetainedValue() as String
    }

    static func hasOutput(_ dev: AudioDeviceID) -> Bool {
        var a = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size) == noErr && size > 0
    }
}

// MARK: - Models

struct OutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    var icon: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            let n = name.lowercased()
            if n.contains("airpods") { return "airpods" }
            return n.contains("speaker") || n.contains("boom") || n.contains("jbl") || n.contains("sonos")
                ? "hifispeaker.fill" : "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        default: return "speaker.wave.2.fill"
        }
    }
}

struct AppAudio: Codable, Equatable {
    var volume: Float = 1        // 0…1.5 (above 1 = boost)
    var muted = false
    var deviceUID: String? = nil // nil = follow the Mac's output
    var bass: Float = 0          // dB, -12…12
    var mid: Float = 0
    var treble: Float = 0

    var isDefault: Bool { volume == 1 && !muted && deviceUID == nil && bass == 0 && mid == 0 && treble == 0 }
}

struct AudioApp: Identifiable {
    let id: String               // bundle id of the app
    let name: String
    let icon: NSImage?
    var processes: [AudioObjectID]
    var playing: Bool
}

enum EQPreset: String, CaseIterable {
    case flat = "Flat", bass = "Bass Boost", treble = "Treble Boost", vocal = "Vocal", loud = "Loudness"
    var values: (Float, Float, Float) {
        switch self {
        case .flat: return (0, 0, 0)
        case .bass: return (8, 0, -1)
        case .treble: return (-1, 0, 7)
        case .vocal: return (-3, 5, 1)
        case .loud: return (6, -2, 5)
        }
    }
}

// MARK: - DSP (runs on the audio thread; no allocation, no locks)

final class DSP {
    // params[0] = gain, params[1..<16] = 3 biquads × (b0 b1 b2 a1 a2)
    let params = UnsafeMutablePointer<Float>.allocate(capacity: 16)
    // state: 2 channels × 3 filters × (z1 z2)
    let state = UnsafeMutablePointer<Float>.allocate(capacity: 12)
    var sampleRate: Double = 48000

    init() {
        params.initialize(repeating: 0, count: 16)
        state.initialize(repeating: 0, count: 12)
        params[0] = 1
        for f in 0..<3 { params[1 + f * 5] = 1 }   // pass-through
    }

    deinit {
        params.deallocate()
        state.deallocate()
    }

    func apply(_ s: AppAudio) {
        params[0] = s.muted ? 0 : s.volume
        let fs = sampleRate
        let coeffs = [Self.shelf(low: true, f0: 120, gain: Double(s.bass), fs: fs),
                      Self.peak(f0: 1200, q: 0.9, gain: Double(s.mid), fs: fs),
                      Self.shelf(low: false, f0: 7000, gain: Double(s.treble), fs: fs)]
        for (i, c) in coeffs.enumerated() {
            for j in 0..<5 { params[1 + i * 5 + j] = Float(c[j]) }
        }
    }

    // RBJ audio EQ cookbook
    static func shelf(low: Bool, f0: Double, gain: Double, fs: Double) -> [Double] {
        if gain == 0 { return [1, 0, 0, 0, 0] }
        let A = pow(10, gain / 40), w = 2 * Double.pi * f0 / fs, c = cos(w)
        let alpha = sin(w) / 2 * sqrt(2.0), k = 2 * sqrt(A) * alpha
        var b0, b1, b2, a0, a1, a2: Double
        if low {
            b0 = A * ((A + 1) - (A - 1) * c + k); b1 = 2 * A * ((A - 1) - (A + 1) * c); b2 = A * ((A + 1) - (A - 1) * c - k)
            a0 = (A + 1) + (A - 1) * c + k; a1 = -2 * ((A - 1) + (A + 1) * c); a2 = (A + 1) + (A - 1) * c - k
        } else {
            b0 = A * ((A + 1) + (A - 1) * c + k); b1 = -2 * A * ((A - 1) + (A + 1) * c); b2 = A * ((A + 1) + (A - 1) * c - k)
            a0 = (A + 1) - (A - 1) * c + k; a1 = 2 * ((A - 1) - (A + 1) * c); a2 = (A + 1) - (A - 1) * c - k
        }
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    static func peak(f0: Double, q: Double, gain: Double, fs: Double) -> [Double] {
        if gain == 0 { return [1, 0, 0, 0, 0] }
        let A = pow(10, gain / 40), w = 2 * Double.pi * f0 / fs, alpha = sin(w) / (2 * q), c = cos(w)
        let a0 = 1 + alpha / A
        return [(1 + alpha * A) / a0, -2 * c / a0, (1 - alpha * A) / a0, -2 * c / a0, (1 - alpha / A) / a0]
    }

    @inline(__always) private func filter(_ x: Float, ch: Int) -> Float {
        var y = x
        for f in 0..<3 {
            let p = 1 + f * 5, s = (ch * 3 + f) * 2
            let out = params[p] * y + state[s]
            state[s] = params[p + 1] * y - params[p + 3] * out + state[s + 1]
            state[s + 1] = params[p + 2] * y - params[p + 4] * out
            y = out
        }
        return y
    }

    func process(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        guard let first = ins.first, let inData = first.mData, first.mDataByteSize > 0 else {
            for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        let interleaved = ins.count == 1
        let inChannels = interleaved ? max(1, Int(first.mNumberChannels)) : ins.count
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / (interleaved ? inChannels : 1)
        let inPtr = inData.assumingMemoryBound(to: Float.self)
        let secondPtr = (!interleaved && ins.count > 1) ? ins[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let gain = params[0]

        func sample(_ ch: Int, _ f: Int) -> Float {
            if interleaved { return inPtr[f * inChannels + min(ch, inChannels - 1)] }
            return ch == 0 ? inPtr[f] : (secondPtr?[f] ?? inPtr[f])
        }

        // Clear outputs first
        for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }

        for f in 0..<frames {
            var l = filter(sample(0, f), ch: 0) * gain
            var r = filter(sample(1, f), ch: 1) * gain
            // soft limit so boosts don't crackle
            if abs(l) > 0.95 { l = tanh(l) }
            if abs(r) > 0.95 { r = tanh(r) }
            var g = 0
            for b in outs {
                guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let ch = max(1, Int(b.mNumberChannels))
                let outFrames = Int(b.mDataByteSize) / MemoryLayout<Float>.size / ch
                if f < outFrames {
                    for c in 0..<ch { d[f * ch + c] = (g + c) % 2 == 0 ? l : r }
                }
                g += ch
            }
        }
    }
}

// MARK: - One tapped app

final class AppRoute {
    let processes: [AudioObjectID]
    let deviceUID: String
    let dsp = DSP()
    private var tapID = AudioObjectID(0)
    private var aggID = AudioObjectID(0)
    private var ioProc: AudioDeviceIOProcID?
    private static let queue = DispatchQueue(label: "notch.audio", qos: .userInteractive)

    init?(processes: [AudioObjectID], deviceUID: String, settings: AppAudio) {
        self.processes = processes
        self.deviceUID = deviceUID

        let desc = CATapDescription(stereoMixdownOfProcesses: processes)
        desc.uuid = UUID()
        desc.muteBehavior = .mutedWhenTapped
        desc.isPrivate = true
        desc.name = "Brimly"
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr else { return nil }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Brimly Audio",
            kAudioAggregateDeviceUIDKey: "notch-" + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else {
            AudioHardwareDestroyProcessTap(tapID)
            return nil
        }

        dsp.sampleRate = CA.get(aggID, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(48000))
        dsp.apply(settings)
        let dsp = self.dsp
        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggID, Self.queue) { _, input, _, output, _ in
            dsp.process(input, output)
        }
        guard status == noErr, AudioDeviceStart(aggID, ioProc) == noErr else {
            stop()
            return nil
        }
    }

    func stop() {
        if let p = ioProc {
            AudioDeviceStop(aggID, p)
            AudioDeviceDestroyIOProcID(aggID, p)
            ioProc = nil
        }
        if aggID != 0 { AudioHardwareDestroyAggregateDevice(aggID); aggID = 0 }
        if tapID != 0 { AudioHardwareDestroyProcessTap(tapID); tapID = 0 }
    }

    deinit { stop() }
}

// MARK: - Manager

final class AudioManager: ObservableObject {
    static let shared = AudioManager()

    @Published var devices: [OutputDevice] = []
    @Published var defaultOutput = AudioDeviceID(0)
    @Published var masterVolume: Float = 0.5
    @Published var apps: [AudioApp] = []
    @Published var settings: [String: AppAudio] = [:]
    @Published var expandedEQ: String? = nil
    @Published var failed: Set<String> = []

    private var routes: [String: AppRoute] = [:]
    private var lastPlaying: [String: Date] = [:]
    private var timer: Timer?
    private var fastUntil = Date.distantPast

    init() {
        if let data = UserDefaults.standard.data(forKey: "appAudio"),
           let s = try? JSONDecoder().decode([String: AppAudio].self, from: data) {
            settings = s
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        refresh()
    }

    /// Called when the Volume page opens: update every second for a while.
    func wake() {
        fastUntil = Date().addingTimeInterval(120)
        refresh()
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        let busy = Date() < fastUntil
        // In the background, only keep tapped apps up to date (every 3 s), and only if any are set.
        if busy || (tickCount % 3 == 0 && settings.values.contains { !$0.isDefault }) { refresh() }
    }

    func refresh() {
        // Devices
        devices = CA.ids(CA.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard CA.hasOutput(id), let uid = CA.string(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix("notch-") else { return nil }
            let name = CA.string(id, kAudioObjectPropertyName) ?? "Output"
            let t: UInt32 = CA.get(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
            if t == kAudioDeviceTransportTypeAggregate || t == kAudioDeviceTransportTypeVirtual { return nil }
            return OutputDevice(id: id, uid: uid, name: name, transport: t)
        }
        defaultOutput = CA.get(CA.system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, AudioDeviceID(0))
        masterVolume = CA.get(defaultOutput, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                              kAudioDevicePropertyScopeOutput, masterVolume)

        // Apps: group helper processes under their main app.
        var byApp: [String: AudioApp] = [:]
        let now = Date()
        for p in CA.ids(CA.system, kAudioHardwarePropertyProcessObjectList) {
            let pid: pid_t = CA.get(p, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, pid_t(0))
            guard pid != getpid(), let info = Self.owningApp(pid: pid,
                                                             bundleID: CA.string(p, kAudioProcessPropertyBundleID))
            else { continue }
            let playing: UInt32 = CA.get(p, kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, UInt32(0))
            var app = byApp[info.id] ?? AudioApp(id: info.id, name: info.name, icon: info.icon, processes: [], playing: false)
            app.processes.append(p)
            app.playing = app.playing || playing != 0
            byApp[info.id] = app
        }
        for (id, app) in byApp where app.playing { lastPlaying[id] = now }
        // Show apps playing now or in the last minute, plus any you've changed.
        apps = byApp.values.filter { a in
            a.playing || (lastPlaying[a.id].map { now.timeIntervalSince($0) < 60 } ?? false)
                || !(settings[a.id]?.isDefault ?? true)
        }
        .sorted { ($0.playing ? 0 : 1, $0.name) < ($1.playing ? 0 : 1, $1.name) }

        reconcileAll(byApp)
    }

    /// Works out the real app for an audio process (e.g. Chrome's helper → Chrome).
    static func owningApp(pid: pid_t, bundleID: String?) -> (id: String, name: String, icon: NSImage?)? {
        if bundleID == "com.apple.WebKit.GPU" || bundleID == "com.apple.WebKit.WebContent" {
            if let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first {
                return ("com.apple.Safari", "Safari", safari.icon)
            }
        }
        guard let running = NSRunningApplication(processIdentifier: pid) else { return nil }
        var url = running.bundleURL
        // Walk up to the outermost .app (helpers live inside their parent app)
        if let path = url?.path, let range = path.range(of: ".app/") {
            url = URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
        }
        guard let u = url, u.pathExtension == "app", let b = Bundle(url: u), let id = b.bundleIdentifier
        else { return nil }
        if id.hasPrefix("com.apple.") && u.path.hasPrefix("/System/Library/") && running.activationPolicy != .regular {
            return nil   // background system services
        }
        return (id, NotchModel.appName(u), NSWorkspace.shared.icon(forFile: u.path))
    }

    // MARK: Changes

    func setting(_ id: String) -> AppAudio { settings[id] ?? AppAudio() }

    func update(_ id: String, _ change: (inout AppAudio) -> Void) {
        var s = setting(id)
        change(&s)
        settings[id] = s.isDefault ? nil : s
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "appAudio") }
        if let r = routes[id] { r.dsp.apply(s) }       // live tweak, no rebuild
        refresh()
    }

    func reset(_ id: String) { update(id) { $0 = AppAudio() } }

    func setMaster(_ v: Float) {
        masterVolume = v
        CA.set(defaultOutput, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, v)
    }

    func setDefaultOutput(_ d: OutputDevice) {
        CA.set(CA.system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, d.id)
        refresh()
    }

    private func reconcileAll(_ byApp: [String: AudioApp]) {
        let defaultUID = CA.string(defaultOutput, kAudioDevicePropertyDeviceUID) ?? ""
        for (id, route) in routes where byApp[id] == nil || setting(id).isDefault {
            route.stop()
            routes[id] = nil
        }
        for (id, app) in byApp {
            let s = setting(id)
            guard !s.isDefault else { continue }
            let want = s.deviceUID.flatMap { uid in devices.contains { $0.uid == uid } ? uid : nil } ?? defaultUID
            let procs = app.processes.sorted()
            if let r = routes[id], r.deviceUID == want, r.processes == procs { continue }
            routes[id]?.stop()
            routes[id] = nil
            if let r = AppRoute(processes: procs, deviceUID: want, settings: s) {
                routes[id] = r
                failed.remove(id)
            } else {
                failed.insert(id)
            }
        }
    }
}

// MARK: - Volume page

struct VolumePage: View {
    @ObservedObject var audio = AudioManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Mac output + master volume
            HStack(spacing: 8) {
                Menu {
                    ForEach(audio.devices) { d in
                        Button { audio.setDefaultOutput(d) } label: {
                            Label(d.name, systemImage: d.id == audio.defaultOutput ? "checkmark" : d.icon)
                        }
                    }
                } label: {
                    let cur = audio.devices.first { $0.id == audio.defaultOutput }
                    Label(cur?.name ?? "Output", systemImage: cur?.icon ?? "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Slider(value: Binding(get: { Double(audio.masterVolume) }, set: { audio.setMaster(Float($0)) }), in: 0...1)
                    .controlSize(.mini).tint(.white)
                Text("\(Int(audio.masterVolume * 100))%").font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6)).frame(width: 32, alignment: .trailing)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))

            if audio.apps.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "speaker.slash").font(.system(size: 18)).foregroundStyle(.white.opacity(0.4))
                    Text("No apps are playing sound").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: TB.on ? [GridItem(.adaptive(minimum: 380), spacing: 14, alignment: .top)]
                                             : [GridItem(.flexible())], spacing: 6) {
                        ForEach(Array(audio.apps.enumerated()), id: \.element.id) { i, app in
                            AppAudioRow(app: app, audio: audio).popIn(i)
                        }
                    }
                }
            }
        }
        .onAppear { audio.wake() }
    }
}

struct AppAudioRow: View {
    let app: AudioApp
    @ObservedObject var audio: AudioManager

    var body: some View {
        let s = audio.setting(app.id)
        let showEQ = audio.expandedEQ == app.id
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                    if app.playing { Circle().fill(.green).frame(width: 5, height: 5) }
                }
                Text(app.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(width: 70, alignment: .leading)

                Button { audio.update(app.id) { $0.muted.toggle() } } label: {
                    Image(systemName: s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10)).foregroundStyle(s.muted ? .red : .white.opacity(0.7)).frame(width: 16)
                }
                .buttonStyle(.plain)

                Slider(value: Binding(get: { Double(s.volume) },
                                      set: { v in audio.update(app.id) { $0.volume = Float(v) } }),
                       in: 0...1.5)
                    .controlSize(.mini).tint(s.volume > 1 ? .orange : .white)
                Text("\(Int(s.volume * 100))%").font(.system(size: 9)).monospacedDigit()
                    .rolling(Int(s.volume * 100))
                    .foregroundStyle(s.volume > 1 ? .orange : .white.opacity(0.55)).frame(width: 30, alignment: .trailing)

                // Output picker for this app
                Menu {
                    Button { audio.update(app.id) { $0.deviceUID = nil } } label: {
                        Label("Same as Mac", systemImage: s.deviceUID == nil ? "checkmark" : "macbook")
                    }
                    Divider()
                    ForEach(audio.devices) { d in
                        Button { audio.update(app.id) { $0.deviceUID = d.uid } } label: {
                            Label(d.name, systemImage: s.deviceUID == d.uid ? "checkmark" : d.icon)
                        }
                    }
                } label: {
                    Image(systemName: audio.devices.first { $0.uid == s.deviceUID }?.icon ?? "macbook")
                        .font(.system(size: 10))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Play this app through…")

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        audio.expandedEQ = showEQ ? nil : app.id
                    }
                } label: {
                    Image(systemName: "slider.vertical.3").font(.system(size: 10))
                        .foregroundStyle(s.bass != 0 || s.mid != 0 || s.treble != 0 ? .cyan : .white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("EQ")
            }

            if showEQ {
                HStack(spacing: 10) {
                    EQSlider(label: "Bass", value: s.bass) { v in audio.update(app.id) { $0.bass = v } }
                    EQSlider(label: "Mid", value: s.mid) { v in audio.update(app.id) { $0.mid = v } }
                    EQSlider(label: "Treble", value: s.treble) { v in audio.update(app.id) { $0.treble = v } }
                    Menu("Preset") {
                        ForEach(EQPreset.allCases, id: \.self) { p in
                            Button(p.rawValue) {
                                let v = p.values
                                audio.update(app.id) { $0.bass = v.0; $0.mid = v.1; $0.treble = v.2 }
                            }
                        }
                        Divider()
                        Button("Reset this app") { audio.reset(app.id) }
                    }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 10))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if audio.failed.contains(app.id) {
                Text("Couldn't take over this app's audio. Allow Brimly under Privacy › Audio Recording.")
                    .font(.system(size: 9)).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

struct EQSlider: View {
    let label: String
    let value: Float
    let set: (Float) -> Void

    var body: some View {
        VStack(spacing: 1) {
            Slider(value: Binding(get: { Double(value) }, set: { set(Float(($0 * 2).rounded() / 2)) }), in: -12...12)
                .controlSize(.mini).tint(.cyan)
            Text("\(label) \(value > 0 ? "+" : "")\(Int(value))").font(.system(size: 8)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}
