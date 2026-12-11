import SwiftUI
import AppKit
import ServiceManagement
import ApplicationServices

// Settings for the notch, saved between launches, plus the Settings window.

enum NotchStyle: String, CaseIterable {
    case notch = "Notch", island = "Dynamic Island", topBar = "Top Bar"
}

/// How wide the notch is when it's closed.
enum NotchLength: String, CaseIterable {
    case short = "Short", standard = "Standard", long = "Long"
    var width: CGFloat {
        switch self {
        case .short: return 150
        case .standard: return 190
        case .long: return 250
        }
    }
}

enum WidgetKind: String, CaseIterable {
    case calendar = "Calendar", reminders = "Reminders", weather = "Weather"
    case battery = "Battery", system = "System", none = "None"
}

enum ActivityKind: String, CaseIterable, Identifiable {
    case music, power, volume, brightness, micCamera, caps, theme, network, bluetooth, drives
    case downloads, screenshots, clipboard, displays, wake, focus, calendar, reminders
    case notifications, calls, timers, nearby, browse, lock, claude
    var id: String { rawValue }

    var label: String {
        switch self {
        case .music: return "Music"
        case .power: return "Charging & battery"
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .micCamera: return "Mic & camera in use"
        case .caps: return "Caps Lock"
        case .theme: return "Dark / light mode"
        case .network: return "Wi‑Fi & internet"
        case .bluetooth: return "Bluetooth devices"
        case .drives: return "USB drives"
        case .downloads: return "Downloads"
        case .screenshots: return "Screenshots"
        case .clipboard: return "Copied"
        case .displays: return "Displays"
        case .wake: return "Wake greeting"
        case .focus: return "Focus"
        case .calendar: return "Meetings"
        case .reminders: return "Reminders"
        case .notifications: return "Notifications"
        case .calls: return "Calls"
        case .timers: return "Timers"
        case .nearby: return "Notch to Notch"
        case .browse: return "NotchBrowse"
        case .lock: return "Lock & unlock"
        case .claude: return "AI agents"
        }
    }

    var icon: String {
        switch self {
        case .music: return "music.note"
        case .power: return "bolt.fill"
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .micCamera: return "mic.fill"
        case .caps: return "capslock.fill"
        case .theme: return "circle.lefthalf.filled"
        case .network: return "wifi"
        case .bluetooth: return "headphones"
        case .drives: return "externaldrive.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .screenshots: return "camera.viewfinder"
        case .clipboard: return "doc.on.doc.fill"
        case .displays: return "display"
        case .wake: return "sun.horizon.fill"
        case .focus: return "moon.fill"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .notifications: return "bell.fill"
        case .calls: return "phone.fill"
        case .timers: return "timer"
        case .nearby: return "dot.radiowaves.left.and.right"
        case .browse: return "globe"
        case .lock: return "lock.fill"
        case .claude: return "sparkle"
        }
    }

