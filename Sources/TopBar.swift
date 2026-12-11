import SwiftUI

// Top Bar style: Notch *is* the menu bar. Every shortcut sits in the bar, live activities play in
// the bar, and pages, banners and captions open by the bar itself growing down: there's no
// notch-shaped popup at all. The Menus button slides the bar down so the real menu bar (File,
// Edit, View…) shows above it.

/// Top Bar is on: pages lay themselves out wide and short.
enum TB {
    static var on: Bool { Prefs.shared.topBar }
}

extension Page {
    /// Icon, colour and a line about the page, for the left of the Top Bar's wide page.
    var barLook: (icon: String, color: Color, blurb: String) {
        switch self {
        case .media: return ("play.fill", .pink, "What's playing, from any app")
        case .clipboard: return ("doc.on.clipboard.fill", .orange, "Click to copy, drag out to use")
        case .system: return ("cpu.fill", .green, "How your Mac is doing")
        case .timer: return ("timer", .yellow, "Timer, stopwatch and focus")
        case .apps: return ("square.grid.2x2.fill", .purple, "Your apps, one click away")
        case .weather: return ("cloud.sun.fill", .blue, "Today and the next few days")
        case .volume: return ("slider.horizontal.3", .indigo, "Sound for each app")
        case .nearby: return ("dot.radiowaves.left.and.right", .teal, "Share with Macs nearby")
        case .browse: return ("globe", .cyan, "Your NotchBrowse windows")
        case .rewind: return ("clock.arrow.circlepath", .teal, "Look back at your screen")
        case .search: return ("magnifyingglass", .mint, "Everything on this Mac")
        case .claude: return (Prefs.shared.aiTool.icon, Prefs.shared.aiTool.color, Prefs.shared.aiTool == .wisp ? "Chat, on this Mac" : "Your AI agents")
        case .notes: return ("note.text", .yellow, "Saved as you type")
        case .colors: return ("eyedropper.halffull", .pink, "Pick any colour on screen")
        case .speed: return ("speedometer", .green, "Your internet speed")
        case .home, .mirror, .player: return ("circle", .white, "")
        }
    }
}

/// Set by the app: opens a page by growing the bar down.
enum TopBarActions {
    static var open: (Page) -> Void = { _ in }
}

/// One button in the bar.
struct BarItem: Identifiable {
    let id: String
    let icon: String
    let color: Color
    let label: String
    var page: Page? = nil
    var action: (() -> Void)? = nil
}

extension NotchModel {
    /// How far the bar has grown down below its normal height.
    var barDrawerHeight: CGFloat {
        if expanded && !closing && page != .home {
            return topBarPageHeight
        }
        if expanded { return 0 }
        if let a = activity, a.style == .banner { return barHeight + 70 }
        if captionShown { return 56 }
        return 0
    }

    /// How tall each page is in Top Bar: wide and short, just tall enough for its content.
    var topBarPageHeight: CGFloat {
        switch page {
        case .mirror, .player: return expandedSize.height - barHeight
        case .media: return 150
        case .clipboard: return 180
        case .system: return 160
        case .timer: return 130
        case .apps: return 130
        case .weather: return 150
        case .volume: return 200
        case .search: return 330
        case .notes: return 280
        case .claude: return Prefs.shared.aiTool == .wisp ? 340 : 270
        case .colors: return 160
        case .speed: return 140
        case .browse: return Browser.shared.windows.isEmpty ? 130 : 190
        case .nearby: return 260
        default: return max(170, expandedSize.height - barHeight)
        }
    }

