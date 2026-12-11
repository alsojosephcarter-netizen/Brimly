import SwiftUI
import AppKit

// Break reminders: gentle nudges to drink water, stand up or rest your eyes. They only count
// time you're actually at the Mac, and wait while you're in a call, in Focus or watching
// something full screen. Stepping away for 5 minutes counts as a break and starts them over.

enum BreakKind: String, CaseIterable, Identifiable {
    case water, stand, eyes
    var id: String { rawValue }

    var label: String {
        switch self {
        case .water: return "Drink water"
        case .stand: return "Stand up and stretch"
        case .eyes: return "Rest your eyes (20-20-20)"
        }
    }
    var icon: String {
        switch self {
        case .water: return "drop.fill"
        case .stand: return "figure.stand"
        case .eyes: return "eye.fill"
        }
    }
    var color: Color {
        switch self {
        case .water: return .blue
        case .stand: return .green
        case .eyes: return .teal
        }
    }
    var title: String {
        switch self {
        case .water: return "Time for some water"
        case .stand: return "Time to stand up"
        case .eyes: return "Rest your eyes"
        }
    }
    var line: String {
        switch self {
        case .water: return "Have a drink 💧"
        case .stand: return "Stand up, stretch, walk around for a minute"
        case .eyes: return "Look at something 20 feet (6 m) away for 20 seconds"
        }
    }
    var defaultMinutes: Int {
        switch self {
        case .water: return 60
        case .stand: return 60
        case .eyes: return 20
        }
    }
    static let choices = [15, 20, 30, 45, 60, 90, 120]
}

final class Breaks: ObservableObject {
    static let shared = Breaks()
    weak var model: NotchModel?

    private let d = UserDefaults.standard
    @Published var on: [BreakKind: Bool] = [:]
    @Published var minutes: [BreakKind: Int] = [:]

    /// Seconds at the Mac since each reminder last showed.
    private var counted: [BreakKind: Double] = [:]
    private var timer: Timer?
    private static let tick: Double = 30
    /// Self-tests only: how many seconds a "minute" lasts (NOTCH_BREAK_TEST).
    private let minute = Double(ProcessInfo.processInfo.environment["NOTCH_BREAK_TEST"] ?? "") ?? 60

    private init() {
        for k in BreakKind.allCases {
            // Water and standing are on to start with; the eye reminder is every 20 minutes, so it's opt-in.
            on[k] = d.object(forKey: "break.\(k.rawValue)") as? Bool ?? (k != .eyes)
            minutes[k] = d.object(forKey: "break.\(k.rawValue).min") as? Int ?? k.defaultMinutes
            counted[k] = 0
        }
    }

    func set(_ k: BreakKind, on v: Bool) { on[k] = v; d.set(v, forKey: "break.\(k.rawValue)"); counted[k] = 0 }
    func set(_ k: BreakKind, minutes v: Int) { minutes[k] = v; d.set(v, forKey: "break.\(k.rawValue).min"); counted[k] = 0 }

    func start() {
        guard timer == nil else { return }
        let step = minute < 60 ? 1.0 : Self.tick
        timer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in self?.check(step) }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func check(_ step: Double) {
        guard Prefs.shared.isOn(Feature.breaks), let model else { return }
        // Away from the Mac for 5 minutes: that was a break, start everything over.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle > 300 { for k in BreakKind.allCases { counted[k] = 0 }; return }
        if paused(model) {
            if minute < 60 { NSLog("BREAK TEST paused") }
            return
        }
        var due: BreakKind?
        for k in BreakKind.allCases where on[k] == true {
            counted[k, default: 0] += step
            if due == nil, counted[k]! >= Double(minutes[k] ?? k.defaultMinutes) * minute { due = k }
        }
        guard let k = due else { return }
        counted[k] = 0
        remind(k)
    }

    /// Don't interrupt calls, meetings, Focus or full-screen videos and games.
    private func paused(_ m: NotchModel) -> Bool {
        if m.micOn || m.cameraOn || m.focusName != nil { return true }
        if let a = m.activity, a.key.hasPrefix("call-") || a.style == .banner { return true }
        return Self.fullScreenAppInFront()
    }

    static func fullScreenAppInFront() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let screen = NSScreen.main,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let size = screen.frame.size
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
            && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? [String: CGFloat],
               (b["Width"] ?? 0) >= size.width, (b["Height"] ?? 0) >= size.height { return true }
        }
        return false
    }

    func remind(_ k: BreakKind) {
        model?.show(LiveActivity(
            key: "break-\(k.rawValue)", style: .banner, icon: k.icon, color: k.color,
            title: k.title, detail: "Break reminder", body: k.line,
            buttons: [
                ActivityButton(icon: "clock.arrow.circlepath", color: .orange) { [weak self] in
                    // Snooze: back in 10 minutes.
                    guard let self else { return }
                    let target = Double(self.minutes[k] ?? k.defaultMinutes) * self.minute
                    self.counted[k] = max(0, target - 10 * self.minute)
                    self.model?.dismiss(key: "break-\(k.rawValue)")
                },
                ActivityButton(icon: "checkmark", color: .green) { [weak self] in
                    self?.model?.dismiss(key: "break-\(k.rawValue)")
                },
            ],
            duration: k == .eyes ? 20 : 12))
    }
}

/// Settings → General: which reminders, and how often.
struct BreakSettings: View {
    @ObservedObject var breaks = Breaks.shared

    var body: some View {
        ForEach(BreakKind.allCases) { k in
            HStack {
                Toggle(isOn: Binding(get: { breaks.on[k] ?? false }, set: { breaks.set(k, on: $0) })) {
                    Label(k.label, systemImage: k.icon)
                }
                Spacer()
                Picker("", selection: Binding(get: { breaks.minutes[k] ?? k.defaultMinutes },
                                              set: { breaks.set(k, minutes: $0) })) {
                    ForEach(BreakKind.choices, id: \.self) { m in
                        Text(m < 60 ? "Every \(m) min" : m == 60 ? "Every hour" : "Every \(Double(m) / 60, specifier: "%g") hours").tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
                .disabled(breaks.on[k] != true)
            }
            .roomy()
        }
    }
}
