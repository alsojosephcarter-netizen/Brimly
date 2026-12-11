using System.Diagnostics;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Brimly.Notch;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI;

namespace Brimly.Services;

public enum AgentState { Idle, Working, Waiting, Done }

public sealed class ClaudeSession
{
    public string Id = "";
    public string Cwd = "";
    public string? Host;                // the app it runs in: WindowsTerminal.exe, Code.exe, Cursor.exe…
    public AgentState State = AgentState.Idle;
    public string Title = "", Step = "";
    public DateTime Updated = DateTime.Now;
    public AITool Tool = AITool.Claude;
    public string Name => Tool == AITool.Claude ? "Claude" : Tool.ToString();
    public string Project => Cwd.Length == 0 ? Name : Path.GetFileName(Cwd.TrimEnd('\\', '/'));
    public string? HostName => Host == null ? null : Path.GetFileNameWithoutExtension(Host) switch
    {
        "WindowsTerminal" => "Windows Terminal", "Code" => "VS Code", "Cursor" => "Cursor", var n => n,
    };
}

public sealed class ClaudeAsk
{
    public string Id = Guid.NewGuid().ToString();
    public string Session = "";
    public string? ToolUse;
    public string Tool = "", What = "", Full = "";
    public NamedPipeServerStream? Pipe;     // the waiting hook; the answer is written back here
    public bool Cursor;
    public DateTime At = DateTime.Now;
}

/// Coding agents in the notch: Claude Code and Cursor send their hook events to notch-hook.exe, which
/// passes them to Brimly over a named pipe only you can open. Same events, answers and settings
/// changes as Claude.swift; on Windows the pipe replaces the Mac's private socket.
public sealed class ClaudeHub
{
    public static ClaudeHub Shared { get; } = new();
    public readonly List<ClaudeSession> Sessions = new();
    public readonly List<ClaudeAsk> Asks = new();
    public bool Installed, CursorInstalled;
    public string TaskText = "";
    public string? Project = Store.Load<string?>("claude.project", null);
    public string? Message;
    public bool CursorGate { get => Store.Load("claude.cursorGate", false); set { Store.Save("claude.cursorGate", value); if (CursorInstalled) SetCursorConnected(true); } }
    NotchModel? model;
    readonly Dictionary<string, DateTime> recent = new();

    public static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static string HookPath => Path.Combine(Log.Dir, "notch-hook.exe");
    public static string SettingsPath => Path.Combine(Home, ".claude", "settings.json");
    public static string CursorHooksPath => Path.Combine(Home, ".cursor", "hooks.json");
    public static string PipeName => "Brimly.Hooks." + Environment.UserName;
    /// How the hook is written in the agents' settings. Forward slashes work in cmd, PowerShell and Git Bash.
    static string HookCommand => "\"" + HookPath.Replace('\\', '/') + "\"";

    public IEnumerable<ClaudeSession> Working => Sessions.Where(s => s.State is AgentState.Working or AgentState.Waiting);
    public IEnumerable<ClaudeSession> Shown => Sessions.OrderBy(s => s.State == AgentState.Waiting ? 0 : s.State == AgentState.Working ? 1 : 2).ThenByDescending(s => s.Updated);
    public List<string> RecentProjects => Store.Load("claude.projects", new List<string>()).Where(Directory.Exists).ToList();

    public void Start(NotchModel m)
    {
        model = m;
        Installed = ReadInstalled();
        CursorInstalled = ReadCursorInstalled();
        if (Installed || CursorInstalled) CopyHelper();
        new Thread(Listen) { IsBackground = true, Name = "Brimly hooks" }.Start();
        Ui.Every(1, Tidy);
        Checks.Set("AI agents", $"pipe ready; Claude Code {(Installed ? "connected" : "not connected")}, Cursor {(CursorInstalled ? "connected" : "not connected")}");
    }

