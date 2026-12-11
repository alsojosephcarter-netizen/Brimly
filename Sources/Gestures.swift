import SwiftUI
import AVFoundation
import Vision

// Hand gestures (turn on in Settings). Uses the camera and Apple's on-device hand tracking;
// nothing leaves the Mac.
//   ✋ Hold an open palm still for a moment → play / pause
//   👉 Swipe your hand right → next song
//   👈 Swipe your hand left → previous song

enum HandGesture { case playPause, next, previous }

final class GestureEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = GestureEngine()
    weak var model: NotchModel?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "notch.gestures")
    private var configured = false
    private var suspended = false          // Mirror is using the camera
    private(set) var running = false

    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()
    private var lastFrame: CFTimeInterval = 0
    private var trail: [(t: CFTimeInterval, x: CGFloat)] = []
    private var palmSince: CFTimeInterval? = nil
    private var coolUntil: CFTimeInterval = 0

    /// Match the camera to the setting (and to whether Mirror is open).
    func sync() {
        let want = Prefs.shared.handGestures && !suspended
        if want && !running { start() }
        if !want && running { stop() }
    }

    func suspend(_ s: Bool) {
        suspended = s
        sync()
    }

    private func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { if ok { self.sync() } } }
            return
        default: return
        }
        running = true
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .vga640x480
                if let dev = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: dev), self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                let out = AVCaptureVideoDataOutput()
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(out) { self.session.addOutput(out) }
                // Mirror the picture so "right" means your right.
                if let c = out.connection(with: .video), c.isVideoMirroringSupported {
                    c.automaticallyAdjustsVideoMirroring = false
                    c.isVideoMirrored = true
                }
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func stop() {
        running = false
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.trail.removeAll()
            self.palmSince = nil
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrame > 0.08 else { return }     // ~12 checks a second is plenty
        lastFrame = now

        let handler = VNImageRequestHandler(cmSampleBuffer: buffer, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let hand = request.results?.first,
              let pts = try? hand.recognizedPoints(.all),
              let wrist = pts[.wrist], wrist.confidence > 0.3
        else {
            trail.removeAll()
            palmSince = nil
            return
        }

        trail.append((now, wrist.location.x))
        trail.removeAll { now - $0.t > 0.6 }
        guard now > coolUntil else { return }

        // Swipe: the wrist travels far sideways in a short time.
        if let first = trail.first, now - first.t > 0.12 {
            let dx = wrist.location.x - first.x
            if abs(dx) > 0.28 {
                fire(dx > 0 ? .next : .previous, at: now)
                return
            }
        }

        // Open palm held still.
        func dist(_ a: VNRecognizedPoint, _ b: VNRecognizedPoint) -> CGFloat {
            hypot(a.location.x - b.location.x, a.location.y - b.location.y)
        }
        let fingers: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] =
            [(.indexTip, .indexPIP), (.middleTip, .middlePIP), (.ringTip, .ringPIP), (.littleTip, .littlePIP)]
        let open = fingers.allSatisfy { tip, pip in
            guard let t = pts[tip], let p = pts[pip], t.confidence > 0.3, p.confidence > 0.3 else { return false }
            return dist(t, wrist) > dist(p, wrist) * 1.15
        }
        let xs = trail.map(\.x)
        let still = (xs.max() ?? 0) - (xs.min() ?? 0) < 0.05
        if open && still {
            if palmSince == nil { palmSince = now }
            if let s = palmSince, now - s > 0.7 { fire(.playPause, at: now) }
        } else {
            palmSince = nil
        }
    }

    private func fire(_ g: HandGesture, at now: CFTimeInterval) {
        coolUntil = now + 1.2
        trail.removeAll()
        palmSince = nil
        DispatchQueue.main.async { self.model?.handleGesture(g) }
    }
}

extension NotchModel {
    func handleGesture(_ g: HandGesture) {
        guard player != nil else {
            show(LiveActivity(key: "gesture", icon: "hand.raised.fill", color: .yellow,
                              title: "No music playing", detail: "✋", duration: 1.6))
            return
        }
        let (cmd, title, icon): (String, String, String) = {
            switch g {
            case .playPause: return ("playpause", isPlaying ? "Paused" : "Playing", isPlaying ? "pause.fill" : "play.fill")
            case .next: return ("next track", "Next song", "forward.fill")
            case .previous: return ("previous track", "Previous song", "backward.fill")
            }
        }()
        control(cmd)
        show(LiveActivity(key: "gesture", icon: icon, color: .yellow, title: title,
                          detail: g == .playPause ? "✋" : (g == .next ? "👉" : "👈"), duration: 1.6))
    }
}
