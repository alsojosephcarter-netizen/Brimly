using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Brimly.Services;

/// The calculator and unit converter in Search: "12*4.5", "20% of 150", "5 km in miles", "200 f to c".
/// A straight port of Calc.swift: worked out on this PC by a hand-written parser.
/// Not ported: "define <word>" (macOS has a built-in offline dictionary; Windows doesn't) and
/// translation (Apple's on-device Translation; Windows has no offline equivalent for apps).
public static class Calc
{
    public sealed record Answer(string Text, string Copy, string Detail, string? Note = null);

    public static Answer? Of(string raw)
    {
        var q = raw.Trim();
        if (q.Length == 0 || q.Length >= 200) return null;
        return Convert(q) ?? Currency.Convert(q) ?? Calculate(q);
    }

    // ---------- Numbers
    public static string Format(double v)
    {
        if (double.IsNaN(v)) return "Not a number";
        if (double.IsInfinity(v)) return v > 0 ? "∞" : "-∞";
        double a = Math.Abs(v);
        if (a >= 1e15 || (a < 1e-9 && v != 0)) return v.ToString("0.######E+0", CultureInfo.CurrentCulture);
        if (a < 1e-4 && v != 0) return v.ToString("G6", CultureInfo.CurrentCulture);
        v = Math.Round(v, a >= 1 ? 6 : 10);
        v = double.Parse(v.ToString("G12", CultureInfo.InvariantCulture), CultureInfo.InvariantCulture);
        return v.ToString(a >= 10_000 ? "#,0.##########" : "0.##########", CultureInfo.CurrentCulture);
    }
    public static string Plain(double v) => Format(v).Replace(CultureInfo.CurrentCulture.NumberFormat.NumberGroupSeparator, "");

    // ---------- Calculator
    public static Answer? Calculate(string q)
    {
        var s = q.ToLowerInvariant().Replace("×", "*").Replace("÷", "/").Replace("−", "-").Replace("**", "^");
        if (s.StartsWith("=")) s = s[1..];
        if (s.IndexOfAny("+-*/^%()x".ToCharArray()) < 0 && !s.Contains("sqrt") && !s.Contains(" of ")) return null;
        if (!Regex.IsMatch(s, @"^[0-9\s.,+\-*/^%()xa-z]+$")) return null;
        var p = new Parser(s);
        var v = p.Parse();
        if (v == null || !p.Ok) return null;
        if (double.TryParse(q.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out _)) return null;
        var shown = Regex.Replace(q.Replace("**", "^").Replace("*", " × ").Replace("/", " ÷ "), "  +", " ");
        return new Answer(Format(v.Value), Plain(v.Value), shown + " =");
    }