    /// The shortcuts on the left of the camera: the home page's tiles.
    var barTiles: [BarItem] {
        homeTiles.map { t in
            switch t {
            case .mirror: return BarItem(id: "mirror", icon: "person.crop.square.fill", color: .cyan, label: "Mirror", page: .mirror)
            case .media: return BarItem(id: "media", icon: "play.fill", color: .pink, label: "Media", page: .media)
            case .system: return BarItem(id: "system", icon: "cpu.fill", color: .green, label: "System", page: .system)
            case .weather: return BarItem(id: "weather", icon: "cloud.sun.fill", color: .blue, label: "Weather", page: .weather)
            case .volume: return BarItem(id: "volume", icon: "slider.horizontal.3", color: .indigo, label: "Volume", page: .volume)
            case .settings: return BarItem(id: "settings", icon: "gearshape.fill", color: .gray, label: "Settings",
                                           action: { [weak self] in self?.openSettings() })
            case .rewind: return BarItem(id: "rewind", icon: "clock.arrow.circlepath", color: .teal, label: "Rewind", page: .rewind)
            case .notes: return BarItem(id: "notes", icon: "note.text", color: .yellow, label: "Notes", page: .notes)
            case .colors: return BarItem(id: "colors", icon: "eyedropper.halffull", color: .pink, label: "Colour Picker", page: .colors)
            case .speed: return BarItem(id: "speed", icon: "speedometer", color: .green, label: "Speed Test", page: .speed)
            case .captions: return BarItem(id: "captions", icon: captionsOn ? "captions.bubble.fill" : "captions.bubble",
                                           color: .yellow, label: captionsOn ? "Turn captions off" : "Live captions",
                                           action: { Captions.shared.toggle() })
            case .pet: return BarItem(id: "pet", icon: "pawprint.fill", color: .mint,
                                      label: Prefs.shared.notchPet ? "Put the pet away" : "Let the pet out",
                                      action: { Prefs.shared.notchPet.toggle() })
            }
        }
    }

    /// The tools on the right of the camera: the home page's bottom buttons.
    var barTools: [BarItem] {
        let p = Prefs.shared
        var out: [BarItem] = []
        if p.isOn(Feature.clipboard) { out.append(BarItem(id: "clipboard", icon: "doc.on.clipboard.fill", color: .orange, label: "Clipboard", page: .clipboard)) }
        if p.isOn(Feature.timer) { out.append(BarItem(id: "timer", icon: "timer", color: .yellow, label: "Timer", page: .timer)) }
        if p.isOn(Feature.apps) { out.append(BarItem(id: "apps", icon: "square.grid.2x2.fill", color: .purple, label: "Pinned Apps", page: .apps)) }
        if p.isOn(Feature.browse) { out.append(BarItem(id: "browse", icon: "globe", color: .cyan, label: "NotchBrowse", page: .browse)) }
        if p.isOn(Feature.search) {
            out.append(BarItem(id: "search", icon: "magnifyingglass", color: .mint, label: "Search this Mac",
                               action: { NotchSearch.shared.clear(); TopBarActions.open(.search) }))
        }
        if p.showAIButton { out.append(BarItem(id: "ai", icon: p.aiTool.icon, color: p.aiTool.color, label: p.aiTool.rawValue, page: .claude)) }
        if p.isOn(Feature.micMute) {
            out.append(BarItem(id: "mic", icon: micMuted ? "mic.slash.fill" : "mic.fill", color: micMuted ? .red : .white.opacity(0.85),
                               label: micMuted ? "Unmute microphone" : "Mute microphone for every app",
                               action: { MicMute.shared.toggle() }))
        }
        return out
    }
}

