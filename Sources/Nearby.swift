import SwiftUI
import AppKit
import Network
import UniformTypeIdentifiers

// Notch to Notch: finds other Macs running Notch on the same Wi‑Fi (Bonjour) and lets you
// chat with them in one group chat: every Notch on the network is in it. Text and emoji
// only: no files, no nudges.

struct Peer: Identifiable, Hashable {
    let id: String          // the other Notch's install id
    let name: String
    let endpoint: NWEndpoint
}

final class Nearby: ObservableObject {
    static let shared = Nearby()
    static let service = "_notchapp._tcp"
    /// Longest message, in characters.
    static let maxText = 300
    static let emoji = ["❤️", "😂", "🔥", "👍", "😮"]

    weak var model: NotchModel?
    @Published private(set) var peers: [Peer] = []

    let myID: String
    let myName = Host.current().localizedName ?? "Mac"
    private var listener: NWListener?
    private var browser: NWBrowser?
    private let q = DispatchQueue(label: "notch.nearby")

    private var lastFrom: [String: Date] = [:]                       // rate limit per sender
    /// The Wi‑Fi group chat for this session (kept in memory only, never saved).
    @Published private(set) var group: [ChatLine] = []

    private init() {
        if let id = UserDefaults.standard.string(forKey: "n2n.id") {
            myID = id
        } else {
            myID = UUID().uuidString
            UserDefaults.standard.set(myID, forKey: "n2n.id")
        }
    }

    // MARK: Finding each other

    func stop() {
        q.async { [weak self] in
            self?.listener?.cancel(); self?.listener = nil
            self?.browser?.cancel(); self?.browser = nil
        }
        DispatchQueue.main.async { self.peers = [] }
    }

    func start() {
        guard Prefs.shared.isOn(Feature.nearby), listener == nil else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        do {
            let l = try NWListener(using: params)
            l.service = NWListener.Service(name: myName, type: Self.service,
                                           txtRecord: NWTXTRecord(["id": myID, "name": myName]))
            l.newConnectionHandler = { [weak self] c in self?.receive(on: c) }
            l.stateUpdateHandler = { s in NSLog("Notch N2N listener: %@", "\(s)") }
            l.start(queue: q)
            listener = l
        } catch {
            NSLog("Notch N2N listener failed: %@", "\(error)")
        }

        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in self?.update(results) }
        b.stateUpdateHandler = { s in NSLog("Notch N2N browser: %@", "\(s)") }
        b.start(queue: q)
        browser = b
        // Self-test only: send a message to every Notch found (NOTCH_N2N_SEND).
        if let t = ProcessInfo.processInfo.environment["NOTCH_N2N_SEND"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                self.sendToGroup(t)
            }
        }
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [String: Peer] = [:]
        for r in results {
            guard case .bonjour(let txt) = r.metadata, let id = txt["id"], id != myID else { continue }
            var name = txt["name"] ?? "Mac"
            if case .service(let n, _, _, _) = r.endpoint, txt["name"] == nil { name = n }
            found[id] = Peer(id: id, name: name, endpoint: r.endpoint)
        }
        let list = found.values.sorted { $0.name < $1.name }
        DispatchQueue.main.async {
            let before = Set(self.peers.map(\.id))
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { self.peers = list }
            self.model?.objectWillChange.send()
            for p in list where !before.contains(p.id) { NSLog("Notch N2N found %@", p.name) }
        }
    }

    // MARK: Sending

    /// Sends a text message (or a single emoji) to every Notch on this network.
    func sendToGroup(_ raw: String) {
        let text = Self.cleanText(raw)
        guard !text.isEmpty, !peers.isEmpty else { return }
        for p in peers { send(["t": "msg", "text": text], to: p) }
        remember(ChatLine(mine: true, name: myName, text: text))
        // On the Notch to Notch page the message shows in the chat; elsewhere, confirm it.
        if let m = model, !(m.expanded && m.page == .nearby) {
            m.show(LiveActivity(key: "n2n-sent", icon: "paperplane.fill", color: .cyan,
                                title: peers.count == 1 ? "Sent to \(peers[0].name)" : "Sent to \(peers.count) Macs",
                                detail: text, duration: 1.6))
        }
    }

    private func remember(_ line: ChatLine) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            group.append(line)
            if group.count > 50 { group.removeFirst(group.count - 50) }
        }
    }

    /// One line, no control characters, at most maxText characters.
    static func cleanText(_ s: String) -> String {
        let flat = s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        return String(flat.trimmingCharacters(in: .whitespaces).prefix(maxText))
    }

    private func send(_ msg: [String: String], to p: Peer) {
        var m = msg
        m["from"] = myID
        m["name"] = myName
        guard let body = try? JSONSerialization.data(withJSONObject: m) else { return }
        var frame = Data()
        var len = UInt32(body.count).bigEndian
        frame.append(Data(bytes: &len, count: 4))
        frame.append(body)

        let c = NWConnection(to: p.endpoint, using: .tcp)
        c.stateUpdateHandler = { s in
            if case .failed(let e) = s { NSLog("Notch N2N send to %@ failed: %@", p.name, "\(e)"); c.cancel() }
        }
        c.start(queue: q)
        c.send(content: frame, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { e in
            if let e { NSLog("Notch N2N send error: %@", "\(e)") }
            // Wait for the other side to hang up, then close.
            c.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in c.cancel() }
        })
        q.asyncAfter(deadline: .now() + 90) { c.cancel() }
    }

    // MARK: Receiving

    private func receive(on c: NWConnection) {
        c.start(queue: q)
        q.asyncAfter(deadline: .now() + 90) { c.cancel() }
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ soFar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = soFar
            if let data { buf.append(data) }
            if buf.count >= 4 {
                let len = Int(buf.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
                if len > 16 * 1024 { c.cancel(); return }                  // far too big for a message, ignore
                if buf.count >= 4 + len {
                    let body = buf.subdata(in: 4..<(4 + len))
                    c.cancel()
                    if let m = try? JSONSerialization.jsonObject(with: body) as? [String: String] {
                        DispatchQueue.main.async { self.handle(m) }
                    }
                    return
                }
            }
            if done || err != nil { c.cancel(); return }
            self.read(c, buf)
        }
    }

    private func handle(_ m: [String: String]) {
        guard let t = m["t"], let from = m["from"], from != myID, let model else { return }
        let name = String((m["name"] ?? "Someone").prefix(40))
        NSLog("Notch N2N got %@ from %@", t, name)
        let peer = peers.first { $0.id == from }

        // Text and emoji only. Anything else (files, nudges from older versions) is ignored.
        guard t == "msg" || t == "emoji" else { return }
        // At most one a second from each Mac, so nobody can spam your notch.
        if let last = lastFrom[from], Date().timeIntervalSince(last) < 1 { return }
        lastFrom[from] = Date()
        let text = Self.cleanText(m["text"] ?? m["emoji"] ?? "")
        guard !text.isEmpty else { return }
        remember(ChatLine(mine: false, name: name, text: text))
        if model.expanded && model.page == .nearby { return }      // already reading the chat
        model.show(LiveActivity(
            key: "n2n-msg", style: .banner, icon: "bubble.left.fill", color: .cyan,
            title: name, detail: "Wi‑Fi group chat · tap to reply", body: text,
            duration: 6, tap: { [weak model] in
                guard let model else { return }
                model.open(.nearby)
            }))
    }

    /// A safe file name: no folders, no hidden files.
    static func clean(_ name: String) -> String {
        var n = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while n.hasPrefix(".") { n.removeFirst() }
        n = String(n.prefix(120))
        return n.isEmpty ? "File" : n
    }

    static func unique(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name)
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)")
            i += 1
        }
        return url
    }
}

