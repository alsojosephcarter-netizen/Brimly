import SwiftUI
import AppKit

// Emoji search, inside Search: "emoji fire", "fire emoji" or ":fire". Names come from the
// Unicode names built into macOS, plus a few everyday words, so it all works offline.

enum EmojiSearch {
    struct Item: Identifiable, Hashable {
        let id: String       // the emoji itself
        let name: String     // "face with tears of joy"
    }

    /// Every single-character emoji macOS knows, with its Unicode name.
    static let all: [Item] = {
        var out: [Item] = []
        let ranges: [ClosedRange<UInt32>] = [0x1F300...0x1F5FF, 0x1F600...0x1F64F, 0x1F680...0x1F6FF,
                                             0x1F900...0x1F9FF, 0x1FA70...0x1FAFF, 0x2600...0x27BF,
                                             0x2B00...0x2BFF, 0x1F000...0x1F2FF]
        for r in ranges {
            for v in r {
                guard let s = Unicode.Scalar(v), s.properties.isEmoji, let n = s.properties.name,
                      !(0x1F1E6...0x1F1FF).contains(v),       // lone flag letters
                      !(0x1F3FB...0x1F3FF).contains(v)        // skin tone swatches
                else { continue }
                var e = String(s)
                // Ask for the colour version, like ❤️ instead of ❤.
                if !s.properties.isEmojiPresentation { e += "\u{FE0F}" }
                out.append(Item(id: e, name: n.lowercased()))
            }
        }
        return out
    }()

    /// Everyday words that aren't in the official names.
    static let aliases: [String: [String]] = [
        "lol": ["😂", "🤣"], "laugh": ["😂", "🤣", "😆"], "haha": ["😂", "🤣"], "love": ["❤️", "😍", "🥰", "😘"],
        "heart": ["❤️"], "happy": ["😊", "😀", "😄"], "sad": ["😢", "😭", "☹️"], "cry": ["😭", "😢"],
        "angry": ["😠", "😡"], "mad": ["😡"], "thumbs up": ["👍"], "yes": ["👍", "✅"], "no": ["👎", "❌"],
        "ok": ["👌", "👍"], "clap": ["👏"], "party": ["🎉", "🥳"], "celebrate": ["🎉", "🥳", "🍾"],
        "cool": ["😎"], "think": ["🤔"], "shrug": ["🤷"], "wave": ["👋"], "hi": ["👋"], "bye": ["👋"],
        "fire": ["🔥"], "lit": ["🔥"], "100": ["💯"], "eyes": ["👀"], "skull": ["💀"], "dead": ["💀"],
        "pray": ["🙏"], "please": ["🙏"], "thanks": ["🙏"], "sparkles": ["✨"], "star": ["⭐", "🌟"],
        "sun": ["☀️"], "rain": ["🌧️"], "snow": ["❄️", "☃️"], "christmas": ["🎄", "🎅"], "birthday": ["🎂", "🥳"],
        "pizza": ["🍕"], "coffee": ["☕"], "beer": ["🍺"], "money": ["💰", "💸"], "rocket": ["🚀"],
        "check": ["✅", "✔️"], "tick": ["✅"], "cross": ["❌"], "warning": ["⚠️"], "poop": ["💩"],
        "shush": ["🤫"], "sleep": ["😴"], "tired": ["😴", "🥱"], "sick": ["🤒", "🤢"], "mindblown": ["🤯"],
        "facepalm": ["🤦"], "muscle": ["💪"], "strong": ["💪"], "dog": ["🐶"], "cat": ["🐱"], "flex": ["💪"],
    ]

    /// "emoji fire", "fire emoji", ":fire" → "fire". nil if it isn't an emoji search.
    static func query(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        let low = t.lowercased()
        if low == "emoji" || low == "emojis" || t == ":" { return "" }
        if t.hasPrefix(":"), t.count > 1, !t.dropFirst().contains(":") { return String(low.dropFirst()) }
        for p in ["emoji ", "emojis "] where low.hasPrefix(p) {
            return String(low.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        for s in [" emoji", " emojis"] where low.hasSuffix(s) {
            return String(low.dropLast(s.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "emoji.recent") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(16)), forKey: "emoji.recent") }
    }

    static func used(_ e: String) {
        recent = [e] + recent.filter { $0 != e }
    }

    /// Best matches first: words you've used recently, everyday words, then whole-word name matches.
    static func find(_ q: String, limit: Int = 48) -> [Item] {
        let words = q.split(separator: " ").map(String.init)
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func item(_ e: String) -> Item { byID[e] ?? Item(id: e, name: "") }
        if words.isEmpty { return recent.map(item) }

        var scored: [(Item, Int)] = []
        for it in all {
            let nameWords = it.name.split(separator: " ").map(String.init)
            var score = 0
            var ok = true
            for w in words {
                if nameWords.contains(w) { score += 3 }
                else if nameWords.contains(where: { $0.hasPrefix(w) }) { score += 1 }
                else { ok = false; break }
            }
            guard ok else { continue }
            if it.name == q { score += 10 }
            score -= nameWords.count          // shorter names are usually what you mean
            scored.append((it, score))
        }
        var out: [Item] = []
        var seen = Set<String>()
        func add(_ i: Item) { if seen.insert(i.id).inserted { out.append(i) } }
        let rec = recent
        let joined = words.joined(separator: " ")
        for e in rec where (aliases[joined] ?? []).contains(e) || scored.contains(where: { $0.0.id == e }) { add(item(e)) }
        for e in aliases[joined] ?? [] { add(item(e)) }
        for (k, v) in aliases where k != joined && k.hasPrefix(joined) && joined.count >= 3 { v.forEach { add(item($0)) } }
        for (i, _) in scored.sorted(by: { $0.1 > $1.1 }) { add(i) }
        return Array(out.prefix(limit))
    }
}

/// The emoji grid shown in Search instead of file results.
struct EmojiResults: View {
    let query: String
    let pick: (String) -> Void

    var body: some View {
        let items = EmojiSearch.find(query, limit: TB.on ? 72 : 48)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "face.smiling.inverse").foregroundStyle(.yellow)
                Text(query.isEmpty ? "Recent emoji" : "Emoji for “\(query)”")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("Click to copy · Return copies the first").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
            }
            if items.isEmpty {
                Text(query.isEmpty ? "Emoji you copy will show up here. Try “emoji party”."
                                   : "No emoji found. Try another word, like “happy” or “cat”.")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .center).padding(.top, 14)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 4)], spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                            EmojiCell(item: it, first: i == 0) { pick(it.id) }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.yellow.opacity(0.07)))
    }
}

private struct EmojiCell: View {
    let item: EmojiSearch.Item
    let first: Bool
    let tap: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: tap) {
            Text(item.id).font(.system(size: 24))
                .frame(width: 40, height: 38)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(hover.on ? 0.16 : first ? 0.09 : 0)))
                .scaleEffect(hover.on ? 1.12 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: hover.on)
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(item.name.capitalized)
    }
}
