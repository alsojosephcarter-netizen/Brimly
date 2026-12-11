using System.Data.OleDb;
using Brimly.Notch;

namespace Brimly.Services;

public enum SearchKind { All, Apps, Files, Folders, Downloads, Images, Videos, Music, System }

public sealed record SearchResult(string Path, string Name, HashSet<SearchKind> Kinds, string Where, DateTime? LastUsed, bool Hidden);

/// Search everything on this PC. On the Mac this uses Spotlight; on Windows it asks Windows Search
/// (the same index the Start menu and File Explorer use) and also looks through Start menu apps.
public sealed class NotchSearch
{
    public static NotchSearch Shared { get; } = new();
    public string Text = "";
    public SearchKind Kind = SearchKind.All;
    public List<SearchResult> Results = new();
    public bool Searching;
    public int Selected;
    List<SearchResult> all = new();
    int generation;
    static readonly string Home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public IEnumerable<SearchResult> Shown => Results.Take(40);

    public void Type(string s)
    {
        Text = s; Selected = 0;
        int gen = ++generation;
        Ui.Delay(0.12, () => { if (gen == generation) Run(gen); });
    }
    public void Pick(SearchKind k) { Kind = k; Selected = 0; Filter(); NotchModel.Shared.Notify(); }
    public void NextKind(int d)
    {
        var a = Enum.GetValues<SearchKind>();
        Pick(a[((int)Kind + d + a.Length) % a.Length]);
    }
    public void Move(int d) { var n = Shown.Count(); if (n == 0) return; Selected = Math.Clamp(Selected + d, 0, n - 1); NotchModel.Shared.Notify(); }
    public void Clear() { generation++; Text = ""; all = new(); Results = new(); Selected = 0; Kind = SearchKind.All; Searching = false; }
    public void Open(SearchResult r) { Shell.Open(r.Path); Rewind.Shared.Add("file", r.Name, "Opened from Search", r.Path); }

    async void Run(int gen)
    {
        var words = Text.Trim();
        if (words.Length == 0) { all = new(); Results = new(); Searching = false; NotchModel.Shared.Notify(); return; }
        Searching = true; NotchModel.Shared.Notify();
        List<SearchResult> found;
        try { found = await Task.Run(() => Query(words)); }
        catch (Exception e) { Log.Warn("Search: " + e.Message); found = new(); Checks.Set("Search", "Windows Search failed: " + e.Message); }
        if (gen != generation) return;
        var low = words.ToLowerInvariant();
        all = found.OrderByDescending(r => Score(r, low)).ToList();
        Searching = false;
        Filter();
        NotchModel.Shared.Notify();
    }

    void Filter() => Results = all.Where(r => Kind switch
    {
        SearchKind.System => true,
        SearchKind.All => !r.Hidden,
        _ => !r.Hidden && r.Kinds.Contains(Kind),
    }).ToList();

    static List<SearchResult> Query(string words)
    {
        var outList = new List<SearchResult>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var parts = words.Split(' ', StringSplitOptions.RemoveEmptyEntries);

        // Start menu apps (shortcuts), which the file index often leaves out.
        foreach (var dir in new[] { Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu), Environment.GetFolderPath(Environment.SpecialFolder.StartMenu) })
        {
            if (!Directory.Exists(dir)) continue;
            try
            {
                foreach (var f in Directory.EnumerateFiles(dir, "*.lnk", SearchOption.AllDirectories))
                {
                    var name = System.IO.Path.GetFileNameWithoutExtension(f);
                    if (!parts.All(p => name.Contains(p, StringComparison.OrdinalIgnoreCase))) continue;
                    if (name.Contains("uninstall", StringComparison.OrdinalIgnoreCase)) continue;
                    if (seen.Add(name)) outList.Add(new SearchResult(f, name, new() { SearchKind.Apps }, "Start menu", File.GetLastAccessTime(f), false));
                }
            }
            catch { }
        }

        // Windows Search index.
        string Esc(string s) => s.Replace("'", "''").Replace("%", "[%]").Replace("_", "[_]").Replace("[", "[[]");
        var where = string.Join(" AND ", parts.Select(p => $"System.ItemNameDisplay LIKE '%{Esc(p)}%'"));
        var sql = "SELECT TOP 400 System.ItemPathDisplay, System.ItemNameDisplay, System.Kind, System.DateAccessed, System.DateModified, System.ItemUrl " +
                  $"FROM SystemIndex WHERE SCOPE='file:' AND {where}";
        using var conn = new OleDbConnection("Provider=Search.CollatorDSO;Extended Properties='Application=Windows';");
        conn.Open();
        using var cmd = new OleDbCommand(sql, conn);
        using var r = cmd.ExecuteReader();
        var downloads = Monitors.DownloadsDir;
        while (r.Read())
        {
            if (r[0] is not string path || !seen.Add(path)) continue;
            var name = r[1] as string ?? System.IO.Path.GetFileName(path);
            var kinds = new HashSet<SearchKind>();
            var kindArr = r[2] as string[] ?? (r[2] is string ks ? new[] { ks } : Array.Empty<string>());
            bool isApp = kindArr.Contains("program") || path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);
            if (isApp) kinds.Add(SearchKind.Apps);
            else if (kindArr.Contains("folder")) kinds.Add(SearchKind.Folders);
            else if (kindArr.Contains("picture")) kinds.Add(SearchKind.Images);
            else if (kindArr.Contains("video")) kinds.Add(SearchKind.Videos);
            else if (kindArr.Contains("music")) kinds.Add(SearchKind.Music);
            if (!isApp && !kinds.Contains(SearchKind.Folders)) kinds.Add(SearchKind.Files);
            if (path.StartsWith(downloads, StringComparison.OrdinalIgnoreCase)) kinds.Add(SearchKind.Downloads);
            DateTime? used = r[3] as DateTime? ?? r[4] as DateTime?;
            outList.Add(new SearchResult(path, name, kinds, Place(path), used, IsClutter(path)));
        }
        Checks.Set("Search", "Windows Search ok");
        return outList;
    }

    static bool IsClutter(string p)
    {
        var low = p.ToLowerInvariant();
        if (low.Contains(@"\appdata\") || low.Contains(@"\node_modules\") || low.Contains(@"\.git\") || low.Contains(@"\$recycle.bin")) return true;
        if (low.StartsWith(@"c:\windows\") || low.StartsWith(@"c:\programdata\")) return true;
        return System.IO.Path.GetFileName(p).StartsWith(".");
    }

    static string Place(string path)
    {
        var dir = System.IO.Path.GetDirectoryName(path) ?? "";
        if (!dir.StartsWith(Home, StringComparison.OrdinalIgnoreCase)) return dir;
        var parts = dir[Home.Length..].Split('\\', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length == 0 ? "Home" : string.Join(" › ", parts.TakeLast(2));
    }

    static double Score(SearchResult r, string q)
    {
        var name = r.Name.ToLowerInvariant();
        double s = name == q || name == q + ".exe" ? 100 : name.StartsWith(q) ? 60 : name.Contains(" " + q) || name.Contains("-" + q) || name.Contains("_" + q) ? 35 : 10;
        if (r.Kinds.Contains(SearchKind.Apps)) s += 40;
        if (r.Hidden) s -= 50;
        foreach (var d in new[] { "Desktop", "Documents", "Downloads" })
            if (r.Path.StartsWith(System.IO.Path.Combine(Home, d), StringComparison.OrdinalIgnoreCase)) s += 10;
        if (r.LastUsed is DateTime u) s += Math.Max(0, 25 - (DateTime.Now - u).TotalDays / 4);
        return s - name.Length * 0.05;
    }
}
