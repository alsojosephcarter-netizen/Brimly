import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Notch Search: finds anything on this Mac from the notch, sorted into Apps, Files, Folders,
// Downloads, Images, Videos and Music.
//
// It uses the same index as Spotlight (so it's instant and always up to date), but with its own
// look, filters and ranking. Hidden system clutter (Library caches, developer files, the insides of
// apps) is left out unless you pick "System".

enum SearchKind: String, CaseIterable {
    case all = "All", apps = "Apps", files = "Files", folders = "Folders", downloads = "Downloads",
         images = "Images", videos = "Videos", music = "Music", system = "System"

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .apps: return "app.fill"
        case .files: return "doc.fill"
        case .folders: return "folder.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .images: return "photo.fill"
        case .videos: return "film.fill"
        case .music: return "music.note"
        case .system: return "gearshape.fill"
        }
    }
}

struct SearchResult: Identifiable, Equatable {
    let id: String              // the path
    let name: String
    let url: URL
    let kinds: Set<SearchKind>  // every filter it belongs to
    let where_: String          // "Downloads", "Documents › Work"…
    let lastUsed: Date?
    let hidden: Bool            // system clutter: only shown under "System"

    static func == (a: SearchResult, b: SearchResult) -> Bool { a.id == b.id }
}

final class NotchSearch: ObservableObject {
    static let shared = NotchSearch()

    @Published var text = ""
    @Published var kind: SearchKind = .all
    @Published private(set) var results: [SearchResult] = []
    @Published private(set) var searching = false
    @Published var selected = 0

    private var query: NSMetadataQuery?
    private var gathered: Any?
    private var work: DispatchWorkItem?
    private var all: [SearchResult] = []
    private var iconCache: [String: NSImage] = [:]

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// What's shown: the current filter, best matches first.
    var shown: [SearchResult] { Array(results.prefix(40)) }

