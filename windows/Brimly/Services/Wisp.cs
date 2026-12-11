using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Brimly.Notch;
using Microsoft.Web.WebView2.Core;

namespace Brimly.Services;

public sealed record WispModel(string Id, string Name, string Tier, string Download, string Memory, string About)
{
    /// The same models, names and tiers as the WispAI app and the Mac version.
    public static readonly WispModel[] All =
    {
        new("SmolLM2-360M-Instruct-q4f16_1-MLC", "SmolLM2 · 360M", "Mini", "≈ 0.2 GB", "≈ 0.7–1.2 GB", "The smallest option. Fine for basic chat and short, simple tasks."),
        new("Qwen3-0.6B-q4f16_1-MLC", "Qwen 3 · 0.6B", "Mini+", "≈ 1.1 GB", "≈ 1.5–2 GB", "A step up from Mini for clearer everyday answers, still quick."),
        new("Qwen2.5-0.5B-Instruct-q4f16_1-MLC", "Qwen 2.5 · 0.5B", "Light", "≈ 0.3 GB", "≈ 1.5–2.5 GB", "Very light and fast. Good for quick, basic chat."),
        new("Llama-3.2-1B-Instruct-q4f16_1-MLC", "Llama 3.2 · 1B", "Light", "≈ 0.7 GB", "≈ 2–3 GB", "A compact general-chat model that keeps memory use modest."),
        new("Llama-3.2-3B-Instruct-q4f16_1-MLC", "Llama 3.2 · 3B", "Pro", "≈ 1.8 GB", "≈ 4–5 GB", "A bigger general-chat model with noticeably better answers than 1B."),
        new("Qwen3.5-2B-q4f16_1-MLC", "Qwen 3.5 · 2B", "Pro", "≈ 1.3 GB", "≈ 3–4 GB", "A balanced everyday pick: more capable, while leaving room for other apps."),
        new("Qwen3.5-4B-q4f16_1-MLC", "Qwen 3.5 · 4B", "Ultra", "≈ 2.5 GB", "≈ 5–7 GB", "High capability. Needs plenty of free memory and replies a little slower."),
        new("Qwen3-4B-q4f16_1-MLC", "Qwen 3 · 4B", "Ultra", "≈ 2.3 GB", "≈ 5–7 GB", "Another strong 4B option for harder questions."),
        new("Qwen3-8B-q4f16_1-MLC", "Qwen 3 · 8B", "Ultra+", "≈ 4.6 GB", "≈ 8–10 GB", "For demanding prompts and longer answers. Needs a powerful PC."),
        new("Qwen3.5-9B-q4f16_1-MLC", "Qwen 3.5 · 9B", "Ultra+", "≈ 5.5 GB", "≈ 10–13 GB", "High-capability chat and reasoning, for PCs with lots of free memory."),
        new("Qwen3-14B-q4f16_1-MLC", "Qwen 3 · 14B", "Apex", "≈ 8–9 GB", "≈ 18–22 GB", "Large model for writing, reasoning and technical tasks. Not for 8–16 GB PCs."),
        new("Qwen3-30B-A3B-q4f16_1-MLC", "Qwen 3 · 30B-A3B", "Apex", "≈ 16–17 GB", "≈ 28–34 GB", "The biggest option (mixture of experts). Needs a high-memory PC."),
    };
    public static readonly string[] Tiers = { "Mini", "Mini+", "Light", "Pro", "Ultra", "Ultra+", "Apex" };
    public static WispModel Fallback => All[1];
    public static WispModel Find(string id) => All.FirstOrDefault(m => m.Id == id) ?? Fallback;
    public static double PcMemoryGB
    {
        get
        {
            var mem = new Native.MEMORYSTATUSEX { dwLength = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.MEMORYSTATUSEX>() };
            return Native.GlobalMemoryStatusEx(ref mem) ? mem.ullTotalPhys / 1_073_741_824.0 : 8;
        }
    }
    /// The top of the memory range, in GB ("≈ 5–7 GB" → 7).
    public double NeedsGB => Regex.Matches(Memory, @"[0-9.]+").Select(x => double.TryParse(x.Value, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var d) ? d : 0).LastOrDefault();
    public bool TooBig => NeedsGB > PcMemoryGB * 0.75;
}

