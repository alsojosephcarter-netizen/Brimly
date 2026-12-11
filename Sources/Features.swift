import SwiftUI
import AppKit

// Every feature of Notch, each with its own on/off switch. Used by the "Choose your features"
// setup step and the Features tab in Settings, so both always show the same list.

enum Feature: String, CaseIterable, Identifiable {
    // Home page tiles
    case mirror, media, system, weather, volume, notes, colors, speed, rewind, captions, pet
    // The row of buttons along the bottom
    case clipboard, timer, apps, browse, search, ai, micMute
    // Everything else
    case player, widgets, gestures, eyes, nearby, breaks

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mirror: return "Mirror"
        case .media: return "Media"
        case .system: return "System"
        case .weather: return "Weather"
        case .volume: return "Volume"
        case .notes: return "Quick Notes"
        case .colors: return "Colour Picker"
        case .speed: return "Speed Test"
        case .rewind: return "Rewind"
        case .captions: return "Live captions"
        case .pet: return "Notch pet"
        case .clipboard: return "Clipboard"
        case .timer: return "Timer"
        case .apps: return "Pinned Apps"
        case .browse: return "NotchBrowse"
        case .search: return "Search"
        case .ai: return "AI button"
        case .micMute: return "Mic mute button"
        case .player: return "Notch Player"
        case .widgets: return "Side widgets"
        case .gestures: return "Hand gestures"
        case .eyes: return "Notch eyes"
        case .nearby: return "Notch to Notch"
        case .breaks: return "Break reminders"
        }
    }

    var icon: String {
        switch self {
        case .mirror: return "person.crop.square.fill"
        case .media: return "play.fill"
        case .system: return "cpu.fill"
        case .weather: return "cloud.sun.fill"
        case .volume: return "slider.horizontal.3"
        case .notes: return "note.text"
        case .colors: return "eyedropper.halffull"
        case .speed: return "speedometer"
        case .rewind: return "clock.arrow.circlepath"
        case .captions: return "captions.bubble.fill"
        case .pet: return "pawprint.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .timer: return "timer"
        case .apps: return "square.grid.2x2.fill"
        case .browse: return "globe"
        case .search: return "magnifyingglass"
        case .ai: return "sparkle"
        case .micMute: return "mic.slash.fill"
        case .player: return "play.rectangle.on.rectangle.fill"
        case .widgets: return "square.split.2x1.fill"
        case .gestures: return "hand.raised.fill"
        case .eyes: return "eyes"
        case .nearby: return "dot.radiowaves.left.and.right"
        case .breaks: return "cup.and.saucer.fill"
        }
    }

    var color: Color {
        switch self {
        case .mirror, .browse: return .cyan
        case .media: return .pink
        case .system: return .green
        case .weather: return .blue
        case .volume: return .indigo
        case .notes: return .yellow
        case .colors: return .pink
        case .speed: return .green
        case .rewind: return .teal
        case .captions, .timer: return .yellow
        case .pet, .search: return .mint
        case .clipboard: return .orange
        case .apps: return .purple
        case .ai: return ClaudeHub.orange
        case .micMute: return .red
        case .player: return .pink
        case .widgets: return .blue
        case .gestures, .eyes: return .primary
        case .nearby: return .cyan
        case .breaks: return .blue
        }
    }

    /// One short line on what it is, shown under its name.
    var blurb: String {
        switch self {
        case .mirror: return "Your camera, as a mirror"
        case .media: return "What's playing, with controls"
        case .system: return "CPU, memory and storage"
        case .weather: return "Today's forecast"
        case .volume: return "Volume for each app"
        case .notes: return "A notepad in the notch"
        case .colors: return "Copy any colour on screen"
        case .speed: return "Check your internet speed"
        case .rewind: return "Get back anything from today"
        case .captions: return "Subtitles for anything playing"
        case .pet: return "A blob that lives in the notch"
        case .clipboard: return "Everything you've copied"
        case .timer: return "Countdowns and Pomodoro"
        case .apps: return "Your favourite apps"
        case .browse: return "A browser in the notch"
        case .search: return "Find anything on your Mac"
        case .ai: return "Claude Code, Codex or Cursor"
        case .micMute: return "Mute the mic for every app"
        case .player: return "Play your own videos and music"
        case .widgets: return "Squares beside the open notch"
        case .gestures: return "Control music with your hand"
        case .eyes: return "Eyes that follow your cursor"
        case .nearby: return "Group chat with Macs on your Wi‑Fi"
        case .breaks: return "Water, stretch and eye breaks"
        }
    }

    /// The groups, in the order they're shown.
    static let groups: [(String, [Feature])] = [
        ("Home page", [.mirror, .media, .system, .weather, .volume, .notes, .colors, .speed, .rewind, .captions, .pet]),
        ("Buttons", [.clipboard, .timer, .apps, .browse, .search, .ai, .micMute]),
        ("Extras", [.player, .widgets, .gestures, .eyes, .nearby, .breaks]),
    ]
}

