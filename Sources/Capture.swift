import SwiftUI
import AVFoundation
import AppKit
import CoreImage

// Photos and videos from the Mirror. Saved as you see them in the Mirror (flipped like a
// mirror): photos to Pictures/Notch, videos (with sound) to Movies/Notch.

extension Camera: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    /// Adds the frame output that photos and videos are both made from. Called on the camera
    /// queue while setting up. (Apple's ready-made photo and movie outputs fail on and off with
    /// this camera, so Notch writes the files itself from the live frames.)
    func addCaptureOutputs() {
        frameOutput.alwaysDiscardsLateVideoFrames = true
        frameOutput.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(frameOutput) { session.addOutput(frameOutput) }
        // Flipped like the Mirror.
        if let c = frameOutput.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    // MARK: Photo

    func takePhoto() {
        guard ready, !recording else { return }
        withAnimation(.easeOut(duration: 0.05)) { flash = 1 }
        withAnimation(.easeOut(duration: 0.45).delay(0.08)) { flash = 0 }
        NSSound(named: "Tink")?.play()
        queue.async { self.wantPhoto = true }
    }

    /// Every camera frame (and, while recording, every bit of sound) passes through here.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            recorder?.audio(sampleBuffer)
            return
        }
        frameCount += 1
        feedCover(sampleBuffer)
        if let r = recorder {
            if r.video(sampleBuffer) {
                DispatchQueue.main.async {
                    guard self.recording else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) { self.recordStart = Date() }
                }
            }
        }
        if wantPhoto, let px = CMSampleBufferGetImageBuffer(sampleBuffer) {
            wantPhoto = false
            savePhoto(px)
        }
    }

    private func savePhoto(_ px: CVPixelBuffer) {
        let url = Self.newFile(in: .picturesDirectory, prefix: "Brimly Photo", ext: "jpg")
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let jpg = CIContext().jpegRepresentation(of: CIImage(cvPixelBuffer: px), colorSpace: space,
                                                       options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92]),
              (try? jpg.write(to: url)) != nil else {
            DispatchQueue.main.async { self.failed("Couldn't save the photo") }
            return
        }
        DispatchQueue.main.async { self.saved(url, video: false) }
    }

    // MARK: Video

    func toggleRecording() { recording ? stopRecording() : startRecording() }

    func startRecording() {
        guard ready, !recording else { return }
        // Sound comes from the microphone; ask first, and record without sound if it's off.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.beginRecording() } }
        default:
            beginRecording()
        }
    }

    private func beginRecording() {
        guard ready, !recording else { return }
        recording = true          // the timer starts with the first frame written
        NSSound(named: "Pop")?.play()
        let url = Self.newFile(in: .moviesDirectory, prefix: "Brimly Video", ext: "mov")
        queue.async {
            // The microphone gets its own little session, so the camera never has to restart.
            var withSound = false
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: mic) {
                let ms = AVCaptureSession()
                let out = AVCaptureAudioDataOutput()
                ms.beginConfiguration()
                if ms.canAddInput(input) { ms.addInput(input) }
                if ms.canAddOutput(out) { ms.addOutput(out); out.setSampleBufferDelegate(self, queue: self.queue) }
                ms.commitConfiguration()
                ms.startRunning()
                self.micSession = ms
                withSound = ms.isRunning
            }
            do {
                self.recorder = try VideoRecorder(url: url, sound: withSound)
            } catch {
                self.endMic()
                DispatchQueue.main.async { self.recording = false; self.failed("Couldn't start recording") }
            }
        }
    }

    func stopRecording() {
        guard recording else { return }
        recording = false
        recordStart = nil
        NSSound(named: "Pop")?.play()
        queue.async {
            guard let r = self.recorder else { return }
            self.recorder = nil
            self.endMic()
            r.finish { ok in
                DispatchQueue.main.async {
                    if ok { self.saved(r.url, video: true) } else { self.failed("Couldn't save the video") }
                }
            }
        }
    }

    private func endMic() {
        micSession?.stopRunning()
        micSession = nil
    }

    // MARK: Saving

    static func newFile(in dir: FileManager.SearchPathDirectory, prefix: String, ext: String) -> URL {
        let base = FileManager.default.urls(for: dir, in: .userDomainMask)[0].appendingPathComponent("Brimly")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var url = base.appendingPathComponent("\(prefix) \(f.string(from: Date())).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = base.appendingPathComponent("\(prefix) \(f.string(from: Date())) \(n).\(ext)")
            n += 1
        }
        return url
    }

    private func saved(_ url: URL, video: Bool) {
        lastSaved = url
        onSaved?(url, video)
    }

    private func failed(_ text: String) {
        NSLog("Notch camera: %@", text)
        onFailed?(text)
    }
}