    /// Recursive-descent parser: + - * / ^ %, brackets, "x" between numbers, "20% of 150",
    /// sqrt, sin, cos, tan, log, ln, abs, round, pi, e.
    sealed class Parser
    {
        readonly string t; int i; public bool Ok = true; bool lastWasPercent;
        public Parser(string s) { t = s.Replace(" of ", "@"); }
        public double? Parse() { var v = Expr(); Skip(); if (i != t.Length) Ok = false; return Ok ? v : null; }
        void Skip() { while (i < t.Length && t[i] == ' ') i++; }
        char? Peek() { Skip(); return i < t.Length ? t[i] : null; }
        double Expr()
        {
            var v = Term();
            while (Ok && Peek() is char c && (c == '+' || c == '-'))
            {
                i++;
                var r = Term();
                if (lastWasPercent) { v = c == '+' ? v * (1 + r) : v * (1 - r); lastWasPercent = false; }
                else v = c == '+' ? v + r : v - r;
            }
            return v;
        }
        double Term()
        {
            var v = Power();
            while (Ok && Peek() is char c && (c == '*' || c == '/' || c == 'x' || c == '@'))
            {
                i++; lastWasPercent = false;
                var r = Power();
                if (c == '/') { if (r == 0) Ok = false; else v /= r; } else v *= r;
            }
            return v;
        }
        double Power()
        {
            var b = Unary();
            if (Ok && Peek() == '^') { i++; lastWasPercent = false; return Math.Pow(b, Power()); }
            return b;
        }
        double Unary()
        {
            if (Peek() == '-') { i++; return -Unary(); }
            if (Peek() == '+') { i++; return Unary(); }
            var v = Atom();
            if (Ok && Peek() == '%') { i++; v /= 100; lastWasPercent = true; } else lastWasPercent = false;
            return v;
        }
        double Atom()
        {
            if (Peek() is not char c) { Ok = false; return 0; }
            if (c == '(')
            {
                i++; var v = Expr();
                if (Peek() == ')') i++; else Ok = false;
                return v;
            }
            if (char.IsDigit(c) || c == '.')
            {
                var sb = new StringBuilder();
                while (i < t.Length && (char.IsDigit(t[i]) || t[i] == '.' || (t[i] == ',' && i + 1 < t.Length && char.IsDigit(t[i + 1]))))
                { if (t[i] != ',') sb.Append(t[i]); i++; }
                if (!double.TryParse(sb.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var n)) { Ok = false; return 0; }
                return n;
            }
            if (char.IsLetter(c))
            {
                var name = new StringBuilder();
                while (i < t.Length && char.IsLetter(t[i]) && (t[i] != 'x' || name.Length > 0)) { name.Append(t[i]); i++; }
                switch (name.ToString())
                {
                    case "pi": return Math.PI;
                    case "e": return Math.E;
                }
                Func<double, double>? f = name.ToString() switch
                {
                    "sqrt" => Math.Sqrt, "sin" => Math.Sin, "cos" => Math.Cos, "tan" => Math.Tan, "log" => Math.Log10, "ln" => Math.Log,
                    "abs" => Math.Abs, "round" => x => Math.Round(x, MidpointRounding.AwayFromZero), _ => null,
                };
                if (f == null || Peek() != '(') { Ok = false; return 0; }
                return f(Atom());
            }
            Ok = false; return 0;
        }
    }

    // ---------- Converter
    sealed record Unit(string Kind, string Name, double Factor, double Offset = 0);   // value in base unit = v * Factor + Offset

