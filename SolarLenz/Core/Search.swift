import Foundation

nonisolated enum TextTools {
    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        var out = "", gap = false
        for c in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(c) {
                if gap, !out.isEmpty { out.append(" ") }
                gap = false
                out.unicodeScalars.append(c)
            } else if c == "'" || c == "\u{2019}" || c == "\u{02BB}" || c == "\u{2018}" { continue } else { gap = true }
        }
        return out
    }
    static func words(_ s: String) -> [String] { normalize(s).split(separator: " ").map(String.init) }

    /// How a word sounds, roughly: spellings that sound alike give the same key.
    static func sound(_ s: String) -> String {
        var t = normalize(s).replacingOccurrences(of: " ", with: "")
        for (a, b) in [("youre", "ur"), ("your", "ur"), ("ph", "f"), ("gh", "g"), ("ck", "k"), ("sch", "sk"), ("ch", "k"), ("tch", "k"), ("qu", "kw"), ("x", "ks"),
                       ("ce", "se"), ("ci", "si"), ("cy", "si"), ("c", "k"), ("z", "s"), ("wh", "w"), ("wr", "r"), ("kn", "n"), ("j", "g"), ("v", "f"), ("d", "t"), ("b", "p")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        var out = "", last: Character = " "
        for (i, c) in t.enumerated() {
            let vowel = "aeiouyh".contains(c)
            if vowel { if i == 0 { out.append("a") }; last = " "; continue }
            if c != last { out.append(c) }
            last = c
        }
        return out
    }

    /// 1 for the same text, 0 for nothing in common. Swapped neighbours count as one slip.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a.utf16), y = Array(b.utf16), n = max(x.count, y.count)
        guard !x.isEmpty, !y.isEmpty, abs(x.count - y.count) * 2 <= n else { return 0 }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return 1 - Double(d[x.count][y.count]) / Double(n)
    }

    static let common: Set<String> = Set("""
    a an and are is was were be been the this that these those there here it its of on in to for from with by at as or if so do does did can could would should will
    i me my you your we us our they them he she what whats which who whos whose when where why how much many far big large small long old hot cold fast high deep heavy
    tell show go take open give find see look let lets please about more less than then now today me again next back stop start make made have has had get got any some all
    not no yes ok okay hey one two three thing things like just say said bright red blue point pointing compare between versus vs really actually very
    look inside outside zoom out light year years day days time times size world worlds live life water name named called mean means happen happens work works
    planet planets star stars sun moon moons space
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

/// Finds records by name, by sound and by what they say.
nonisolated final class SearchIndex: Sendable {
    struct Name: Sendable { var text: String; var joined: String; var sound: String; var id: String; var isMain: Bool }
    struct Hit: Sendable, Hashable { var record: Record; var score: Double }

    let names: [Name]
    private let exact: [String: [String]]
    private let records: [String: Record]
    private let postings: [String: [(id: String, weight: Double)]]
    private let count: Double

    init(_ store: ContentStore) {
        var names: [Name] = [], exact: [String: [String]] = [:], records: [String: Record] = [:]
        var postings: [String: [(id: String, weight: Double)]] = [:]
        let all = store.allRecords
        for r in all {
            records[r.id] = r
            let isTerm = switch r { case .term, .event: true; default: false }
            for (i, alias) in ([r.title] + r.aliases + (store.terms[r.id] ?? [])).enumerated() {
                var forms = [TextTools.normalize(alias)]
                if forms[0].hasPrefix("the ") { forms.append(String(forms[0].dropFirst(4))) }
                // "What is a pulsar" should find "pulsars", but "moons" must never mean the Moon.
                if case .object = r {} else if forms[0].count > 4 { forms.append(forms[0].hasSuffix("s") ? String(forms[0].dropLast()) : forms[0] + "s") }
                for form in forms where !form.isEmpty {
                    if !(exact[form]?.contains(r.id) ?? false) { exact[form, default: []].append(r.id) }
                    if !isTerm { names.append(Name(text: form, joined: form.replacingOccurrences(of: " ", with: ""), sound: TextTools.sound(form), id: r.id, isMain: i == 0)) }
                }
            }
            var weights: [String: Double] = [:]
            for w in TextTools.words(r.title + " " + r.aliases.joined(separator: " ")) { weights[Self.stem(w), default: 0] += 4 }
            let body = TextTools.words(r.body)
            for w in body where !TextTools.common.contains(w) { weights[Self.stem(w), default: 0] += 1 }
            let length = 1 + Double(body.count) / 120
            for (w, f) in weights { postings[w, default: []].append((r.id, f / (f + 1.2 * length))) }
        }
        (self.names, self.exact, self.records, self.postings, count) = (names, exact, records, postings, Double(max(all.count, 1)))
    }

    static func stem(_ w: String) -> String {
        for end in ["ing", "ies", "es", "ed", "s"] where w.count > end.count + 3 && w.hasSuffix(end) { return String(w.dropLast(end.count)) }
        return w
    }

    func ids(named text: String) -> [String] { exact[TextTools.normalize(text)] ?? [] }
    func record(_ id: String) -> Record? { records[id] }

    /// Results as people type. Names first, then what the text says.
    func search(_ query: String, limit: Int = 40) -> [Hit] {
        let q = TextTools.normalize(query)
        guard !q.isEmpty else { return [] }
        let joined = q.replacingOccurrences(of: " ", with: "")
        var scores: [String: Double] = [:]
        func raise(_ id: String, _ s: Double) { scores[id] = max(scores[id] ?? 0, s) }
        for n in names {
            let main = n.isMain ? 0.5 : 0
            if n.text == q { raise(n.id, 10 + main) } else if n.text.hasPrefix(q) { raise(n.id, 7 + main + Double(q.count) / Double(n.text.count)) } else if n.text.contains(" " + q) { raise(n.id, 5 + main) } else if joined.count >= 4 {
                let s = TextTools.similarity(joined, n.joined)
                if s >= 0.72 { raise(n.id, 3 + 3 * s) }
            }
        }
        for (id, s) in textScores(q) { scores[id, default: 0] += min(s, 3) }
        return scores.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).compactMap { id, s in records[id].map { Hit(record: $0, score: s) } }
    }

    private func textScores(_ q: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for w in Set(q.split(separator: " ").map(String.init)) where !TextTools.common.contains(w) || w == q {
            guard let list = postings[Self.stem(w)] else { continue }
            let rare = log(1 + count / Double(list.count))
            for p in list { out[p.id, default: 0] += p.weight * rare }
        }
        return out
    }

    /// The records whose words best fit a free question.
    func passages(_ question: String, limit: Int = 4) -> [Hit] {
        textScores(TextTools.normalize(question)).sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).compactMap { id, s in records[id].map { Hit(record: $0, score: s) } }
    }

    struct Mention: Sendable, Hashable { var ids: [String]; var range: Range<Int>; var score: Double }

    /// Names heard in a sentence, in order. Allows for words the recogniser split or misheard.
    func mentions(in words: [String]) -> [Mention] {
        var found: [Mention] = [], i = 0
        while i < words.count {
            var best: Mention?
            for n in stride(from: min(7, words.count - i), through: 1, by: -1) {
                let part = Array(words[i..<(i + n)]), text = part.joined(separator: " ")
                if let ids = exact[text], ids.contains(where: { isPlaceOrTopic($0) }) {
                    best = Mention(ids: ids.filter(isPlaceOrTopic), range: i..<(i + n), score: 1)
                    break
                }
            }
            // Possessives: "Saturn's rings" arrives as "saturns".
            if best == nil, words[i].hasSuffix("s"), let ids = exact[String(words[i].dropLast())] {
                let ok = ids.filter(isPlaceOrTopic)
                if !ok.isEmpty { best = Mention(ids: ok, range: i..<(i + 1), score: 1) }
            }
            if best == nil { best = near(words, from: i) }
            if let b = best { found.append(b); i = b.range.upperBound } else { i += 1 }
        }
        return found
    }

    private func isPlaceOrTopic(_ id: String) -> Bool { !id.hasPrefix("event-") }

    private func near(_ words: [String], from i: Int) -> Mention? {
        var best: Mention?
        for n in 1...min(4, words.count - i) {
            let part = Array(words[i..<(i + n)])
            // Ordinary words on their own are never a misheard name, and a window mustn't start or end on filler it doesn't need.
            if part.allSatisfy(TextTools.common.contains) && n < 3 { continue }
            if n > 1, let last = part.last, TextTools.common.contains(last), last.count > 2 { continue }
            let joined = part.joined()
            guard joined.count >= 4 else { continue }
            let sound = TextTools.sound(joined)
            for name in names where name.joined.count >= 4 && abs(name.joined.count - joined.count) <= 4 {
                let spelled = TextTools.similarity(joined, name.joined)
                let heard = sound.count >= 3 ? TextTools.similarity(sound, name.sound) : 0
                // Hearing alone is loose, so it needs some help from the spelling.
                let score = max(spelled, heard == 1 && spelled >= 0.4 ? 0.86 : 0, heard * 0.6 + spelled * 0.4) - (n > 1 && !name.text.contains(" ") ? 0.02 * Double(n) : 0)
                if score >= 0.76, score > (best?.score ?? 0) { best = Mention(ids: [name.id], range: i..<(i + n), score: score) } else if score == best?.score, let b = best, !b.ids.contains(name.id), b.ids.count < 3 {
                    best = Mention(ids: b.ids + [name.id], range: b.range, score: score)
                }
            }
        }
        return best
    }
}