    // ---------- Pipe ----------
    void Listen()
    {
        while (true)
        {
            NamedPipeServerStream pipe;
            try
            {
                // CurrentUserOnly: only programs running as you can connect.
                pipe = new NamedPipeServerStream(PipeName, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances,
                                                 PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                pipe.WaitForConnection();
            }
            catch (Exception e) { Log.Warn("Hook pipe: " + e.Message); Thread.Sleep(2000); continue; }
            _ = System.Threading.Tasks.Task.Run(() => Read(pipe));
        }
    }

    async Task Read(NamedPipeServerStream pipe)
    {
        try
        {
            var data = new MemoryStream();
            var buf = new byte[65536];
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            while (data.Length < 8_000_000)
            {
                int n = await pipe.ReadAsync(buf, cts.Token);
                if (n <= 0) break;
                data.Write(buf, 0, n);
                if (buf[n - 1] == (byte)'\n') break;
            }
            if (JsonNode.Parse(data.ToArray()) is not JsonObject msg || msg["hook"] is not JsonObject hook) { pipe.Dispose(); return; }
            var host = msg["host"]?.GetValue<string>();
            bool waits = hook["hook_event_name"]?.GetValue<string>() == "PermissionRequest" || msg["wait"]?.GetValue<bool>() == true;
            if (!waits) pipe.Dispose();
            Ui.OnUI(() => Handle(hook, host, waits ? pipe : null));
        }
        catch { pipe.Dispose(); }
    }

    static string Str(JsonObject o, string k) => o[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";

    // ---------- Events ----------
    public void Handle(JsonObject h, string? host, NamedPipeServerStream? pipe)
    {
        if (h["cursor_version"] != null) { HandleCursor(h, host, pipe); return; }
        var ev = Str(h, "hook_event_name");
        var sid = Str(h, "session_id"); if (sid.Length == 0) sid = "unknown";
        var s = Sessions.FirstOrDefault(x => x.Id == sid) ?? new ClaudeSession { Id = sid, Cwd = Str(h, "cwd"), Host = host };
        if (Str(h, "cwd") is { Length: > 0 } cwd) s.Cwd = cwd;
        if (host != null) s.Host = host;
        s.Updated = DateTime.Now;
        var tool = Str(h, "tool_name");
        var input = h["tool_input"] as JsonObject ?? new JsonObject();
        switch (ev)
        {
            case "SessionStart": if (s.State == AgentState.Done) s.State = AgentState.Idle; break;
            case "UserPromptSubmit":
                s.Title = Str(h, "prompt").Trim().Split('\n')[0];
                s.State = AgentState.Working; s.Step = "Thinking…"; break;
            case "PreToolUse": s.State = AgentState.Working; s.Step = Describe(tool, input).step; break;
            case "PostToolUse": case "PostToolUseFailure":
                if (Str(h, "tool_use_id") is { Length: > 0 } id) Drop(a => a.ToolUse == id);
                s.State = AgentState.Working; break;
            case "PermissionRequest":
                if (!Prefs.S.IsOn(ActivityKind.Claude))
                {
                    pipe?.Dispose();
                    s.State = AgentState.Waiting; s.Step = $"Needs your OK in {s.HostName ?? "Claude"}"; break;
                }
                var d = Describe(tool, input);
                var ask = new ClaudeAsk { Session = sid, ToolUse = Str(h, "tool_use_id") is { Length: > 0 } t ? t : null, Tool = tool, What = d.ask, Full = d.full, Pipe = pipe };
                Asks.Add(ask);
                s.State = AgentState.Waiting; s.Step = d.ask;
                Put(s);
                ShowAsk(ask, s);
                WatchHangup(ask);
                break;
            case "Notification":
                var kind = Str(h, "notification_type"); var text = Str(h, "message").ToLowerInvariant();
                if (kind == "idle_prompt" || text.Contains("waiting for your input")) { s.State = AgentState.Waiting; s.Step = "Waiting for you"; }
                else if ((kind == "permission_prompt" || text.Contains("permission")) && !Asks.Any(a => a.Session == sid))
                { s.State = AgentState.Waiting; s.Step = $"Needs your OK in {s.HostName ?? "Claude"}"; }
                break;
            case "Stop": Drop(a => a.Session == sid); s.State = AgentState.Done; s.Step = "Done"; AnnounceDone(s); break;
            case "StopFailure": Drop(a => a.Session == sid); s.State = AgentState.Done; s.Step = "Stopped with an error"; break;
            case "SessionEnd": Drop(a => a.Session == sid); Sessions.RemoveAll(x => x.Id == sid); model?.Notify(); return;
        }
        Put(s);
        Remember(s.Cwd);
        model?.Notify();
    }

    void Put(ClaudeSession s) { if (!Sessions.Contains(s)) Sessions.Add(s); }

    public static (string step, string ask, string full) Describe(string tool, JsonObject i)
    {
        string S(string k) => Str(i, k);
        string F(string k) => Path.GetFileName(S(k));
        string Json() => i.ToJsonString(new JsonSerializerOptions { WriteIndented = true });
        switch (tool)
        {
            case "Bash": case "PowerShell": var c = S("command"); var desc = S("description"); return (desc.Length == 0 ? c : desc, "Run a command", c);
            case "Edit": case "MultiEdit": return ($"Editing {F("file_path")}", $"Edit {F("file_path")}", S("file_path"));
            case "Write":
                var preview = string.Join("\n", S("content").Split('\n').Take(12));
                return ($"Writing {F("file_path")}", $"Create {F("file_path")}", S("file_path") + "\n\n" + preview);
            case "NotebookEdit": return ($"Editing {F("notebook_path")}", $"Edit {F("notebook_path")}", S("notebook_path"));
            case "Read": return ($"Reading {F("file_path")}", $"Read {F("file_path")}", S("file_path"));
            case "Grep": return ($"Searching for {S("pattern")}", "Search files", S("pattern"));
            case "Glob": return ($"Finding {S("pattern")}", "Find files", S("pattern"));
            case "WebFetch": var host = Uri.TryCreate(S("url"), UriKind.Absolute, out var u) ? u.Host : S("url"); return ($"Reading {host}", $"Open {host}", S("url"));
            case "WebSearch": return ("Searching the web", "Search the web", S("query"));
            case "Task": case "Agent": return ($"Running a helper: {S("description")}", "Start a helper agent", S("prompt"));
            case "TodoWrite": return ("Planning", "Update its task list", "");
        }
        if (tool.StartsWith("mcp__")) { var name = tool.Split('_', StringSplitOptions.RemoveEmptyEntries).Last(); return ($"Using {name}", $"Use {name}", tool + "\n" + Json()); }
        return ($"Using {tool}", $"Use {tool}", Json());
    }

    // ---------- Cursor ----------
    void HandleCursor(JsonObject h, string? host, NamedPipeServerStream? pipe)
    {
        var ev = Str(h, "hook_event_name");
        var sid = Str(h, "conversation_id"); if (sid.Length == 0) sid = Str(h, "session_id"); if (sid.Length == 0) sid = "cursor";
        var tool = Str(h, "tool_name");
        var input = h["tool_input"] as JsonObject ?? new JsonObject();
        var detail = new[] { "tool_use_id", "prompt", "command", "file_path" }.Select(k => Str(h, k)).FirstOrDefault(x => x.Length > 0) ?? "";
        var key = $"{sid}|{ev}|{detail}";
        var now = DateTime.Now;
        foreach (var k in recent.Where(kv => (now - kv.Value).TotalSeconds >= 3).Select(kv => kv.Key).ToList()) recent.Remove(k);
        if (pipe == null && recent.ContainsKey(key)) return;      // Cursor also runs Claude Code's hooks: ignore repeats
        recent[key] = now;
        var s = Sessions.FirstOrDefault(x => x.Id == sid) ?? new ClaudeSession { Id = sid, Host = host };
        s.Tool = AITool.Cursor;
        if (Str(h, "cwd") is { Length: > 0 } cwd) s.Cwd = cwd;
        else if (s.Cwd.Length == 0 && h["workspace_roots"] is JsonArray roots && roots.FirstOrDefault()?.GetValue<string>() is string r) s.Cwd = r;
        if (host != null) s.Host = host;
        s.Updated = now;
        switch (ev)
        {
            case "sessionStart": if (s.State == AgentState.Done) s.State = AgentState.Idle; break;
            case "beforeSubmitPrompt": s.Title = Str(h, "prompt").Trim().Split('\n')[0]; s.State = AgentState.Working; s.Step = "Thinking…"; break;
            case "preToolUse": s.State = AgentState.Working; s.Step = DescribeCursor(tool, input).step; break;
            case "postToolUse": case "postToolUseFailure": case "afterShellExecution": case "afterMCPExecution":
                if (s.State != AgentState.Done) s.State = AgentState.Working; break;
            case "afterFileEdit": s.State = AgentState.Working; s.Step = "Edited " + Path.GetFileName(Str(h, "file_path")); break;
            case "beforeShellExecution": case "beforeMCPExecution":
                bool shell = ev == "beforeShellExecution";
                var what = shell ? "Run a command" : $"Use {tool}";
                var full = shell ? Str(h, "command") : Str(h, "tool_input") is { Length: > 0 } ti ? ti : input.ToJsonString(new JsonSerializerOptions { WriteIndented = true });
                s.State = AgentState.Working;
                s.Step = shell ? (Str(h, "command") is { Length: > 0 } cmd ? cmd : "Running a command") : $"Using {tool}";
                if (pipe == null) break;
                if (!Prefs.S.IsOn(ActivityKind.Claude)) { pipe.Dispose(); break; }
                var ask = new ClaudeAsk { Session = sid, ToolUse = Str(h, "tool_use_id") is { Length: > 0 } t ? t : null, Tool = shell ? "Shell" : tool, What = what, Full = full, Pipe = pipe, Cursor = true };
                Asks.Add(ask);
                s.State = AgentState.Waiting; s.Step = what;
                Put(s);
                ShowAsk(ask, s);
                WatchHangup(ask);
                model?.Notify();
                return;
            case "stop":
                Drop(a => a.Session == sid);
                var status = Str(h, "status") is { Length: > 0 } st ? st : "completed";
                s.State = AgentState.Done;
                s.Step = status == "completed" ? "Done" : status == "aborted" ? "Stopped" : "Stopped with an error";
                AnnounceDone(s); break;
            case "sessionEnd": Drop(a => a.Session == sid); Sessions.RemoveAll(x => x.Id == sid); model?.Notify(); return;
        }
        pipe?.Dispose();
        Put(s); Remember(s.Cwd); model?.Notify();
    }

    static (string step, string ask, string full) DescribeCursor(string tool, JsonObject i)
    {
        string P(params string[] ks) => Path.GetFileName(ks.Select(k => Str(i, k)).FirstOrDefault(x => x.Length > 0) ?? "");
        switch (tool)
        {
            case "Shell": return Describe("Bash", i);
            case "Write": case "Edit": case "StrReplace": case "MultiEdit": var f = P("file_path", "path"); return ($"Editing {f}", $"Edit {f}", f);
            case "Delete": var d = P("path"); return ($"Deleting {d}", $"Delete {d}", d);
            case "Read": var r = P("file_path", "path"); return ($"Reading {r}", $"Read {r}", r);
        }
        if (tool.StartsWith("MCP:")) { var n = tool[4..]; return ($"Using {n}", $"Use {n}", n); }
        return Describe(tool, i);
    }

    static JsonObject? ReadJson(string path)
    {
        try
        {
            if (!File.Exists(path)) return new JsonObject();
            var t = File.ReadAllText(path);
            if (t.Trim().Length == 0) return new JsonObject();
            return JsonNode.Parse(t, documentOptions: new JsonDocumentOptions { CommentHandling = JsonCommentHandling.Skip, AllowTrailingCommas = true }) as JsonObject;
        }
        catch { return null; }
    }

    static bool IsOurs(JsonNode? n) => n?.ToJsonString().Contains("notch-hook") == true;

    public static bool ReadCursorInstalled() => ReadJson(CursorHooksPath)?["hooks"] is JsonObject h && h.Any(kv => kv.Value is JsonArray a && a.Any(IsOurs));

    /// Adds (or removes) Brimly's hooks in Cursor's hooks.json, leaving any others alone.
    public void SetCursorConnected(bool on)
    {
        var cfg = ReadJson(CursorHooksPath);
        if (cfg == null) { Message = "Cursor's hooks file couldn't be read, so it was left alone."; model?.Notify(); return; }
        if (on) CopyHelper();
        Backup(CursorHooksPath);
        var hooks = cfg["hooks"] as JsonObject ?? new JsonObject();
        foreach (var k in hooks.Select(kv => kv.Key).ToList())
            if (hooks[k] is JsonArray list)
            {
                foreach (var x in list.Where(IsOurs).ToList()) list.Remove(x);
                if (list.Count == 0) hooks.Remove(k);
            }
        if (on)
        {
            void Add(string e, JsonObject hook) { if (hooks[e] is not JsonArray a) hooks[e] = a = new JsonArray(); a.Add(hook); }
            foreach (var e in new[] { "sessionStart", "sessionEnd", "beforeSubmitPrompt", "preToolUse", "postToolUse", "afterFileEdit", "stop" })
                Add(e, new JsonObject { ["command"] = HookCommand, ["timeout"] = 10 });
            if (CursorGate)
                foreach (var e in new[] { "beforeShellExecution", "beforeMCPExecution" })
                    Add(e, new JsonObject { ["command"] = HookCommand + " --wait", ["timeout"] = 600 });
        }
        cfg["version"] ??= 1;
        cfg["hooks"] = hooks.DeepClone();
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(CursorHooksPath)!);
            if (hooks.Count == 0 && cfg.Count <= 2) File.Delete(CursorHooksPath);
            else WriteAtomic(CursorHooksPath, cfg);
        }
        catch (Exception e) { Message = "Couldn't save Cursor's hooks: " + e.Message; model?.Notify(); return; }
        CursorInstalled = ReadCursorInstalled();
        Message = CursorInstalled ? "Connected. Cursor's agent will show up here (restart Cursor if it's open)." : "Cursor disconnected.";
        model?.Notify();
    }

