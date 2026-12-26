import Foundation
import simd

nonisolated struct Answer: Equatable, Sendable {
    var text: String
    /// Things the answer talks about, main one first.
    var about: [String] = []
    var sources: [String] = []
    /// Extra words to say when asked for more.
    var known = true
}

/// Answers questions from the app's own records. It never makes a fact up: with no record it says so.
nonisolated struct AnswerEngine: Sendable {
    let store: ContentStore
    let index: SearchIndex
    var miles = Say.usesMiles

    private func object(_ id: String) -> SpaceObject? { store.object(id) }
    private func answer(_ text: String, _ objects: SpaceObject...) -> Answer {
        Answer(text: text, about: objects.map(\.id), sources: Array(Set(objects.flatMap { $0.sources ?? [] })).sorted())
    }
    private func subject(_ o: SpaceObject) -> String { Say.sentence(o.nameInSentence) }

    func identify(_ id: String, level: ReadingLevel) -> Answer {
        if let o = object(id) {
            return answer(level == .explorer ? o.summary.explorer : o.spoken(miles: miles), o)
        }
        if case .feature(let f, let on)? = index.record(id) {
            return Answer(text: "\(f.name). \(f.text(miles: miles) ?? "A \(f.type ?? "place") on \(on.nameInSentence).")", about: [id, on.id], sources: on.sources ?? [])
        }
        guard let r = index.record(id) else { return unknown }
        return Answer(text: r.spoken, about: [id], sources: r.sourceIDs)
    }

    func more(_ id: String, level: ReadingLevel, after last: String?) -> Answer {
        guard let o = object(id) else {
            if case .topic(let t)? = index.record(id) { return Answer(text: t.text[level], about: [id], sources: t.sources ?? []) }
            return identify(id, level: level)
        }
        // Walk through what hasn't been said yet.
        let parts = [o.summary[level]] + (o.facts ?? []) + (o.sections ?? []).map { $0.text[level] }
        let said = last ?? ""
        let place = parts.lastIndex { said.contains($0) }.map { $0 + 1 } ?? 0
        guard place < parts.count else { return Answer(text: "That's everything I have on \(o.nameInSentence).", about: [id], sources: o.sources ?? []) }
        return answer(parts[place], o)
    }

    var unknown: Answer { Answer(text: "I don't have that one.", known: false) }

    // MARK: One property

    func attribute(_ a: Attribute, of id: String, level: ReadingLevel = .student, now: Date = .now) -> Answer? {
        if a == .size, case .feature(let f, let on)? = index.record(id), let km = f.diameterKm {
            return Answer(text: "\(f.name) is about \(Say.distance(km: km, miles: miles)) across.", about: [id, on.id], sources: on.sources ?? [])
        }
        guard let o = object(id) else { return nil }
        let p = o.physical, name = subject(o), earth = object("earth")
        // The content's own sentence, when there is one. Distances are worked out for today instead.
        let key: String? = switch a {
        case .size: "size"
        case .mass: "mass"
        case .temperature: "temperature"
        case .moons: "moons"
        case .dayLength: "day"
        case .yearLength: "year"
        case .gravity: "gravity"
        case .age: "age"
        case .discovery: "discovery"
        case .composition: "atmosphere"
        case .rings: "rings"
        default: nil
        }
        // Sizes in miles come from the exact radius, so that they match the figure on the page.
        if let key, !(a == .size && miles && o.radiusKm != nil), var line = o.spokenFact(key, miles: miles) {
            if a == .gravity, let weight = o.spokenFact("weight", miles: miles) { line += " " + weight }
            return answer(line, o)
        }
        switch a {
        case .size:
            if let ly = p?.diameterLy { return answer("\(name) is about \(Say.lightYears(ly)) across.", o) }
            if id == "sun", let r = o.radiusKm { return answer("The Sun is \(Say.distance(km: r * 2, miles: miles)) across. About 109 Earths would fit side by side across it.", o) }
            if let s = p?.radiusSolar, o.kind != .planet { return answer("\(name) is \(Say.ratio(s, "wide", than: "the Sun")).", o) }
            guard let r = o.radiusKm else { return nil }
            var text = "\(name) is \(Say.distance(km: r * 2, miles: miles)) across."
            if id != "earth", let e = earth?.radiusKm { text += " That's \(Say.ratio(r / e, "wide", than: "Earth"))." }
            return answer(text, o)
        case .mass:
            guard let m = o.massKg else { return nil }
            if id == "earth" { return answer("Earth has a mass of about 6 trillion trillion kilograms.", o) }
            if m > 1e30 * 0.05 { return answer(id == "sun" ? "The Sun is about 333,000 times as heavy as Earth. It holds nearly all the mass in the Solar System." : "\(name) is \(Say.ratio(m / 1.98841e30, "heavy", than: "the Sun")).", o) }
            return answer("\(name) is \(Say.ratio(m / 5.9722e24, "heavy", than: "Earth")).", o)
        case .density:
            guard let d = p?.densityGcm3 else { return nil }
            return answer("\(name) is \(Say.number(d, digits: 2)) times as dense as water." + (d < 1 ? " It would float, if you could find a big enough ocean." : ""), o)
        case .distance:
            return distance(o, now: now)
        case .temperature:
            if let t = p?.temperatureC {
                if let low = t.min, let high = t.max, high - low > 25 {
                    let mean = t.mean.map { ", and averages \(Say.temperature($0, miles: miles))" } ?? ""
                    return answer("\(name) ranges from \(Say.temperature(low, miles: miles)) to \(Say.temperature(high, miles: miles))\(mean).", o)
                }
                if let m = t.mean ?? t.max ?? t.min { return answer("\(name) is about \(Say.temperature(m, miles: miles)).", o) }
            }
            if let k = p?.temperatureK { return answer("The surface of \(o.nameInSentence) is about \(Say.temperature(k - 273.15, miles: miles)).", o) }
            return nil
        case .moons:
            let moons = store.moons(of: id), n = p?.knownMoons ?? (moons.isEmpty ? nil : moons.count)
            guard let n else { return o.kind == .moon ? answer("\(name) is a moon itself, and has no known moons of its own.", o) : nil }
            if n == 0 { return answer("\(name) has no moons.", o) }
            let named = moons.sorted { ($0.radiusKm ?? 0) > ($1.radiusKm ?? 0) }.prefix(3).map(\.name)
            if n == 1 { return answer("\(name) has one moon" + (named.first.map { $0 == "The Moon" ? ", which we just call the Moon." : ", \($0)." } ?? "."), o) }
            return answer("\(name) has \(n) known moons." + (n > named.count && named.count > 1 ? " The biggest are \(Say.list(named))." : named.isEmpty ? "" : " They are \(Say.list(named))."), o)
        case .rings:
            guard let has = p?.hasRings ?? (o.rings?.isEmpty == false ? true : nil) else { return nil }
            if !has { return answer("\(name) has no rings that we know of.", o) }
            let main = section(o, matching: ["ring"], level: level)
            return answer(main ?? "Yes, \(o.nameInSentence) has rings" + ((o.rings?.count ?? 0) > 1 ? ", with \(o.rings!.count) named parts." : "."), o)
        case .dayLength:
            if p?.tidallyLocked == true, o.kind == .moon, let d = o.orbit?.periodDays, let host = object(o.parent ?? "") {
                return answer("\(name) turns once every \(Say.duration(days: abs(d))), the same time it takes to go around \(host.nameInSentence). So it always shows \(host.nameInSentence) the same face.", o)
            }
            guard let h = p?.dayLengthHours ?? p?.rotationHours else { return nil }
            if let spin = p?.rotationHours, abs(abs(spin) - abs(h)) > abs(h) * 0.1 {
                return answer("From one sunrise to the next on \(o.nameInSentence) is \(Say.duration(hours: h)). It takes \(Say.duration(hours: spin)) to spin once\(spin < 0 ? ", backwards compared with most planets" : "").", o)
            }
            if id == "sun" { return answer("The Sun spins about once every \(Say.duration(hours: h)) at its equator, and more slowly near its poles.", o) }
            return answer("A day on \(o.nameInSentence) lasts \(Say.duration(hours: h)).", o)
        case .yearLength:
            guard let d = o.orbit?.periodDays else { return nil }
            let host = object(o.parent ?? "")?.nameInSentence ?? "its star"
            return answer("\(name) takes \(Say.duration(days: abs(d))) to go around \(host).", o)
        case .gravity:
            guard let g = p?.gravityMs2 else { return nil }
            if id == "earth" { return answer("Earth's gravity pulls falling things about 9.8 metres per second faster, every second.", o) }
            let r = g / 9.81
            let weight = miles ? "If you weigh 100 pounds on Earth, you would weigh about \(Say.number(100 * r, digits: 2)) there." : "If your scale reads 50 kilograms on Earth, it would read about \(Say.number(50 * r, digits: 2)) there."
            return answer("Gravity on \(o.nameInSentence) is \(Say.ratio(r, "strong", than: "on Earth")). \(weight)", o)
        case .escape:
            guard let v = p?.escapeVelocityKms else { return nil }
            return answer("To leave \(o.nameInSentence) for good, you'd need to reach \(speed(v)).", o)
        case .age:
            guard let g = p?.ageGyr else { return nil }
            return answer("\(name) is about \(Say.number(g * 1e9, digits: 2)) years old.", o)
        case .discovery:
            guard let d = o.discovery else { return nil }
            if let by = d.by, let y = d.year { return answer("\(name) was discovered by \(by) in \(y)." + (d.note.map { " " + $0 } ?? ""), o) }
            if let y = d.year { return answer("\(name) was discovered in \(y)." + (d.note.map { " " + $0 } ?? ""), o) }
            return d.note.map { answer($0, o) }
        case .composition:
            if let gases = o.atmosphere?.gases, !gases.isEmpty, o.kind != .star {
                let main = gases.prefix(3).map { g in g.percent.map { "\(g.name.lowercased()) (\(Say.number($0, digits: 2)) percent)" } ?? g.name.lowercased() }
                let start = [.planet, .dwarfPlanet, .moon, .exoplanet].contains(o.kind) ? "The air around \(o.nameInSentence) is mostly" : "\(name) is mostly"
                return answer("\(start) \(Say.list(Array(main))).", o)
            }
            if let l = o.layers, l.count > 1 { return inside(o, l) }
            return (section(o, matching: ["made", "atmosphere", "surface", "inside"], level: level) ?? o.atmosphere?.note).map { answer($0, o) }
        case .inside:
            if let l = o.layers, !l.isEmpty { return inside(o, l) }
            return section(o, matching: ["inside", "interior", "core"], level: level).map { answer($0, o) }
        case .tilt:
            guard let t = p?.axialTiltDeg else { return nil }
            let what = t < 4 ? "almost upright, so it hardly has seasons" : t > 60 && t < 120 ? "lying on its side" : t >= 120 ? "upside down, so it spins backwards" : t > 20 && t < 30 && id != "earth" ? "much like Earth's 23.4 degrees, so it has seasons too" : "which gives it seasons"
            return answer("\(name) is tilted by \(Say.number(t)) degrees, \(what).", o)
        case .speed:
            guard let v = o.orbit?.speedKms else { return nil }
            return answer("\(name) moves at about \(speed(v)) around \(object(o.parent ?? "")?.nameInSentence ?? "its star").", o)
        case .brightness:
            if let l = p?.luminositySolar, id != "sun" { return answer("\(name) gives off \(Say.ratio(l, "much light", than: "the Sun")).", o) }
            if let m = o.sky?.magnitude { return answer("\(name) shines at magnitude \(Say.number(m))." + (m < 6 ? " You can see it without a telescope from a dark place." : " You need binoculars or a telescope to see it."), o) }
            return nil
        case .orbits:
            guard let host = object(o.parent ?? "") else { return nil }
            return answer("\(name) goes around \(host.nameInSentence)" + (o.orbit?.periodDays.map { " once every \(Say.duration(days: abs($0)))." } ?? "."), o, host)
        case .missions:
            let all = store.missions(to: id)
            guard !all.isEmpty else { return nil }
            let active = all.filter { $0.status == "active" }
            let shown = Array((active.isEmpty ? Array(all.suffix(3)) : active).prefix(3)).map(\.name)
            return answer("I know of \(all.count) mission\(all.count == 1 ? "" : "s") to \(o.nameInSentence)" + (active.isEmpty ? ", such as \(Say.list(shown))." : ". Working now: \(Say.list(shown))."), o)
        case .color, .life:
            return text(o, about: a == .life ? ["life", "live", "habitable", "alive", "breathe", "stand"] : ["colour", "color", "red", "blue", "orange", "yellow", "white", "green"], level: level).map { answer($0, o) }
        }
    }

    private func speed(_ kms: Double) -> String { miles ? "\(Say.number(kms * 0.621371)) miles a second" : "\(Say.number(kms)) km a second" }

    private func inside(_ o: SpaceObject, _ layers: [SpaceObject.Layer]) -> Answer {
        let names = layers.sorted { $0.outerRadiusFraction < $1.outerRadiusFraction }.map { $0.name.lowercased() }
        return answer("From the centre out, \(o.nameInSentence) has \(Say.list(names)).", o)
    }

    private func section(_ o: SpaceObject, matching keys: [String], level: ReadingLevel) -> String? {
        o.sections?.first { s in keys.contains { s.title.lowercased().contains($0) } }?.text[level]
    }

    /// The sentence in the record that talks about any of these words.
    private func text(_ o: SpaceObject, about keys: [String], level: ReadingLevel) -> String? {
        let sentences = ([o.summary[level], o.spoken] + (o.facts ?? []) + (o.sections ?? []).map { $0.text[level] }).flatMap(Self.sentences)
        return sentences.first { s in let w = Set(TextTools.words(s)); return keys.contains { w.contains($0) } }
    }

    static func sentences(_ s: String) -> [String] {
        var out: [String] = []
        s.enumerateSubstrings(in: s.startIndex..., options: .bySentences) { part, _, _, _ in if let p = part?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty { out.append(p) } }
        return out
    }

    // MARK: Distance

    /// Kilometres between two bodies of the Solar System at a moment, from their orbits.
    func separation(_ a: SpaceObject, _ b: SpaceObject, at date: Date) -> Double? {
        if a.parent == b.id || b.parent == a.id, let small = a.parent == b.id ? a : Optional(b), small.kind == .moon { return small.orbit?.semiMajorAxisKm ?? small.orbit?.semiMajorAxisAu.map { $0 * OrbitMath.kmPerAu } }
        guard let x = place(a, date), let y = place(b, date) else { return nil }
        let d = simd_length(x - y) * OrbitMath.kmPerAu
        return d > 0 ? d : nil
    }
    private func place(_ o: SpaceObject, _ date: Date) -> SIMD3<Double>? {
        if o.id == "sun" { return .zero }
        if o.kind == .moon, let host = object(o.parent ?? "") { return place(host, date) }
        guard o.parent == "sun" || o.orbit?.frame == "ecliptic", let orbit = o.orbit, orbit.meanAnomalyDeg != nil || orbit.perCentury != nil || orbit.perihelionJD != nil else { return nil }
        return OrbitMath.position(orbit, at: OrbitMath.julianDate(date))
    }

    private func distance(_ o: SpaceObject, now: Date) -> Answer? {
        if let ly = o.sky?.distanceLy, o.id != "sun" { return answer("\(subject(o)) is \(Say.lightYears(ly)) away. The light you see from it set out \(ly < 1 ? "months" : Say.number(ly, digits: 2) + " years") ago.", o) }
        guard let earth = object("earth") else { return nil }
        if o.id == "earth" {
            guard let sun = object("sun"), let d = separation(earth, sun, at: now) else { return nil }
            return answer("You're on it! Earth is \(Say.distance(km: d, miles: miles)) from the Sun today.", o)
        }
        if o.id == "moon", let d = o.orbit?.semiMajorAxisKm { return answer("The Moon is \(Say.distance(km: d, miles: miles)) away on average. You could fit all the other planets in the gap, just about.", o) }
        guard let d = separation(earth, o, at: now) else { return o.spokenFact("distance", miles: miles).map { answer($0, o) } }
        var text = "\(subject(o)) is \(Say.distance(km: d, miles: miles)) from Earth today. Light takes \(Say.lightTime(km: d)) to get there."
        if o.kind != .moon, o.id != "sun", let au = o.orbit?.semiMajorAxisAu, au > 0 { text += " On average it's \(Say.distance(km: au * OrbitMath.kmPerAu, miles: miles)) from the Sun." }
        return answer(text, o)
    }

    func between(_ a: String, _ b: String, now: Date = .now) -> Answer? {
        guard let x = object(a), let y = object(b) else { return nil }
        if let d = separation(x, y, at: now) { return answer("\(subject(x)) and \(y.nameInSentence) are \(Say.distance(km: d, miles: miles)) apart today. Light takes \(Say.lightTime(km: d)) to cross that.", x, y) }
        func sky(_ o: SpaceObject) -> SIMD3<Double>? { o.sky.flatMap { s in s.distanceLy.map { OrbitMath.direction(raDeg: s.raDeg, decDeg: s.decDeg) * $0 } } ?? (["sun", "earth"].contains(o.id) ? .zero : nil) }
        guard let p = sky(x), let q = sky(y) else { return nil }
        return answer("\(subject(x)) and \(y.nameInSentence) are about \(Say.lightYears(simd_length(p - q))) apart.", x, y)
    }

    // MARK: Comparing

    func value(_ a: Attribute, _ o: SpaceObject, now: Date = .now) -> Double? {
        let p = o.physical
        switch a {
        case .size: return p?.diameterLy.map { $0 * 9.4607e12 / 2 } ?? o.radiusKm
        case .mass: return o.massKg
        case .temperature: return p?.temperatureC?.mean ?? p?.temperatureK.map { $0 - 273.15 } ?? p?.temperatureC?.max
        case .distance:
            if o.kind == .planet || o.kind == .dwarfPlanet { return o.orbit?.semiMajorAxisAu.map { $0 * OrbitMath.kmPerAu } }
            return o.sky?.distanceLy.map { $0 * 9.4607e12 }
        case .moons: return p?.knownMoons.map(Double.init)
        case .gravity: return p?.gravityMs2
        case .density: return p?.densityGcm3
        case .speed: return o.orbit?.speedKms
        case .age: return p?.ageGyr
        case .dayLength: return (p?.dayLengthHours ?? p?.rotationHours).map(abs)
        case .yearLength: return o.orbit?.periodDays.map(abs)
        case .brightness: return o.sky?.magnitude.map { -$0 }
        case .escape: return p?.escapeVelocityKms
        case .tilt: return p?.axialTiltDeg
        default: return nil
        }
    }

    func words(_ a: Attribute, _ v: Double) -> String {
        switch a {
        case .size: Say.distance(km: v * 2, miles: miles) + " across"
        case .temperature: "about " + Say.temperature(v, miles: miles)
        case .distance: Say.distance(km: v, miles: miles) + (v < 1e12 ? " from the Sun" : " away")
        case .moons: "\(Int(v)) known moon\(v == 1 ? "" : "s")"
        case .gravity: Say.number(v / 9.81, digits: 2) + " times Earth's gravity"
        case .density: Say.number(v, digits: 2) + " times as dense as water"
        case .speed, .escape: speed(v)
        case .age: Say.number(v * 1e9, digits: 2) + " years old"
        case .dayLength: "a day of " + Say.duration(hours: v)
        case .yearLength: "a year of " + Say.duration(days: v)
        case .mass: v > 5e28 ? Say.number(v / 1.98841e30, digits: 2) + " times the Sun's mass" : Say.number(v / 5.9722e24, digits: 2) + " times Earth's mass"
        case .brightness: "magnitude " + Say.number(-v)
        default: Say.number(v)
        }
    }

    private func adjective(_ a: Attribute, _ more: Bool) -> String {
        switch a {
        case .size: more ? "bigger" : "smaller"
        case .mass: more ? "heavier" : "lighter"
        case .temperature: more ? "hotter" : "colder"
        case .distance: more ? "farther" : "closer"
        case .moons: more ? "ahead on moons" : "behind on moons"
        case .gravity: more ? "stronger in gravity" : "weaker in gravity"
        case .density: more ? "denser" : "less dense"
        case .speed: more ? "faster" : "slower"
        case .age: more ? "older" : "younger"
        case .dayLength: more ? "slower to turn" : "quicker to turn"
        case .yearLength: more ? "slower to go around" : "quicker to go around"
        case .brightness: more ? "brighter" : "dimmer"
        default: more ? "higher" : "lower"
        }
    }

    func which(_ a: Attribute, more: Bool, among ids: [String]) -> Answer? {
        let list = ids.compactMap(object).compactMap { o in value(a, o).map { (o, $0) } }
        guard list.count >= 2 else { return nil }
        let sorted = list.sorted { more ? $0.1 > $1.1 : $0.1 < $1.1 }
        let (first, second) = (sorted[0], sorted[1])
        if first.1 == second.1 { return answer("They're the same: \(words(a, first.1)).", first.0, second.0) }
        return answer("\(subject(first.0)) is \(adjective(a, more)): \(words(a, first.1)), against \(words(a, second.1)) for \(second.0.nameInSentence).", first.0, second.0)
    }

    func compare(_ a: String, _ b: String) -> Answer? {
        guard let x = object(a), let y = object(b) else { return nil }
        var parts: [String] = []
        if let p = value(.size, x), let q = value(.size, y) {
            parts.append(p >= q ? "\(subject(x)) is \(Say.ratio(p / q, "wide", than: y.nameInSentence))" : "\(subject(y)) is \(Say.ratio(q / p, "wide", than: x.nameInSentence))")
        }
        if let w = value(.temperature, x), let v = value(.temperature, y) { parts.append("\(subject(x)) averages \(Say.temperature(w, miles: miles)) and \(y.nameInSentence) \(Say.temperature(v, miles: miles))") }
        return parts.isEmpty ? nil : answer(parts.joined(separator: ". ") + ".", x, y)
    }

    func superlative(_ a: Attribute, most: Bool, kind: ObjectKind) -> Answer? {
        var list = store.objects.filter { $0.kind == kind && $0.candidate != true }
        if kind == .star { list = list.filter { $0.id != "sun" } }
        let ranked = list.compactMap { o in value(a, o).map { (o, $0) } }.sorted { most ? $0.1 > $1.1 : $0.1 < $1.1 }
        guard let top = ranked.first else { return nil }
        let whole = kind == .planet || kind == .moon
        let noun = kind.label.lowercased()
        let ask: String = switch a {
        case .size: most ? "biggest" : "smallest"
        case .mass: most ? "heaviest" : "lightest"
        case .temperature: most ? "hottest" : "coldest"
        case .distance: (most ? "farthest" : "closest")
        case .speed: most ? "fastest" : "slowest"
        case .density: most ? "densest" : "least dense"
        case .age: most ? "oldest" : "youngest"
        case .brightness: most ? "brightest" : "dimmest"
        default: most ? "highest" : "lowest"
        }
        let text = a == .moons ? "\(subject(top.0)) has \(most ? "the most" : "the fewest"): \(words(a, top.1))."
            : [.dayLength, .yearLength, .gravity].contains(a) ? "\(subject(top.0)), with \(words(a, top.1))."
            : "\(subject(top.0)) is the \(ask) \(noun)\(whole ? " in the Solar System" : " I know of")\(a == .distance && whole ? " from the Sun" : ""): \(words(a, top.1))."
        return answer(text, top.0)
    }

    func count(_ kind: ObjectKind) -> Answer? {
        switch kind {
        case .planet: return Answer(text: "There are eight planets around the Sun: \(Say.list(store.planets.map(\.name))).", about: ["sun"])
        case .dwarfPlanet:
            let official = store.objects(.dwarfPlanet).filter { $0.candidate != true }.map(\.name)
            return Answer(text: "Astronomers officially recognise \(official.count) dwarf planets: \(Say.list(official)). There are probably many more.", about: ["pluto"])
        case .moon:
            let total = store.planets.compactMap { $0.physical?.knownMoons }.reduce(0, +)
            return total > 0 ? Answer(text: "The planets have \(total) known moons between them, and new ones are still being found.", about: ["saturn"]) : nil
        case .unknown: return Answer(text: "There are 88 constellations.", about: [])
        default: return nil
        }
    }

    // MARK: Free questions

    func ready(_ r: ContentStore.ReadyAnswer) -> Answer {
        Answer(text: r.text(miles: miles), about: r.ref.map { [$0] } ?? [], sources: r.ref.flatMap { index.record($0)?.sourceIDs } ?? [])
    }

    /// The best ready-made or written answer to a question, or nil when nothing fits well.
    func lookUp(_ question: String, about focus: String?, level: ReadingLevel) -> Answer? {
        let asked = Self.content(question)
        guard !asked.isEmpty else { return nil }
        let mentions = index.mentions(in: TextTools.words(question))
        let ids = mentions.filter { $0.score > 0.9 }.flatMap(\.ids)
        if let id = ids.first(where: { if case .topic? = index.record($0) { true } else { false } }), case .topic(let t)? = index.record(id) {
            return Answer(text: level == .explorer ? t.text.explorer : (t.spoken ?? t.text[level]), about: [id], sources: t.sources ?? [])
        }
        // A sentence from the record being talked about.
        if let o = (ids.compactMap(object).first ?? focus.flatMap(object)) {
            let keys = asked.subtracting(TextTools.words(([o.name] + (o.aliases ?? [])).joined(separator: " ")).map(SearchIndex.stem))
            if !keys.isEmpty {
                let texts = ([o.spoken] + (o.facts ?? []) + (o.sections ?? []).map { $0.text[level] } + [o.summary[level]] + (o.features ?? []).compactMap { f in f.note.map { "\(f.name): \($0)" } }).flatMap(Self.sentences)
                let ranked = texts.map { s in (s, keys.intersection(Self.content(s)).count) }.max { $0.1 < $1.1 }
                if let r = ranked, Double(r.1) / Double(keys.count) >= 0.5 { return answer(r.0, o) }
            }
        }
        if let id = ids.first, let r = index.record(id), object(id) == nil { return Answer(text: r.spoken, about: [id], sources: r.sourceIDs) }
        // Otherwise the record that covers nearly every word of the question.
        if let hit = index.passages(question, limit: 1).first {
            let covered = asked.intersection(Self.content(hit.record.title + " " + hit.record.body))
            if asked.count >= 2 ? Double(covered.count) / Double(asked.count) >= 0.75 : Self.content(hit.record.title).isSuperset(of: asked) {
                let sentence = Self.sentences(hit.record.body).max { asked.intersection(Self.content($0)).count < asked.intersection(Self.content($1)).count }
                return Answer(text: asked.count >= 3 ? sentence ?? hit.record.spoken : hit.record.spoken, about: [hit.record.id], sources: hit.record.sourceIDs)
            }
        }
        return nil
    }

    /// The important words of a sentence, without endings.
    static func content(_ s: String) -> Set<String> {
        let words = TextTools.words(s)
        let kept = words.filter { !filler.contains($0) }
        return Set((kept.isEmpty ? words : kept).map(SearchIndex.stem))
    }
    private static let filler: Set<String> = ["a", "an", "the", "is", "are", "was", "were", "do", "does", "did", "of", "in", "on", "to", "it", "its", "i", "me", "you", "what", "whats", "tell", "about", "and", "that", "this", "be", "there", "so", "we", "can", "could", "would", "for", "at", "by", "from", "with", "have", "has", "any", "some", "please", "really", "actually"]
}
