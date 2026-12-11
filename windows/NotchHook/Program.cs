// notch-hook.exe: Claude Code (and Cursor) run this for each hook event. It passes the event to
// Brimly over a private named pipe. For a permission request it waits for your Allow / Deny in the
// notch and prints the answer. Windows version of Helper/notch-hook.swift.
//
// It always fails open: if Brimly isn't running, or you don't answer, it prints nothing and exits 0,
// so the agent just asks you the normal way.
using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;

static class Program
{
    public static string PipeName => "Brimly.Hooks." + Environment.UserName;

    static int Main(string[] args)
    {
        try { Run(args); } catch { }
        return 0;
    }

    static void Run(string[] args)
    {
        Console.InputEncoding = Encoding.UTF8;
        var input = Console.In.ReadToEnd();
        if (JsonNode.Parse(input) is not JsonObject hook) return;
        var ev = hook["hook_event_name"]?.GetValue<string>() ?? "";
        bool waits = ev == "PermissionRequest" || args.Contains("--wait");

        var msg = new JsonObject { ["hook"] = hook.DeepClone() };
        if (HostApp() is string h) msg["host"] = h;
        if (waits) msg["wait"] = true;
        var data = Encoding.UTF8.GetBytes(msg.ToJsonString() + "\n");

        using var pipe = new NamedPipeClientStream(".", PipeName, PipeDirection.InOut, PipeOptions.CurrentUserOnly);
        try { pipe.Connect(400); } catch { return; }        // Brimly isn't running: carry on as normal.
        pipe.Write(data, 0, data.Length);
        pipe.Flush();
        if (!waits) return;

        // Wait for the answer (Claude Code gives a hook up to 10 minutes; stop a bit before).
        var reply = new MemoryStream();
        var read = Task.Run(() =>
        {
            var buf = new byte[4096];
            int n;
            while ((n = pipe.Read(buf, 0, buf.Length)) > 0)
            {
                reply.Write(buf, 0, n);
                if (buf.AsSpan(0, n).IndexOf((byte)'\n') >= 0) break;
            }
        });
        if (!read.Wait(TimeSpan.FromSeconds(590))) return;
        var text = Encoding.UTF8.GetString(reply.ToArray()).Trim();
        // Only pass on a real decision; anything else means "ask as usual".
        if (JsonNode.Parse(text) is JsonObject o && (o["hookSpecificOutput"] != null || o["permission"] != null))
        {
            using var stdout = Console.OpenStandardOutput();
            var bytes = Encoding.UTF8.GetBytes(text);
            stdout.Write(bytes, 0, bytes.Length);
        }
    }

    // The app this agent runs inside (Windows Terminal, VS Code, Cursor…), found by walking up the
    // parent processes and skipping shells and the agent's own processes.
    static readonly HashSet<string> Skip = new(StringComparer.OrdinalIgnoreCase)
    {
        "notch-hook", "claude", "node", "cmd", "powershell", "pwsh", "bash", "sh", "wsl", "wslhost", "conhost", "openconsole",
        "git-bash", "mintty", "codex", "cursor-agent", "python", "py",
    };

    static string? HostApp()
    {
        var parents = ParentMap();
        int pid = Environment.ProcessId;
        for (int i = 0; i < 40; i++)
        {
            if (!parents.TryGetValue(pid, out var parent) || parent <= 4) break;
            pid = parent;
            try
            {
                using var p = Process.GetProcessById(pid);
                if (Skip.Contains(p.ProcessName)) continue;
                return p.MainModule?.FileName ?? p.ProcessName;
            }
            catch { }
        }
        return null;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PROCESSENTRY32
    {
        public uint dwSize, cntUsage, th32ProcessID; public IntPtr th32DefaultHeapID; public uint th32ModuleID, cntThreads, th32ParentProcessID;
        public int pcPriClassBase; public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr snap, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr snap, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    static Dictionary<int, int> ParentMap()
    {
        var map = new Dictionary<int, int>();
        var snap = CreateToolhelp32Snapshot(2, 0);
        if (snap == IntPtr.Zero || snap == new IntPtr(-1)) return map;
        try
        {
            var e = new PROCESSENTRY32 { dwSize = (uint)Marshal.SizeOf<PROCESSENTRY32>() };
            if (Process32FirstW(snap, ref e))
                do map[(int)e.th32ProcessID] = (int)e.th32ParentProcessID; while (Process32NextW(snap, ref e));
        }
        finally { CloseHandle(snap); }
        return map;
    }
}