    // ---------- Answers ----------
    public enum Answer { Allow, Deny, There }

    public void Answer_(ClaudeAsk a, Answer ans, bool bringForward = true)
    {
        JsonObject? output = ans switch
        {
            Answer.Allow => new JsonObject { ["hookSpecificOutput"] = new JsonObject { ["hookEventName"] = "PermissionRequest", ["decision"] = new JsonObject { ["behavior"] = "allow" } } },
            Answer.Deny => new JsonObject { ["hookSpecificOutput"] = new JsonObject { ["hookEventName"] = "PermissionRequest", ["decision"] = new JsonObject { ["behavior"] = "deny", ["message"] = "Denied from the notch." } } },
            _ => null,
        };
        if (a.Cursor)
            output = ans switch
            {
                Answer.Allow => new JsonObject { ["permission"] = "allow" },
                Answer.Deny => new JsonObject { ["permission"] = "deny", ["user_message"] = "Denied from the notch.", ["agent_message"] = "The user denied this from the notch." },
                _ => new JsonObject { ["permission"] = "ask" },
            };
        if (a.Pipe != null)
        {
            try
            {
                var bytes = Encoding.UTF8.GetBytes((output?.ToJsonString() ?? "{}") + "\n");
                a.Pipe.Write(bytes, 0, bytes.Length);
                a.Pipe.Flush();
                try { a.Pipe.WaitForPipeDrain(); } catch { }
            }
            catch { }
            a.Pipe.Dispose();
        }
        Asks.Remove(a);
        model?.Dismiss("claude-ask-" + a.Id);
        if (Sessions.FirstOrDefault(x => x.Id == a.Session) is { } s)
        {
            switch (ans)
            {
                case Answer.Allow: s.State = AgentState.Working; s.Step = "Allowed: " + a.What; break;
                case Answer.Deny: s.State = AgentState.Working; s.Step = "Denied: " + a.What; break;
                default: s.Step = $"Answer in {s.HostName ?? "Claude"}"; if (bringForward) Jump(s); break;
            }
        }
        model?.Notify();
    }

