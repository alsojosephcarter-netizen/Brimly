import SwiftUI
import AppKit

// Blip in the notch: Blip (a separate desktop-pet app) can move up into the notch and live here
// as a live activity. The two apps talk with distributed notifications, which never leave this Mac.
//
// Blip → Brimly
//   local.blip.notch.enter   {name}            Blip wants to move in (Brimly answers with .ack)
//   local.blip.notch.frame   {png, bubble?}    a picture of Blip right now (~8 per second), and what he's saying
//   local.blip.notch.leave                     Blip went back down to the desktop
// Brimly → Blip
//   local.blip.notch.ack                       "come on in"
//   local.blip.notch.comeBack                  the 🐾 button: send Blip back down
//   local.blip.notch.hello                     Brimly just started (a Blip that lives here moves back in)
//   local.blip.notch.gone                      Brimly is quitting (Blip goes back down)

final class BlipLink: ObservableObject {
    static let shared = BlipLink()

    @Published private(set) var here = false
    @Published private(set) var frame: NSImage? = nil
    @Published private(set) var name = "Blip"
    weak var model: NotchModel?

    private let dnc = DistributedNotificationCenter.default()
    private var lastBubble: String? = nil
    private var lastFrameAt = Date.distantPast
    private var watchdog: Timer?

    private enum Name {
        static let enter = Notification.Name("local.blip.notch.enter")
        static let frame = Notification.Name("local.blip.notch.frame")
        static let leave = Notification.Name("local.blip.notch.leave")
        static let ack = Notification.Name("local.blip.notch.ack")
        static let comeBack = Notification.Name("local.blip.notch.comeBack")
        static let hello = Notification.Name("local.blip.notch.hello")
        static let gone = Notification.Name("local.blip.notch.gone")
    }

    func start() {
        dnc.addObserver(forName: Name.enter, object: nil, queue: .main) { [weak self] n in
            self?.arrive(name: n.userInfo?["name"] as? String)
        }
        dnc.addObserver(forName: Name.frame, object: nil, queue: .main) { [weak self] n in
            self?.receiveFrame(n.userInfo)
        }
        dnc.addObserver(forName: Name.leave, object: nil, queue: .main) { [weak self] _ in
            self?.depart(announce: false)
        }
        post(Name.hello)
        // If Blip quits or crashes while living here, stop showing him.
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.here, Date().timeIntervalSince(self.lastFrameAt) > 6 else { return }
            self.depart(announce: false)
        }
    }

    /// The 🐾 button: Blip hops back down onto the desktop.
    func sendHome() {
        post(Name.comeBack)
        depart(announce: false)
    }

    /// Brimly is quitting: Blip can't stay.
    func goodbye() {
        if here { post(Name.gone) }
    }

    private func arrive(name: String?) {
        if let name, !name.isEmpty { self.name = name }
        lastFrameAt = Date()
        post(Name.ack)
        guard !here else { return }
        model?.objectWillChange.send()      // the notch widens to make room for him
        withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { here = true }
        model?.show(LiveActivity(key: "blip-move", icon: "house.fill", color: .yellow, image: frame,
                                 title: "\(self.name) moved into the notch", detail: "🏠", duration: 3))
    }

    private func depart(announce: Bool) {
        guard here else { return }
        model?.objectWillChange.send()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { here = false }
        lastBubble = nil
        model?.dismiss(key: "blip-say")
    }

    private func receiveFrame(_ info: [AnyHashable: Any]?) {
        guard let info else { return }
        lastFrameAt = Date()
        if !here { arrive(name: info["name"] as? String) }
        if let b64 = info["png"] as? String, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
            frame = img
        }
        // Whatever Blip says pops out of the notch.
        let bubble = (info["bubble"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if bubble != lastBubble {
            lastBubble = bubble
            if let bubble {
                model?.show(LiveActivity(key: "blip-say", icon: "bubble.left.fill", color: .yellow, image: frame,
                                         title: bubble, detail: name, duration: 3))
            }
        }
    }

    private func post(_ name: Notification.Name) {
        dnc.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

/// Blip himself, drawn in the notch from the latest picture his app sent.
struct BlipInNotch: View {
    @ObservedObject var link = BlipLink.shared
    var height: CGFloat = 22

    var body: some View {
        if link.here, let img = link.frame {
            Image(nsImage: img)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: height)
                .transition(.scale(scale: 0.3, anchor: .top).combined(with: .opacity))
        }
    }
}