public sealed class WispMessage { public string Id { get; set; } = Guid.NewGuid().ToString(); public string Role { get; set; } = "user"; public string Text { get; set; } = ""; }
public sealed class WispChat
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public List<WispMessage> Messages { get; set; } = new();
    public DateTime Updated { get; set; } = DateTime.Now;
    public string Title => Messages.FirstOrDefault(m => m.Role == "user")?.Text.Split('\n')[0] is { Length: > 0 } t ? t : "New chat";
}

public enum WispState { Off, Checking, NotDownloaded, Loading, Ready, Failed }

/// WispAI in the notch (Wisp.swift): the same on-device models (WebLLM running Qwen / Llama on the GPU
/// through WebGPU), run in a hidden Edge WebView2, with a native chat on top. Nothing you type leaves
/// this PC: the only network use is downloading the model once (from Hugging Face) and the WebLLM
/// runtime (from esm.run).
public sealed class WispEngine
{
    public static WispEngine Shared { get; } = new();
    public WispState State = WispState.Off;
    public double Progress;
    public string Status = "", Problem = "";
    public string LoadedModel = "";
    public readonly HashSet<string> Downloaded = new();
    public List<WispChat> Chats = Store.Load("wisp-chats", new List<WispChat>());
    public string? Current;
    public bool Replying;
    public event Action? Changed;
    CoreWebView2Controller? controller;
    CoreWebView2? web;
    bool pageReady, making;
    readonly List<Action> afterReady = new();
    (string chat, string message)? replyTo;

    public string ModelId
    {
        get => Store.Load("wisp.model", WispModel.Fallback.Id);
        set { Store.Save("wisp.model", value); if (LoadedModel != value) { LoadedModel = ""; State = WispState.Off; Prepare(); } Fire(); }
    }
    public WispModel Spec => WispModel.Find(ModelId);
    public WispChat? Chat => Chats.FirstOrDefault(c => c.Id == Current);

    WispEngine() { Current = Chats.FirstOrDefault()?.Id; }

    void Fire() { Changed?.Invoke(); NotchModel.Shared?.Notify(); }

    /// Starts the runner page (no download): checks which models are already on this PC.
    public void Prepare()
    {
        if (State is not (WispState.Off or WispState.NotDownloaded or WispState.Failed)) return;
        State = WispState.Checking; Fire();
        if (web == null) Make();
        WhenReady(() => Run("wispCached(" + JsonSerializer.Serialize(WispModel.All.Select(m => m.Id)) + ")"));
    }

    async void Make()
    {
        if (making) return;
        making = true;
        try
        {
            // Its own storage, so clearing NotchBrowse's website data never deletes a downloaded model.
            var dir = Path.Combine(Log.Dir, "WispAI");
            var runnerDir = Path.Combine(dir, "runner");
            Directory.CreateDirectory(runnerDir);
            File.WriteAllText(Path.Combine(runnerDir, "index.html"), Runner);
            var env = await CoreWebView2Environment.CreateWithOptionsAsync("", Path.Combine(dir, "data"), new CoreWebView2EnvironmentOptions());
            var hwnd = NotchWindow.Instance!.Hwnd;
            controller = await env.CreateCoreWebView2ControllerAsync(CoreWebView2ControllerWindowReference.CreateFromWindowHandle((ulong)hwnd));
            // Kept "visible" but outside the window, so Windows doesn't pause it in the background.
            controller.Bounds = new Windows.Foundation.Rect(-40, -40, 8, 8);
            controller.IsVisible = true;
            web = controller.CoreWebView2;
            web.Settings.AreDevToolsEnabled = false;
            web.Settings.AreDefaultContextMenusEnabled = false;
            web.SetVirtualHostNameToFolderMapping("wispai.brimly.local", runnerDir, CoreWebView2HostResourceAccessKind.Deny);
            web.WebMessageReceived += (_, e) => { try { Message(JsonNode.Parse(e.WebMessageAsJson) as JsonObject); } catch (Exception x) { Log.Warn("Wisp msg: " + x.Message); } };
            web.Navigate("https://wispai.brimly.local/index.html");
            Checks.Set("WispAI", "runner started, WebView2 " + env.BrowserVersionString);
        }
        catch (Exception e)
        {
            Log.Error("Wisp: " + e);
            Checks.Set("WispAI", "FAILED: " + e.Message);
            State = WispState.Failed;
            Problem = Browser.WebView2Version() == null ? "WispAI needs Microsoft Edge WebView2, which isn't installed." : "WispAI couldn't start.";
            Fire();
        }
        finally { making = false; }
    }

