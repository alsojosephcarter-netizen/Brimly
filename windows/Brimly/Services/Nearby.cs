using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Brimly.Notch;
using Windows.Devices.Enumeration;
using Windows.Networking.ServiceDiscovery.Dnssd;
using Windows.Networking.Sockets;

namespace Brimly.Services;

public sealed record Peer(string Id, string Name, string Host, int Port);
public sealed record ChatLine(bool Mine, string Name, string Text);

/// Notch to Notch: a group chat with everyone running Brimly on the same network (Nearby.swift).
/// Compatible with the Mac app: the same Bonjour/DNS-SD service (_notchapp._tcp, TXT "id" and "name"),
/// and the same message frames (4-byte big-endian length, then JSON {"t":"msg","text","from","name"}),
/// one connection per message. Windows advertises and browses with its own DNS-SD support.
public sealed class Nearby
{
    public static Nearby Shared { get; } = new();
    public const string Service = "_notchapp._tcp";
    public const int MaxText = 300;
    public static readonly string[] Emoji = { "❤️", "😂", "🔥", "👍", "😮" };
    public List<Peer> Peers = new();
    public List<ChatLine> Group = new();
    public string MyId => Prefs.S.NearbyId;
    public string MyName = Environment.MachineName;
    StreamSocketListener? listener;
    DnssdServiceInstance? instance;
    DeviceWatcher? watcher;
    readonly Dictionary<string, Peer> found = new();       // by DNS-SD device id
    readonly Dictionary<string, DateTime> lastFrom = new();

    static readonly string[] Props =
    {
        "System.Devices.Dnssd.HostName", "System.Devices.Dnssd.ServiceName", "System.Devices.Dnssd.InstanceName",
        "System.Devices.IpAddress", "System.Devices.Dnssd.PortNumber", "System.Devices.Dnssd.TextAttributes",
    };

    public async void Start()
    {
        if (!Prefs.S.IsOn(Feature.Nearby) || listener != null) return;
        try
        {
            try
            {
                using var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName");
                var friendly = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer")?.GetValue("") as string;
                MyName = Environment.MachineName;
            }
            catch { }
            listener = new StreamSocketListener();
            listener.ConnectionReceived += (s, e) => { var t = Receive(e.Socket); };
            await listener.BindServiceNameAsync("");      // any free port
            int port = int.Parse(listener.Information.LocalPort);
            // The Mac names the service after the computer. A DNS-SD name can't contain dots.
            var safe = MyName.Replace(".", "-");
            instance = new DnssdServiceInstance($"{safe}.{Service}.local", null, (ushort)port);
            instance.TextAttributes["id"] = MyId;
            instance.TextAttributes["name"] = MyName;
            var reg = await instance.RegisterStreamSocketListenerAsync(listener);
            Checks.Set("Notch to Notch", $"advertising: {reg.Status} on port {port}");
            Log.Info("Nearby: advertised " + reg.Status);

            var aqs = "System.Devices.AepService.ProtocolId:={4526e8c1-8aac-4153-9b16-55e86ada0e54} AND " +
                      $"System.Devices.Dnssd.Domain:=\"local\" AND System.Devices.Dnssd.ServiceName:=\"{Service}\"";
            watcher = DeviceInformation.CreateWatcher(aqs, Props, DeviceInformationKind.AssociationEndpointService);
            watcher.Added += (_, d) => Found(d.Id, d.Properties);
            watcher.Updated += (_, u) => Found(u.Id, u.Properties);
            watcher.Removed += (_, u) => { lock (found) found.Remove(u.Id); Publish(); };
            watcher.Start();
        }
        catch (Exception e) { Checks.Set("Notch to Notch", "FAILED: " + e.Message); Log.Error("Nearby: " + e); Stop(); }
    }

    void Found(string devId, IReadOnlyDictionary<string, object> p)
    {
        try
        {
            string? id = null, name = null;
            if (p.TryGetValue("System.Devices.Dnssd.TextAttributes", out var ta) && ta is string[] attrs)
                foreach (var a in attrs)
                {
                    var i = a.IndexOf('=');
                    if (i <= 0) continue;
                    if (a[..i] == "id") id = a[(i + 1)..];
                    if (a[..i] == "name") name = a[(i + 1)..];
                }
            if (id == null || id == MyId) return;
            name ??= p.TryGetValue("System.Devices.Dnssd.InstanceName", out var inst) ? inst as string : null;
            string? host = null;
            if (p.TryGetValue("System.Devices.IpAddress", out var ip) && ip is string[] ips && ips.Length > 0)
                host = ips.FirstOrDefault(x => !x.Contains(':')) ?? ips[0];
            host ??= p.TryGetValue("System.Devices.Dnssd.HostName", out var hn) ? hn as string : null;
            int port = p.TryGetValue("System.Devices.Dnssd.PortNumber", out var po) && po != null ? Convert.ToInt32(po) : 0;
            if (host == null || port == 0) return;
            lock (found) found[devId] = new Peer(id, name ?? "Computer", host, port);
            Publish();
        }
        catch (Exception e) { Log.Warn("Nearby peer: " + e.Message); }
    }

