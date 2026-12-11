import SwiftUI
import CoreAudio
import AVFoundation
import Speech

// Live captions: subtitles for whatever your Mac is playing (videos, calls, podcasts), shown in
// the notch. Sound is picked up with a Core Audio tap (like per-app volume) and turned into text
// by Apple's on-device speech recognition. Nothing is recorded, saved or sent anywhere.

final class Captions {
    static let shared = Captions()
    weak var model: NotchModel?

    private(set) var on = false
    private var tapID = AudioObjectID(0)
    private var aggID = AudioObjectID(0)
    private var ioProc: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private let queue = DispatchQueue(label: "notch.captions", qos: .userInitiated)

    private var recognizer: SFSpeechRecognizer?
    private let reqLock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    /// Read on the audio queue too, so it's behind a lock.
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { reqLock.lock(); defer { reqLock.unlock() }; return _request }
        set { reqLock.lock(); _request = newValue; reqLock.unlock() }
    }
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var taskStarted = Date()
    private var committed = ""          // finished sentences from earlier recognition rounds
    private var current = ""
    private var hide: DispatchWorkItem?
    private var lastTextAt = Date.distantPast

    var test: ((String) -> Void)?       // self-test hook

    func toggle() { on ? stop() : start() }

    func start() {
        guard !on else { return }
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.announce(icon: "captions.bubble", color: .orange, title: "Captions need permission",
                                  detail: "Speech Recognition")
                    openPrivacy("Privacy_SpeechRecognition")
                    return
                }
                self.begin()
            }
        }
    }

    private func begin() {
        let r = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let r, r.supportsOnDeviceRecognition else {
            announce(icon: "captions.bubble", color: .orange, title: "Captions unavailable",
                     detail: "Language not supported")
            return
        }
        recognizer = r
        guard startTap() else {
            announce(icon: "captions.bubble", color: .orange, title: "Captions need permission",
                     detail: "Audio recording")
            openPrivacy("Privacy_AudioCapture")
            return
        }
        on = true
        committed = ""
        current = ""
        newRound()
        model?.captionsOn = true
        announce(icon: "captions.bubble.fill", color: .yellow, title: "Live captions on", detail: "On this Mac")
    }

    func stop() {
        guard on else { return }
        on = false
        generation += 1
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        stopTap()
        hide?.cancel()
        if let m = model {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { m.captionVisible = false }
            CaptionText.shared.text = ""
            m.captionsOn = false
        }
        announce(icon: "captions.bubble", color: .white, title: "Live captions off", detail: "")
    }

    private func announce(icon: String, color: Color, title: String, detail: String) {
        model?.show(LiveActivity(key: "captions", icon: icon, color: color, title: title, detail: detail, duration: 1.8))
    }

    // MARK: Speech

    /// Speech recognition works in rounds. Each round runs until it finishes a sentence (or
    /// for about a minute), then a fresh one starts, carrying the last words over on screen.
    private func newRound() {
        guard on, let r = recognizer else { return }
        generation += 1
        let gen = generation
        task?.cancel()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.taskHint = .dictation
        request = req
        taskStarted = Date()
        task = r.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.on, gen == self.generation else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if text != self.current { self.current = text; self.show() }
                    if result.isFinal { self.finishRound() }
                } else if error != nil {
                    self.finishRound()
                }
            }
        }
    }

    private func finishRound() {
        if !current.isEmpty { committed = Self.tail(committed + " " + current, 200) }
        current = ""
        // A quiet gap before the next round would lose words, so start it straight away.
        DispatchQueue.main.async { self.newRound() }
    }

    private func show() {
        guard let m = model else { return }
        let text = Self.tail((committed + " " + current).trimmingCharacters(in: .whitespaces), 120)
        lastTextAt = Date()
        test?(text)
        // Only the caption strip redraws for new words; the notch itself only when it shows or hides.
        CaptionText.shared.text = text
        if !m.captionVisible {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { m.captionVisible = true }
        }
        // Long rounds get slow; roll over to a fresh one after a minute.
        if Date().timeIntervalSince(taskStarted) > 55 { request?.endAudio() }
        // When things go quiet, the captions tuck away again.
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let m = self.model else { return }
            self.committed = ""
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { m.captionVisible = false }
            CaptionText.shared.text = ""
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// The last `n` characters, cut at a word.
    static func tail(_ s: String, _ n: Int) -> String {
        guard s.count > n else { return s }
        let cut = String(s.suffix(n))
        if let sp = cut.firstIndex(of: " ") { return String(cut[cut.index(after: sp)...]) }
        return cut
    }

    // MARK: Hearing the Mac

    private func startTap() -> Bool {
        // Everything the Mac plays, except Notch itself (its per-app volume would be heard twice).
        var own = AudioObjectID(0)
        var pid = getpid()
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &own)
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: own != 0 ? [own] : [])
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted
        desc.isPrivate = true
        desc.name = "Notch Captions"
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr, tapID != 0 else { tapID = 0; return false }

        var asbd = AudioStreamBasicDescription()
        var fsize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var fa = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tapID, &fa, 0, nil, &fsize, &asbd) == noErr,
              let tapFormat = AVAudioFormat(streamDescription: &asbd) else { stopTap(); return false }
        format = tapFormat

        let outUID = Self.defaultOutputUID() ?? ""
        var agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch Captions",
            kAudioAggregateDeviceUIDKey: "notch-captions-" + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        if !outUID.isEmpty {
            agg[kAudioAggregateDeviceMainSubDeviceKey] = outUID
            agg[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outUID]]
        }
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { stopTap(); return false }

        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggID, queue) { [weak self] _, input, _, _, _ in
            self?.hear(input)
        }
        guard status == noErr, AudioDeviceStart(aggID, ioProc) == noErr else { stopTap(); return false }
        return true
    }

    /// Runs on the audio queue: copies the sound and hands it to speech recognition.
    private func hear(_ input: UnsafePointer<AudioBufferList>) {
        guard let fmt = format, let req = request else { return }
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = list.first, first.mDataByteSize > 0 else { return }
        let bytesPerFrame = max(1, Int(fmt.streamDescription.pointee.mBytesPerFrame))
        let frames = AVAudioFrameCount(Int(first.mDataByteSize) / bytesPerFrame)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else { return }
        buf.frameLength = frames
        let out = UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)
        for i in 0..<min(out.count, list.count) {
            guard let src = list[i].mData, let dst = out[i].mData else { continue }
            memcpy(dst, src, Int(min(list[i].mDataByteSize, out[i].mDataByteSize)))
        }
        req.append(buf)
    }

    private func stopTap() {
        if let p = ioProc {
            AudioDeviceStop(aggID, p)
            AudioDeviceDestroyIOProcID(aggID, p)
            ioProc = nil
        }
        if aggID != 0 { AudioHardwareDestroyAggregateDevice(aggID); aggID = 0 }
        if tapID != 0 { AudioHardwareDestroyProcessTap(tapID); tapID = 0 }
        format = nil
    }

    private static func defaultOutputUID() -> String? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        var usize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var ua = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &ua, 0, nil, &usize, &uid) == noErr, let u = uid else { return nil }
        return u.takeRetainedValue() as String
    }
}

/// The words being captioned right now. Separate from the notch's model, so new words only
/// redraw the caption strip.
final class CaptionText: ObservableObject {
    static let shared = CaptionText()
    @Published var text = ""
}

/// The caption line under the collapsed notch.
struct CaptionStrip: View {
    @ObservedObject var words: CaptionText

    var body: some View {
        let text = words.text
        return Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(2)
            .lineSpacing(1)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.horizontal, 18)
            .padding(.bottom, 9)
            .animation(.easeOut(duration: 0.12), value: text)
    }
}