    void WhenReady(Action a) { if (pageReady) a(); else afterReady.Add(a); }
    async void Run(string js) { try { if (web != null) await web.ExecuteScriptAsync(js); } catch (Exception e) { Log.Warn("Wisp js: " + e.Message); } }

    static string S(JsonObject m, string k) => m[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";

    void Message(JsonObject? m)
    {
        if (m == null) return;
        switch (S(m, "type"))
        {
            case "ready":
                pageReady = true;
                var q = afterReady.ToList(); afterReady.Clear(); q.ForEach(a => a());
                break;
            case "cached":
                Downloaded.Clear();
                if (m["ids"] is JsonArray ids) foreach (var i in ids) if (i?.GetValue<string>() is string s) Downloaded.Add(s);
                if (LoadedModel == ModelId) State = WispState.Ready;
                else if (Downloaded.Contains(ModelId)) { State = WispState.Off; Load(); return; }
                else State = WispState.NotDownloaded;
                break;
            case "progress":
                State = WispState.Loading;
                Progress = m["progress"] is JsonValue pv && pv.TryGetValue<double>(out var p) ? p : 0;
                Status = Friendly(S(m, "text"));
                break;
            case "loaded":
                LoadedModel = S(m, "model") is { Length: > 0 } lm ? lm : ModelId;
                Downloaded.Add(LoadedModel);
                State = WispState.Ready;
                break;
            case "deleted":
                Downloaded.Remove(S(m, "model"));
                if (S(m, "model") == ModelId) State = WispState.NotDownloaded;
                break;
            case "token":
                if (replyTo is { } to) Update(to.chat, to.message, t => t + S(m, "text"));
                break;
            case "done": FinishReply(); break;
            case "error":
                var e = S(m, "message");
                Log.Warn("Wisp error: " + e);
                if (Replying)
                {
                    if (replyTo is { } r) Update(r.chat, r.message, t => t.Length == 0 ? "⚠️ " + Friendly(e) : t);
                    FinishReply();
                }
                else { State = WispState.Failed; Problem = Friendly(e); }
                break;
            case "log": Log.Info("Wisp: " + S(m, "text")); break;
        }
        Fire();
    }

    public static string Friendly(string s)
    {
        var l = s.ToLowerInvariant();
        if (l.Contains("webgpu")) return "This PC's graphics card isn't available to WispAI (it needs WebGPU).";
        if (l.Contains("quota")) return "Not enough disk space for this model.";
        if (l.Contains("fetch") || l.Contains("network")) return "Couldn't download the model. Check your internet connection.";
        return s.Length > 90 ? s[..90] : s;
    }

    /// Downloads (first time) and loads the chosen model.
    public void Load()
    {
        if (State == WispState.Loading) return;
        if (web == null) Make();
        State = WispState.Loading; Progress = 0; Status = "Starting…"; Fire();
        var id = ModelId;
        WhenReady(() => Run("wispLoad(" + JsonSerializer.Serialize(id) + ")"));
    }

    public void Delete(string id)
    {
        if (LoadedModel == id) LoadedModel = "";
        WhenReady(() => Run("wispDelete(" + JsonSerializer.Serialize(id) + ")"));
    }

    public void NewChat()
    {
        if (Chat is { Messages.Count: 0 }) return;
        var c = new WispChat();
        Chats.Insert(0, c); Current = c.Id;
        Save(); Fire();
    }

    public void DeleteChat(string id) { Chats.RemoveAll(c => c.Id == id); if (Current == id) Current = Chats.FirstOrDefault()?.Id; Save(); Fire(); }
    public void ClearChats() { Chats.Clear(); Current = null; Save(); Fire(); }

    public void Send(string raw)
    {
        var text = raw.Trim();
        if (text.Length == 0 || Replying) return;
        if (State != WispState.Ready) { if (State is WispState.NotDownloaded or WispState.Off) Load(); return; }
        if (Chat == null) NewChat();
        var c = Chat!;
        var reply = new WispMessage { Role = "assistant" };
        c.Messages.Add(new WispMessage { Role = "user", Text = text });
        var history = c.Messages.TakeLast(12).Select(x => new Dictionary<string, string> { ["role"] = x.Role, ["content"] = x.Text.Length > 2000 ? x.Text[..2000] : x.Text }).ToList();
        c.Messages.Add(reply);
        c.Updated = DateTime.Now;
        Chats.Remove(c); Chats.Insert(0, c);
        replyTo = (c.Id, reply.Id);
        Replying = true;
        Fire();
        Run($"wispChat({JsonSerializer.Serialize(SystemPrompt)}, {JsonSerializer.Serialize(history)})");
    }

    public void Stop() { if (Replying) Run("wispStop()"); }

    void FinishReply()
    {
        if (!Replying) return;
        Replying = false;
        if (replyTo is { } to)
        {
            Update(to.chat, to.message, t => { var c = Clean(t); return c.Length == 0 ? "…" : c; });
            var m = NotchModel.Shared;
            if (m != null && !(m.Expanded && m.Page == Page.Claude))
            {
                var text = Chats.FirstOrDefault(c => c.Id == to.chat)?.Messages.FirstOrDefault(x => x.Id == to.message)?.Text ?? "";
                m.Show(new LiveActivity { Key = "wisp-replied", Icon = G.Sparkle, Color = C.WispPurple, Title = "WispAI replied", Detail = text.Length > 40 ? text[..40] : text, Duration = 4, Tap = () => m.Open(Page.Claude) });
            }
        }
        replyTo = null;
        Save();
    }

    void Update(string chat, string message, Func<string, string> f)
    {
        var msg = Chats.FirstOrDefault(c => c.Id == chat)?.Messages.FirstOrDefault(x => x.Id == message);
        if (msg != null) msg.Text = f(msg.Text);
    }

    /// Takes out any <think>…</think> a model writes before its answer.
    public static string Clean(string s)
    {
        var t = Regex.Replace(s, @"<think>[\s\S]*?</think>", "");
        var i = t.IndexOf("<think>", StringComparison.Ordinal);
        if (i >= 0) t = t[..i];
        return t.Trim();
    }

    void Save() => Store.Save("wisp-chats", Chats.Where(c => c.Messages.Count > 0).ToList());
    public void Flush() => Save();

    static readonly string SystemPrompt = string.Join("\n\n", new[]
    {
        "You are WispAI, a friendly assistant running as a small language model directly on the user's Windows PC, inside the Brimly app.",
        "Answer the actual question, understand ordinary English and contractions, and ask a concise clarifying question when necessary.",
        "Replies show in a small panel at the top of the screen, so keep them short and clear unless the user asks for detail. Use plain text; simple lists are fine.",
        "Do not reveal hidden chain-of-thought or emit <think> blocks, analysis or reasoning markers; give only the user-facing answer.",
        "Do not claim to have performed actions, accessed the internet, or know private facts unless the conversation supports it.",
        "When uncertain, say so plainly instead of inventing facts.",
        "Be friendly, relaxed and conversational; light humour is fine when appropriate.",
    });

    /// The runner page (WebLLM, as in WispAI and the Mac version). Talks to Brimly with chrome.webview.postMessage.
    const string Runner = """
<!doctype html><html><head><meta charset="utf-8"></head><body>
<script type="module">
const post = (m) => window.chrome.webview.postMessage(m);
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
    post({type: "cached", ids: out});
  } catch (e) { post({type: "log", text: "cache check failed: " + e}); post({type: "cached", ids: []}) }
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
    post({type: "deleted", model: id});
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

""";
}
