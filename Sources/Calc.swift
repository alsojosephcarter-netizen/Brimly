import Foundation
import CoreServices

// The calculator and unit converter in Search: "12*4.5", "20% of 150", "5 km in miles", "200 f to c".
// Everything is worked out on this Mac. A hand-written parser, so a typo can never crash anything.

enum Calc {
    struct Answer: Equatable {
        let text: String          // what's shown big: "54"
        let copy: String          // what's copied: "54"
        let detail: String        // small line under it: "12 × 4.5"
        var word: String? = nil   // a dictionary definition: Return opens it in Dictionary
        var note: String? = nil   // small print, like where exchange rates come from
        var download: String? = nil   // "fr|en": Return asks macOS to download these languages
        var translated = false    // a translation: can run over several lines
    }

    static func answer(_ raw: String) -> Answer? {
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q.count < 200 else { return nil }
        if let a = translate(q) { return a }
        if let a = define(q) { return a }
        if let a = convert(q) { return a }
        if let a = Currency.convert(q) { return a }
        return calculate(q)
    }

    // MARK: Dictionary

    /// "define serendipity", "serendipity meaning", "what does serendipity mean", "meaning of serendipity".
    static func define(_ q: String) -> Answer? {
        let l = q.lowercased()
        let patterns = [#"^define\s+(.+)$"#, #"^definition of\s+(.+)$"#, #"^meaning of\s+(.+)$"#,
                        #"^what does\s+(.+?)\s+mean\??$"#, #"^(.+?)\s+(?:meaning|definition)$"#, #"^def\s+(.+)$"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)),
                  let r = Range(m.range(at: 1), in: l) else { continue }
            let word = l[r].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !word.isEmpty, word.count < 60 else { return nil }
            let ns = word as NSString
            guard let d = DCSCopyTextDefinition(nil, ns, CFRange(location: 0, length: ns.length))?.takeRetainedValue() as String?
            else { return Answer(text: "No definition found", copy: "", detail: "Define “\(word)”", word: word) }
            return Answer(text: tidy(d, word: word), copy: d, detail: word, word: word)
        }
        return nil
    }