    void Drop(Func<ClaudeAsk, bool> match)
    {
        foreach (var a in Asks.Where(match).ToList())
        {
            a.Pipe?.Dispose();
            model?.Dismiss("claude-ask-" + a.Id);
            Asks.Remove(a);
        }
    }

    /// The hook went away (answered in the agent itself, or it quit): forget the question.
    void WatchHangup(ClaudeAsk a)
    {
        var pipe = a.Pipe;
        if (pipe == null) return;
        _ = System.Threading.Tasks.Task.Run(async () =>
        {
            try { var b = new byte[1]; int n = await pipe.ReadAsync(b); if (n > 0) return; } catch { }
            Ui.OnUI(() =>
            {
                if (!Asks.Contains(a)) return;
                Drop(x => x == a);
                if (Sessions.FirstOrDefault(x => x.Id == a.Session) is { } s) { s.State = AgentState.Working; s.Step = $"Answered in {s.HostName ?? "Claude"}"; }
                model?.Notify();
            });
        });
    }

    void Tidy()
    {
        // Not answered in 2 minutes: let the agent ask the normal way, so it never waits long.
        foreach (var a in Asks.Where(a => (DateTime.Now - a.At).TotalSeconds > 120).ToList()) Answer_(a, Answer.There, false);
        var now = DateTime.Now;
        int before = Sessions.Count;
        Sessions.RemoveAll(s =>
        {
            var age = (now - s.Updated).TotalSeconds;
            return (s.State == AgentState.Done && age > 15 * 60) || (s.State == AgentState.Idle && age > 30 * 60) || age > 3 * 3600;
        });
        if (Sessions.Count != before) model?.Notify();
    }

