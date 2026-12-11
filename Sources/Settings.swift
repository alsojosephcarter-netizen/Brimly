import SwiftUI
import AppKit
import ServiceManagement
import ApplicationServices

// The Settings window: six tabs (General, Features, AI, Fun, Theme, Legal) in a standard Mac toolbar.

enum SettingsTab: String, CaseIterable {
    case general = "General", features = "Features", ai = "AI", fun = "Fun", theme = "Theme", legal = "Legal"
    /// Outline symbols, like Apple's own settings windows.
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .features: return "switch.2"
        case .ai: return "brain"
        case .fun: return "party.popper"
        case .theme: return "paintpalette"
        case .legal: return "doc.text"
        }
    }
}

final class SettingsState: ObservableObject {
    @Published var legalPage = 0          // 0 = Privacy Policy, 1 = Terms of Service
}

/// A standard Mac settings window: icon tabs in the toolbar (like Safari or Mail settings),
/// the title follows the selected tab, and the window resizes to fit each tab.
final class SettingsWindow {
    static var window: NSWindow?

    static func show(model: NotchModel) {
        if window == nil {
            let prefs = Prefs.shared
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = [.crossfade, .allowUserInteraction]
            tabs.canPropagateSelectedChildViewControllerTitle = true

            func add<V: View>(_ tab: SettingsTab, height: CGFloat, _ view: V) {
                let host = NSHostingController(rootView: view.frame(width: 620, height: height))
                // Tell the window how big each tab is, so it grows to fit instead of squeezing it.
                host.sizingOptions = []
                host.preferredContentSize = NSSize(width: 620, height: height)
                host.title = tab.rawValue
                let item = NSTabViewItem(viewController: host)
                item.label = tab.rawValue
                item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.rawValue)
                tabs.addTabViewItem(item)
            }
            add(.general, height: 560, GeneralTab(prefs: prefs, model: model))
            add(.features, height: 640, FeaturesTab())
            add(.ai, height: 620, Form { ClaudeSettings() }.formStyle(.grouped))
            add(.fun, height: 600, FunTab(prefs: prefs, model: model))
            add(.theme, height: 640, ThemeTab(prefs: prefs))
            add(.legal, height: 560, LegalTab(state: SettingsState()))

            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Shared look

/// Calmer rows: a bit more air above and below each one.
extension View {
    func roomy() -> some View { padding(.vertical, 5) }
}

/// A quiet explanation under a section, the way System Settings does it.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
    }
}

// MARK: - General

struct GeneralTab: View {
    @ObservedObject var prefs: Prefs
    let model: NotchModel

    /// The live activity switches, in small groups instead of one big wall.
    static let groups: [(String, [ActivityKind])] = [
        ("Sound & screen", [.music, .volume, .brightness, .displays, .theme]),
        ("Status", [.power, .micCamera, .caps, .focus, .wake, .lock, .claude]),
        ("Connections", [.network, .bluetooth, .drives, .nearby]),
        ("Files", [.downloads, .screenshots, .clipboard, .browse]),
        ("Calendar & alerts", [.calendar, .reminders, .notifications, .calls, .timers]),
    ]