    /// Apple's definitions come as one long line; break them up a little so they read well.
    private static func tidy(_ d: String, word: String) -> String {
        var t = d
        // Drop the headword itself from the front ("serendipity | ˌsɛr(ə)nˈdɪpɪti | noun …").
        if t.lowercased().hasPrefix(word.lowercased()) { t = String(t.dropFirst(word.count)).trimmingCharacters(in: .whitespaces) }
        // "| ˌsɛr(ə)nˈdɪpɪti |" → "/ˌsɛr(ə)nˈdɪpɪti/"
        t = t.replacingOccurrences(of: #"^\|\s*([^|]+?)\s*\|"#, with: "/$1/", options: .regularExpression)
        for marker in [" noun ", " verb ", " adjective ", " adverb ", " ORIGIN ", " PHRASES ", " DERIVATIVES ", " PHRASAL VERBS "] {
            t = t.replacingOccurrences(of: marker, with: "\n" + marker.trimmingCharacters(in: .whitespaces) + " ")
        }
        t = t.replacingOccurrences(of: #" (\d{1,2}) (?=[\[a-z(])"#, with: "\n$1. ", options: .regularExpression)
        t = t.replacingOccurrences(of: " • ", with: "\n• ")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Numbers

    static func format(_ v: Double) -> String {
        if v.isNaN || v.isInfinite { return v.isNaN ? "Not a number" : (v > 0 ? "∞" : "-∞") }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = abs(v) >= 10_000
        f.maximumFractionDigits = abs(v) >= 1 ? 6 : 10
        f.maximumSignificantDigits = 12
        f.usesSignificantDigits = abs(v) < 1e-4 && v != 0
        if abs(v) >= 1e15 || (abs(v) < 1e-9 && v != 0) {
            f.numberStyle = .scientific
            f.maximumFractionDigits = 6
        }
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    /// The number without thousands separators, for copying.
    static func plain(_ v: Double) -> String {
        format(v).replacingOccurrences(of: Locale.current.groupingSeparator ?? ",", with: "")
    }

    // MARK: Calculator

    static func calculate(_ q: String) -> Answer? {
        var s = q.lowercased()
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
        s = s.replacingOccurrences(of: "**", with: "^")
        if s.hasPrefix("=") { s.removeFirst() }
        // Only answer things that look like maths: at least one operator or function, nothing else.
        let ops = CharacterSet(charactersIn: "+-*/^%()x")
        guard s.rangeOfCharacter(from: ops) != nil || s.contains("sqrt") || s.contains(" of ") else { return nil }
        guard s.range(of: #"^[0-9\s.,+\-*/^%()xa-z]+$"#, options: .regularExpression) != nil else { return nil }
        var p = Parser(s)
        guard let v = p.parse(), p.ok else { return nil }
        // "12" or "-3" on its own isn't a sum.
        if Double(q.replacingOccurrences(of: ",", with: "")) != nil { return nil }
        let shown = q.replacingOccurrences(of: "**", with: "^").replacingOccurrences(of: "*", with: " × ").replacingOccurrences(of: "/", with: " ÷ ")
            .replacingOccurrences(of: "  ", with: " ")
        return Answer(text: format(v), copy: plain(v), detail: shown + " =")
    }

    /// Plain recursive-descent parser: + - * / ^ %, brackets, "x" between numbers, "20% of 150",
    /// sqrt, sin, cos, tan, log, ln, abs, round, pi, e.
    struct Parser {
        var t: [Character]
        var i = 0
        var ok = true
        init(_ s: String) { t = Array(s.replacingOccurrences(of: " of ", with: "@")) }

        mutating func parse() -> Double? {
            let v = expr()
            skip()
            if i != t.count { ok = false }
            return ok ? v : nil
        }
        mutating func skip() { while i < t.count, t[i] == " " { i += 1 } }
        mutating func peek() -> Character? { skip(); return i < t.count ? t[i] : nil }

        mutating func expr() -> Double {
            var v = term()
            while ok, let c = peek(), c == "+" || c == "-" {
                i += 1
                let r = term()
                // "100 + 10%" means 110, like a calculator.
                if lastWasPercent { v = c == "+" ? v * (1 + r) : v * (1 - r); lastWasPercent = false }
                else { v = c == "+" ? v + r : v - r }
            }
            return v
        }
        var lastWasPercent = false
        mutating func term() -> Double {
            var v = power()
            while ok, let c = peek(), c == "*" || c == "/" || c == "x" || c == "@" {
                i += 1
                lastWasPercent = false
                let r = power()
                switch c {
                case "/": if r == 0 { ok = false } else { v /= r }
                default: v *= r
                }
            }
            return v
        }
        mutating func power() -> Double {
            let b = unary()
            if ok, peek() == "^" { i += 1; lastWasPercent = false; return pow(b, power()) }
            return b
        }
        mutating func unary() -> Double {
            if peek() == "-" { i += 1; return -unary() }
            if peek() == "+" { i += 1; return unary() }
            var v = atom()
            if ok, peek() == "%" { i += 1; v /= 100; lastWasPercent = true } else { lastWasPercent = false }
            return v
        }
        mutating func atom() -> Double {
            guard let c = peek() else { ok = false; return 0 }
            if c == "(" {
                i += 1
                let v = expr()
                if peek() == ")" { i += 1 } else { ok = false }
                return v
            }
            if c.isNumber || c == "." {
                var s = ""
                while i < t.count, t[i].isNumber || t[i] == "." || (t[i] == "," && i + 1 < t.count && t[i + 1].isNumber) {
                    if t[i] != "," { s.append(t[i]) }
                    i += 1
                }
                guard let v = Double(s) else { ok = false; return 0 }
                return v
            }
            if c.isLetter {
                var name = ""
                while i < t.count, t[i].isLetter, t[i] != "x" || !name.isEmpty { name.append(t[i]); i += 1 }
                switch name {
                case "pi": return .pi
                case "e": return M_E
                default: break
                }
                let fns: [String: (Double) -> Double] = [
                    "sqrt": { $0.squareRoot() }, "sin": sin, "cos": cos, "tan": tan, "log": log10, "ln": log,
                    "abs": abs, "round": { $0.rounded() },
                ]
                guard let f = fns[name], peek() == "(" else { ok = false; return 0 }
                return f(atom())
            }
            ok = false
            return 0
        }
    }

    // MARK: Converter

    static func convert(_ q: String) -> Answer? {
        let pattern = #"^\s*(-?[0-9][0-9.,]*)\s*([a-zA-Z°/² ]+?)\s+(?:in|to|into|as|=|->|→)\s+([a-zA-Z°/² ]+?)\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)),
              let r1 = Range(m.range(at: 1), in: q), let r2 = Range(m.range(at: 2), in: q), let r3 = Range(m.range(at: 3), in: q),
              let n = Double(q[r1].replacingOccurrences(of: ",", with: "")),
              let from = unit(String(q[r2])), let to = unit(String(q[r3])),
              kind(from.u) == kind(to.u)
        else { return nil }
        let v = Measurement(value: n, unit: from.u).converted(to: to.u).value
        return Answer(text: "\(format(v)) \(to.name)", copy: plain(v),
                      detail: "\(format(n)) \(from.name) =")
    }

    /// Which family a unit belongs to (built-in units are private subclasses, so compare families).
    static func kind(_ u: Dimension) -> String {
        for (k, t) in [("length", UnitLength.self), ("mass", UnitMass.self), ("temp", UnitTemperature.self),
                       ("volume", UnitVolume.self), ("speed", UnitSpeed.self), ("time", UnitDuration.self),
                       ("data", UnitInformationStorage.self), ("area", UnitArea.self), ("energy", UnitEnergy.self)] as [(String, Dimension.Type)]
            where u.isKind(of: t) { return k }
        return "?"
    }

    /// Unit names people type, to Foundation's units.
    static func unit(_ raw: String) -> (u: Dimension, name: String)? {
        let k = raw.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "°", with: "").replacingOccurrences(of: "degrees ", with: "")
        let table: [([String], Dimension, String)] = [
            // Length
            (["mm", "millimetre", "millimetres", "millimeter", "millimeters"], UnitLength.millimeters, "mm"),
            (["cm", "centimetre", "centimetres", "centimeter", "centimeters"], UnitLength.centimeters, "cm"),
            (["m", "metre", "metres", "meter", "meters"], UnitLength.meters, "m"),
            (["km", "kilometre", "kilometres", "kilometer", "kilometers", "k"], UnitLength.kilometers, "km"),
            (["in", "inch", "inches", "\""], UnitLength.inches, "in"),
            (["ft", "foot", "feet", "'"], UnitLength.feet, "ft"),
            (["yd", "yard", "yards"], UnitLength.yards, "yd"),
            (["mi", "mile", "miles"], UnitLength.miles, "miles"),
            (["nmi", "nautical mile", "nautical miles"], UnitLength.nauticalMiles, "nautical miles"),
            // Mass
            (["mg", "milligram", "milligrams"], UnitMass.milligrams, "mg"),
            (["g", "gram", "grams"], UnitMass.grams, "g"),
            (["kg", "kilo", "kilos", "kilogram", "kilograms"], UnitMass.kilograms, "kg"),
            (["t", "tonne", "tonnes"], UnitMass.metricTons, "tonnes"),
            (["oz", "ounce", "ounces"], UnitMass.ounces, "oz"),
            (["lb", "lbs", "pound", "pounds"], UnitMass.pounds, "lb"),
            (["st", "stone", "stones"], UnitMass.stones, "st"),
            // Temperature
            (["c", "celsius", "centigrade"], UnitTemperature.celsius, "°C"),
            (["f", "fahrenheit"], UnitTemperature.fahrenheit, "°F"),
            (["kelvin"], UnitTemperature.kelvin, "K"),
            // Volume
            (["ml", "millilitre", "millilitres", "milliliter", "milliliters"], UnitVolume.milliliters, "ml"),
            (["l", "litre", "litres", "liter", "liters"], UnitVolume.liters, "l"),
            (["tsp", "teaspoon", "teaspoons"], UnitVolume.teaspoons, "tsp"),
            (["tbsp", "tablespoon", "tablespoons"], UnitVolume.tablespoons, "tbsp"),
            (["fl oz", "floz", "fluid ounce", "fluid ounces"], UnitVolume.fluidOunces, "fl oz"),
            (["cup", "cups"], UnitVolume.cups, "cups"),
            (["pint", "pints", "pt"], UnitVolume.imperialPints, "pints (UK)"),
            (["us pint", "us pints"], UnitVolume.pints, "pints (US)"),
            (["gallon", "gallons", "gal"], UnitVolume.imperialGallons, "gallons (UK)"),
            (["us gallon", "us gallons"], UnitVolume.gallons, "gallons (US)"),
            // Speed
            (["mph", "miles per hour"], UnitSpeed.milesPerHour, "mph"),
            (["kmh", "km/h", "kph", "kilometres per hour", "kilometers per hour"], UnitSpeed.kilometersPerHour, "km/h"),
            (["m/s", "mps", "metres per second", "meters per second"], UnitSpeed.metersPerSecond, "m/s"),
            (["knot", "knots", "kn"], UnitSpeed.knots, "knots"),
            // Time
            (["ms", "millisecond", "milliseconds"], UnitDuration.milliseconds, "ms"),
            (["s", "sec", "secs", "second", "seconds"], UnitDuration.seconds, "seconds"),
            (["min", "mins", "minute", "minutes"], UnitDuration.minutes, "minutes"),
            (["h", "hr", "hrs", "hour", "hours"], UnitDuration.hours, "hours"),
            (["day", "days"], UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), "days"),
            (["week", "weeks", "wk"], UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800)), "weeks"),
            (["year", "years", "yr", "yrs"], UnitDuration(symbol: "yr", converter: UnitConverterLinear(coefficient: 31_557_600)), "years"),
            // Data
            (["b", "byte", "bytes"], UnitInformationStorage.bytes, "bytes"),
            (["kb", "kilobyte", "kilobytes"], UnitInformationStorage.kilobytes, "KB"),
            (["mb", "megabyte", "megabytes"], UnitInformationStorage.megabytes, "MB"),
            (["gb", "gigabyte", "gigabytes", "gig", "gigs"], UnitInformationStorage.gigabytes, "GB"),
            (["tb", "terabyte", "terabytes"], UnitInformationStorage.terabytes, "TB"),
            // Area
            (["sq m", "m2", "m²", "square metres", "square meters"], UnitArea.squareMeters, "m²"),
            (["sq ft", "ft2", "ft²", "square feet"], UnitArea.squareFeet, "sq ft"),
            (["acre", "acres"], UnitArea.acres, "acres"),
            (["hectare", "hectares", "ha"], UnitArea.hectares, "hectares"),
            // Energy
            (["kcal", "calorie", "calories", "cal"], UnitEnergy.kilocalories, "kcal"),
            (["kj", "kilojoule", "kilojoules"], UnitEnergy.kilojoules, "kJ"),
        ]
        for (names, u, name) in table where names.contains(k) { return (u, name) }
        return nil
    }
}

// MARK: - Currency

/// Exchange rates from the European Central Bank (through frankfurter.dev, free, no account).
/// Fetched at most every 6 hours and kept, so it still works offline with the last rates.
/// Only the request for the rates goes out: nothing you type is sent.
final class Currency: ObservableObject {
    static let shared = Currency()
    static let url = URL(string: "https://api.frankfurter.dev/v1/latest")!

