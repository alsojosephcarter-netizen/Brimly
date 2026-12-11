import SwiftUI
import AppKit
import WebKit

// WispAI in the notch: the same on-device models WispAI uses (WebLLM running Qwen / Llama on the GPU),
// run in a hidden web view, with a native chat on top. Nothing you type leaves this Mac: the only
// network use is downloading the model once (from Hugging Face) and the WebLLM runtime (from esm.run).

struct WispModel: Identifiable, Hashable {
    let id: String
    let name: String
    let tier: String
    let download: String       // rough download size
    let memory: String         // rough memory while running
    let about: String

    /// The same models, names and tiers as the WispAI app.
    static let all: [WispModel] = [
        WispModel(id: "SmolLM2-360M-Instruct-q4f16_1-MLC", name: "SmolLM2 · 360M", tier: "Mini", download: "≈ 0.2 GB", memory: "≈ 0.7–1.2 GB",
                  about: "The smallest option. Fine for basic chat and short, simple tasks."),
        WispModel(id: "Qwen3-0.6B-q4f16_1-MLC", name: "Qwen 3 · 0.6B", tier: "Mini+", download: "≈ 1.1 GB", memory: "≈ 1.5–2 GB",
                  about: "A step up from Mini for clearer everyday answers, still quick."),
        WispModel(id: "Qwen2.5-0.5B-Instruct-q4f16_1-MLC", name: "Qwen 2.5 · 0.5B", tier: "Light", download: "≈ 0.3 GB", memory: "≈ 1.5–2.5 GB",
                  about: "Very light and fast. Good for quick, basic chat."),
        WispModel(id: "Llama-3.2-1B-Instruct-q4f16_1-MLC", name: "Llama 3.2 · 1B", tier: "Light", download: "≈ 0.7 GB", memory: "≈ 2–3 GB",
                  about: "A compact general-chat model that keeps memory use modest."),
        WispModel(id: "Llama-3.2-3B-Instruct-q4f16_1-MLC", name: "Llama 3.2 · 3B", tier: "Pro", download: "≈ 1.8 GB", memory: "≈ 4–5 GB",
                  about: "A bigger general-chat model with noticeably better answers than 1B."),
        WispModel(id: "Qwen3.5-2B-q4f16_1-MLC", name: "Qwen 3.5 · 2B", tier: "Pro", download: "≈ 1.3 GB", memory: "≈ 3–4 GB",
                  about: "A balanced everyday pick: more capable, while leaving room for other apps."),
        WispModel(id: "Qwen3.5-4B-q4f16_1-MLC", name: "Qwen 3.5 · 4B", tier: "Ultra", download: "≈ 2.5 GB", memory: "≈ 5–7 GB",
                  about: "High capability. Needs plenty of free memory and replies a little slower."),
        WispModel(id: "Qwen3-4B-q4f16_1-MLC", name: "Qwen 3 · 4B", tier: "Ultra", download: "≈ 2.3 GB", memory: "≈ 5–7 GB",
                  about: "Another strong 4B option for harder questions."),
        WispModel(id: "Qwen3-8B-q4f16_1-MLC", name: "Qwen 3 · 8B", tier: "Ultra+", download: "≈ 4.6 GB", memory: "≈ 8–10 GB",
                  about: "For demanding prompts and longer answers. Needs a powerful Mac."),
        WispModel(id: "Qwen3.5-9B-q4f16_1-MLC", name: "Qwen 3.5 · 9B", tier: "Ultra+", download: "≈ 5.5 GB", memory: "≈ 10–13 GB",
                  about: "High-capability chat and reasoning, for Macs with lots of free memory."),
        WispModel(id: "Qwen3-14B-q4f16_1-MLC", name: "Qwen 3 · 14B", tier: "Apex", download: "≈ 8–9 GB", memory: "≈ 18–22 GB",
                  about: "Large model for writing, reasoning and technical tasks. Not for 8–16 GB Macs."),
        WispModel(id: "Qwen3-30B-A3B-q4f16_1-MLC", name: "Qwen 3 · 30B-A3B", tier: "Apex", download: "≈ 16–17 GB", memory: "≈ 28–34 GB",
                  about: "The biggest option (mixture of experts). Needs a high-memory Mac."),
    ]
    static let tiers = ["Mini", "Mini+", "Light", "Pro", "Ultra", "Ultra+", "Apex"]
    static let fallback = all[1]
    static func find(_ id: String) -> WispModel { all.first { $0.id == id } ?? fallback }