    /// Which setting a live activity belongs to. nil = always shown.
    static func of(key: String) -> ActivityKind? {
        let exact: [String: ActivityKind] = [
            "track": .music, "power": .power, "lowbat": .power, "full": .power, "volume": .volume,
            "brightness": .brightness, "mic": .micCamera, "camera": .micCamera, "caps": .caps,
            "theme": .theme, "net": .network, "bt": .bluetooth, "drive": .drives, "copied": .clipboard,
            "display": .displays, "wake": .wake, "focus": .focus, "timer-done": .timers,
        ]
        if let k = exact[key] { return k }
        let prefixes: [(String, ActivityKind)] = [
            ("dl-", .downloads), ("shot-", .screenshots), ("event-", .calendar), ("rem-", .reminders),
            ("notif-", .notifications), ("call-", .calls), ("n2n-", .nearby), ("browse-", .browse), ("claude-", .claude),
        ]
        return prefixes.first { key.hasPrefix($0.0) }?.1
    }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var style: NotchStyle { didSet { d.set(style.rawValue, forKey: "p.style") } }
    @Published var theme: NotchTheme { didSet { d.set(theme.rawValue, forKey: "p.theme") } }
    @Published var reduceMotion: Bool { didSet { d.set(reduceMotion, forKey: "p.reduceMotion") } }
    @Published var leftWidget: WidgetKind { didSet { d.set(leftWidget.rawValue, forKey: "p.left") } }
    @Published var rightWidget: WidgetKind { didSet { d.set(rightWidget.rawValue, forKey: "p.right") } }
    @Published var fahrenheit: Bool { didSet { d.set(fahrenheit, forKey: "p.fahrenheit") } }
    @Published var weatherCity: String { didSet { d.set(weatherCity, forKey: "p.city") } }
    @Published var off: Set<String> { didSet { d.set(Array(off), forKey: "p.off") } }
    @Published var handGestures: Bool { didSet { d.set(handGestures, forKey: "p.gestures") } }
    @Published var notchEyes: Bool { didSet { d.set(notchEyes, forKey: "p.eyes") } }
    @Published var searchEngine: SearchEngine { didSet { d.set(searchEngine.rawValue, forKey: "p.search") } }
    @Published var notchPet: Bool { didSet { d.set(notchPet, forKey: "p.pet") } }
    @Published var rewind: Bool { didSet { d.set(rewind, forKey: "p.rewind") } }
    @Published var length: NotchLength { didSet { d.set(length.rawValue, forKey: "p.length") } }
    @Published var browseInDefault: Bool { didSet { d.set(browseInDefault, forKey: "p.browseDefault") } }
    @Published var aiTool: AITool { didSet { d.set(aiTool.rawValue, forKey: "p.aiTool") } }
    @Published var showAIButton: Bool { didSet { d.set(showAIButton, forKey: "p.aiButton") } }

    private init() {
        style = NotchStyle(rawValue: d.string(forKey: "p.style") ?? "") ?? .notch
        theme = NotchTheme(rawValue: d.string(forKey: "p.theme") ?? "") ?? .solid
        reduceMotion = d.bool(forKey: "p.reduceMotion")
        leftWidget = WidgetKind(rawValue: d.string(forKey: "p.left") ?? "") ?? .calendar
        rightWidget = WidgetKind(rawValue: d.string(forKey: "p.right") ?? "") ?? .reminders
        fahrenheit = d.object(forKey: "p.fahrenheit") as? Bool ?? (Locale.current.measurementSystem == .us)
        weatherCity = d.string(forKey: "p.city") ?? ""
        off = Set(d.stringArray(forKey: "p.off") ?? [])
        handGestures = d.bool(forKey: "p.gestures")
        notchEyes = d.bool(forKey: "p.eyes")
        searchEngine = SearchEngine(rawValue: d.string(forKey: "p.search") ?? "") ?? .google
        notchPet = d.bool(forKey: "p.pet")
        rewind = d.object(forKey: "p.rewind") as? Bool ?? true
        length = NotchLength(rawValue: d.string(forKey: "p.length") ?? "") ?? .standard
        browseInDefault = d.bool(forKey: "p.browseDefault")
        aiTool = AITool(rawValue: d.string(forKey: "p.aiTool") ?? "") ?? .claude
        showAIButton = d.object(forKey: "p.aiButton") as? Bool ?? true
    }

    func isOn(_ k: ActivityKind) -> Bool { !off.contains(k.rawValue) }

    func binding(_ k: ActivityKind) -> Binding<Bool> {
        Binding(get: { self.isOn(k) },
                set: { on in if on { self.off.remove(k.rawValue) } else { self.off.insert(k.rawValue) } })
    }

    var island: Bool { style == .island }
    /// Top Bar: Notch covers the whole menu bar; a button slides it down to show the menus.
    var topBar: Bool { style == .topBar }
    /// Top Bar slid down so the real menu bar shows above it. Not saved: it's back up after a restart.
    @Published var barLowered = false
    static var barHeight: CGFloat = 32
    /// How far below the top of the screen the notch sits.
    var drop: CGFloat { island ? 6 : (topBar && barLowered ? Prefs.barHeight : 0) }
}

// MARK: - What's shown, respecting the toggles

extension NotchModel {
    var musicShown: Bool { player != nil && isPlaying && Prefs.shared.isOn(.music) }
    var micShown: Bool { micOn && Prefs.shared.isOn(.micCamera) }
    var cameraShown: Bool { cameraOn && Prefs.shared.isOn(.micCamera) }
    var capsShown: Bool { capsOn && Prefs.shared.isOn(.caps) }
    var focusShown: Bool { focusName != nil && Prefs.shared.isOn(.focus) }
}

