import SwiftUI
import NaturalLanguage
import Translation

// Translate in Search: "translate good morning to spanish", "translate bonjour from french to english",
// "how do you say thank you in japanese". Uses Apple's own translator, on this Mac, once a
// language is downloaded (macOS asks the first time a language is needed).

enum Translate {
    struct Query: Hashable {
        let text: String
        let from: Locale.Language?     // nil = work it out from the text
        let to: Locale.Language
        let toName: String
    }

    static func parse(_ q: String) -> Query? {
        let l = q.trimmingCharacters(in: .whitespaces)
        let patterns: [(String, (NSTextCheckingResult, String) -> (String, String, String?)?)] = [
            // translate X from A to B
            (#"^(?:translate|tr)\s+(.+?)\s+from\s+([a-zA-Zà-ÿ ]+?)\s+(?:to|into)\s+([a-zA-Zà-ÿ ]+?)\s*$"#,
             { m, s in (g(m, 1, s), g(m, 3, s), g(m, 2, s)) }),
            // translate X to B
            (#"^(?:translate|tr)\s+(.+?)\s+(?:to|into|in)\s+([a-zA-Zà-ÿ ]+?)\s*$"#, { m, s in (g(m, 1, s), g(m, 2, s), nil) }),
            // translate to B: X
            (#"^(?:translate|tr)\s+(?:to|into)\s+([a-zA-Zà-ÿ ]+?)\s*[:,]\s*(.+)$"#, { m, s in (g(m, 2, s), g(m, 1, s), nil) }),
            // how do you say X in B / what is X in B
            (#"^(?:how\s+do\s+(?:you|i)\s+say|what(?:'s|\s+is))\s+(.+?)\s+in\s+([a-zA-Zà-ÿ ]+?)\??\s*$"#,
             { m, s in (g(m, 1, s), g(m, 2, s), nil) }),
        ]
        for (p, pick) in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)),
                  let (text, toWord, fromWord) = pick(m, l) else { continue }
            guard let to = language(toWord) else { continue }
            let from = fromWord.flatMap(language)
            if fromWord != nil && from == nil { continue }
            let t = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
            guard !t.isEmpty else { return nil }
            return Query(text: t, from: from?.lang, to: to.lang, toName: to.name)
        }
        return nil
    }

    private static func g(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String {
        Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
    }

    /// "spanish", "español", "es", "chinese", "brazilian portuguese" → a language.
    static func language(_ raw: String) -> (lang: Locale.Language, name: String)? {
        let k = raw.lowercased().trimmingCharacters(in: .whitespaces)
        let special: [String: String] = [
            "chinese": "zh-Hans", "mandarin": "zh-Hans", "simplified chinese": "zh-Hans",
            "traditional chinese": "zh-Hant", "cantonese": "zh-Hant",
            "portuguese": "pt-PT", "brazilian portuguese": "pt-BR", "brazilian": "pt-BR",
            "english": "en", "american english": "en-US", "british english": "en-GB",
            "español": "es", "français": "fr", "deutsch": "de", "italiano": "it", "português": "pt-PT",
            "nederlands": "nl", "polski": "pl", "türkçe": "tr", "русский": "ru", "日本語": "ja", "한국어": "ko",
            "farsi": "fa", "persian": "fa", "tagalog": "fil", "filipino": "fil",
        ]
        if let id = special[k] { return (Locale.Language(identifier: id), name(of: id)) }
        if let code = codes[k] { return (Locale.Language(identifier: code), name(of: code)) }
        return nil
    }

    /// Every language name in English → its code ("spanish" → "es").
    private static let codes: [String: String] = {
        var out: [String: String] = [:]
        let en = Locale(identifier: "en")
        for code in Locale.LanguageCode.isoLanguageCodes.map(\.identifier) where code.count == 2 || code == "fil" {
            if let n = en.localizedString(forLanguageCode: code)?.lowercased() { out[n] = code }
        }
        return out
    }()

    static func name(of id: String) -> String {
        Locale(identifier: "en").localizedString(forIdentifier: id)
            ?? Locale(identifier: "en").localizedString(forLanguageCode: id) ?? id
    }

    static func name(_ l: Locale.Language) -> String { name(of: l.minimalIdentifier) }

    /// What language a piece of text is in.
    static func detect(_ text: String) -> Locale.Language? {
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let d = r.dominantLanguage, d != .undetermined else { return nil }
        return Locale.Language(identifier: d.rawValue)
    }
}