    @Published private(set) var rates: [String: Double] = [:]     // per 1 euro
    @Published private(set) var date = ""                          // the day the rates are from
    @Published private(set) var failed = false
    private var fetchedAt = Date.distantPast
    private var fetching = false
    private var lastTry = Date.distantPast

    private init() {
        let d = UserDefaults.standard
        if let r = d.dictionary(forKey: "fx.rates") as? [String: Double] { rates = r }
        date = d.string(forKey: "fx.date") ?? ""
        fetchedAt = d.object(forKey: "fx.fetched") as? Date ?? .distantPast
    }

    func refreshIfNeeded() {
        guard !fetching, Date().timeIntervalSince(fetchedAt) > 6 * 3600 || rates.isEmpty,
              Date().timeIntervalSince(lastTry) > 20 else { return }      // after a failure, try again in 20 s
        fetching = true
        lastTry = Date()
        var req = URLRequest(url: Self.url)
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { data, resp, err in
            NSLog("Notch FX: status=%d bytes=%d error=%@", (resp as? HTTPURLResponse)?.statusCode ?? -1, data?.count ?? 0, err.map { "\($0)" } ?? "none")
            struct R: Decodable { let date: String; let rates: [String: Double] }
            let r = data.flatMap { try? JSONDecoder().decode(R.self, from: $0) }
            DispatchQueue.main.async {
                self.fetching = false
                guard let r else { self.failed = true; return }
                self.failed = false
                self.rates = r.rates.merging(["EUR": 1]) { a, _ in a }
                self.date = r.date
                self.fetchedAt = Date()
                let d = UserDefaults.standard
                d.set(self.rates, forKey: "fx.rates"); d.set(r.date, forKey: "fx.date"); d.set(self.fetchedAt, forKey: "fx.fetched")
            }
        }.resume()
    }

