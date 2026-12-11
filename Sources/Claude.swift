import SwiftUI
import AppKit

// Claude in the notch: see what each Claude Code session is doing, answer its permission prompts
// with Allow / Deny, and start new tasks.
//
// How it works: Claude Code runs "hooks" (small commands) at each step. Notch adds its own hook,
// notch-hook, to ~/.claude/settings.json when you connect it. The hook passes each event to Notch
// over a private socket that only your user account can open. For a permission prompt the hook
// waits for your answer in the notch. If Notch isn't running or you don't answer, the hook gives
// up and Claude Code asks you the normal way, so nothing can get stuck.

/// The AI app the notch's AI button opens. Claude Code gets live progress and Allow / Deny;
/// Codex and Cursor can be started from the notch.
enum AITool: String, CaseIterable, Identifiable {
    case claude = "Claude Code", codex = "Codex", cursor = "Cursor", wisp = "WispAI"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .cursor: return "cursorarrow.rays"
        case .wisp: return "sparkles"
        }
    }
    var color: Color {
        switch self {
        case .claude: return ClaudeHub.orange
        case .codex: return Color(white: 0.92)
        case .cursor: return .cyan
        case .wisp: return WispEngine.purple
        }
    }
}

struct ClaudeSession: Identifiable, Equatable {
    enum State { case idle, working, waiting, done }
    let id: String
    var cwd: String
    var host: String?            // the app it runs in: /Applications/Terminal.app…
    var state: State = .idle
    var title = ""               // what you asked it
    var step = ""                // what it's doing right now
    var updated = Date()
    var tool: AITool = .claude

    var name: String { tool == .claude ? "Claude" : tool.rawValue }
    var project: String { cwd.isEmpty ? name : (cwd as NSString).lastPathComponent }
    var hostName: String? { host.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") } }
}

struct ClaudeAsk: Identifiable, Equatable {
    let id: String               // our own id
    let session: String
    let toolUse: String?
    let tool: String
    let what: String             // one line: "Run a command"
    let full: String             // exactly what's being approved
    let fd: Int32
    var cursor = false           // answered in Cursor's format
    let at = Date()
    static func == (a: ClaudeAsk, b: ClaudeAsk) -> Bool { a.id == b.id }
}

final class ClaudeHub: ObservableObject {
    static let shared = ClaudeHub()
    weak var model: NotchModel?
    /// Opens the notch on the Claude page (set by the app).
    var openPage: (() -> Void)?

    @Published private(set) var sessions: [ClaudeSession] = []
    @Published private(set) var asks: [ClaudeAsk] = []
    @Published private(set) var installed = false
    @Published var task = ""
    @Published var project: String? = UserDefaults.standard.string(forKey: "claude.project")
    @Published var message: String?

    static let dir = NSHomeDirectory() + "/Library/Application Support/Notch"
    static let sockPath = dir + "/claude.sock"
    static let hookPath = dir + "/notch-hook"
    static let settingsPath = NSHomeDirectory() + "/.claude/settings.json"
    static let orange = Color(red: 0.85, green: 0.47, blue: 0.34)

    private var listenFD: Int32 = -1
    private var sweep: Timer?

    var working: [ClaudeSession] { sessions.filter { $0.state == .working || $0.state == .waiting } }
    /// Sessions worth a card under the open notch.
    var shown: [ClaudeSession] {
        sessions.filter { s in s.state != .idle || asks.contains(where: { $0.session == s.id }) }
            .sorted { $0.updated > $1.updated }
    }
    var recentProjects: [String] {
        UserDefaults.standard.stringArray(forKey: "claude.projects") ?? []
    }

    // MARK: Start

    func start() {
        installed = Self.readInstalled()
        if installed || cursorInstalled { copyHelper() }   // keep the copy up to date with this build
        listen()
        sweep = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tidy() }
    }

    // MARK: Socket