/// Runs translations and remembers the answers, so typing doesn't redo work.
final class Translator: ObservableObject {
    static let shared = Translator()

    enum Result: Equatable {
        case working
        case done(String, from: String)          // translation, source language name
        case needsDownload(from: String, to: String, fromId: String, toId: String)
        case failed(String)
    }

    @Published private(set) var results: [Translate.Query: Result] = [:]
    /// Set to ask macOS to download a language pair (shown by a hidden view in Search).
    @Published var download: (from: String, to: String)?
    private var pending: DispatchWorkItem?

    static var available: Bool { if #available(macOS 26.0, *) { return true } else { return false } }

    func result(for q: Translate.Query) -> Result {
        if let r = results[q] { return r }
        start(q)
        return .working
    }

    /// Waits a moment after typing stops, then translates.
    private func start(_ q: Translate.Query) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.run(q) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    private func run(_ q: Translate.Query) {
        guard #available(macOS 26.0, *) else {
            results[q] = .failed("Translation needs macOS 26 or later")
            return
        }
        guard let from = q.from ?? Translate.detect(q.text) else {
            results[q] = .failed("Couldn't tell what language that is. Try “translate … from French to \(q.toName)”.")
            return
        }
        if from.minimalIdentifier == q.to.minimalIdentifier || from.languageCode == q.to.languageCode && q.from == nil {
            results[q] = .done(q.text, from: Translate.name(from))
            return
        }
        results[q] = .working
        Task { @MainActor in
            let status = await LanguageAvailability().status(from: from, to: q.to)
            switch status {
            case .unsupported:
                self.results[q] = .failed("Apple's translator can't do \(Translate.name(from)) → \(q.toName) yet")
            case .supported:
                self.results[q] = .needsDownload(from: Translate.name(from), to: q.toName,
                                                 fromId: from.minimalIdentifier, toId: q.to.minimalIdentifier)
            case .installed:
                do {
                    let s = TranslationSession(installedSource: from, target: q.to)
                    let r = try await s.translate(q.text)
                    self.results[q] = .done(r.targetText, from: Translate.name(from))
                } catch {
                    self.results[q] = .failed("Couldn't translate: \(error.localizedDescription)")
                }
            @unknown default:
                self.results[q] = .failed("Couldn't translate that")
            }
        }
    }

    /// After a language download, forget the "needs download" answers so they're tried again.
    func downloaded() {
        results = results.filter { if case .needsDownload = $0.value { return false }; return true }
        download = nil
    }
}

extension Calc {
    /// The answer card for a translation.
    static func translate(_ q: String) -> Answer? {
        guard let t = Translate.parse(q) else { return nil }
        guard Translator.available else {
            return Answer(text: "Translation needs a newer macOS", copy: "", detail: "Translate to \(t.toName)", translated: true)
        }
        switch Translator.shared.result(for: t) {
        case .working:
            return Answer(text: "Translating…", copy: "", detail: "→ \(t.toName)", translated: true)
        case .done(let s, let from):
            return Answer(text: s, copy: s, detail: "\(from) → \(t.toName)", note: "“\(t.text)” · Apple Translate, on this Mac", translated: true)
        case .needsDownload(let from, let to, let fid, let tid):
            return Answer(text: "Download \(from) & \(to)?", copy: "", detail: "\(from) → \(to)",
                          note: "Click or press Return to let macOS download them. Then translations work offline.", download: "\(fid)|\(tid)", translated: true)
        case .failed(let e):
            return Answer(text: e, copy: "", detail: "→ \(t.toName)", translated: true)
        }
    }
}

/// Invisible: when Search asks for a language download, macOS shows its own download prompt from here.
struct TranslationDownloader: View {
    @ObservedObject var tr = Translator.shared

    var body: some View {
        if #available(macOS 26.0, *), let d = tr.download {
            Color.clear.frame(width: 1, height: 1)
                .translationTask(source: Locale.Language(identifier: d.from), target: Locale.Language(identifier: d.to)) { session in
                    do { try await session.prepareTranslation() } catch { NSLog("Notch translate download: %@", "\(error)") }
                    await MainActor.run { tr.downloaded() }
                }
        }
    }
}