/// The shutter and record buttons under the Mirror.
struct CaptureBar: View {
    @ObservedObject var camera: Camera

    var body: some View {
        HStack(spacing: 0) {
            // Last photo or video: tap to see it in Finder.
            Group {
                if let u = camera.lastSaved {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: {
                        Thumb(url: u)
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Color.clear
                }
            }
            .frame(width: 34, height: 34)
            .animation(.spring(response: 0.4, dampingFraction: 0.6), value: camera.lastSaved)

            Spacer()

            // Photo
            CaptureButton(help: "Take photo") {
                ZStack {
                    Circle().strokeBorder(Color.white, lineWidth: 2.5)
                    Circle().fill(Color.white).padding(5)
                }
            } action: { camera.takePhoto() }
            .opacity(camera.recording ? 0.3 : 1)
            .disabled(camera.recording || !camera.ready)

            Spacer().frame(width: 22)

            // Video
            CaptureButton(help: camera.recording ? "Stop recording" : "Record video") {
                ZStack {
                    Circle().strokeBorder(Color.white, lineWidth: 2.5)
                    RoundedRectangle(cornerRadius: camera.recording ? 4 : 13, style: .continuous)
                        .fill(Color.red)
                        .frame(width: camera.recording ? 16 : 26, height: camera.recording ? 16 : 26)
                }
            } action: { camera.toggleRecording() }
            .disabled(!camera.ready)

            Spacer()

            // Recording time
            Group {
                if let s = camera.recordStart {
                    TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                        HStack(spacing: 4) {
                            Circle().fill(Color.red).frame(width: 6, height: 6)
                                .opacity(Int(ctx.date.timeIntervalSince(s) * 2) % 2 == 0 ? 1 : 0.3)
                            Text(StatusRow.elapsed(ctx.date.timeIntervalSince(s)))
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        }
                    }
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Color.clear
                }
            }
            .frame(width: 52, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: camera.recording)
    }
}

struct CaptureButton<Label: View>: View {
    var help: String
    @ViewBuilder let label: () -> Label
    let action: () -> Void
    @StateObject private var press = Flag()

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { press.on = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { press.on = false }
            }
            action()
        } label: {
            label().frame(width: 38, height: 38).contentShape(Circle())
                .scaleEffect(press.on ? 0.84 : 1)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A small preview of the last photo or video.
struct Thumb: View {
    let url: URL
    var body: some View {
        let img = url.pathExtension == "mov" ? NSWorkspace.shared.icon(forFile: url.path) : NSImage(contentsOf: url)
        ZStack {
            if let img {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            }
            if url.pathExtension == "mov" {
                Image(systemName: "play.fill").font(.system(size: 10, weight: .bold)).shadow(radius: 2)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.3)))
    }
}

/// Writes camera frames and microphone sound into a .mov file.
final class VideoRecorder {
    let url: URL
    private let writer: AVAssetWriter
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private let sound: Bool
    private var started = false
    private var lastVideo = CMTime.zero

    init(url: URL, sound: Bool) throws {
        self.url = url
        self.sound = sound
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    }

    /// Adds a camera frame. Returns true for the very first one (when recording really starts).
    func video(_ sb: CMSampleBuffer) -> Bool {
        let t = CMSampleBufferGetPresentationTimeStamp(sb)
        var first = false
        if !started {
            guard let fmt = CMSampleBufferGetFormatDescription(sb) else { return false }
            let dims = CMVideoFormatDescriptionGetDimensions(fmt)
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(dims.width),
                AVVideoHeightKey: Int(dims.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(dims.width) * Int(dims.height) * 5],
            ])
            v.expectsMediaDataInRealTime = true
            guard writer.canAdd(v) else { return false }
            writer.add(v)
            videoIn = v
            if sound {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1,
                    AVSampleRateKey: 44100, AVEncoderBitRateKey: 96000,
                ])
                a.expectsMediaDataInRealTime = true
                if writer.canAdd(a) { writer.add(a); audioIn = a }
            }
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: t)
            started = true
            first = true
        }
        if let v = videoIn, v.isReadyForMoreMediaData, writer.status == .writing {
            v.append(sb)
            lastVideo = t
        }
        return first
    }

    func audio(_ sb: CMSampleBuffer) {
        guard started, let a = audioIn, a.isReadyForMoreMediaData, writer.status == .writing else { return }
        a.append(sb)
    }

    func finish(_ done: @escaping (Bool) -> Void) {
        guard started, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            done(false)
            return
        }
        videoIn?.markAsFinished()
        audioIn?.markAsFinished()
        writer.endSession(atSourceTime: lastVideo)
        writer.finishWriting { [writer] in
            if writer.status != .completed { NSLog("Notch camera video: %@", "\(String(describing: writer.error))") }
            done(writer.status == .completed)
        }
    }
}