struct ChatLine: Identifiable, Hashable {
    let id = UUID()
    let mine: Bool
    let name: String
    let text: String
}

// MARK: - Page

struct NearbyPage: View {
    @ObservedObject var nearby = Nearby.shared

    var body: some View {
        if nearby.peers.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 24, weight: .semibold)).foregroundStyle(.cyan)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                Text("Looking for other Macs running Brimly…").font(.system(size: 12, weight: .semibold))
                Text("Everyone running Brimly on the same Wi‑Fi joins one group chat.")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GroupChat()
        }
    }
}

/// One group chat for every Notch on this Wi‑Fi.
struct GroupChat: View {
    @ObservedObject var nearby = Nearby.shared
    @StateObject private var draft = DraftText()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "person.3.fill").foregroundStyle(.cyan).font(.system(size: 11))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Wi‑Fi group · \(nearby.peers.count + 1) here").font(.system(size: 12, weight: .semibold))
                    Text((["You"] + nearby.peers.map(\.name)).joined(separator: ", "))
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer()
                ForEach(Nearby.emoji, id: \.self) { e in
                    EmojiButton(emoji: e) { nearby.sendToGroup(e) }
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        if nearby.group.isEmpty {
                            Text("Say hi to everyone on this Wi‑Fi 👋")
                                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                                .frame(maxWidth: .infinity).padding(.top, 8)
                        }
                        ForEach(nearby.group) { l in
                            HStack(alignment: .bottom) {
                                if l.mine { Spacer(minLength: 40) }
                                VStack(alignment: l.mine ? .trailing : .leading, spacing: 1) {
                                    if !l.mine {
                                        Text(l.name).font(.system(size: 8, weight: .semibold))
                                            .foregroundStyle(.cyan.opacity(0.8)).padding(.leading, 9)
                                    }
                                    Text(l.text).font(.system(size: 11)).lineLimit(3)
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(l.mine ? Color.cyan.opacity(0.35) : Color.white.opacity(0.1)))
                                }
                                if !l.mine { Spacer(minLength: 40) }
                            }
                            .id(l.id)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .onAppear { if let last = nearby.group.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: nearby.group.count) {
                    if let last = nearby.group.last {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            HStack(spacing: 6) {
                SearchField(placeholder: "Message everyone…", text: draft.text,
                            onChange: { draft.text = $0 },
                            onSubmit: { send() },
                            onCancel: { nearby.model?.beginClose() },
                            onMove: { _ in }, onKind: { _ in }, reset: draft.clear)
                Text("\(draft.text.count)/\(Nearby.maxText)").font(.system(size: 8))
                    .foregroundStyle(.white.opacity(draft.text.count > Nearby.maxText - 30 ? 0.6 : 0))
                SmallIcon("arrow.up") { send() }.help("Send to everyone")
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
        }
    }

    private func send() {
        let t = draft.text
        guard !Nearby.cleanText(t).isEmpty else { return }
        nearby.sendToGroup(t)
        draft.text = ""
        draft.clear += 1
    }
}

struct EmojiButton: View {
    let emoji: String
    let action: () -> Void
    @StateObject private var tapped = Flag()

    var body: some View {
        Button {
            action()
            withAnimation(.spring(response: 0.2, dampingFraction: 0.4)) { tapped.on = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { tapped.on = false }
            }
        } label: {
            Text(emoji).font(.system(size: 16))
                .frame(width: 28, height: 26)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .scaleEffect(tapped.on ? 1.35 : 1)
        }
        .buttonStyle(.plain)
    }
}