    static readonly (string[] names, Unit u)[] Table =
    {
        (new[] { "mm", "millimetre", "millimetres", "millimeter", "millimeters" }, new("length", "mm", 0.001)),
        (new[] { "cm", "centimetre", "centimetres", "centimeter", "centimeters" }, new("length", "cm", 0.01)),
        (new[] { "m", "metre", "metres", "meter", "meters" }, new("length", "m", 1)),
        (new[] { "km", "kilometre", "kilometres", "kilometer", "kilometers", "k" }, new("length", "km", 1000)),
        (new[] { "in", "inch", "inches", "\"" }, new("length", "in", 0.0254)),
        (new[] { "ft", "foot", "feet", "'" }, new("length", "ft", 0.3048)),
        (new[] { "yd", "yard", "yards" }, new("length", "yd", 0.9144)),
        (new[] { "mi", "mile", "miles" }, new("length", "miles", 1609.344)),
        (new[] { "nmi", "nautical mile", "nautical miles" }, new("length", "nautical miles", 1852)),
        (new[] { "mg", "milligram", "milligrams" }, new("mass", "mg", 1e-6)),
        (new[] { "g", "gram", "grams" }, new("mass", "g", 0.001)),
        (new[] { "kg", "kilo", "kilos", "kilogram", "kilograms" }, new("mass", "kg", 1)),
        (new[] { "t", "tonne", "tonnes" }, new("mass", "tonnes", 1000)),
        (new[] { "oz", "ounce", "ounces" }, new("mass", "oz", 0.028349523125)),
        (new[] { "lb", "lbs", "pound", "pounds" }, new("mass", "lb", 0.45359237)),
        (new[] { "st", "stone", "stones" }, new("mass", "st", 6.35029318)),
        (new[] { "c", "celsius", "centigrade" }, new("temp", "°C", 1, 273.15)),
        (new[] { "f", "fahrenheit" }, new("temp", "°F", 5.0 / 9, 273.15 - 32 * 5.0 / 9)),
        (new[] { "kelvin" }, new("temp", "K", 1)),
        (new[] { "ml", "millilitre", "millilitres", "milliliter", "milliliters" }, new("volume", "ml", 0.001)),
        (new[] { "l", "litre", "litres", "liter", "liters" }, new("volume", "l", 1)),
        (new[] { "tsp", "teaspoon", "teaspoons" }, new("volume", "tsp", 0.00492892)),
        (new[] { "tbsp", "tablespoon", "tablespoons" }, new("volume", "tbsp", 0.0147868)),
        (new[] { "fl oz", "floz", "fluid ounce", "fluid ounces" }, new("volume", "fl oz", 0.0295735)),
        (new[] { "cup", "cups" }, new("volume", "cups", 0.24)),
        (new[] { "pint", "pints", "pt" }, new("volume", "pints (UK)", 0.56826125)),
        (new[] { "us pint", "us pints" }, new("volume", "pints (US)", 0.473176473)),
        (new[] { "gallon", "gallons", "gal" }, new("volume", "gallons (UK)", 4.54609)),
        (new[] { "us gallon", "us gallons" }, new("volume", "gallons (US)", 3.785411784)),
        (new[] { "mph", "miles per hour" }, new("speed", "mph", 0.44704)),
        (new[] { "kmh", "km/h", "kph", "kilometres per hour", "kilometers per hour" }, new("speed", "km/h", 1 / 3.6)),
        (new[] { "m/s", "mps", "metres per second", "meters per second" }, new("speed", "m/s", 1)),
        (new[] { "knot", "knots", "kn" }, new("speed", "knots", 0.514444)),
        (new[] { "ms", "millisecond", "milliseconds" }, new("time", "ms", 0.001)),
        (new[] { "s", "sec", "secs", "second", "seconds" }, new("time", "seconds", 1)),
        (new[] { "min", "mins", "minute", "minutes" }, new("time", "minutes", 60)),
        (new[] { "h", "hr", "hrs", "hour", "hours" }, new("time", "hours", 3600)),
        (new[] { "day", "days" }, new("time", "days", 86_400)),
        (new[] { "week", "weeks", "wk" }, new("time", "weeks", 604_800)),
        (new[] { "year", "years", "yr", "yrs" }, new("time", "years", 31_557_600)),
        (new[] { "b", "byte", "bytes" }, new("data", "bytes", 1)),
        (new[] { "kb", "kilobyte", "kilobytes" }, new("data", "KB", 1e3)),
        (new[] { "mb", "megabyte", "megabytes" }, new("data", "MB", 1e6)),
        (new[] { "gb", "gigabyte", "gigabytes", "gig", "gigs" }, new("data", "GB", 1e9)),
        (new[] { "tb", "terabyte", "terabytes" }, new("data", "TB", 1e12)),
        (new[] { "sq m", "m2", "m²", "square metres", "square meters" }, new("area", "m²", 1)),
        (new[] { "sq ft", "ft2", "ft²", "square feet" }, new("area", "sq ft", 0.09290304)),
        (new[] { "acre", "acres" }, new("area", "acres", 4046.8564224)),
        (new[] { "hectare", "hectares", "ha" }, new("area", "hectares", 10_000)),
        (new[] { "kcal", "calorie", "calories", "cal" }, new("energy", "kcal", 4184)),
        (new[] { "kj", "kilojoule", "kilojoules" }, new("energy", "kJ", 1000)),
    };

    static Unit? UnitOf(string raw)
    {
        var k = raw.ToLowerInvariant().Trim().Replace("°", "").Replace("degrees ", "");
        foreach (var (names, u) in Table) if (names.Contains(k)) return u;
        return null;
    }

    public static Answer? Convert(string q)
    {
        var m = Regex.Match(q, @"^\s*(-?[0-9][0-9.,]*)\s*([a-zA-Z°/² ]+?)\s+(?:in|to|into|as|=|->|→)\s+([a-zA-Z°/² ]+?)\s*$", RegexOptions.IgnoreCase);
        if (!m.Success) return null;
        if (!double.TryParse(m.Groups[1].Value.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out var n)) return null;
        var from = UnitOf(m.Groups[2].Value); var to = UnitOf(m.Groups[3].Value);
        if (from == null || to == null || from.Kind != to.Kind) return null;
        var v = (n * from.Factor + from.Offset - to.Offset) / to.Factor;
        return new Answer($"{Format(v)} {to.Name}", Plain(v), $"{Format(n)} {from.Name} =");
    }
}