    // ---------- Live activities ----------
    void ShowAsk(ClaudeAsk a, ClaudeSession s)
    {
        if (model == null) return;
        model.Show(new LiveActivity
        {
            Key = "claude-ask-" + a.Id, Style = LiveActivity.Kind.Banner, Icon = G.Sparkle, Color = C.ClaudeOrange,
            Title = a.What + "?", Detail = $"{s.Name} · {s.Project}", Body = a.Full.Split('\n')[0],
            Buttons = { new ActivityButton(G.Close, C.A(C.Red, 0.85), () => Answer_(a, Answer.Deny)), new ActivityButton(G.Check, C.A(C.Green, 0.85), () => Answer_(a, Answer.Allow)) },
            Duration = 600, Sticky = true, Tap = () => model.Open(Page.Claude),
        });
    }

    void AnnounceDone(ClaudeSession s)
    {
        model?.Show(new LiveActivity { Key = "claude-done-" + s.Id, Icon = G.Check, Color = C.Green, Title = $"{s.Name} · {s.Project}",
                                       Detail = s.Step == "Done" ? "Done ✓" : s.Step, Duration = 4, Tap = () => Jump(s) });
    }

    /// Brings the app the session runs in to the front.
    public void Jump(ClaudeSession s)
    {
        if (s.Host == null) return;
        try
        {
            var name = Path.GetFileNameWithoutExtension(s.Host);
            foreach (var p in Process.GetProcessesByName(name))
                if (p.MainWindowHandle != IntPtr.Zero) { Native.ForceForeground(p.MainWindowHandle); break; }
        }
        catch { }
        model?.BeginClose();
    }

