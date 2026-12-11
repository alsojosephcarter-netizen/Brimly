import SwiftUI
import CoreAudio
import AVFoundation

// Call mute: one tap mutes the microphone for every app at once (Zoom, FaceTime, Discord…),
// by muting the Mac's input device itself. A red mic stays in the notch while you're muted.
//
// It follows you if you switch microphones, and it never leaves your mic muted by accident:
// quitting Notch unmutes it, and if Notch ever quits unexpectedly it unmutes on the next launch.

final class MicMute {
    static let shared = MicMute()
    weak var model: NotchModel?

    private(set) var muted = false
    private var device = AudioDeviceID(0)
    private var savedVolume: Float32?          // for mics with no mute switch: we turn the volume to 0
    private var watch: Timer?
    private let d = UserDefaults.standard

    private init() {
        // Notch quit while muted last time (crash, force quit): put the mic back.
        if d.bool(forKey: "mute.active") {
            let dev = AudioDeviceID(d.integer(forKey: "mute.device"))
            let vol = d.object(forKey: "mute.volume") as? Float
            if dev != 0 { Self.release(dev, volume: vol) }
            clearSaved()
        }
        var addr = Self.address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.inputChanged()
        }
    }

    func toggle() { set(!muted) }

    func set(_ on: Bool) {
        guard on != muted else { return }
        if on {
            let dev = Self.defaultInput()
            guard dev != 0, let vol = Self.hold(dev) else {
                model?.show(LiveActivity(key: "micmute", icon: "mic.slash.fill", color: .red,
                                         title: "Can't mute", detail: "This mic has no mute", duration: 2))
                return
            }
            device = dev
            savedVolume = vol
            muted = true
            d.set(true, forKey: "mute.active")
            d.set(Int(dev), forKey: "mute.device")
            if let vol { d.set(vol, forKey: "mute.volume") }
            startWatch()
        } else {
            Self.release(device, volume: savedVolume)
            muted = false
            device = 0
            savedVolume = nil
            clearSaved()
            watch?.invalidate(); watch = nil
        }
        publish(announce: true)
    }

    /// Put the mic back before Notch quits.
    func restoreOnQuit() { if muted { set(false) } }

    // MARK: Following the mic

    /// You picked another microphone while muted: unmute the old one, mute the new one.
    private func inputChanged() {
        guard muted else { return }
        let new = Self.defaultInput()
        guard new != device, new != 0 else { return }
        Self.release(device, volume: savedVolume)
        if let vol = Self.hold(new) {
            device = new
            savedVolume = vol
            d.set(Int(new), forKey: "mute.device")
            if let vol { d.set(vol, forKey: "mute.volume") } else { d.removeObject(forKey: "mute.volume") }
        } else {
            muted = false
            clearSaved()
            publish(announce: true)
        }
    }

    /// If you unmute from somewhere else (System Settings, a keyboard key), go along with it.
    private func startWatch() {
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.muted else { return }
            if !Self.isHeld(self.device, usingVolume: self.savedVolume != nil) {
                self.muted = false
                self.savedVolume = nil
                self.clearSaved()
                self.watch?.invalidate(); self.watch = nil
                self.publish(announce: false)
            }
        }
    }

    private func clearSaved() {
        ["mute.active", "mute.device", "mute.volume"].forEach { d.removeObject(forKey: $0) }
    }

    private func publish(announce: Bool) {
        guard let m = model else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { m.micMuted = muted }
        guard announce else { return }
        m.show(LiveActivity(key: "micmute", icon: muted ? "mic.slash.fill" : "mic.fill",
                            color: muted ? .red : .green,
                            title: muted ? "Microphone muted" : "Microphone on",
                            detail: muted ? "Every app" : "", duration: 1.8))
    }

    // MARK: Core Audio

    private static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultInput() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    private static func settable(_ dev: AudioDeviceID, _ sel: AudioObjectPropertySelector) -> Bool {
        var a = address(sel, kAudioDevicePropertyScopeInput)
        var ok: DarwinBoolean = false
        return AudioObjectHasProperty(dev, &a) && AudioObjectIsPropertySettable(dev, &a, &ok) == noErr && ok.boolValue
    }

    /// Mutes the device. Returns nil if it used the mute switch, the old volume if it had to turn
    /// the volume down instead, or nothing at all (outer nil) if it couldn't do either.
    private static func hold(_ dev: AudioDeviceID) -> Float32?? {
        if settable(dev, kAudioDevicePropertyMute) {
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
            var one: UInt32 = 1
            if AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &one) == noErr { return .some(nil) }
        }
        if settable(dev, kAudioDevicePropertyVolumeScalar) {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)
            var old: Float32 = 1
            var size = UInt32(4)
            AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &old)
            var zero: Float32 = 0
            if AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &zero) == noErr { return .some(old) }
        }
        return nil
    }

    private static func release(_ dev: AudioDeviceID, volume: Float32?) {
        if let v = volume {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)
            var x = v
            AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &x)
        } else {
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
            var zero: UInt32 = 0
            AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &zero)
        }
    }

    private static func isHeld(_ dev: AudioDeviceID, usingVolume: Bool) -> Bool {
        var size = UInt32(4)
        if usingVolume {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)
            var v: Float32 = 1
            guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr else { return false }
            return v < 0.01
        }
        var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
        var m: UInt32 = 0
        guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &m) == noErr else { return false }
        return m == 1
    }

    // MARK: Self-test (NOTCH_MUTE_TEST=1)

    /// Listens to the mic, then mutes it and checks that what apps hear goes silent.
    func selfTest() {
        let engine = AVAudioEngine()
        var peak: Float = 0
        let lock = NSLock()
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { b, _ in
            guard let p = b.floatChannelData?[0] else { return }
            var m: Float = 0
            for i in 0..<Int(b.frameLength) { m = max(m, abs(p[i])) }
            lock.lock(); peak = max(peak, m); lock.unlock()
        }
        func read() -> Float { lock.lock(); defer { lock.unlock() }; let v = peak; peak = 0; return v }
        do { try engine.start() } catch { NSLog("MUTE TEST couldn't listen: %@", "\(error)"); return }
        NSLog("MUTE TEST mic auth=%d", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            NSLog("MUTE TEST unmuted peak=%.5f", Double(read()))
            self.set(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                _ = read()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    NSLog("MUTE TEST muted peak=%.5f held=%d modelMuted=%d", Double(read()),
                          Self.isHeld(self.device, usingVolume: self.savedVolume != nil) ? 1 : 0,
                          (self.model?.micMuted ?? false) ? 1 : 0)
                    self.set(false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        NSLog("MUTE TEST unmuted again peak=%.5f", Double(read()))
                        engine.stop()
                    }
                }
            }
        }
    }
}