    func type(_ s: String) {
        text = s
        selected = 0
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.run() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: w)
    }

    func pick(_ k: SearchKind) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { kind = k; selected = 0; filter() }
    }

    /// Moves through the filters with ⌘← / ⌘→ (and Tab).
    func nextKind(_ d: Int) {
        let all = SearchKind.allCases
        let i = (all.firstIndex(of: kind) ?? 0) + d
        pick(all[(i + all.count) % all.count])
    }

    func move(_ d: Int) {
        guard !shown.isEmpty else { return }
        selected = min(max(selected + d, 0), shown.count - 1)
    }

    func clear() {
        query?.stop()
        text = ""
        all = []
        results = []
        selected = 0
        kind = .all
    }

    func icon(_ r: SearchResult) -> NSImage {
        if let i = iconCache[r.id] { return i }
        let i = NSWorkspace.shared.icon(forFile: r.url.path)
        iconCache[r.id] = i
        return i
    }

    // MARK: Opening

    func open(_ r: SearchResult) { NSWorkspace.shared.open(r.url) }
    func reveal(_ r: SearchResult) { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }

    // MARK: Searching

    private func run() {
        query?.stop()
        if let g = gathered { NotificationCenter.default.removeObserver(g) }
        let words = text.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { all = []; results = []; searching = false; return }

        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        // Every word has to be in the name, in any order: "tax 2025" finds "2025 Tax Return.pdf".
        let parts = words.split(separator: " ").map {
            NSPredicate(format: "kMDItemDisplayName LIKE[cd] %@", "*\($0)*")
        }
        // (Spotlight refuses an "and" of just one thing.)
        q.predicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        q.notificationBatchingInterval = 0.1
        searching = true
        gathered = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q,
                                                          queue: .main) { [weak self] _ in
            q.disableUpdates()
            self?.collect(q, words: words)
            q.stop()
        }
        query = q
        q.start()
    }

    private func collect(_ q: NSMetadataQuery, words: String) {
        guard words == text.trimmingCharacters(in: .whitespaces) else { return }
        var out: [SearchResult] = []
        var seen = Set<String>()
        let n = min(q.resultCount, 3000)
        for i in 0..<n {
            guard let it = q.result(at: i) as? NSMetadataItem,
                  let path = it.value(forAttribute: NSMetadataItemPathKey) as? String,
                  seen.insert(path).inserted else { continue }
            let name = (it.value(forAttribute: NSMetadataItemDisplayNameKey) as? String)
                ?? (path as NSString).lastPathComponent
            let type = (it.value(forAttribute: NSMetadataItemContentTypeKey) as? String).flatMap { UTType($0) }
            let used = it.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
                ?? it.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            let fromWeb = it.value(forAttribute: NSMetadataItemWhereFromsKey) != nil
            out.append(Self.make(path: path, name: name, type: type, used: used, fromWeb: fromWeb))
        }
        let lower = words.lowercased()
        out.sort { Self.score($0, lower) > Self.score($1, lower) }
        all = out
        filter()
        searching = false
    }

    private func filter() {
        results = all.filter { r in
            switch kind {
            case .system: return true
            case .all: return !r.hidden
            default: return !r.hidden && r.kinds.contains(kind)
            }
        }
    }

    private static func make(path: String, name: String, type: UTType?, used: Date?, fromWeb: Bool) -> SearchResult {
        var kinds: Set<SearchKind> = []
        let isApp = type?.conforms(to: .application) == true || type?.conforms(to: .applicationBundle) == true
        if isApp { kinds.insert(.apps) }
        else if type?.conforms(to: .folder) == true || type?.conforms(to: .directory) == true { kinds.insert(.folders) }
        else if type?.conforms(to: .image) == true { kinds.insert(.images) }
        else if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { kinds.insert(.videos) }
        else if type?.conforms(to: .audio) == true { kinds.insert(.music) }
        if !isApp && !kinds.contains(.folders) { kinds.insert(.files) }
        let downloads = home + "/Downloads/"
        if path.hasPrefix(downloads) || (fromWeb && !isApp) { kinds.insert(.downloads) }

        return SearchResult(id: path, name: name, url: URL(fileURLWithPath: path), kinds: kinds,
                            where_: place(path), lastUsed: used, hidden: isClutter(path, app: isApp))
    }

    /// Hidden from everything but "System": the parts of macOS and apps you never open yourself.
    private static func isClutter(_ path: String, app: Bool) -> Bool {
        if path.contains("/.") { return true }                              // hidden files
        if path.contains(".app/") || path.contains(".framework/") || path.contains(".bundle/") { return true }
        if path.contains("/node_modules/") || path.contains("/DerivedData/") { return true }
        if path.hasPrefix(home + "/Library/") { return true }
        if path.hasPrefix("/System/") { return !(app && (path.hasPrefix("/System/Applications/")
                                                         || path.hasPrefix("/System/Library/CoreServices/Applications/"))) }
        for p in ["/Library/", "/private/", "/usr/", "/opt/", "/bin/", "/sbin/", "/cores/", "/Volumes/Recovery"]
        where path.hasPrefix(p) { return true }
        return false
    }

    /// "Downloads", "Desktop › Files", "Applications"…
    private static func place(_ path: String) -> String {
        var dir = (path as NSString).deletingLastPathComponent
        if dir.hasPrefix(home) { dir = String(dir.dropFirst(home.count)) } else { return dir }
        let parts = dir.split(separator: "/").map(String.init)
        if parts.isEmpty { return "Home" }
        return parts.suffix(2).joined(separator: " › ")
    }

    /// Best first: exact names, then names starting with what you typed, apps, recently used.
    private static func score(_ r: SearchResult, _ q: String) -> Double {
        let name = r.name.lowercased()
        var s = 0.0
        if name == q || name == q + ".app" { s += 100 }
        else if name.hasPrefix(q) { s += 60 }
        else if name.contains(" " + q) || name.contains("-" + q) || name.contains("_" + q) { s += 35 }
        else { s += 10 }
        if r.kinds.contains(.apps) { s += 40 }
        if r.hidden { s -= 50 }
        if r.id.hasPrefix(home + "/Desktop") || r.id.hasPrefix(home + "/Documents")
            || r.id.hasPrefix(home + "/Downloads") { s += 10 }
        if let d = r.lastUsed {
            let days = -d.timeIntervalSinceNow / 86400
            s += max(0, 25 - days / 4)                   // used this week counts most
        }
        s -= Double(name.count) * 0.05                  // shorter names are closer matches
        return s
    }
}