    var body: some View {
        Form {
            Section {
                Picker("Left widget", selection: $prefs.leftWidget) {
                    ForEach(WidgetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .roomy()
                Picker("Right widget", selection: $prefs.rightWidget) {
                    ForEach(WidgetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .roomy()
            } header: {
                Text("Widgets")
            } footer: {
                Footnote("The two squares that fly out beside the notch when you open it.")
            }

            Section {
                TextField("Location", text: $prefs.weatherCity, prompt: Text("Automatic"))
                    .onSubmit { WeatherService.shared.refresh(force: true) }
                    .roomy()
                Toggle("Use °F", isOn: $prefs.fahrenheit)
                    .onChange(of: prefs.fahrenheit) { _ in WeatherService.shared.refresh(force: true) }
                    .roomy()
            } header: {
                Text("Weather")
            } footer: {
                Footnote("Type a city and press Return, or leave it empty to use your Mac's location.")
            }

            Section {
                Picker("Search with", selection: $prefs.searchEngine) {
                    ForEach(SearchEngine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .roomy()
                Toggle("Open in \(defaultBrowserName()) instead", isOn: $prefs.browseInDefault)
                    .roomy()
                LabeledContent("History and website data") {
                    Button("Clear…") {
                        let a = NSAlert()
                        a.messageText = "Clear NotchBrowse history and website data?"
                        a.informativeText = "This signs you out of websites in NotchBrowse. It can't be undone."
                        a.addButton(withTitle: "Clear")
                        a.addButton(withTitle: "Cancel")
                        if a.runModal() == .alertFirstButtonReturn { Browser.shared.clearData() }
                    }
                }
                .roomy()
            } header: {
                Text("NotchBrowse")
            } footer: {
                Footnote("When this is on, what you type into the notch opens in \(defaultBrowserName()), your default browser, instead of a NotchBrowse window.")
            }

            Section {
                LabeledContent("AI button, WispAI, Claude Code and Cursor") { Text("Settings → AI").foregroundStyle(.secondary) }.roomy()
            }


            Section {
                LabeledContent("Live activities and features") {
                    Text("Settings → Features").foregroundStyle(.secondary)
                }
                .roomy()
            } footer: {
                Footnote("Every feature and live activity has its own switch in the Features tab.")
            }

            Section {
                Toggle("Keep a Rewind of today", isOn: $prefs.rewind).roomy()
                LabeledContent("Today's Rewind") {
                    Button("Clear") { Rewind.shared.clear() }
                }
                .roomy()
            } header: {
                Text("Rewind")
            } footer: {
                Footnote("Songs, apps, downloads, copies and websites from today, so you can tap to get them back. Saved on this Mac only and starts fresh every day.")
            }

            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                ))
                .roomy()
                LabeledContent("Setup and permissions") {
                    Button("Run setup again…") { SetupWindow.show(notch: model) }
                }
                .roomy()
            } header: {
                Text("App")
            }

            Section {
                LabeledContent("Notifications & calls") {
                    Button("Open…") {
                        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                        if !AXIsProcessTrustedWithOptions(opts) { openPrivacy("Privacy_Accessibility") }
                    }
                }
                .roomy()
                LabeledContent("Focus") { Button("Open…") { openPrivacy("Privacy_AllFiles") } }.roomy()
                LabeledContent("Per‑app volume") { Button("Open…") { openPrivacy("Privacy_AudioCapture") } }.roomy()
            } header: {
                Text("Permissions")
            } footer: {
                Footnote("Some features need a permission in System Settings. These buttons take you straight there.")
            }

            Section {
                HStack {
                    Spacer()
                    Button("Quit Brimly", role: .destructive) { NSApp.terminate(nil) }
                    Spacer()
                }
                .roomy()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Fun

struct FunTab: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var model: NotchModel
    @ObservedObject var nearby = Nearby.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $prefs.handGestures) {
                    Label("Hand gestures", systemImage: "hand.raised.fill")
                }
                .roomy()
                VStack(alignment: .leading, spacing: 10) {
                    Text("✋   Hold up an open palm  →  play / pause")
                    Text("👉   Swipe your hand right  →  next song")
                    Text("👈   Swipe your hand left  →  previous song")
                }
                .padding(.vertical, 8)
            } footer: {
                Footnote("Uses the camera, so its green light stays on while this is on. Your hand is tracked on this Mac and never recorded or sent anywhere.")
            }

            Section {
                Toggle(isOn: $prefs.notchEyes) {
                    Label("Notch eyes", systemImage: "eyes")
                }
                .roomy()
            } footer: {
                Footnote("Little eyes in the notch follow your cursor, blink, and nod off when you're away.")
            }

            Section {
                Toggle(isOn: $prefs.notchPet) {
                    Label("Notch pet", systemImage: "pawprint.fill")
                }
                .roomy()
            } footer: {
                Footnote("A tiny blob lives in the notch. Now and then it climbs out to wander along the menu bar, dances when music's on, and naps when you're away. Clicks go straight through it.")
            }

            Section {
                Toggle(isOn: Binding(get: { model.captionsOn }, set: { _ in Captions.shared.toggle() })) {
                    Label("Live captions", systemImage: "captions.bubble.fill")
                }
                .roomy()
            } footer: {
                Footnote("Subtitles for anything your Mac plays, like videos and calls, under the notch. Turned into text on this Mac by Apple's speech recognition. Nothing is recorded or saved. Turns off when Brimly quits.")
            }

            Section {
                if prefs.isOn(Feature.breaks) {
                    BreakSettings()
                } else {
                    Text("Turned off in Features.").foregroundStyle(.secondary).roomy()
                }
            } header: {
                Text("Break reminders")
            } footer: {
                Footnote("Only counts time you're actually at your Mac. Waits while you're in a call, in Focus or watching something full screen, and starts over after you've been away for 5 minutes. ✓ dismisses a reminder, ↻ snoozes it for 10 minutes.")
            }

            Section {
                LabeledContent {
                    Text(nearby.peers.isEmpty ? "None nearby"
                         : nearby.peers.count == 1 ? "1 nearby" : "\(nearby.peers.count) nearby")
                } label: {
                    Label("Notch to Notch", systemImage: "dot.radiowaves.left.and.right")
                }
                .roomy()
            } footer: {
                Footnote("Always on. Other Macs running Brimly on your Wi‑Fi can send you short text messages and emoji. Nothing else: no files.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Theme

struct ThemeTab: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        Form {
            Section {
                Picker("Shape", selection: $prefs.style) {
                    ForEach(NotchStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .roomy()
                Picker("Length", selection: $prefs.length) {
                    ForEach(NotchLength.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .roomy()
            } header: {
                Text("Style")
            } footer: {
                Footnote(prefs.topBar
                    ? "Top Bar covers the whole menu bar. Press Menus on its left to slide it down and use File, Edit, View and the rest, then Hide menus to put it back."
                    : "Length is how wide the notch is when it's closed. Live activities grow from it.")
            }

            Section {
                ThemePicker(prefs: prefs)
                    .padding(.vertical, 10)
            } header: {
                Text("Theme")
            } footer: {
                Footnote("Liquid Glass and Frosted let what's behind the notch show through.")
            }

            Section {
                Toggle("Reduce motion", isOn: $prefs.reduceMotion)
                    .roomy()
            } header: {
                Text("Motion")
            } footer: {
                Footnote("Swaps the flying, bouncing and clay animations for simple fades.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Legal

struct LegalTab: View {
    @ObservedObject var state: SettingsState

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $state.legalPage) {
                Text("Privacy Policy").tag(0)
                Text("Terms of Service").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ScrollView {
                LegalDoc(doc: state.legalPage == 0 ? Legal.privacy : Legal.terms)
                    .id(state.legalPage)
                    .padding(.horizontal, 40)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
            }
        }
    }
}

struct LegalDoc: View {
    let doc: Legal.Doc

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text(doc.title).font(.system(size: 24, weight: .bold))
                Text("Last updated \(Legal.updated)").font(.callout).foregroundStyle(.secondary)
            }
            Text(doc.intro).foregroundStyle(.secondary).lineSpacing(4)
            ForEach(Array(doc.sections.enumerated()), id: \.offset) { i, s in
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.heading).font(.system(size: 15, weight: .semibold))
                    Text(s.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }
                .popIn(min(i, 6))
            }
        }
        .font(.system(size: 13))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
