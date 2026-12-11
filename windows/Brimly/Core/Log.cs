using System.Collections.Concurrent;
using System.Text;

namespace Brimly;

/// A small log kept in memory and in %LOCALAPPDATA%\Brimly\brimly.log.
/// Never write personal things here (song titles, messages, clipboard, file names):
/// the tester sends this file back.
public static class Log
{
    static readonly ConcurrentQueue<string> recent = new();
    static readonly object fileLock = new();
    public static string Dir { get; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Brimly");
    public static string FilePath => Path.Combine(Dir, "brimly.log");
    static bool rotated;

    public static void Info(string s) => Write("INFO", s);
    public static void Warn(string s) => Write("WARN", s);
    public static void Error(string s) => Write("ERROR", s);

    static void Write(string level, string s)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {level} {s}";
        recent.Enqueue(line);
        while (recent.Count > 2000 && recent.TryDequeue(out _)) { }
        System.Diagnostics.Debug.WriteLine(line);
        try
        {
            lock (fileLock)
            {
                Directory.CreateDirectory(Dir);
                if (!rotated)
                {
                    rotated = true;
                    var f = new FileInfo(FilePath);
                    if (f.Exists && f.Length > 2_000_000) File.Move(FilePath, FilePath + ".old", true);
                }
                File.AppendAllText(FilePath, line + Environment.NewLine, Encoding.UTF8);
            }
        }
        catch { }
    }

    public static string[] Recent() => recent.ToArray();
}

/// "Feature checks": each feature records whether it started, so the report shows what worked
/// on the tester's PC without them having to describe it.
public static class Checks
{
    static readonly ConcurrentDictionary<string, string> results = new();
    public static void Set(string feature, string result)
    {
        results[feature] = result;
        Log.Info($"CHECK {feature}: {result}");
    }
    public static IEnumerable<KeyValuePair<string, string>> All => results.OrderBy(k => k.Key);
}