    // ---------- Cards ----------
    public string CardSignature(string id)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        return s == null ? id : $"{id}|{s.State}|{s.Title}|{s.Step}|{Asks.Count(a => a.Session == id)}";
    }

    public IEnumerable<(FrameworkElement el, bool star)> Card(string id, NotchModel m)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null) yield break;
        yield return (StateIcon(s), false);
        var title = Ui.Text(s.Title.Length == 0 ? $"{s.Name} · {s.Project}" : s.Title, 12); title.TextTrimming = TextTrimming.CharacterEllipsis;
        var sub = Ui.Text($"{s.Project} · {s.Step}", 10, null, C.W(0.55)); sub.TextTrimming = TextTrimming.CharacterEllipsis;
        yield return (Ui.V(1, title, sub), true);
        if (Asks.FirstOrDefault(a => a.Session == id) is { } ask)
        {
            yield return (Ui.SmallIcon(G.Close, () => Answer_(ask, Answer.Deny), C.Red), false);
            yield return (Ui.SmallIcon(G.Check, () => Answer_(ask, Answer.Allow), C.Green), false);
        }
        if (s.Host != null) yield return (Ui.SmallIcon(G.Open, () => Jump(s)), false);
    }

    public static FrameworkElement StateIcon(ClaudeSession s) => s.State switch
    {
        AgentState.Working => ClaudeMark.Make(13, s.Tool, true),
        AgentState.Waiting => Ui.Icon("✋", 13, C.Yellow),
        AgentState.Done => Ui.Icon(G.Check, 13, C.Green),
        _ => ClaudeMark.Make(13, s.Tool, false),
    };

    // ---------- New tasks ----------
    void Remember(string cwd)
    {
        if (cwd.Length == 0 || string.Equals(cwd.TrimEnd('\\'), Home, StringComparison.OrdinalIgnoreCase)) return;
        var list = Store.Load("claude.projects", new List<string>());
        list.RemoveAll(p => string.Equals(p, cwd, StringComparison.OrdinalIgnoreCase));
        list.Insert(0, cwd);
        Store.Save("claude.projects", list.Take(8).ToList());
    }

    public async void PickProject()
    {
        if (model != null) model.HoldOpen = true;
        try
        {
            var p = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary };
            p.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(p, NotchWindow.Instance!.Hwnd);
            var f = await p.PickSingleFolderAsync();
            if (f != null) SetProject(f.Path);
        }
        catch (Exception e) { Log.Warn("Pick project: " + e.Message); }
        finally { if (model != null) model.HoldOpen = false; }
    }

    public void SetProject(string path) { Project = path; Store.Save("claude.project", path); Remember(path); model?.Notify(); }

    /// A command-line tool on your PATH or in the usual install folders.
    public static string? FindTool(string name)
    {
        var dirs = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries).ToList();
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        dirs.AddRange(new[] { Path.Combine(Home, ".local", "bin"), Path.Combine(appData, "npm"), Path.Combine(Home, ".bun", "bin"), Path.Combine(local, "Programs", "cursor", "resources", "app", "bin") });
        foreach (var d in dirs)
            foreach (var ext in new[] { ".exe", ".cmd", ".bat", "" })
            {
                try { var p = Path.Combine(d.Trim('"'), name + ext); if (File.Exists(p)) return p; } catch { }
            }
        return null;
    }

    static string? CursorApp()
    {
        var p = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "cursor", "Cursor.exe");
        return File.Exists(p) ? p : null;
    }

    /// Starts the chosen AI app on the task, in the chosen project, in a new terminal window.
    public void StartTask()
    {
        var text = TaskText.Trim();
        if (text.Length == 0) return;
        if (Project == null) { Message = "Pick a project folder first."; model?.Notify(); return; }
        switch (Prefs.S.AiTool)
        {
            case AITool.Wisp: return;
            case AITool.Claude:
                if (FindTool("claude") is not string bin) { Message = "Couldn't find Claude Code on this PC. Install it, then try again."; break; }
                RunInTerminal(bin, text, Project, "Started in a terminal."); break;
            case AITool.Codex:
                if (FindTool("codex") is not string cx) { Message = "Codex isn't installed on this PC. Install the Codex CLI, then try again."; break; }
                RunInTerminal(cx, text, Project, "Started Codex in a terminal."); break;
            case AITool.Cursor:
                if (FindTool("cursor-agent") is string ca) RunInTerminal(ca, text, Project, "Started Cursor's agent in a terminal.");
                else if (CursorApp() is string app)
                {
                    ClipboardWatch.CopyText(text);
                    Process.Start(new ProcessStartInfo(app, "\"" + Project + "\"") { UseShellExecute = true });
                    TaskText = ""; Message = "Opened in Cursor. Your task is copied: press Ctrl+L, then Ctrl+V.";
                    model?.BeginClose();
                }
                else Message = "Cursor isn't installed on this PC.";
                break;
        }
        model?.Notify();
    }

    void RunInTerminal(string bin, string text, string dir, string done)
    {
        try
        {
            // PowerShell single-quoted strings: double any ' inside.
            static string Q(string s) => "'" + s.Replace("'", "''") + "'";
            var script = $"Set-Location -LiteralPath {Q(dir)}; Clear-Host; & {Q(bin)} {Q(text)}";
            var encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
            var wt = FindTool("wt");
            var psi = wt != null
                ? new ProcessStartInfo(wt, $"-d \"{dir}\" powershell -NoExit -EncodedCommand {encoded}")
                : new ProcessStartInfo("powershell.exe", $"-NoExit -EncodedCommand {encoded}") { WorkingDirectory = dir };
            psi.UseShellExecute = true;
            Process.Start(psi);
            TaskText = ""; Message = done;
            model?.BeginClose();
        }
        catch (Exception e) { Message = "Couldn't start: " + e.Message; }
    }

    // ---------- Connect to Claude Code (hooks in ~/.claude/settings.json) ----------
    static readonly (string ev, string? matcher)[] AsyncEvents =
    {
        ("SessionStart", null), ("UserPromptSubmit", null), ("PreToolUse", "*"), ("PostToolUse", "*"), ("Notification", null), ("Stop", null), ("SessionEnd", null),
    };

    public static bool ReadInstalled() => ReadJson(SettingsPath)?["hooks"]?["PermissionRequest"] is JsonArray a && a.Any(IsOurs);

    static void CopyHelper()
    {
        try
        {
            var src = Path.Combine(AppContext.BaseDirectory, "notch-hook.exe");
            if (!File.Exists(src)) { Log.Warn("notch-hook.exe is missing next to Brimly.exe"); return; }
            Directory.CreateDirectory(Log.Dir);
            if (File.Exists(HookPath) && new FileInfo(HookPath).Length == new FileInfo(src).Length &&
                File.ReadAllBytes(HookPath).AsSpan().SequenceEqual(File.ReadAllBytes(src))) return;
            File.Copy(src, HookPath, true);
        }
        catch (Exception e) { Log.Warn("Copy hook: " + e.Message); }
    }

    static void Backup(string path)
    {
        try { var b = path + ".brimly-backup"; if (File.Exists(path) && !File.Exists(b)) File.Copy(path, b); } catch { }
    }

    static void WriteAtomic(string path, JsonObject o)
    {
        var tmp = path + ".brimly-tmp";
        File.WriteAllText(tmp, o.ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }));
        File.Move(tmp, path, true);
    }

    /// Adds (or removes) Brimly's hooks, keeping everything else in your settings as it was.
    public void SetConnected(bool on)
    {
        var settings = ReadJson(SettingsPath);
        if (settings == null) { Message = "Your Claude Code settings file couldn't be read, so it was left alone."; model?.Notify(); return; }
        if (on) CopyHelper();
        Backup(SettingsPath);
        var hooks = settings["hooks"] as JsonObject ?? new JsonObject();
        foreach (var k in hooks.Select(kv => kv.Key).ToList())
            if (hooks[k] is JsonArray list)
            {
                foreach (var x in list.Where(IsOurs).ToList()) list.Remove(x);
                if (list.Count == 0) hooks.Remove(k);
            }
        if (on)
        {
            void Add(string e, string? matcher, JsonObject hook)
            {
                var entry = new JsonObject { ["hooks"] = new JsonArray(hook) };
                if (matcher != null) entry["matcher"] = matcher;
                if (hooks[e] is not JsonArray a) hooks[e] = a = new JsonArray();
                a.Add(entry);
            }
            foreach (var (e, m) in AsyncEvents) Add(e, m, new JsonObject { ["type"] = "command", ["command"] = HookCommand, ["async"] = true, ["timeout"] = 10 });
            Add("PermissionRequest", "*", new JsonObject { ["type"] = "command", ["command"] = HookCommand, ["timeout"] = 600 });
        }
        if (hooks.Count == 0) settings.Remove("hooks"); else settings["hooks"] = hooks.DeepClone();
        try { Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!); WriteAtomic(SettingsPath, settings); }
        catch (Exception e) { Message = "Couldn't save Claude Code's settings: " + e.Message; model?.Notify(); return; }
        Installed = ReadInstalled();
        Message = Installed ? "Connected. New and running Claude Code sessions will show up here." : "Disconnected. Claude Code is back to normal.";
        model?.Notify();
    }
}

/// The spinning mark of the AI app (Claude's ✳, Cursor's arrow).
public static class ClaudeMark
{
    public static Color ColorOf(AITool t) => t switch { AITool.Cursor => C.Cyan, AITool.Codex => C.White, AITool.Wisp => C.WispPurple, _ => C.ClaudeOrange };
    public static string IconOf(AITool t) => t switch { AITool.Cursor => G.Cursor, AITool.Codex => G.Code, _ => G.Sparkle };

    public static FrameworkElement Make(double size, AITool tool, bool spinning)
    {
        var el = Ui.Icon(IconOf(tool), size, ColorOf(tool));
        if (!spinning) return el;
        el.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        var rot = new RotateTransform();
        el.RenderTransform = rot;
        var a = new DoubleAnimation { From = 0, To = 360, Duration = new Duration(TimeSpan.FromSeconds(2)), RepeatBehavior = RepeatBehavior.Forever };
        Storyboard.SetTarget(a, rot);
        Storyboard.SetTargetProperty(a, "Angle");
        var sb = new Storyboard(); sb.Children.Add(a);
        el.Loaded += (_, _) => sb.Begin();
        el.Unloaded += (_, _) => sb.Stop();
        return el;
    }
}