    /// Words and symbols people type, to currency codes.
    static let names: [String: String] = [
        "$": "USD", "dollar": "USD", "dollars": "USD", "usd": "USD", "bucks": "USD",
        "£": "GBP", "pound": "GBP", "pounds": "GBP", "quid": "GBP", "gbp": "GBP", "sterling": "GBP",
        "€": "EUR", "euro": "EUR", "euros": "EUR", "eur": "EUR",
        "¥": "JPY", "yen": "JPY", "yuan": "CNY", "rmb": "CNY", "rupee": "INR", "rupees": "INR", "₹": "INR",
        "won": "KRW", "₩": "KRW", "franc": "CHF", "francs": "CHF", "rand": "ZAR", "peso": "MXN", "pesos": "MXN",
        "real": "BRL", "reais": "BRL", "lira": "TRY", "zloty": "PLN", "baht": "THB",
        "canadian dollars": "CAD", "canadian dollar": "CAD", "australian dollars": "AUD", "australian dollar": "AUD",
    ]

    /// The currencies the European Central Bank publishes, for before the first rates arrive.
    static let known: Set<String> = ["EUR", "USD", "GBP", "JPY", "AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "HKD", "HUF",
        "IDR", "ILS", "INR", "ISK", "KRW", "MXN", "MYR", "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "ZAR"]

    static func code(_ raw: String) -> String? {
        let k = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if let c = names[k] { return c }
        let up = k.uppercased()
        return shared.rates[up] != nil || (shared.rates.isEmpty && known.contains(up)) ? up : nil
    }

    /// "50 usd in gbp", "£20 to dollars", "100 euros in yen", "$5 in £".
    static func convert(_ q: String) -> Calc.Answer? {
        let p = #"^\s*([$£€¥₹₩])?\s*([0-9][0-9.,]*)\s*([a-zA-Z ]*?|[$£€¥₹₩])\s+(?:in|to|into|as|=|->|→)\s+([a-zA-Z ]+?|[$£€¥₹₩])\s*$"#
        guard let re = try? NSRegularExpression(pattern: p),
              let m = re.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) else { return nil }
        func g(_ i: Int) -> String { Range(m.range(at: i), in: q).map { String(q[$0]) } ?? "" }
        let sym = g(1), num = g(2), fromWord = g(3), toWord = g(4)
        guard let n = Double(num.replacingOccurrences(of: ",", with: "")),
              let from = code(fromWord.isEmpty ? sym : fromWord), let to = code(toWord) else { return nil }
        let fx = shared
        fx.refreshIfNeeded()
        guard let a = fx.rates[from], let b = fx.rates[to] else {
            if fx.rates.isEmpty {
                return Calc.Answer(text: fx.failed ? "Couldn't get exchange rates" : "Getting exchange rates…", copy: "",
                                   detail: "\(Calc.format(n)) \(from) → \(to)", note: fx.failed ? "Check your internet connection" : nil)
            }
            return nil
        }
        let v = n / a * b
        let money = NumberFormatter()
        money.numberStyle = .decimal
        money.minimumFractionDigits = 2
        money.maximumFractionDigits = v < 1 ? 4 : 2
        let out = money.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
        let rate = b / a
        return Calc.Answer(text: "\(out) \(to)", copy: out.replacingOccurrences(of: money.groupingSeparator, with: ""),
                           detail: "\(Calc.format(n)) \(from) =",
                           note: "1 \(from) = \(Calc.format((rate * 10000).rounded() / 10000)) \(to) · ECB rate from \(fx.date)")
    }
}