    /// How much memory this Mac has, to warn about models that won't fit.
    static let macMemoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    /// The top of the memory range, in GB ("≈ 5–7 GB" → 7).
    var needsGB: Double {
        Double(memory.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).filter { !$0.isEmpty }.last ?? "0") ?? 0
    }
    var tooBig: Bool { needsGB > Self.macMemoryGB * 0.75 }
}

struct WispMessage: Codable, Identifiable, Equatable {
    var id = UUID()
    var role: String           // "user" or "assistant"
    var text: String
}

struct WispChat: Codable, Identifiable, Equatable {
    var id = UUID()
    var messages: [WispMessage] = []
    var updated = Date()
    var title: String {
        let t = messages.first { $0.role == "user" }?.text.split(separator: "\n").first.map(String.init) ?? ""
        return t.isEmpty ? "New chat" : t
    }
}

final class WispEngine: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = WispEngine()
    static let purple = Color(red: 0.62, green: 0.52, blue: 1.0)
    static let file = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Notch/wisp-chats.json")

    enum State: Equatable { case off, checking, notDownloaded, loading(Double, String), ready, failed(String) }

    weak var model: NotchModel?
    @Published private(set) var state: State = .off
    @Published private(set) var loadedModel = ""
    @Published var modelId = UserDefaults.standard.string(forKey: "wisp.model") ?? WispModel.fallback.id {
        didSet {
            UserDefaults.standard.set(modelId, forKey: "wisp.model")
            if loadedModel != modelId { loadedModel = ""; state = .off; prepare() }
        }
    }
    @Published private(set) var chats: [WispChat] = []
    @Published var current: UUID?
    @Published private(set) var replying = false
    @Published private(set) var downloaded: Set<String> = []

    private var web: WKWebView?
    private var host: NSWindow?
    private var pageReady = false
    private var afterReady: [() -> Void] = []
    private var replyTo: (chat: UUID, message: UUID)?
    private var saveWork: DispatchWorkItem?

    var chat: WispChat? { chats.first { $0.id == current } }
    var spec: WispModel { WispModel.find(modelId) }

    private override init() {
        super.init()
        if let d = try? Data(contentsOf: Self.file), let c = try? JSONDecoder().decode([WispChat].self, from: d) { chats = c }
        current = chats.first?.id
    }

    // MARK: The hidden web view

    /// Starts the runner page (no download): checks which models are already on this Mac.
    func prepare() {
        if web == nil { makeWeb() }
        guard state == .off || state == .notDownloaded || { if case .failed = state { return true }; return false }() else { return }
        state = .checking
        whenReady { [weak self] in
            guard let self else { return }
            let ids = WispModel.all.map(\.id)
            self.web?.callAsyncJavaScript("return await wispCached(ids)", arguments: ["ids": ids], in: nil, in: .page) { r in
                if case .success(let v) = r, let have = v as? [String] { self.downloaded = Set(have) }
                if self.loadedModel == self.modelId { self.state = .ready; return }
                if self.downloaded.contains(self.modelId) { self.load() } else { self.state = .notDownloaded }
            }
        }
    }

    private func makeWeb() {
        let cfg = WKWebViewConfiguration()
        // Its own storage, so clearing NotchBrowse's website data never deletes a downloaded model.
        cfg.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "7A1C2E5B-9D3F-4E61-8B0A-5C2D4F6E8A10")!)
        cfg.userContentController.add(self, name: "wisp")
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), configuration: cfg)
        w.navigationDelegate = self
        // Kept in a real (invisible, off-screen) window so macOS doesn't pause it in the background.
        let win = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 64, height: 64), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = w
        win.orderBack(nil)
        host = win
        web = w
        w.loadHTMLString(Self.runner, baseURL: URL(string: "https://wispai.notch.local/"))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}

    private func whenReady(_ f: @escaping () -> Void) {
        if pageReady { f() } else { afterReady.append(f) }
    }

    func userContentController(_ c: WKUserContentController, didReceive msg: WKScriptMessage) {
        guard let m = msg.body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            pageReady = true
            let q = afterReady; afterReady = []
            q.forEach { $0() }
        case "progress":
            let p = m["progress"] as? Double ?? 0
            state = .loading(p, Self.friendly(m["text"] as? String ?? ""))
        case "loaded":
            loadedModel = m["model"] as? String ?? modelId
            downloaded.insert(loadedModel)
            state = .ready
        case "token":
            guard let t = m["text"] as? String, let to = replyTo else { return }
            update(to.chat, to.message) { $0 += t }
        case "done":
            finishReply()
        case "error":
            let e = m["message"] as? String ?? "Something went wrong"
            NSLog("Notch Wisp error: %@", e)
            if replying {
                if let to = replyTo { update(to.chat, to.message) { if $0.isEmpty { $0 = "⚠️ \(Self.friendly(e))" } } }
                finishReply()
            } else {
                state = .failed(Self.friendly(e))
            }
        case "log":
            NSLog("Notch Wisp: %@", m["text"] as? String ?? "")
        default: break
        }
    }

    static func friendly(_ s: String) -> String {
        if s.localizedCaseInsensitiveContains("webgpu") { return "This Mac's GPU isn't available to WispAI." }
        if s.localizedCaseInsensitiveContains("quota") { return "Not enough disk space for this model." }
        if s.localizedCaseInsensitiveContains("fetch") || s.localizedCaseInsensitiveContains("network") {
            return "Couldn't download the model. Check your internet connection."
        }
        // WebLLM's progress lines are long: keep the useful start.
        return String(s.prefix(90))
    }

    // MARK: Model

    /// Downloads (first time) and loads the chosen model.
    func load() {
        if web == nil { makeWeb() }
        if case .loading = state { return }
        state = .loading(0, "Starting…")
        let id = modelId
        whenReady { [weak self] in
            self?.web?.callAsyncJavaScript("await wispLoad(id)", arguments: ["id": id], in: nil, in: .page) { _ in }
        }
    }

    func delete(_ id: String) {
        guard let web else { return }
        if loadedModel == id { loadedModel = "" }
        web.callAsyncJavaScript("await wispDelete(id)", arguments: ["id": id], in: nil, in: .page) { [weak self] _ in
            guard let self else { return }
            self.downloaded.remove(id)
            if id == self.modelId { self.state = .notDownloaded }
        }
    }

    // MARK: Chat

    func newChat() {
        if let c = chat, c.messages.isEmpty { return }
        let c = WispChat()
        chats.insert(c, at: 0)
        current = c.id
        save()
    }

    func deleteChat(_ id: UUID) {
        chats.removeAll { $0.id == id }
        if current == id { current = chats.first?.id }
        save()
    }

    func clearChats() {
        chats = []
        current = nil
        save()
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !replying else { return }
        guard state == .ready else { if state == .notDownloaded || state == .off { load() }; return }
        if chat == nil { newChat() }
        guard let cid = current, let i = chats.firstIndex(where: { $0.id == cid }) else { return }
        let reply = WispMessage(role: "assistant", text: "")
        chats[i].messages.append(WispMessage(role: "user", text: text))
        let history = chats[i].messages.suffix(12).map { ["role": $0.role, "content": String($0.text.prefix(2000))] }
        chats[i].messages.append(reply)
        chats[i].updated = Date()
        if i != 0 { let c = chats.remove(at: i); chats.insert(c, at: 0) }
        replyTo = (cid, reply.id)
        replying = true
        model?.objectWillChange.send()
        let system = Self.system
        web?.callAsyncJavaScript("await wispChat(system, history)", arguments: ["system": system, "history": history],
                                 in: nil, in: .page) { _ in }
    }

    func stop() {
        guard replying else { return }
        web?.callAsyncJavaScript("await wispStop()", arguments: [:], in: nil, in: .page) { _ in }
    }

    private func finishReply() {
        guard replying else { return }
        replying = false
        if let to = replyTo {
            update(to.chat, to.message) { $0 = Self.clean($0); if $0.isEmpty { $0 = "…" } }
            // Finished while the notch was closed: say so.
            if let m = model, !(m.expanded && m.page == .claude) {
                let text = chats.first { $0.id == to.chat }?.messages.first { $0.id == to.message }?.text ?? ""
                m.show(LiveActivity(key: "wisp-replied", icon: "sparkles", color: Self.purple, title: "WispAI replied",
                                    detail: String(text.prefix(40)), duration: 4,
                                    tap: { ClaudeHub.shared.openPage?() }))
            }
        }
        replyTo = nil
        save()
        model?.objectWillChange.send()
    }

    private func update(_ chat: UUID, _ message: UUID, _ f: (inout String) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == chat }),
              let j = chats[i].messages.firstIndex(where: { $0.id == message }) else { return }
        f(&chats[i].messages[j].text)
    }

    /// Takes out any <think>…</think> a model writes before its answer.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
        if let r = t.range(of: "<think>") { t = String(t[..<r.lowerBound]) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        saveWork?.cancel()
        let snap = chats.filter { !$0.messages.isEmpty }
        let w = DispatchWorkItem {
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(snap) { try? d.write(to: Self.file, options: .atomic) }
        }
        saveWork = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    func flush() { saveWork?.perform(); saveWork = nil }

    static let system = [
        "You are WispAI, a friendly assistant running as a small language model directly on the user's Mac, inside the Brimly app.",
        "Answer the actual question, understand ordinary English and contractions, and ask a concise clarifying question when necessary.",
        "Replies show in a small panel at the top of the screen, so keep them short and clear unless the user asks for detail. Use plain text; simple lists are fine.",
        "Do not reveal hidden chain-of-thought or emit <think> blocks, analysis or reasoning markers; give only the user-facing answer.",
        "Do not claim to have performed actions, accessed the internet, or know private facts unless the conversation supports it.",
        "When uncertain, say so plainly instead of inventing facts.",
        "Be friendly, relaxed and conversational; light humour is fine when appropriate.",
    ].joined(separator: "\n\n")

    // MARK: The runner page (WebLLM, as in WispAI)

    static let runner = #"""
    <!doctype html><html><head><meta charset="utf-8"></head><body>
    <script type="module">
    const post = (m) => window.webkit.messageHandlers.wisp.postMessage(m);
    let webllm = null, engine = null, loaded = "", stopping = false;
    window.wispAppConfig = (w) => {
      const apex = ["Qwen3-14B-q4f16_1-MLC", "Qwen3-30B-A3B-q4f16_1-MLC"].map(id => ({
        model: "https://huggingface.co/mlc-ai/" + id, model_id: id,
        model_lib: "https://huggingface.co/gwak2837/webllm-model-libs/resolve/main/" + id.replace("-q4f16_1-MLC", "") + "-q4f16_1-ctx40k_cs2k-webgpu.wasm",
        overrides: {context_window_size: 40960}}));
      return {...w.prebuiltAppConfig, model_list: [...w.prebuiltAppConfig.model_list.filter(r => !apex.some(a => a.model_id === r.model_id)), ...apex]};
    };
    async function runtime() {
      if (!webllm) webllm = await import("https://esm.run/@mlc-ai/web-llm");
      return webllm;
    }
    window.wispCached = async (ids) => {
      try {
        const w = await runtime();
        const out = [];
        for (const id of ids) { try { if (await w.hasModelInCache(id, window.wispAppConfig?.(w))) out.push(id) } catch {} }
        return out;
      } catch (e) { post({type: "log", text: "cache check failed: " + e}); return [] }
    };
    window.wispLoad = async (id) => {
      try {
        if (!navigator.gpu) throw new Error("WebGPU is not available");
        const w = await runtime();
        if (engine && loaded === id) { post({type: "loaded", model: id}); return }
        if (engine) { try { await engine.unload() } catch {} engine = null; loaded = "" }
        const apex = [
          {model: "https://huggingface.co/mlc-ai/Qwen3-14B-q4f16_1-MLC", model_id: "Qwen3-14B-q4f16_1-MLC",
           model_lib: "https://huggingface.co/gwak2837/webllm-model-libs/resolve/main/Qwen3-14B-q4f16_1-ctx40k_cs2k-webgpu.wasm",
           overrides: {context_window_size: 40960}},
          {model: "https://huggingface.co/mlc-ai/Qwen3-30B-A3B-q4f16_1-MLC", model_id: "Qwen3-30B-A3B-q4f16_1-MLC",
           model_lib: "https://huggingface.co/gwak2837/webllm-model-libs/resolve/main/Qwen3-30B-A3B-q4f16_1-ctx40k_cs2k-webgpu.wasm",
           overrides: {context_window_size: 40960}}];
        const appConfig = window.wispAppConfig(w);
        engine = await w.CreateMLCEngine(id, { appConfig, initProgressCallback: (r) =>
          post({type: "progress", progress: Number(r?.progress) || 0, text: String(r?.text || "")}) });
        loaded = id;
        post({type: "loaded", model: id});
      } catch (e) { post({type: "error", message: String(e?.message || e)}) }
    };
    window.wispDelete = async (id) => {
      try {
        const w = await runtime();
        if (loaded === id && engine) { try { await engine.unload() } catch {} engine = null; loaded = "" }
        await w.deleteModelAllInfoInCache(id, window.wispAppConfig?.(w));
      } catch (e) { post({type: "log", text: "delete failed: " + e}) }
    };
    window.wispStop = async () => { stopping = true; try { engine?.interruptGenerate() } catch {} };
    window.wispChat = async (system, history) => {
      if (!engine) { post({type: "error", message: "The model isn't loaded yet"}); return }
      stopping = false;
      try {
        const messages = [{role: "system", content: system}, ...history];
        const req = {messages, stream: true, temperature: 0.65, top_p: 0.9, max_tokens: 700};
        if (/qwen3/i.test(loaded)) req.extra_body = {enable_thinking: false};
        const chunks = await engine.chat.completions.create(req);
        for await (const c of chunks) {
          const t = c?.choices?.[0]?.delta?.content;
          if (t) post({type: "token", text: t});
          if (stopping) break;
        }
        post({type: "done"});
      } catch (e) {
        post({type: "error", message: String(e?.message || e)});
      }
    };
    post({type: "ready"});
    </script></body></html>
    """#
}

// MARK: - The chat page

struct WispPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var wisp = WispEngine.shared
    @StateObject private var draft = DraftText()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch wisp.state {
            case .ready: messages
            case .loading(let p, let t): loading(p, t)
            case .notDownloaded: download
            case .failed(let e): problem(e)
            case .off, .checking:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            input
        }
        .onAppear { wisp.prepare() }
    }

    var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(WispEngine.purple)
            Menu {
                ForEach(wisp.chats.filter { !$0.messages.isEmpty }) { c in
                    Button(c.title) { wisp.current = c.id }
                }
                if !wisp.chats.isEmpty { Divider(); Button("Delete this chat", role: .destructive) { if let id = wisp.current { wisp.deleteChat(id) } } }
            } label: {
                Text(wisp.chat?.title ?? "New chat").lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer()
            ModelMenu()
            SmallIcon("square.and.pencil") { wisp.newChat() }.help("New chat")
        }
        .font(.system(size: 12, weight: .semibold))
    }

    var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if (wisp.chat?.messages ?? []).isEmpty {
                        Text("Ask WispAI anything. It runs on this Mac, so your chats stay here.")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .center).padding(.top, 30)
                    }
                    ForEach(wisp.chat?.messages ?? []) { m in Bubble(m: m, typing: wisp.replying && m.id == wisp.chat?.messages.last?.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 2)
            }
            .onChange(of: wisp.chat?.messages.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    func loading(_ p: Double, _ t: String) -> some View {
        VStack(spacing: 8) {
            Text(wisp.downloaded.contains(wisp.modelId) ? "Starting \(wisp.spec.name)…" : "Downloading \(wisp.spec.name)…")
                .font(.system(size: 12, weight: .semibold))
            ProgressView(value: p).tint(WispEngine.purple).frame(width: 300)
            Text(t).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var download: some View {
        VStack(spacing: 8) {
            Text("WispAI runs on this Mac").font(.system(size: 14, weight: .bold))
            Text("\(wisp.spec.about) Download it once (\(wisp.spec.download)); after that it works offline and nothing you type leaves your Mac. Pick a different model from the menu above.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if wisp.spec.tooBig {
                Label("Needs about \(wisp.spec.memory) of memory; this Mac has \(Int(WispModel.macMemoryGB.rounded())) GB. It may not load.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
            }
            Button { wisp.load() } label: {
                Label("Download \(wisp.spec.name)", systemImage: "arrow.down.circle.fill")
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(WispEngine.purple))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func problem(_ e: String) -> some View {
        VStack(spacing: 8) {
            Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.system(size: 12, weight: .semibold))
            Button("Try again") { wisp.load() }.buttonStyle(.bordered).controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var input: some View {
        HStack(spacing: 8) {
            SearchField(placeholder: wisp.state == .ready ? "Message WispAI…" : "WispAI isn't ready yet", text: draft.text,
                        onChange: { draft.text = $0 },
                        onSubmit: { send() },
                        onCancel: { model.beginClose() },
                        onMove: { _ in }, onKind: { _ in }, reset: draft.clear)
            if wisp.replying {
                SmallIcon("stop.fill") { wisp.stop() }.help("Stop")
            } else {
                SmallIcon("arrow.up") { send() }.help("Send")
                    .opacity(draft.text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WispEngine.purple.opacity(0.4)))
    }

    private func send() {
        guard wisp.state == .ready, !wisp.replying else { return }
        let t = draft.text
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        draft.text = ""
        draft.clear += 1
        wisp.send(t)
    }
}

/// Pick the model, grouped by tier like the WispAI app. ✓ = already downloaded.
struct ModelMenu: View {
    @ObservedObject var wisp = WispEngine.shared

    var body: some View {
        Menu {
            ForEach(WispModel.tiers, id: \.self) { tier in
                Section(tier) {
                    ForEach(WispModel.all.filter { $0.tier == tier }) { m in
                        Button {
                            wisp.modelId = m.id
                        } label: {
                            let mark = m.id == wisp.modelId ? "● " : wisp.downloaded.contains(m.id) ? "✓ " : ""
                            Text("\(mark)\(m.name) · \(m.download)\(m.tooBig ? " · may not fit this Mac" : "")")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(wisp.spec.name)
                Text(wisp.spec.tier).font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(WispEngine.purple.opacity(0.3)))
            }
            .font(.system(size: 10, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(wisp.replying)
        .help("Choose WispAI's model")
    }
}

final class DraftText: ObservableObject {
    @Published var text = ""
    @Published var clear = 0
}

private struct Bubble: View {
    let m: WispMessage
    let typing: Bool

    var body: some View {
        let mine = m.role == "user"
        let shown = mine ? m.text : WispEngine.clean(m.text)
        HStack {
            if mine { Spacer(minLength: 60) }
            Group {
                if !mine && shown.isEmpty && typing {
                    TypingDots()
                } else {
                    Text(LocalizedStringKey(shown)).textSelection(.enabled)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(mine ? WispEngine.purple.opacity(0.85) : Color.white.opacity(0.1)))
            .fixedSize(horizontal: false, vertical: true)
            if !mine { Spacer(minLength: 60) }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: mine ? .bottomTrailing : .bottomLeading)))
    }
}

private struct TypingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 5, height: 5)
                        .offset(y: -3 * max(0, sin(t * 6 - Double(i) * 0.8)))
                }
            }
            .frame(height: 14)
        }
    }
}

// MARK: - Settings

struct WispSettings: View {
    @ObservedObject var wisp = WispEngine.shared

    var body: some View {
        Section {
            Picker("Model", selection: $wisp.modelId) {
                ForEach(WispModel.tiers, id: \.self) { tier in
                    Section(tier) {
                        ForEach(WispModel.all.filter { $0.tier == tier }) { m in
                            Text("\(m.name)\(wisp.downloaded.contains(m.id) ? "  ✓" : "")").tag(m.id)
                        }
                    }
                }
            }
            .roomy()
            .disabled(wisp.replying)
            LabeledContent("About") {
                Text(wisp.spec.about + (wisp.spec.tooBig ? " It may not fit this Mac's \(Int(WispModel.macMemoryGB.rounded())) GB of memory." : ""))
                    .foregroundStyle(wisp.spec.tooBig ? .orange : .secondary).multilineTextAlignment(.trailing)
            }
            .roomy()
            LabeledContent("Size") {
                Text("Download \(wisp.spec.download) · needs \(wisp.spec.memory) of memory while it runs")
                    .foregroundStyle(.secondary)
            }
            .roomy()
            LabeledContent("Status") {
                HStack {
                    switch wisp.state {
                    case .ready: Text("Ready ✓").foregroundStyle(.green)
                    case .loading(let p, _): ProgressView(value: p).frame(width: 140); Text("\(Int(p * 100))%").monospacedDigit()
                    case .notDownloaded: Button("Download") { wisp.load() }
                    case .failed(let e): Text(e).foregroundStyle(.orange); Button("Try again") { wisp.load() }
                    case .off, .checking: Text("Checking…").foregroundStyle(.secondary)
                    }
                    if wisp.downloaded.contains(wisp.modelId) {
                        Button("Delete download", role: .destructive) { wisp.delete(wisp.modelId) }
                    }
                }
            }
            .roomy()
            LabeledContent("Chats") {
                Button("Clear all chats…") {
                    let a = NSAlert()
                    a.messageText = "Delete all WispAI chats?"
                    a.informativeText = "They're only saved on this Mac, so they can't be brought back."
                    a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
                    if a.runModal() == .alertFirstButtonReturn { wisp.clearChats() }
                }
                .disabled(wisp.chats.allSatisfy { $0.messages.isEmpty })
            }
            .roomy()
        } header: {
            Text("WispAI")
        } footer: {
            Footnote("WispAI runs a language model on this Mac's GPU, the same way the WispAI web app does. The model downloads once from Hugging Face; after that, chats work offline and never leave your Mac. Bigger models give better answers but are slower and use more memory.")
        }
        .onAppear { wisp.prepare() }
    }
}