/// Exchange rates from the European Central Bank (through frankfurter.dev, free, no account), same as
/// the Mac. Fetched at most every 6 hours and kept, so it still works offline. Nothing you type is sent.
public static class Currency
{
    sealed class Saved { public Dictionary<string, double> Rates { get; set; } = new(); public string Date { get; set; } = ""; public DateTime Fetched { get; set; } }
    static Saved s = Store.Load("fx", new Saved());
    static bool fetching, failed;
    static DateTime lastTry = DateTime.MinValue;

    static void RefreshIfNeeded()
    {
        if (fetching || ((DateTime.Now - s.Fetched).TotalHours < 6 && s.Rates.Count > 0) || (DateTime.Now - lastTry).TotalSeconds < 20) return;
        fetching = true; lastTry = DateTime.Now;
        Task.Run(async () =>
        {
            try
            {
                using var doc = JsonDocument.Parse(await Weather.Http.GetStringAsync("https://api.frankfurter.dev/v1/latest"));
                var rates = new Dictionary<string, double> { ["EUR"] = 1 };
                foreach (var p in doc.RootElement.GetProperty("rates").EnumerateObject()) rates[p.Name] = p.Value.GetDouble();
                s = new Saved { Rates = rates, Date = doc.RootElement.GetProperty("date").GetString() ?? "", Fetched = DateTime.Now };
                Store.Save("fx", s);
                failed = false;
            }
            catch (Exception e) { failed = true; Log.Warn("Exchange rates: " + e.Message); }
            finally { fetching = false; Ui.OnUI(() => Notch.NotchModel.Shared?.Notify()); }
        });
    }

    static readonly Dictionary<string, string> Names = new()
    {
        ["$"] = "USD", ["dollar"] = "USD", ["dollars"] = "USD", ["usd"] = "USD", ["bucks"] = "USD",
        ["£"] = "GBP", ["pound"] = "GBP", ["pounds"] = "GBP", ["quid"] = "GBP", ["gbp"] = "GBP", ["sterling"] = "GBP",
        ["€"] = "EUR", ["euro"] = "EUR", ["euros"] = "EUR", ["eur"] = "EUR",
        ["¥"] = "JPY", ["yen"] = "JPY", ["yuan"] = "CNY", ["rmb"] = "CNY", ["rupee"] = "INR", ["rupees"] = "INR", ["₹"] = "INR",
        ["won"] = "KRW", ["₩"] = "KRW", ["franc"] = "CHF", ["francs"] = "CHF", ["rand"] = "ZAR", ["peso"] = "MXN", ["pesos"] = "MXN",
        ["real"] = "BRL", ["reais"] = "BRL", ["lira"] = "TRY", ["zloty"] = "PLN", ["baht"] = "THB",
        ["canadian dollars"] = "CAD", ["canadian dollar"] = "CAD", ["australian dollars"] = "AUD", ["australian dollar"] = "AUD",
    };
    static readonly HashSet<string> Known = new() { "EUR", "USD", "GBP", "JPY", "AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "HKD", "HUF",
        "IDR", "ILS", "INR", "ISK", "KRW", "MXN", "MYR", "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "ZAR" };

    static string? Code(string raw)
    {
        var k = raw.ToLowerInvariant().Trim();
        if (Names.TryGetValue(k, out var c)) return c;
        var up = k.ToUpperInvariant();
        return s.Rates.ContainsKey(up) || (s.Rates.Count == 0 && Known.Contains(up)) ? up : null;
    }

    public static Calc.Answer? Convert(string q)
    {
        var m = Regex.Match(q, @"^\s*([$£€¥₹₩])?\s*([0-9][0-9.,]*)\s*([a-zA-Z ]*?|[$£€¥₹₩])\s+(?:in|to|into|as|=|->|→)\s+([a-zA-Z ]+?|[$£€¥₹₩])\s*$");
        if (!m.Success) return null;
        if (!double.TryParse(m.Groups[2].Value.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out var n)) return null;
        var from = Code(m.Groups[3].Value.Length == 0 ? m.Groups[1].Value : m.Groups[3].Value);
        var to = Code(m.Groups[4].Value);
        if (from == null || to == null) return null;
        RefreshIfNeeded();
        if (!s.Rates.TryGetValue(from, out var a) || !s.Rates.TryGetValue(to, out var b))
        {
            if (s.Rates.Count == 0)
                return new Calc.Answer(failed ? "Couldn't get exchange rates" : "Getting exchange rates…", "", $"{Calc.Format(n)} {from} → {to}", failed ? "Check your internet connection" : null);
            return null;
        }
        var v = n / a * b;
        var outText = v.ToString(v < 1 ? "#,0.00##" : "#,0.00", CultureInfo.CurrentCulture);
        return new Calc.Answer($"{outText} {to}", outText.Replace(CultureInfo.CurrentCulture.NumberFormat.NumberGroupSeparator, ""), $"{Calc.Format(n)} {from} =",
                               $"1 {from} = {Calc.Format(Math.Round(b / a, 4))} {to} · ECB rate from {s.Date}");
    }
}

/// Emoji search, inside Search: "emoji fire", "fire emoji" or ":fire". Names come from the Unicode
/// names in Windows' built-in ICU library (icu.dll, Windows 10 1903 and later), plus everyday words.
public static class EmojiSearch
{
    public sealed record Item(string Id, string Name);