    private func listen() {
        try? FileManager.default.createDirectory(atPath: Self.dir, withIntermediateDirectories: true)
        unlink(Self.sockPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(Self.sockPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); return }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in for (i, b) in bytes.enumerated() { p[i] = b } }
        let old = umask(0o077)                 // the socket is only for you
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard ok == 0, Darwin.listen(fd, 16) == 0 else { close(fd); NSLog("Claude: can't listen"); return }
        chmod(Self.sockPath, 0o600)
        listenFD = fd
        Thread.detachNewThread { [weak self] in
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { if errno == EINTR { continue }; break }
                var nosig: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
                // Only accept connections from programs running as you.
                var uid: uid_t = 0, gid: gid_t = 0
                if getpeereid(c, &uid, &gid) != 0 || uid != getuid() { close(c); continue }
                DispatchQueue.global().async { self?.read(c) }
            }
        }
    }

    private func read(_ c: Int32) {
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while data.count < 8_000_000 {
            let n = Darwin.read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
            if buf[n - 1] == 0x0A { break }        // one message per line
        }
        guard let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hook = msg["hook"] as? [String: Any] else { close(c); return }
        let host = msg["host"] as? String
        let waits = hook["hook_event_name"] as? String == "PermissionRequest" || msg["wait"] as? Bool == true
        if !waits { close(c) }
        DispatchQueue.main.async { self.handle(hook, host: host, fd: waits ? c : -1) }
    }

    // MARK: Events

    private var recent: [String: Date] = [:]

    func handle(_ h: [String: Any], host: String?, fd: Int32) {
        if h["cursor_version"] != nil { handleCursor(h, host: host, fd: fd); return }
        let event = h["hook_event_name"] as? String ?? ""
        let sid = h["session_id"] as? String ?? "unknown"
        var s = sessions.first { $0.id == sid } ?? ClaudeSession(id: sid, cwd: h["cwd"] as? String ?? "", host: host)
        if let cwd = h["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
        if let host { s.host = host }
        s.updated = Date()
        let tool = h["tool_name"] as? String ?? ""
        let input = h["tool_input"] as? [String: Any] ?? [:]

        switch event {
        case "SessionStart":
            if s.state == .done { s.state = .idle }
        case "UserPromptSubmit":
            let p = (h["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            s.title = String(p.split(separator: "\n").first ?? "")
            s.state = .working
            s.step = "Thinking…"
        case "PreToolUse":
            s.state = .working
            s.step = Self.describe(tool, input).step
        case "PostToolUse", "PostToolUseFailure":
            if let id = h["tool_use_id"] as? String { drop { $0.toolUse == id } }
            s.state = .working
        case "PermissionRequest":
            // Live activity switched off: hand it straight back so Claude Code asks as usual.
            if !Prefs.shared.isOn(.claude) {
                if fd >= 0 { close(fd) }
                s.state = .waiting
                s.step = "Needs your OK in \(s.hostName ?? "Claude")"
                break
            }
            let d = Self.describe(tool, input)
            let ask = ClaudeAsk(id: UUID().uuidString, session: sid, toolUse: h["tool_use_id"] as? String,
                                tool: tool, what: d.ask, full: d.full, fd: fd)
            asks.append(ask)
            s.state = .waiting
            s.step = d.ask
            showAsk(ask, session: s)
        case "Notification":
            let kind = h["notification_type"] as? String ?? ""
            let text = h["message"] as? String ?? ""
            if kind == "idle_prompt" || text.lowercased().contains("waiting for your input") {
                s.state = .waiting
                s.step = "Waiting for you"
            } else if kind == "permission_prompt" || text.lowercased().contains("permission") {
                // Claude Code is asking in its own window (you chose to answer there, or no hook ran).
                if !asks.contains(where: { $0.session == sid }) {
                    s.state = .waiting
                    s.step = "Needs your OK in \(s.hostName ?? "Claude")"
                }
            }
        case "Stop":
            drop { $0.session == sid }
            s.state = .done
            s.step = "Done"
            announceDone(s)
        case "StopFailure":
            drop { $0.session == sid }
            s.state = .done
            s.step = "Stopped with an error"
        case "SessionEnd":
            drop { $0.session == sid }
            sessions.removeAll { $0.id == sid }
            model?.objectWillChange.send()
            return
        default: break
        }
        if let i = sessions.firstIndex(where: { $0.id == sid }) { sessions[i] = s } else { sessions.append(s) }
        remember(s.cwd)
        model?.objectWillChange.send()
    }

    /// Plain words for what Claude is doing, and the exact thing a permission prompt approves.
    static func describe(_ tool: String, _ i: [String: Any]) -> (step: String, ask: String, full: String) {
        func str(_ k: String) -> String { i[k] as? String ?? "" }
        func file(_ k: String) -> String { (str(k) as NSString).lastPathComponent }
        switch tool {
        case "Bash":
            let c = str("command")
            let d = str("description")
            return (d.isEmpty ? c : d, "Run a command", c)
        case "Edit", "MultiEdit":
            return ("Editing \(file("file_path"))", "Edit \(file("file_path"))", str("file_path"))
        case "Write":
            let preview = str("content").split(separator: "\n", omittingEmptySubsequences: false).prefix(12).joined(separator: "\n")
            return ("Writing \(file("file_path"))", "Create \(file("file_path"))", str("file_path") + "\n\n" + preview)
        case "NotebookEdit":
            return ("Editing \(file("notebook_path"))", "Edit \(file("notebook_path"))", str("notebook_path"))
        case "Read": return ("Reading \(file("file_path"))", "Read \(file("file_path"))", str("file_path"))
        case "Grep": return ("Searching for \(str("pattern"))", "Search files", str("pattern"))
        case "Glob": return ("Finding \(str("pattern"))", "Find files", str("pattern"))
        case "WebFetch":
            let host = URL(string: str("url"))?.host ?? str("url")
            return ("Reading \(host)", "Open \(host)", str("url"))
        case "WebSearch": return ("Searching the web", "Search the web", str("query"))
        case "Task", "Agent":
            return ("Running a helper: \(str("description"))", "Start a helper agent", str("prompt"))
        case "TodoWrite": return ("Planning", "Update its task list", "")
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
                let name = parts.last.map(String.init) ?? tool
                let args = (try? JSONSerialization.data(withJSONObject: i, options: [.prettyPrinted, .sortedKeys]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? ""
                return ("Using \(name)", "Use \(name)", "\(tool)\n\(args)")
            }
            let args = (try? JSONSerialization.data(withJSONObject: i, options: [.prettyPrinted, .sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return ("Using \(tool)", "Use \(tool)", args)
        }
    }

    // MARK: Cursor

    /// Cursor's agent hooks (~/.cursor/hooks.json). Cursor also runs the Claude Code hooks from
    /// ~/.claude/settings.json, so the same event can arrive twice: repeats are ignored.
    func handleCursor(_ h: [String: Any], host: String?, fd: Int32) {
        let event = h["hook_event_name"] as? String ?? ""
        let sid = (h["conversation_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? h["session_id"] as? String ?? "cursor"
        let tool = h["tool_name"] as? String ?? ""
        let input = h["tool_input"] as? [String: Any] ?? [:]
        let detail = (h["tool_use_id"] as? String) ?? (h["prompt"] as? String) ?? (h["command"] as? String)
            ?? (h["file_path"] as? String) ?? ""
        let key = "\(sid)|\(event)|\(detail)"
        let now = Date()
        recent = recent.filter { now.timeIntervalSince($0.value) < 3 }
        if fd < 0, recent[key] != nil { return }
        recent[key] = now

        var s = sessions.first { $0.id == sid } ?? ClaudeSession(id: sid, cwd: "", host: host)
        s.tool = .cursor
        if let cwd = h["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
        else if s.cwd.isEmpty, let root = (h["workspace_roots"] as? [String])?.first { s.cwd = root }
        if let host { s.host = host }
        s.updated = now

        switch event {
        case "sessionStart":
            if s.state == .done { s.state = .idle }
        case "beforeSubmitPrompt":
            let p = (h["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            s.title = String(p.split(separator: "\n").first ?? "")
            s.state = .working
            s.step = "Thinking…"
        case "preToolUse":
            s.state = .working
            s.step = Self.describeCursor(tool, input).step
        case "postToolUse", "postToolUseFailure", "afterShellExecution", "afterMCPExecution":
            if s.state != .done { s.state = .working }
        case "afterFileEdit":
            s.state = .working
            s.step = "Edited \(((h["file_path"] as? String ?? "") as NSString).lastPathComponent)"
        case "beforeShellExecution", "beforeMCPExecution":
            let shell = event == "beforeShellExecution"
            let what = shell ? "Run a command" : "Use \(tool)"
            let full: String = shell ? (h["command"] as? String ?? "")
                : (h["tool_input"] as? String) ?? ((try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "")
            s.state = .working
            s.step = shell ? (h["command"] as? String ?? "Running a command") : "Using \(tool)"
            guard fd >= 0 else { break }
            guard Prefs.shared.isOn(.claude) else { close(fd); break }   // live activity off: Cursor decides
            var ask = ClaudeAsk(id: UUID().uuidString, session: sid, toolUse: h["tool_use_id"] as? String,
                                tool: shell ? "Shell" : tool, what: what, full: full, fd: fd)
            ask.cursor = true
            asks.append(ask)
            s.state = .waiting
            s.step = what
            if let i = sessions.firstIndex(where: { $0.id == sid }) { sessions[i] = s } else { sessions.append(s) }
            showAsk(ask, session: s)
            model?.objectWillChange.send()
            return
        case "stop":
            drop { $0.session == sid }
            let status = h["status"] as? String ?? "completed"
            s.state = .done
            s.step = status == "completed" ? "Done" : status == "aborted" ? "Stopped" : "Stopped with an error"
            announceDone(s)
        case "sessionEnd":
            drop { $0.session == sid }
            sessions.removeAll { $0.id == sid }
            model?.objectWillChange.send()
            return
        default: break
        }
        if fd >= 0 { close(fd) }
        if let i = sessions.firstIndex(where: { $0.id == sid }) { sessions[i] = s } else { sessions.append(s) }
        remember(s.cwd)
        model?.objectWillChange.send()
    }

    /// Cursor's tool names are a little different from Claude Code's.
    static func describeCursor(_ tool: String, _ i: [String: Any]) -> (step: String, ask: String, full: String) {
        switch tool {
        case "Shell": return describe("Bash", i)
        case "Write", "Edit", "StrReplace", "MultiEdit":
            let f = ((i["file_path"] as? String ?? i["path"] as? String ?? "") as NSString).lastPathComponent
            return ("Editing \(f)", "Edit \(f)", f)
        case "Delete":
            let f = ((i["path"] as? String ?? "") as NSString).lastPathComponent
            return ("Deleting \(f)", "Delete \(f)", f)
        case "Read":
            let f = ((i["file_path"] as? String ?? i["path"] as? String ?? "") as NSString).lastPathComponent
            return ("Reading \(f)", "Read \(f)", f)
        default:
            if tool.hasPrefix("MCP:") { let n = String(tool.dropFirst(4)); return ("Using \(n)", "Use \(n)", n) }
            return describe(tool, i)
        }
    }

    static let cursorHooksPath = ProcessInfo.processInfo.environment["NOTCH_TEST_CURSOR_HOOKS"] ?? (NSHomeDirectory() + "/.cursor/hooks.json")
    @Published private(set) var cursorInstalled = ClaudeHub.readCursorInstalled()
    /// Ask in the notch before Cursor runs a command or MCP tool.
    @Published var cursorGate = UserDefaults.standard.bool(forKey: "claude.cursorGate") {
        didSet {
            UserDefaults.standard.set(cursorGate, forKey: "claude.cursorGate")
            if cursorInstalled { setCursorConnected(true) }
        }
    }

    private static func readCursorHooks() -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: cursorHooksPath), !d.isEmpty else { return [:] }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    static func readCursorInstalled() -> Bool {
        guard let hooks = readCursorHooks()?["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { list in
            (list as? [[String: Any]])?.contains { ($0["command"] as? String)?.contains("notch-hook") == true } == true
        }
    }

    /// Adds (or removes) Notch's hooks in ~/.cursor/hooks.json, leaving any others alone.
    func setCursorConnected(_ on: Bool) {
        guard var cfg = Self.readCursorHooks() else {
            message = "Cursor's hooks file couldn't be read, so it was left alone."
            return
        }
        if on { copyHelper() }
        let fm = FileManager.default
        let backup = Self.cursorHooksPath + ".notch-backup"
        if fm.fileExists(atPath: Self.cursorHooksPath) && !fm.fileExists(atPath: backup) {
            try? fm.copyItem(atPath: Self.cursorHooksPath, toPath: backup)
        }
        var hooks = cfg["hooks"] as? [String: Any] ?? [:]
        for key in hooks.keys {
            if var list = hooks[key] as? [[String: Any]] {
                list.removeAll { ($0["command"] as? String)?.contains("notch-hook") == true }
                hooks[key] = list.isEmpty ? nil : list
            }
        }
        if on {
            let cmd = "\"\(Self.hookPath)\""
            for e in ["sessionStart", "sessionEnd", "beforeSubmitPrompt", "preToolUse", "postToolUse", "afterFileEdit", "stop"] {
                hooks[e] = (hooks[e] as? [[String: Any]] ?? []) + [["command": cmd, "timeout": 10]]
            }
            if cursorGate {
                for e in ["beforeShellExecution", "beforeMCPExecution"] {
                    hooks[e] = (hooks[e] as? [[String: Any]] ?? []) + [["command": cmd + " --wait", "timeout": 600]]
                }
            }
        }
        cfg["version"] = cfg["version"] ?? 1
        cfg["hooks"] = hooks
        do {
            try fm.createDirectory(atPath: (Self.cursorHooksPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if hooks.isEmpty && cfg.count <= 2 {
                try? fm.removeItem(atPath: Self.cursorHooksPath)       // nothing else was in it
            } else {
                let d = try JSONSerialization.data(withJSONObject: cfg, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try d.write(to: URL(fileURLWithPath: Self.cursorHooksPath), options: .atomic)
            }
        } catch {
            message = "Couldn't save Cursor's hooks: \(error.localizedDescription)"
            return
        }
        cursorInstalled = Self.readCursorInstalled()
        message = cursorInstalled ? "Connected. Cursor's agent will show up here (restart Cursor if it's open)."
                                  : "Cursor disconnected."
    }

    // MARK: Permission answers

    enum Answer { case allow, deny, there }

    func answer(_ a: ClaudeAsk, _ ans: Answer, bringForward: Bool = true) {
        var out: [String: Any]?
        switch ans {
        case .allow: out = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]
        case .deny: out = ["hookSpecificOutput": ["hookEventName": "PermissionRequest",
                           "decision": ["behavior": "deny", "message": "Denied from the notch."]]]
        case .there: out = nil
        }
        if a.cursor {
            switch ans {
            case .allow: out = ["permission": "allow"]
            case .deny: out = ["permission": "deny", "user_message": "Denied from the notch.",
                               "agent_message": "The user denied this from the notch."]
            case .there: out = ["permission": "ask"]     // Cursor shows its own prompt
            }
        }
        if a.fd >= 0 {
            if let out, let d = try? JSONSerialization.data(withJSONObject: out) {
                d.withUnsafeBytes { _ = write(a.fd, $0.baseAddress!, $0.count) }
            }
            close(a.fd)
        }
        asks.removeAll { $0.id == a.id }
        model?.dismiss(key: "claude-ask-\(a.id)")
        if let i = sessions.firstIndex(where: { $0.id == a.session }) {
            switch ans {
            case .allow: sessions[i].state = .working; sessions[i].step = "Allowed: \(a.what)"
            case .deny: sessions[i].state = .working; sessions[i].step = "Denied: \(a.what)"
            case .there:
                sessions[i].step = "Answer in \(sessions[i].hostName ?? "Claude")"
                if bringForward { jump(sessions[i]) }
            }
        }
        model?.objectWillChange.send()
    }

    /// Forget prompts that were answered some other way (in Claude Code itself, or it moved on).
    private func drop(_ match: (ClaudeAsk) -> Bool) {
        for a in asks where match(a) {
            if a.fd >= 0 { close(a.fd) }
            model?.dismiss(key: "claude-ask-\(a.id)")
        }
        asks.removeAll(where: match)
    }

    private func tidy() {
        // A prompt whose hook went away (Claude Code was answered elsewhere or quit).
        // Not answered in 2 minutes: let Claude Code ask the normal way, so it never waits long.
        for a in asks where Date().timeIntervalSince(a.at) > 120 { answer(a, .there, bringForward: false) }
        for a in asks where a.fd >= 0 {
            var p = pollfd(fd: a.fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 0) > 0 {
                var b: UInt8 = 0
                if recv(a.fd, &b, 1, Int32(MSG_PEEK | MSG_DONTWAIT)) == 0 {
                    drop { $0.id == a.id }
                    if let i = sessions.firstIndex(where: { $0.id == a.session }) {
                        sessions[i].state = .working
                        sessions[i].step = "Answered in \(sessions[i].hostName ?? "Claude")"
                    }
                    model?.objectWillChange.send()
                }
            }
        }
        let now = Date()
        let before = sessions.count
        sessions.removeAll { s in
            let age = now.timeIntervalSince(s.updated)
            return (s.state == .done && age > 15 * 60) || (s.state == .idle && age > 30 * 60) || age > 3 * 3600
        }
        if sessions.count != before { model?.objectWillChange.send() }
    }

    // MARK: Live activities

    private func showAsk(_ a: ClaudeAsk, session s: ClaudeSession) {
        // Self-test only: answer automatically (NOTCH_CLAUDE_AUTO=allow|deny|there).
            if let auto = ProcessInfo.processInfo.environment["NOTCH_CLAUDE_AUTO"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self, self.asks.contains(a) else { return }
                    NSLog("CLAUDE TEST auto-%@ %@ | %@", auto, a.what, a.full)
                    self.answer(a, auto == "allow" ? .allow : auto == "deny" ? .deny : .there)
                }
            }
        guard let model else { return }
        let firstLine = a.full.split(separator: "\n").first.map(String.init) ?? ""
        model.show(LiveActivity(
            key: "claude-ask-\(a.id)", style: .banner, icon: "sparkle", color: Self.orange,
            title: "\(a.what)?", detail: "\(s.name) · \(s.project)", body: firstLine,
            buttons: [
                ActivityButton(icon: "xmark", color: .red.opacity(0.85)) { [weak self] in self?.answer(a, .deny) },
                ActivityButton(icon: "checkmark", color: .green.opacity(0.85)) { [weak self] in self?.answer(a, .allow) },
            ],
            duration: 600, sticky: true,
            tap: { [weak self] in self?.openPage?() }))
    }

    private func announceDone(_ s: ClaudeSession) {
        guard let model else { return }
        model.show(LiveActivity(key: "claude-done-\(s.id)", icon: "checkmark.circle.fill", color: .green,
                                title: "\(s.name) · \(s.project)", detail: s.step == "Done" ? "Done ✓" : s.step, duration: 4,
                                tap: { [weak self] in self?.jump(s) }))
    }

    /// Bring the app the session runs in to the front.
    func jump(_ s: ClaudeSession) {
        guard let host = s.host else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: host), configuration: cfg)
        model?.beginClose()
    }

    // MARK: New tasks

    private func remember(_ cwd: String) {
        guard !cwd.isEmpty, cwd != NSHomeDirectory() else { return }
        var list = recentProjects.filter { $0 != cwd }
        list.insert(cwd, at: 0)
        UserDefaults.standard.set(Array(list.prefix(8)), forKey: "claude.projects")
    }

    func pickProject() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Use this project"
        p.message = "Pick the folder Claude should work in."
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { setProject(u.path) }
    }

    func setProject(_ path: String) {
        project = path
        UserDefaults.standard.set(path, forKey: "claude.project")
        remember(path)
    }

    /// A command-line tool in the usual places, or wherever your shell finds it.
    static func findTool(_ name: String) -> String? {
        let home = NSHomeDirectory()
        for d in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin"] {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/bin/zsh")
        t.arguments = ["-lc", "command -v \(name)"]
        let out = Pipe()
        t.standardOutput = out
        t.standardError = FileHandle.nullDevice
        guard (try? t.run()) != nil else { return nil }
        t.waitUntilExit()
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    static let cursorApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.todesktop.230313mzl4w4u92")
        ?? (FileManager.default.fileExists(atPath: "/Applications/Cursor.app") ? URL(fileURLWithPath: "/Applications/Cursor.app") : nil)

    /// Where Claude Code is installed: your own install first, else the copy inside the Claude app.
    static func claudeBinary() -> String? {
        let home = NSHomeDirectory()
        for p in ["\(home)/.claude/local/claude"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        if let p = findTool("claude") { return p }
        let base = "\(home)/Library/Application Support/Claude/claude-code"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for v in versions {
            let vdir = "\(base)/\(v)"
            for sub in (try? FileManager.default.contentsOfDirectory(atPath: vdir)) ?? [] {
                let p = "\(vdir)/\(sub)/claude.app/Contents/MacOS/claude"
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        return nil
    }

    /// Starts the chosen AI app on the task, in the chosen project.
    func startTask() {
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let dir = project else { message = "Pick a project folder first."; return }
        switch Prefs.shared.aiTool {
        case .wisp: return
        case .claude:
            guard let bin = Self.claudeBinary() else { message = "Couldn't find Claude Code on this Mac."; return }
            let bundled = bin.contains("/Application Support/Claude/")
            runInTerminal(bin, text, in: dir,
                          done: "Started in Terminal." + (bundled ? " The first time, Claude Code may ask you to sign in." : ""))
        case .codex:
            guard let bin = Self.findTool("codex") else {
                message = "Codex isn't installed on this Mac. Install the Codex CLI, then try again."
                return
            }
            runInTerminal(bin, text, in: dir, done: "Started Codex in Terminal.")
        case .cursor:
            // Cursor's command-line agent can take the task directly; otherwise open the project in Cursor.
            if let bin = Self.findTool("cursor-agent") {
                runInTerminal(bin, text, in: dir, done: "Started Cursor's agent in Terminal.")
            } else if let app = Self.cursorApp {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.open([URL(fileURLWithPath: dir)], withApplicationAt: app, configuration: cfg)
                task = ""
                message = "Opened in Cursor. Your task is copied: press ⌘L, then ⌘V."
                model?.beginClose()
            } else {
                message = "Cursor isn't installed on this Mac."
            }
        }
    }

    private func runInTerminal(_ bin: String, _ text: String, in dir: String, done: String) {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        #!/bin/zsh -l
        rm -f -- "$0"
        cd -- \(q(dir)) || exit 1
        clear
        exec \(q(bin)) \(q(text))
        """
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("notch-claude-\(UUID().uuidString.prefix(8)).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch { message = "Couldn't start: \(error.localizedDescription)"; return }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        task = ""
        message = done
        model?.beginClose()
    }

    // MARK: Connect to Claude Code (hooks in ~/.claude/settings.json)

    private static let asyncEvents: [(String, String?)] = [
        ("SessionStart", nil), ("UserPromptSubmit", nil), ("PreToolUse", "*"), ("PostToolUse", "*"),
        ("Notification", nil), ("Stop", nil), ("SessionEnd", nil),
    ]

    private static func isOurs(_ entry: Any) -> Bool {
        guard let e = entry as? [String: Any], let hooks = e["hooks"] as? [[String: Any]] else { return false }
        return hooks.contains { ($0["command"] as? String)?.contains("notch-hook") == true }
    }

    private static func readSettings() -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: settingsPath) else { return [:] }
        if d.isEmpty { return [:] }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    static func readInstalled() -> Bool {
        guard let hooks = readSettings()?["hooks"] as? [String: Any],
              let perm = hooks["PermissionRequest"] as? [Any] else { return false }
        return perm.contains(where: isOurs)
    }

    private func copyHelper() {
        guard let src = Bundle.main.url(forAuxiliaryExecutable: "notch-hook")?.path else { return }
        let fm = FileManager.default
        try? fm.createDirectory(atPath: Self.dir, withIntermediateDirectories: true)
        if fm.contentsEqual(atPath: src, andPath: Self.hookPath) { return }
        try? fm.removeItem(atPath: Self.hookPath)
        try? fm.copyItem(atPath: src, toPath: Self.hookPath)
    }

    /// Adds (or removes) Notch's hooks, keeping everything else in your settings as it was.
    func setConnected(_ on: Bool) {
        guard var settings = Self.readSettings() else {
            message = "Your Claude Code settings file couldn't be read, so it was left alone."
            return
        }
        if on { copyHelper() }
        let fm = FileManager.default
        let backup = Self.settingsPath + ".notch-backup"
        if fm.fileExists(atPath: Self.settingsPath) && !fm.fileExists(atPath: backup) {
            try? fm.copyItem(atPath: Self.settingsPath, toPath: backup)
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for key in hooks.keys {
            if var list = hooks[key] as? [Any] {
                list.removeAll(where: Self.isOurs)
                hooks[key] = list.isEmpty ? nil : list
            }
        }
        if on {
            let cmd = "\"\(Self.hookPath)\""
            func add(_ event: String, matcher: String?, hook: [String: Any]) {
                var entry: [String: Any] = ["hooks": [hook]]
                if let matcher { entry["matcher"] = matcher }
                hooks[event] = (hooks[event] as? [Any] ?? []) + [entry]
            }
            for (e, m) in Self.asyncEvents {
                add(e, matcher: m, hook: ["type": "command", "command": cmd, "async": true, "timeout": 10])
            }
            add("PermissionRequest", matcher: "*", hook: ["type": "command", "command": cmd, "timeout": 600])
        }
        if hooks.isEmpty { settings["hooks"] = nil } else { settings["hooks"] = hooks }
        do {
            try fm.createDirectory(atPath: (Self.settingsPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let d = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try d.write(to: URL(fileURLWithPath: Self.settingsPath), options: .atomic)
        } catch {
            message = "Couldn't save Claude Code's settings: \(error.localizedDescription)"
            return
        }
        installed = Self.readInstalled()
        message = installed ? "Connected. New and running Claude Code sessions will show up here."
                            : "Disconnected. Claude Code is back to normal."
    }
}

// MARK: - Views

/// The spinning mark of the AI app (Claude's ✳, Cursor's arrow).
struct ClaudeMark: View {
    var size: CGFloat = 12
    var spinning = true
    var tool: AITool = .claude
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !spinning)) { ctx in
            Image(systemName: tool.icon)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(tool.color)
                .rotationEffect(.degrees(spinning ? ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * 180 : 0))
        }
    }
}

struct ClaudeStateIcon: View {
    let s: ClaudeSession
    var body: some View {
        switch s.state {
        case .working: ClaudeMark(size: 13, tool: s.tool)
        case .waiting: Image(systemName: "hand.raised.fill").foregroundStyle(.yellow)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .idle: ClaudeMark(size: 13, spinning: false, tool: s.tool)
        }
    }
}

/// One session's card under the open notch.
struct ClaudeCard: View {
    let s: ClaudeSession
    @ObservedObject var model: NotchModel
    @ObservedObject var hub = ClaudeHub.shared

    var body: some View {
        ClaudeStateIcon(s: s).frame(width: 30)
        VStack(alignment: .leading, spacing: 1) {
            Text(s.title.isEmpty ? "\(s.name) · \(s.project)" : s.title).lineLimit(1)
            Text("\(s.project) · \(s.step)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
        Spacer()
        if let a = hub.asks.first(where: { $0.session == s.id }) {
            SmallIcon("xmark") { hub.answer(a, .deny) }.foregroundStyle(.red)
            SmallIcon("checkmark") { hub.answer(a, .allow) }.foregroundStyle(.green)
        }
        if s.host != nil { SmallIcon("arrow.up.right") { hub.jump(s) } }
    }
}

/// The Claude page: prompts waiting for you, every session, and a box to start a new task.
struct ClaudePage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var hub = ClaudeHub.shared
    @ObservedObject var prefs = Prefs.shared

    var other: some View {
        let t = prefs.aiTool
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: t.icon).foregroundStyle(t.color)
                Text("Start a \(t.rawValue) task in a project")
            }
            Text("Opens Codex in Terminal with your task. Live progress and Allow / Deny in the notch work with Claude Code and Cursor for now.")
                .font(.system(size: 11, weight: .regular)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        if prefs.aiTool == .wisp && hub.asks.isEmpty {
            WispPage(model: model)
        } else {
            agents
        }
    }

    var agents: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let a = hub.asks.first {
                ask(a)
            } else if prefs.aiTool == .codex {
                other
            } else if prefs.aiTool == .claude && !hub.installed {
                connect
            } else if prefs.aiTool == .cursor && !hub.cursorInstalled {
                connectCursor
            } else {
                list
            }
            Spacer(minLength: 0)
            taskBox
            if let m = hub.message {
                Text(m).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
    }

    var connectCursor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("See Cursor's agent in the notch")
            Text("Brimly adds a small hook to Cursor (~/.cursor/hooks.json) so each agent chat shows what it's doing and when it's done. A backup is saved, and you can disconnect any time in Settings. New tasks open the project in Cursor with your task copied.")
                .font(.system(size: 11, weight: .regular)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            Button { hub.setCursorConnected(true) } label: {
                Label("Connect Cursor", systemImage: "link")
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.cyan.opacity(0.7)))
            }
            .buttonStyle(.plain)
        }
    }

    var connect: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("See and answer Claude Code from the notch")
            Text("Brimly adds a small hook to Claude Code's settings (~/.claude/settings.json). A backup is saved, and you can disconnect any time in Settings.")
                .font(.system(size: 11, weight: .regular)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            Button { hub.setConnected(true) } label: {
                Label("Connect Claude Code", systemImage: "link")
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(ClaudeHub.orange))
            }
            .buttonStyle(.plain)
        }
    }

    func ask(_ a: ClaudeAsk) -> some View {
        let s = hub.sessions.first { $0.id == a.session }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill").foregroundStyle(.yellow)
                Text("\(s?.name ?? "Claude") wants to: \(a.what)")
                Spacer()
                Text(s?.project ?? "").foregroundStyle(.white.opacity(0.5))
                if hub.asks.count > 1 { Text("+\(hub.asks.count - 1) more").foregroundStyle(.white.opacity(0.5)) }
            }
            ScrollView {
                Text(a.full.isEmpty ? a.tool : a.full)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 110)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
            HStack(spacing: 8) {
                pill("Deny", "xmark", .red) { hub.answer(a, .deny) }
                pill("Allow", "checkmark", .green) { hub.answer(a, .allow) }
                Spacer()
                Button("Answer in \(s?.hostName ?? "Claude")") { hub.answer(a, .there) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).font(.system(size: 11))
            }
        }
    }

    var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            if hub.shown.isEmpty {
                Text("No Claude Code sessions running right now.").foregroundStyle(.white.opacity(0.5))
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(hub.shown) { s in
                        HStack(spacing: 10) { ClaudeCard(s: s, model: model) }
                            .padding(.horizontal, 10).frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                    }
                }
            }
            .frame(maxHeight: 130)
        }
    }

    var taskBox: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(hub.recentProjects, id: \.self) { p in
                    Button((p as NSString).lastPathComponent) { hub.setProject(p) }
                }
                if !hub.recentProjects.isEmpty { Divider() }
                Button("Choose folder…") { hub.pickProject() }
            } label: {
                Label(hub.project.map { ($0 as NSString).lastPathComponent } ?? "Project", systemImage: "folder.fill")
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            SearchField(placeholder: "Ask \(prefs.aiTool == .claude ? "Claude" : prefs.aiTool.rawValue) to do something…", text: hub.task,
                        onChange: { hub.task = $0 }, onSubmit: { hub.startTask() },
                        onCancel: { model.open(.home) }, onMove: { _ in }, onKind: { _ in })
            Button { hub.startTask() } label: {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(hub.task.isEmpty ? Color.white.opacity(0.15) : prefs.aiTool.color.opacity(0.85)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
    }

    func pill(_ t: String, _ icon: String, _ c: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(c.opacity(0.8)))
        }
        .buttonStyle(.plain)
    }
}

/// Settings: connect or disconnect Claude Code.
struct ClaudeSettings: View {
    /// Looked up once (it asks the shell), not every time Settings redraws.
    static let codexFound = ClaudeHub.findTool("codex")
    @ObservedObject var hub = ClaudeHub.shared
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        Section {
            Toggle("Show the AI button", isOn: $prefs.showAIButton).roomy()
            Picker("AI app", selection: $prefs.aiTool) {
                ForEach(AITool.allCases) { t in Label(t.rawValue, systemImage: t.icon).tag(t) }
            }
            .roomy()
            .disabled(!prefs.showAIButton)
        } header: {
            Text("AI")
        } footer: {
            Footnote("The AI button sits on the notch's home page next to Search. Claude Code, Codex and Cursor open a task box for a project; WispAI opens a chat with an AI that runs on this Mac. Only the settings for the app you pick are shown below.")
        }
        switch prefs.aiTool {
        case .wisp: WispSettings()
        case .cursor: cursor
        case .claude: claude
        case .codex:
            Section {
                LabeledContent("Codex") {
                    Text(Self.codexFound == nil ? "Not installed on this Mac" : "Installed ✓").foregroundStyle(.secondary)
                }
                .roomy()
            } header: {
                Text("Codex")
            } footer: {
                Footnote("Codex has nothing else to set up. Tasks you start from the notch open Codex in Terminal.")
            }
        }
    }

    var cursor: some View {
        Section {
            Toggle("Show Cursor's agent in the notch", isOn: Binding(get: { hub.cursorInstalled }, set: { hub.setCursorConnected($0) }))
                .roomy()
            Toggle("Ask me in the notch before Cursor runs commands", isOn: $hub.cursorGate)
                .roomy()
                .disabled(!hub.cursorInstalled)
        } header: {
            Text("Cursor")
        } footer: {
            Footnote("Adds a small hook to ~/.cursor/hooks.json so Cursor's agent shows up as a live activity with a Done pop-up. Cursor can't tell other apps when it's about to ask you, so the second switch has the notch ask before every command or MCP tool its agent runs: Allow, Deny, or let Cursor ask as usual. Restart Cursor after changing these.")
        }
    }

    var claude: some View {
        Section {
            Toggle("Show Claude Code sessions in the notch", isOn: Binding(get: { hub.installed }, set: { hub.setConnected($0) }))
                .roomy()
            if let m = hub.message { Footnote(m) }
        } header: {
            Text("Claude Code")
        } footer: {
            Footnote("Adds a small hook to ~/.claude/settings.json so each Claude Code session shows up as a live activity, and its permission prompts can be answered with Allow or Deny in the notch. If Brimly isn't running, Claude Code works exactly as before. Turning this off removes the hook.")
        }
    }
}