// MARK: - The page

struct SearchPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var search = NotchSearch.shared
    @ObservedObject var fx = Currency.shared          // redraws when exchange rates arrive
    @ObservedObject var tr = Translator.shared        // redraws when a translation is ready

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.mint)
                SearchField(placeholder: "Search apps, files, folders, downloads…", text: search.text,
                            onChange: { search.type($0) },
                            onSubmit: { openSelected() },
                            onCancel: { model.beginClose() },
                            onMove: { search.move($0) },
                            onKind: { search.nextKind($0) })
                if search.searching {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.mint.opacity(0.35)))
            .popIn(0)
            .background(TranslationDownloader())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(SearchKind.allCases, id: \.self) { k in
                        Button { search.pick(k) } label: {
                            Label(k.rawValue, systemImage: k.icon)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .foregroundStyle(search.kind == k ? .black : .white.opacity(0.85))
                                .background(Capsule().fill(search.kind == k ? Color.mint : Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .popIn(1)

            if let q = EmojiSearch.query(search.text) {
                EmojiResults(query: q) { pickEmoji($0) }
            } else if let a = Calc.answer(search.text) {
                AnswerCard(a: a) { copyAnswer(a) }
                if a.word == nil { results }
            } else {
                results
            }
        }
        .onAppear { if !search.text.isEmpty { search.type(search.text) } }
    }

    @ViewBuilder var results: some View {
        let list = search.shown
        if search.text.trimmingCharacters(in: .whitespaces).isEmpty {
            hint("Type to search everything on this Mac", "↑↓ to choose · Return to open · Tab to change filter")
        } else if list.isEmpty && !search.searching && Calc.answer(search.text) != nil {
            EmptyView()
        } else if list.isEmpty && !search.searching {
            hint("Nothing found" + (search.kind == .all || search.kind == .system ? "" : " in \(search.kind.rawValue)"),
                 search.kind == .system ? "" : "Try “All”, or “System” to include hidden system files")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: TB.on ? [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                                             : [GridItem(.flexible())], spacing: 1) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                            ResultRow(search: search, r: r, selected: i == search.selected) {
                                search.selected = i
                                openSelected()
                            }
                            .id(r.id)
                        }
                    }
                }
                .onChange(of: search.selected) { _, i in
                    guard i < list.count else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(list[i].id, anchor: nil) }
                }
            }
        }
    }

    func hint(_ a: String, _ b: String) -> some View {
        VStack(spacing: 4) {
            Text(a).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            if !b.isEmpty { Text(b).font(.system(size: 10)).foregroundStyle(.white.opacity(0.4)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .popIn(2)
    }

    /// A sum or conversion: Return copies the answer instead of opening a file.
    private func copyAnswer(_ a: Calc.Answer) {
        if let w = a.word {
            // A definition: open the full entry in the Dictionary app.
            if let u = URL(string: "dict://" + (w.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? w)) {
                NSWorkspace.shared.open(u)
            }
            model.beginClose()
            return
        }
        if let d = a.download {
            let p = d.split(separator: "|").map(String.init)
            if p.count == 2 { Translator.shared.download = (p[0], p[1]) }
            return
        }
        guard !a.copy.isEmpty else { return }
        model.copy(.text(a.copy))
        model.beginClose()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            model.show(LiveActivity(key: "calc-copied", icon: "equal.circle.fill", color: .mint,
                                    title: "Copied \(a.copy)", duration: 2))
        }
    }

    private func pickEmoji(_ e: String) {
        EmojiSearch.used(e)
        model.copy(.text(e))
        model.beginClose()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            model.show(LiveActivity(key: "calc-copied", icon: "face.smiling.inverse", color: .yellow,
                                    title: "Copied \(e)", duration: 2))
        }
    }

    private func openSelected() {
        if let q = EmojiSearch.query(search.text) {
            if let first = EmojiSearch.find(q).first { pickEmoji(first.id) }
            return
        }
        if let a = Calc.answer(search.text) { copyAnswer(a); return }
        let list = search.shown
        guard search.selected < list.count else { return }
        search.open(list[search.selected])
        model.beginClose()
    }
}