    [DllImport("icu.dll", EntryPoint = "u_charName")] static extern int u_charName(int code, int nameChoice, byte[] buffer, int len, ref int err);
    [DllImport("icu.dll", EntryPoint = "u_hasBinaryProperty")] static extern sbyte u_hasBinaryProperty(int c, int which);

    static List<Item>? all;
    public static List<Item> All => all ??= Build();

    static List<Item> Build()
    {
        var o = new List<Item>();
        try
        {
            var ranges = new (int, int)[] { (0x1F300, 0x1F5FF), (0x1F600, 0x1F64F), (0x1F680, 0x1F6FF), (0x1F900, 0x1F9FF), (0x1FA70, 0x1FAFF), (0x2600, 0x27BF), (0x2B00, 0x2BFF), (0x1F000, 0x1F2FF) };
            var buf = new byte[256];
            foreach (var (lo, hi) in ranges)
                for (int v = lo; v <= hi; v++)
                {
                    if (v is >= 0x1F1E6 and <= 0x1F1FF or >= 0x1F3FB and <= 0x1F3FF) continue;
                    if (u_hasBinaryProperty(v, 57 /* UCHAR_EMOJI */) == 0) continue;
                    int err = 0;
                    int len = u_charName(v, 0, buf, buf.Length, ref err);
                    if (len <= 0 || err > 0) continue;
                    var e = char.ConvertFromUtf32(v);
                    if (u_hasBinaryProperty(v, 58 /* UCHAR_EMOJI_PRESENTATION */) == 0) e += "️";
                    o.Add(new Item(e, Encoding.ASCII.GetString(buf, 0, len).ToLowerInvariant()));
                }
            Checks.Set("Emoji names", $"{o.Count} from Windows");
        }
        catch (Exception ex) { Checks.Set("Emoji names", "not available (" + ex.GetType().Name + "): only everyday words work"); }
        return o;
    }