extension Prefs {
    /// Some features already had their own setting; those are used directly, so the old
    /// switches and the new ones always agree.
    func isOn(_ f: Feature) -> Bool {
        switch f {
        case .gestures: return handGestures
        case .eyes: return notchEyes
        case .rewind: return rewind
        case .ai: return showAIButton
        default: return !off.contains("f." + f.rawValue)
        }
    }

    func set(_ f: Feature, _ on: Bool) {
        switch f {
        case .gestures: handGestures = on
        case .eyes: notchEyes = on
        case .rewind: rewind = on
        case .ai: showAIButton = on
        default:
            if on { off.remove("f." + f.rawValue) } else { off.insert("f." + f.rawValue) }
        }
        Feature.apply(f, on)
    }

    func binding(_ f: Feature) -> Binding<Bool> {
        Binding(get: { self.isOn(f) }, set: { self.set(f, $0) })
    }

    /// Everything, features and live activities, at once.
    func setAll(_ on: Bool) {
        for f in Feature.allCases { set(f, on) }
        if on { off = off.filter { $0.hasPrefix("f.") } } else { off.formUnion(ActivityKind.allCases.map(\.rawValue)) }
    }
}

extension Feature {
    /// Turning something off stops it too, not just its button.
    static func apply(_ f: Feature, _ on: Bool) {
        guard !on else {
            if f == .nearby { Nearby.shared.start() }
            return
        }
        switch f {
        case .pet: Prefs.shared.notchPet = false
        case .captions: if Captions.shared.on { Captions.shared.toggle() }
        case .player: if NotchPlayer.shared.current != nil { NotchPlayer.shared.stop() }
        case .nearby: Nearby.shared.stop()
        case .speed: SpeedTest.shared.stop()
        case .micMute: if Nearby.shared.model?.micMuted == true { MicMute.shared.toggle() }
        default: break
        }
        // Don't leave the notch sitting on a page that's just been turned off.
        if let m = Nearby.shared.model, m.page != .home, Feature.of(page: m.page) == f { m.page = .home }
    }

    static func of(page: Page) -> Feature? {
        switch page {
        case .mirror: return .mirror
        case .media: return .media
        case .system: return .system
        case .weather: return .weather
        case .volume: return .volume
        case .rewind: return .rewind
        case .clipboard: return .clipboard
        case .timer: return .timer
        case .apps: return .apps
        case .browse: return .browse
        case .search: return .search
        case .claude: return .ai
        case .player: return .player
        case .nearby: return .nearby
        case .notes: return .notes
        case .colors: return .colors
        case .speed: return .speed
        case .home: return nil
        }
    }
}

// MARK: - The switches

/// One feature as a card with a switch: used in setup (dark) and in Settings.
struct FeatureChip: View {
    let icon: String
    let color: Color
    let title: String
    let blurb: String
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(color.opacity(on ? 0.22 : 0.08))
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(on ? color : Color.primary.opacity(0.35))
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if !blurb.isEmpty {
                        Text(blurb).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Toggle("", isOn: $on).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(on ? 0.08 : 0.035)))
            .opacity(on ? 1 : 0.7)
            .contentShape(Rectangle())
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: on)
        }
        .buttonStyle(.plain)
    }
}

/// Every switch, grouped. `dark` is the setup window's look.
struct FeatureList: View {
    @ObservedObject var prefs = Prefs.shared
    var columns = 3

    var body: some View {
        let grid = Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Feature.groups, id: \.0) { g in
                section(g.0) {
                    LazyVGrid(columns: grid, spacing: 8) {
                        ForEach(g.1) { f in
                            FeatureChip(icon: f.icon, color: f.color, title: f.label, blurb: f.blurb, on: prefs.binding(f))
                        }
                    }
                }
            }
            ForEach(GeneralTab.groups, id: \.0) { g in
                section("Live activities · " + g.0) {
                    LazyVGrid(columns: grid, spacing: 8) {
                        ForEach(g.1) { k in
                            FeatureChip(icon: k.icon, color: .accentColor, title: k.label, blurb: "", on: prefs.binding(k))
                        }
                    }
                }
            }
        }
    }

    func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                .padding(.leading, 2)
            content()
        }
    }
}

/// "All on" / "All off".
struct FeatureAllButtons: View {
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        HStack(spacing: 8) {
            Button("All on") { prefs.setAll(true) }
            Button("All off") { prefs.setAll(false) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

// MARK: - Setup step

struct ChooseFeaturesPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pick your features").font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("Turn off anything you won't use. You can change these any time in Settings → Features.")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                FeatureAllButtons()
            }
            .popIn(0)
            ScrollView {
                FeatureList().padding(.bottom, 12)
            }
            .scrollIndicators(.visible)
            .popIn(1)
        }
        .padding(.horizontal, 40)
        .padding(.top, 34)
    }
}

// MARK: - Settings tab

struct FeaturesTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Turn off anything you don't use. Its button, page or pop‑up disappears from the notch, and it stops running. Live activities are the pop‑ups that come out of the notch.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                FeatureAllButtons()
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            ScrollView {
                FeatureList(columns: 2)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
            }
        }
    }
}
