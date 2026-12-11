import SwiftUI
import AppKit

// Quick Notes: a small notepad in the notch. Saved on this Mac as you type.

struct Note: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var updated = Date()

    var title: String {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let t = first.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "New note" : t
    }
}

final class NotesStore: ObservableObject {
    static let shared = NotesStore()
    static let file = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Notch/notes.json")

    @Published private(set) var notes: [Note] = []
    @Published var selected: UUID?
    private var saveWork: DispatchWorkItem?

    private init() {
        if let d = try? Data(contentsOf: Self.file), let n = try? JSONDecoder().decode([Note].self, from: d) { notes = n }
        if notes.isEmpty { notes = [Note()] }
        selected = notes.first?.id
    }

    var current: Note? { notes.first { $0.id == selected } ?? notes.first }

    func update(_ id: UUID, text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        notes[i].text = text
        notes[i].updated = Date()
        // Most recently edited first.
        if i != 0 { let n = notes.remove(at: i); notes.insert(n, at: 0) }
        save()
    }

    func add() {
        // Reuse an empty note instead of piling them up.
        if let empty = notes.first(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            selected = empty.id
            return
        }
        let n = Note()
        notes.insert(n, at: 0)
        selected = n.id
        save()
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if notes.isEmpty { notes = [Note()] }
        if selected == id { selected = notes.first?.id }
        save()
    }

    private func save() {
        saveWork?.cancel()
        let snapshot = notes
        let w = DispatchWorkItem {
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: Self.file, options: .atomic) }
        }
        saveWork = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    /// Saves straight away (when Notch quits).
    func flush() {
        saveWork?.perform()
        saveWork = nil
    }
}

struct NotesPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var store = NotesStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Button { store.add() } label: {
                    Label("New note", systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.yellow.opacity(0.22)))
                        .foregroundStyle(.yellow)
                }
                .buttonStyle(.plain)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.notes) { n in NoteRow(note: n, selected: n.id == store.current?.id) }
                    }
                }
            }
            .frame(width: 140)

            if let n = store.current {
                NoteEditor(text: n.text) { store.update(n.id, text: $0) } onEscape: { model.beginClose() }
                    .id(n.id)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
            }
        }
    }
}

private struct NoteRow: View {
    let note: Note
    let selected: Bool
    @ObservedObject var store = NotesStore.shared
    @StateObject private var hover = Flag()

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(note.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(note.updated, format: .relative(presentation: .named))
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover.on {
                Button { store.delete(note.id) } label: {
                    Image(systemName: "trash").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Delete note")
            }
        }
        .padding(.horizontal, 8).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.white.opacity(selected ? 0.15 : hover.on ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { store.selected = note.id }
        .onHover { hover.on = $0 }
    }
}

/// A plain text view: white text on nothing, focused as soon as it appears.
struct NoteEditor: NSViewRepresentable {
    var text: String
    var onChange: (String) -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.scrollerStyle = .overlay
        let tv = sv.documentView as! NSTextView
        tv.drawsBackground = false
        tv.textColor = .white
        tv.insertionPointColor = .white
        tv.font = .systemFont(ofSize: 13)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.typingAttributes = [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13)]
        tv.string = text
        tv.delegate = context.coordinator
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            tv.window?.makeKey()
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditor
        init(_ p: NoteEditor) { parent = p }
        func textDidChange(_ n: Notification) {
            if let tv = n.object as? NSTextView { parent.onChange(tv.string) }
        }
        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.onEscape(); return true }
            return false
        }
    }
}