    static readonly Dictionary<string, string[]> Aliases = new()
    {
        ["lol"] = new[] { "😂", "🤣" }, ["laugh"] = new[] { "😂", "🤣", "😆" }, ["haha"] = new[] { "😂", "🤣" }, ["love"] = new[] { "❤️", "😍", "🥰", "😘" },
        ["heart"] = new[] { "❤️" }, ["happy"] = new[] { "😊", "😀", "😄" }, ["sad"] = new[] { "😢", "😭", "☹️" }, ["cry"] = new[] { "😭", "😢" },
        ["angry"] = new[] { "😠", "😡" }, ["mad"] = new[] { "😡" }, ["thumbs up"] = new[] { "👍" }, ["yes"] = new[] { "👍", "✅" }, ["no"] = new[] { "👎", "❌" },
        ["ok"] = new[] { "👌", "👍" }, ["clap"] = new[] { "👏" }, ["party"] = new[] { "🎉", "🥳" }, ["celebrate"] = new[] { "🎉", "🥳", "🍾" },
        ["cool"] = new[] { "😎" }, ["think"] = new[] { "🤔" }, ["shrug"] = new[] { "🤷" }, ["wave"] = new[] { "👋" }, ["hi"] = new[] { "👋" }, ["bye"] = new[] { "👋" },
        ["fire"] = new[] { "🔥" }, ["lit"] = new[] { "🔥" }, ["100"] = new[] { "💯" }, ["eyes"] = new[] { "👀" }, ["skull"] = new[] { "💀" }, ["dead"] = new[] { "💀" },
        ["pray"] = new[] { "🙏" }, ["please"] = new[] { "🙏" }, ["thanks"] = new[] { "🙏" }, ["sparkles"] = new[] { "✨" }, ["star"] = new[] { "⭐", "🌟" },
        ["sun"] = new[] { "☀️" }, ["rain"] = new[] { "🌧️" }, ["snow"] = new[] { "❄️", "☃️" }, ["christmas"] = new[] { "🎄", "🎅" }, ["birthday"] = new[] { "🎂", "🥳" },
        ["pizza"] = new[] { "🍕" }, ["coffee"] = new[] { "☕" }, ["beer"] = new[] { "🍺" }, ["money"] = new[] { "💰", "💸" }, ["rocket"] = new[] { "🚀" },
        ["check"] = new[] { "✅", "✔️" }, ["tick"] = new[] { "✅" }, ["cross"] = new[] { "❌" }, ["warning"] = new[] { "⚠️" }, ["poop"] = new[] { "💩" },
        ["shush"] = new[] { "🤫" }, ["sleep"] = new[] { "😴" }, ["tired"] = new[] { "😴", "🥱" }, ["sick"] = new[] { "🤒", "🤢" }, ["mindblown"] = new[] { "🤯" },
        ["facepalm"] = new[] { "🤦" }, ["muscle"] = new[] { "💪" }, ["strong"] = new[] { "💪" }, ["dog"] = new[] { "🐶" }, ["cat"] = new[] { "🐱" }, ["flex"] = new[] { "💪" },
    };

    public static string? Query(string raw)
    {
        var t = raw.Trim(); var low = t.ToLowerInvariant();
        if (low is "emoji" or "emojis" || t == ":") return "";
        if (t.StartsWith(":") && t.Length > 1 && !t[1..].Contains(':')) return low[1..];
        foreach (var p in new[] { "emoji ", "emojis " }) if (low.StartsWith(p)) return low[p.Length..].Trim();
        foreach (var s in new[] { " emoji", " emojis" }) if (low.EndsWith(s)) return low[..^s.Length].Trim();
        return null;
    }

    public static List<string> Recent => Store.Load("emoji.recent", new List<string>());
    public static void Used(string e)
    {
        var r = Recent; r.Remove(e); r.Insert(0, e);
        Store.Save("emoji.recent", r.Take(16).ToList());
    }

    public static List<Item> Find(string q, int limit = 48)
    {
        var words = q.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var byId = new Dictionary<string, Item>();
        foreach (var it in All) byId.TryAdd(it.Id, it);
        Item ItemOf(string e) => byId.TryGetValue(e, out var i) ? i : new Item(e, "");
        if (words.Length == 0) return Recent.Select(ItemOf).ToList();
        var scored = new List<(Item, int)>();
        foreach (var it in All)
        {
            var nw = it.Name.Split(' ');
            int score = 0; bool ok = true;
            foreach (var w in words)
            {
                if (nw.Contains(w)) score += 3;
                else if (nw.Any(x => x.StartsWith(w))) score += 1;
                else { ok = false; break; }
            }
            if (!ok) continue;
            if (it.Name == q) score += 10;
            score -= nw.Length;
            scored.Add((it, score));
        }
        var outList = new List<Item>(); var seen = new HashSet<string>();
        void Add(Item i) { if (seen.Add(i.Id)) outList.Add(i); }
        var joined = string.Join(" ", words);
        Aliases.TryGetValue(joined, out var al);
        foreach (var e in Recent) if ((al ?? Array.Empty<string>()).Contains(e) || scored.Any(s => s.Item1.Id == e)) Add(ItemOf(e));
        foreach (var e in al ?? Array.Empty<string>()) Add(ItemOf(e));
        foreach (var (k, v) in Aliases) if (k != joined && k.StartsWith(joined) && joined.Length >= 3) foreach (var e in v) Add(ItemOf(e));
        foreach (var (i, _) in scored.OrderByDescending(s => s.Item2)) Add(i);
        return outList.Take(limit).ToList();
    }
}