    void Publish()
    {
        List<Peer> list;
        lock (found) list = found.Values.GroupBy(x => x.Id).Select(g => g.First()).OrderBy(x => x.Name).ToList();
        Ui.OnUI(() =>
        {
            foreach (var p in list.Where(p => Peers.All(o => o.Id != p.Id))) Log.Info("Nearby: found a peer");
            Peers = list;
            NotchModel.Shared?.Notify();
        });
    }

    public void Stop()
    {
        try { watcher?.Stop(); } catch { }
        try { listener?.Dispose(); } catch { }
        watcher = null; listener = null; instance = null;
        lock (found) found.Clear();
        Peers = new();
        NotchModel.Shared?.Notify();
    }

    public static string Clean(string s)
    {
        var flat = new string(s.Select(c => char.IsControl(c) ? ' ' : c).ToArray()).Trim();
        var si = new System.Globalization.StringInfo(flat);
        return si.LengthInTextElements > MaxText ? si.SubstringByTextElements(0, MaxText) : flat;
    }

    public void SendToGroup(string raw)
    {
        var text = Clean(raw);
        if (text.Length == 0 || Peers.Count == 0) return;
        foreach (var p in Peers.ToList()) _ = Send(new Dictionary<string, string> { ["t"] = "msg", ["text"] = text }, p);
        Remember(new ChatLine(true, MyName, text));
        var m = NotchModel.Shared;
        if (!(m.Expanded && m.Page == Page.Nearby))
            m.Show(new LiveActivity { Key = "n2n-sent", Icon = G.Send, Color = C.Cyan, Title = Peers.Count == 1 ? $"Sent to {Peers[0].Name}" : $"Sent to {Peers.Count} computers", Detail = text, Duration = 1.6 });
    }

    void Remember(ChatLine l)
    {
        Group.Add(l);
        if (Group.Count > 50) Group.RemoveRange(0, Group.Count - 50);
        NotchModel.Shared?.Notify();
    }

    async Task Send(Dictionary<string, string> msg, Peer p)
    {
        msg["from"] = MyId; msg["name"] = MyName;
        var body = JsonSerializer.SerializeToUtf8Bytes(msg);
        var frame = new byte[4 + body.Length];
        frame[0] = (byte)(body.Length >> 24); frame[1] = (byte)(body.Length >> 16); frame[2] = (byte)(body.Length >> 8); frame[3] = (byte)body.Length;
        body.CopyTo(frame, 4);
        try
        {
            using var c = new TcpClient();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            await c.ConnectAsync(p.Host, p.Port, cts.Token);
            var s = c.GetStream();
            await s.WriteAsync(frame, cts.Token);
            await s.FlushAsync(cts.Token);
            c.Client.Shutdown(SocketShutdown.Send);
            // Wait for the other side to close (it does once it has read the frame).
            var one = new byte[1];
            try { await s.ReadAsync(one, cts.Token); } catch { }
        }
        catch (Exception e) { Log.Warn("Nearby send failed: " + e.Message); }
    }

    async Task Receive(StreamSocket sock)
    {
        try
        {
            using (sock)
            using (var stream = sock.InputStream.AsStreamForRead())
            using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(90)))
            {
                var head = new byte[4];
                if (!await ReadExactly(stream, head, cts.Token)) return;
                int len = head[0] << 24 | head[1] << 16 | head[2] << 8 | head[3];
                if (len <= 0 || len > 16 * 1024) return;                 // far too big for a message
                var body = new byte[len];
                if (!await ReadExactly(stream, body, cts.Token)) return;
                var m = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(body);
                if (m == null) return;
                var dict = m.Where(kv => kv.Value.ValueKind == JsonValueKind.String).ToDictionary(kv => kv.Key, kv => kv.Value.GetString() ?? "");
                Ui.OnUI(() => Handle(dict));
            }
        }
        catch (Exception e) { Log.Warn("Nearby receive: " + e.Message); }
    }

    static async Task<bool> ReadExactly(Stream s, byte[] buf, CancellationToken ct)
    {
        int got = 0;
        while (got < buf.Length) { int n = await s.ReadAsync(buf.AsMemory(got), ct); if (n == 0) return false; got += n; }
        return true;
    }

    void Handle(Dictionary<string, string> m)
    {
        if (!m.TryGetValue("t", out var t) || !m.TryGetValue("from", out var from) || from == MyId) return;
        if (t is not ("msg" or "emoji")) return;
        var name = (m.GetValueOrDefault("name") ?? "Someone");
        if (name.Length > 40) name = name[..40];
        if (lastFrom.TryGetValue(from, out var last) && (DateTime.Now - last).TotalSeconds < 1) return;
        lastFrom[from] = DateTime.Now;
        var text = Clean(m.GetValueOrDefault("text") ?? m.GetValueOrDefault("emoji") ?? "");
        if (text.Length == 0) return;
        Remember(new ChatLine(false, name, text));
        var model = NotchModel.Shared;
        if (model.Expanded && model.Page == Page.Nearby) return;
        model.Show(new LiveActivity
        {
            Key = "n2n-msg", Style = LiveActivity.Kind.Banner, Icon = G.Chat, Color = C.Cyan, Title = name,
            Detail = "Network group chat · tap to reply", Body = text, Duration = 6, Tap = () => model.Open(Page.Nearby),
        });
    }
}