/// The answer to a sum or conversion, above the search results.
private struct AnswerCard: View {
    let a: Calc.Answer
    let copy: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        if a.word != nil { definition } else { value }
    }

    var definition: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "character.book.closed.fill").font(.system(size: 14)).foregroundStyle(.mint)
                Text(a.detail).font(.system(size: 15, weight: .bold, design: .serif))
                Spacer()
                Button(action: copy) {
                    Text("Open in Dictionary ↩").font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                Text(a.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                    .lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.mint.opacity(0.1)))
    }

    var value: some View {
        Button(action: copy) {
            HStack(spacing: 10) {
                Image(systemName: a.translated ? "character.bubble.fill" : a.note?.contains("ECB") == true ? "dollarsign.arrow.circlepath" : "equal.circle.fill")
                    .font(.system(size: 18)).foregroundStyle(.mint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(a.detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    Text(a.text).font(.system(size: a.translated ? 17 : 20, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(a.translated ? 3 : 1).minimumScaleFactor(0.5)
                        .textSelection(.enabled)
                    if let n = a.note { Text(n).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if !a.copy.isEmpty { Text(hover.on ? "Click to copy" : "Return to copy")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5)) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, a.translated ? 8 : 0)
            .frame(minHeight: a.note == nil ? 50 : 60)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.mint.opacity(hover.on ? 0.2 : 0.13)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }
}

private struct ResultRow: View {
    @ObservedObject var search: NotchSearch
    let r: SearchResult
    let selected: Bool
    let open: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: search.icon(r)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(r.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(r.where_).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if hover.on || selected {
                Button { search.reveal(r) } label: {
                    Image(systemName: "folder").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24, height: 20)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(selected ? 0.16 : hover.on ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture(perform: open)
        // Drag a result straight into another app, like from Finder.
        .onDrag { NSItemProvider(contentsOf: r.url) ?? NSItemProvider() }
    }
}

/// The search box: NotchBrowse's field plus ↑↓ to choose a result and Tab to change filter.
struct SearchField: NSViewRepresentable {
    var placeholder: String
    var text: String
    var onChange: (String) -> Void
    var onSubmit: () -> Void
    var onCancel: () -> Void
    var onMove: (Int) -> Void
    var onKind: (Int) -> Void
    /// Bump to replace what's in the field even while it's being typed in (WispAI clears it after sending).
    var reset = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> AddressTextField {
        let f = AddressTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13, weight: .medium)
        f.textColor = .white
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.4),
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        ])
        f.stringValue = text
        f.delegate = context.coordinator
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            f.window?.makeKey()
            f.window?.makeFirstResponder(f)
        }
        return f
    }

    func updateNSView(_ f: AddressTextField, context: Context) {
        context.coordinator.parent = self
        if reset != context.coordinator.lastReset {
            context.coordinator.lastReset = reset
            f.stringValue = text
        } else if f.currentEditor() == nil && f.stringValue != text { f.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        var lastReset = 0
        init(_ p: SearchField) { parent = p; lastReset = p.reset }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.onChange(f.stringValue) }
        }

        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.insertTab(_:)): parent.onKind(1)
            case #selector(NSResponder.insertBacktab(_:)): parent.onKind(-1)
            default: return false
            }
            return true
        }
    }
}
