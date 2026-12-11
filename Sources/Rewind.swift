import SwiftUI
import AppKit

// Rewind: a timeline of what you did today (songs played, files downloaded, screenshots, things
// you copied, apps you opened, websites in NotchBrowse). Tap anything to get it back.
// Only today is kept, on this Mac. It starts fresh each day.

struct RewindEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case song, download, screenshot, copy, file, app, web }
    var id = UUID()
    var time = Date()
    let kind: Kind
    let title: String
    var detail = ""
    /// What brings it back: a file path, an app path, a web address, copied text, or a song id.
    let ref: String
    var player = ""

    var icon: String {
        switch kind {
        case .song: return "music.note"
        case .download: return "arrow.down.circle.fill"
        case .screenshot: return "camera.viewfinder"
        case .copy: return "doc.on.doc.fill"
        case .file: return "doc.fill"
        case .app: return "app.fill"
        case .web: return "globe"
        }
    }

    var color: Color {
        switch kind {
        case .song: return .pink
        case .download: return .blue
        case .screenshot: return .white
        case .copy, .file: return .orange
        case .app: return .purple
        case .web: return .cyan
        }
    }
}

final class Rewind: ObservableObject {
    static let shared = Rewind()
    weak var model: NotchModel?
    @Published private(set) var entries: [RewindEntry] = []      // newest first
    @Published var filter: RewindEntry.Kind? = nil
    private let key = "rewind.today"
    private var saveWork: DispatchWorkItem?

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([RewindEntry].self, from: data) {
            entries = list.filter { Calendar.current.isDateInToday($0.time) }
        }
    }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let url = app.bundleURL, app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  app.activationPolicy == .regular else { return }
            self?.add(RewindEntry(kind: .app, title: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                  ref: url.path))
        }
    }

    var shown: [RewindEntry] { filter.map { f in entries.filter { $0.kind == f } } ?? entries }

    func add(_ e: RewindEntry) {
        guard Prefs.shared.rewind else { return }
        var list = entries.filter { Calendar.current.isDateInToday($0.time) }
        // Switching back and forth between two apps isn't worth a new line each time.
        if e.kind == .app, let lastApp = list.first(where: { $0.kind == .app }), lastApp.ref == e.ref { return }
        if e.kind == .app, list.prefix(3).contains(where: { $0.kind == .app && $0.ref == e.ref
                                                          && e.time.timeIntervalSince($0.time) < 60 }) { return }
        // The same thing again soon after: move it to the top instead of repeating it.
        if let i = list.firstIndex(where: { $0.kind == e.kind && $0.ref == e.ref }),
           e.time.timeIntervalSince(list[i].time) < 120 || e.kind != .app {
            list.remove(at: i)
        }
        list.insert(e, at: 0)
        entries = Array(list.prefix(400))
        save()
    }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func save() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let data = try? JSONEncoder().encode(self.entries) else { return }
            UserDefaults.standard.set(data, forKey: self.key)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: Getting it back

    func restore(_ e: RewindEntry) {
        guard let m = model else { return }
        switch e.kind {
        case .song:
            m.playAgain(e)
        case .download, .screenshot, .file:
            let url = URL(fileURLWithPath: e.ref)
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                m.show(LiveActivity(key: "rewind", icon: "questionmark.folder.fill", color: .orange,
                                    title: "File's gone", detail: "Moved or deleted", duration: 2))
            }
        case .copy:
            m.copy(.text(e.ref))
            m.show(LiveActivity(key: "rewind", icon: "doc.on.doc.fill", color: .orange,
                                title: "Copied again", detail: String(e.title.prefix(28)), duration: 1.6))
        case .app:
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: e.ref), configuration: .init())
        case .web:
            if let u = URL(string: e.ref) { Browser.shared.open(u) }
        }
    }
}

extension NotchModel {
    /// Plays a song from Rewind again in the app it was playing in.
    func playAgain(_ e: RewindEntry) {
        func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let src: String
        if e.player == "Spotify", e.ref.hasPrefix("spotify:") {
            src = "tell application \"Spotify\" to play track \"\(q(e.ref))\""
        } else {
            src = """
            tell application "Music"
                set hits to (every track of library playlist 1 whose name is "\(q(e.title))" and artist is "\(q(e.detail))")
                if (count of hits) is 0 then return "missing"
                play item 1 of hits
                return "ok"
            end tell
            """
        }
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue
        if err != nil || out == "missing" {
            show(LiveActivity(key: "rewind", icon: "music.note", color: .pink, title: "Couldn't play it",
                              detail: e.player == "Music" ? "Not in your library" : e.player, duration: 2.2))
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.readMedia() }
        }
    }
}

// MARK: - Page

struct RewindPage: View {
    @ObservedObject var rewind = Rewind.shared

    static let filters: [(RewindEntry.Kind?, String)] = [
        (nil, "All"), (.song, "Songs"), (.app, "Apps"), (.copy, "Copied"), (.download, "Files"), (.web, "Web"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Array(Self.filters.enumerated()), id: \.offset) { _, f in
                    let on = rewind.filter == f.0
                    Text(f.1)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(on ? 0.22 : 0.06)))
                        .foregroundStyle(.white.opacity(on ? 1 : 0.6))
                        .contentShape(Capsule())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                // Files covers downloads and screenshots together.
                                rewind.filter = f.0
                            }
                        }
                }
            }
            let list = rewind.filter == .download
                ? rewind.entries.filter { [.download, .screenshot, .file].contains($0.kind) }
                : rewind.shown
            if list.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 22)).foregroundStyle(.teal)
                    Text(rewind.entries.isEmpty ? "Nothing yet today" : "Nothing here yet")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                            RewindRow(entry: e, first: i == 0, last: i == list.count - 1)
                                .popIn(min(i, 6), after: 0.03)
                        }
                    }
                }
            }
        }
    }
}

struct RewindRow: View {
    let entry: RewindEntry
    let first: Bool
    let last: Bool
    @StateObject private var hover = Flag()

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        HStack(spacing: 8) {
            Text(Self.clock.string(from: entry.time))
                .font(.system(size: 9, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 44, alignment: .trailing)
            // The timeline: a thin line with a dot for each moment.
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(first ? 0 : 0.15)).frame(width: 1.5)
                    Rectangle().fill(Color.white.opacity(last ? 0 : 0.15)).frame(width: 1.5)
                }
                Circle().fill(entry.color).frame(width: 7, height: 7)
                    .scaleEffect(hover.on ? 1.4 : 1)
            }
            .frame(width: 10)
            Image(systemName: entry.icon).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(entry.color).frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                if !entry.detail.isEmpty {
                    Text(entry.detail).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: actionIcon).font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(hover.on ? 0.8 : 0))
        }
        .frame(height: 28)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(hover.on ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover.on = h } }
        .onTapGesture { Rewind.shared.restore(entry) }
        .help(helpText)
    }

    var actionIcon: String {
        switch entry.kind {
        case .song: return "play.fill"
        case .copy: return "doc.on.doc"
        case .app, .web: return "arrow.up.forward"
        default: return "magnifyingglass"
        }
    }

    var helpText: String {
        switch entry.kind {
        case .song: return "Play again"
        case .copy: return "Copy again"
        case .app: return "Open"
        case .web: return "Open in NotchBrowse"
        default: return "Show in Finder"
        }
    }
}