struct TopBarView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        let bh = model.barHeight
        let dh = model.barDrawerHeight
        let open = model.expanded && !model.closing && model.page != .home
        let picture = open && (model.page == .mirror || model.page == .player)
        let es = model.expandedSize
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: dh > 0 ? 18 : 0,
                                           bottomTrailingRadius: dh > 0 ? 18 : 0, style: .continuous)

        ZStack(alignment: .top) {
            ThemeFill(shape: shape)

            // The Mirror and Notch Player keep their own layout, drawn from the very top
            // (the camera notch sits over their empty top strip).
            if picture {
                Group {
                    if model.page == .mirror { MirrorView(model: model, camera: model.camera) }
                    else { PlayerPage(model: model) }
                }
                .frame(width: es.width, height: es.height)
                .transition(.opacity)
            } else {
                drawer(open: open, es: es)
                    .padding(.top, bh)
            }

            BarRow(model: model, open: open)
                .frame(height: bh)
        }
        .frame(maxWidth: .infinity)
        .frame(height: bh + dh, alignment: .top)
        .clipShape(shape)
        .shadow(color: .black.opacity(dh > 0 ? 0.45 : 0), radius: 16, y: 6)
        .padding(.top, prefs.barLowered ? bh : 0)
        .opacity(min(1, model.entrance))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: dh)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: prefs.barLowered)
        .preferredColorScheme(.dark)
    }

    /// What's below the bar when it has grown down.
    @ViewBuilder func drawer(open: Bool, es: CGSize) -> some View {
        if open {
            PageSwitch(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(model.page)
                .transition(.opacity)
                .clipped()
                .padding(.top, 14)
                .padding(.bottom, 16)
                .padding(.horizontal, 28)
                .frame(maxWidth: 1320)
                .frame(height: model.topBarPageHeight)
                .foregroundStyle(.white)
                .onDrop(of: [.fileURL, .plainText], isTargeted: $model.dropTarget) {
                    model.page == .apps ? model.handleDropOnApps($0) : model.handleDrop($0)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
        } else if !model.expanded, let a = model.activity, a.style == .banner {
            ActivityView(a: a, model: model)
                .frame(width: 460, height: model.barHeight + 66)
                .id(a.key)
                .transition(.opacity.combined(with: .move(edge: .top)))
        } else if !model.expanded && model.captionShown {
            CaptionStrip(words: CaptionText.shared)
                .frame(width: 560, height: 50)
                .transition(.opacity)
        }
    }
}

/// The bar itself: Menus and shortcuts left of the camera; what's live, tools, clock and battery right of it.
struct BarRow: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var prefs = Prefs.shared
    let open: Bool

    var body: some View {
        let screen = NSScreen.screens.first
        let full = screen?.frame.width ?? 1440
        // Either side of the camera notch (or a gap in the middle on screens without one).
        let leftW = screen?.auxiliaryTopLeftArea?.width ?? (full / 2 - 100)
        let rightW = screen?.auxiliaryTopRightArea?.width ?? (full / 2 - 100)

        HStack(spacing: 0) {
            HStack(spacing: 3) {
                MenusButton()
                    .padding(.trailing, 8)
                ForEach(model.barTiles) { BarIcon(item: $0, model: model, active: open && model.page == $0.page) }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .frame(width: leftW)

            Spacer(minLength: 0)

            HStack(spacing: 3) {
                live
                    .frame(maxWidth: 300, alignment: .leading)
                    .padding(.leading, 6)
                Spacer(minLength: 6)
                ForEach(model.barTools) { BarIcon(item: $0, model: model, active: open && model.page == $0.page) }
                Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 14).padding(.horizontal, 6)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(ctx.date, format: .dateTime.hour().minute()).monospacedDigit()
                        .help(ctx.date.formatted(date: .complete, time: .omitted))
                }
                if model.hasBattery {
                    HStack(spacing: 4) {
                        BatteryIcon(level: model.battery, charging: model.charging || model.onPower)
                        Text("\(model.battery)%").monospacedDigit()
                    }
                    .padding(.leading, 6)
                }
            }
            .padding(.trailing, 12)
            .frame(width: rightW)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
    }

    /// The live activity, or what's going on (music, timer, mic…), playing in the bar.
    @ViewBuilder var live: some View {
        if let a = model.activity, a.style == .pill {
            ActivityView(a: a, model: model)
                .id(a.key)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        } else if model.hasStatus {
            StatusRow(model: model)
                .transition(.opacity)
        }
    }
}

struct BarIcon: View {
    let item: BarItem
    @ObservedObject var model: NotchModel
    let active: Bool
    @StateObject private var hover = Flag()

    var body: some View {
        Button {
            if let a = item.action { a(); return }
            guard let p = item.page else { return }
            if active {
                model.beginClose()                      // pressing the open page's button again closes it
            } else if model.expanded && !model.closing {
                model.open(p)                           // already open: switch page
            } else {
                TopBarActions.open(p)
            }
        } label: {
            Image(systemName: item.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.color)
                .symbolEffect(.bounce, value: hover.on)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(active ? 0.24 : hover.on ? 0.14 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(item.label)
    }
}

struct MenusButton: View {
    @ObservedObject var prefs = Prefs.shared
    @StateObject private var hover = Flag()

    var body: some View {
        Button {
            prefs.barLowered.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: prefs.barLowered ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                Text(prefs.barLowered ? "Hide menus" : "Menus")
            }
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(hover.on ? 0.22 : 0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(prefs.barLowered ? "Put Brimly's bar back over the menu bar" : "Slide down to show the menu bar")
    }
}
