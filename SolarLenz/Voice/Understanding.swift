import Foundation

/// The five steps of the map, from our neighbourhood to everything.
nonisolated enum ScaleStep: Int, CaseIterable, Identifiable, Codable, Sendable {
    case inner, solarSystem, stars, galaxy, universe
    var id: Int { rawValue }
    var title: String { ["Inner planets", "Solar System", "Nearby stars", "Milky Way", "Universe"][rawValue] }
    var width: String {
        switch self {
        case .inner: "Light crosses it in about half an hour"
        case .solarSystem: "Light crosses it in about 11 hours"
        case .stars: "4 to 6,000 light-years away"
        case .galaxy: "About 100,000 light-years across"
        case .universe: "About 93 billion light-years across"
        }
    }
}

nonisolated enum ViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat = "2D", space = "3D", room = "AR"
    var id: String { rawValue }
}

nonisolated enum Attribute: String, CaseIterable, Sendable {
    case size, mass, distance, temperature, moons, dayLength, yearLength, gravity, age, discovery, composition, rings, tilt, speed
    case color, life, missions, density, brightness, inside, escape, orbits
}

/// What someone asked for, worked out from their words and what they were pointing at.
nonisolated enum Intent: Equatable, Sendable {
    case goTo(String)
    case identify(String)
    case attribute(Attribute, of: String)
    case between(String, String)
    case compare(String, String)
    case which(Attribute, more: Bool, among: [String])
    case superlative(Attribute, most: Bool, kind: ObjectKind)
    case count(ObjectKind)
    case ready(ContentStore.ReadyAnswer)
    case mode(ViewMode)
    /// Put this in the room.
    case place(String?)
    case places(on: String)
    case scale(ScaleStep)
    case zoom(Int)
    case lens(LensLayer?, on: String?)
    case date(Date)
    case timeNow, faster, slower, pause, play
    case journey(String?), next, back, stop, again
    case simpler, more
    case undo, help, quiz(String?)
    case labels(Bool), orbits(Bool), trueSizes(Bool), sound(Bool)
    case yes, no
    case question(String)
    case choose([String], String)
    case nothing
}

/// What the conversation is about. "It", "there" and "the other one" are read from here.
nonisolated struct TalkContext: Equatable, Sendable {
    /// What the person was pointing at when they started to speak.
    var target: String?
    /// Most recent first.
    var recent: [String] = []
    var lastAttribute: Attribute?
    var lastQuestion: String?

    var focus: String? { target ?? recent.first }
    mutating func remember(_ ids: [String]) {
        recent = Array((ids + recent.filter { !ids.contains($0) }).prefix(4))
    }
}

nonisolated struct Understanding: Sendable {
    let store: ContentStore
    let index: SearchIndex
    private let exact: [String: ContentStore.ReadyAnswer]
    private let ready: [(words: Set<String>, answer: ContentStore.ReadyAnswer)]

    init(store: ContentStore, index: SearchIndex) {
        (self.store, self.index) = (store, index)
        exact = Dictionary(store.answers.flatMap { a in a.questions.map { (TextTools.normalize($0), a) } }) { a, _ in a }
        ready = store.answers.flatMap { a in a.questions.map { (AnswerEngine.content($0), a) } }.filter { !$0.0.isEmpty }
    }

    /// A ready answer to a question put another way: every important word of ours was said, and few others were.
    /// `names` are the words that name something: an answer that leaves one out is about something else.
    private func ready(for text: String, names: Set<String>) -> ContentStore.ReadyAnswer? {
        let said = AnswerEngine.content(text), named = names.intersection(said)
        return ready.filter { $0.words.isSubset(of: said) && named.isSubset(of: $0.words) && $0.words.count >= 2 && Double($0.words.count) / Double(said.count) >= 0.7 }
            .max { $0.words.count < $1.words.count }?.answer
    }

    func parse(_ text: String, context: TalkContext, now: Date = .now) -> Intent {
        var clean = TextTools.normalize(text)
        for filler in ["hey solar lens ", "hey solarlenz ", "hey ", "please ", "can you ", "could you ", "would you ", "i want to ", "i would like to ", "id like to ", "let me ", "um ", "uh ", "so ", "ok ", "okay "] where clean.hasPrefix(filler) {
            clean = String(clean.dropFirst(filler.count))
        }
        if clean.hasSuffix(" please") { clean = String(clean.dropLast(7)) }
        guard !clean.isEmpty else { return .nothing }
        // The JUICE spacecraft would claim half of this one.
        clean = clean.replacingOccurrences(of: "beetle juice", with: "beetlejuice")
        for (short, long) in [("isnt", "is not"), ("arent", "are not"), ("wasnt", "was not"), ("doesnt", "does not"), ("beetlejuice", "betelgeuse")] { clean = clean.split(separator: " ").map { $0 == short ? long : String($0) }.joined(separator: " ") }
        // A question the content answers word for word beats any guess about it.
        if let ready = exact[clean] { return .ready(ready) }
        let words = clean.split(separator: " ").map(String.init)
        func says(_ phrases: String...) -> Bool { phrases.contains { has(clean, $0) } }
        func isJust(_ phrases: String...) -> Bool { phrases.contains(clean) }
        func starts(_ phrases: String...) -> Bool { phrases.contains { clean == $0 || clean.hasPrefix($0 + " ") } }

        // Short commands.
        if isJust("undo", "undo that", "go back to where i was", "put it back") { return .undo }
        if says("what can i say", "what can i ask", "what can you do") || isJust("help", "help me") { return .help }
        if isJust("next", "next one", "next stop", "continue", "carry on", "keep going", "go on") { return .next }
        if isJust("back", "go back", "previous", "last one", "previous stop") { return .back }
        if isJust("stop", "stop it", "stop talking", "be quiet", "quiet", "enough", "thats enough", "shush", "close", "cancel", "never mind", "nevermind", "exit", "end the tour") { return .stop }
        if isJust("again", "repeat", "say that again", "say it again", "repeat that", "what did you say", "pardon", "come again") { return .again }
        if isJust("yes", "yeah", "yep", "sure", "yes please", "do it", "ok", "okay", "that one") { return .yes }
        if isJust("no", "nope", "no thanks", "no thank you") { return .no }
        if says("simpler", "simply", "easier words", "like im five", "like im 5", "for a child", "for kids", "i dont understand", "too hard", "in simple words") { return .simpler }
        if isJust("tell me more", "more", "more detail", "more details", "go deeper", "deeper", "tell me more about it", "tell me more about that", "tell me more about this", "say more", "go into detail") { return .more }

        // Time.
        if isJust("today", "now", "right now", "go to today", "go to now", "back to today", "go back to today", "back to now", "show today") { return .timeNow }
        if isJust("faster", "speed up", "go faster", "speed it up", "make it faster", "speed up time", "make time go faster") { return .faster }
        if isJust("slower", "slow down", "go slower", "slow it down", "make it slower", "slow down time") { return .slower }
        if isJust("pause", "pause time", "freeze", "stop time", "hold still", "freeze time") { return .pause }
        if isJust("play", "start time", "resume", "unpause", "make them move", "start moving", "play time") { return .play }
        if starts("go to", "take me to", "show me", "show", "jump to", "what did", "where were", "where was", "where will", "travel to", "set the date to", "set date to", "it was", "back to"), let d = date(in: text, now: now) { return .date(d) }

        // Switches.
        if says("sound", "music", "ambience", "voice") || starts("mute", "unmute") {
            if says("off", "mute", "no sound", "no music") { return .sound(false) }
            if says("on", "unmute") { return .sound(true) }
        }
        if says("names", "labels") { if says("hide", "off", "remove", "no") { return .labels(false) }; if says("show", "on", "add") { return .labels(true) } }
        if says("orbits", "orbit lines", "paths") { if says("hide", "off", "remove") { return .orbits(false) }; if starts("show orbits", "show the orbits", "show paths", "show orbit lines", "turn on", "turn orbits on") { return .orbits(true) } }
        if says("true size", "true sizes", "real size", "real sizes", "actual size", "actual sizes", "to scale") { return .trueSizes(!says("off", "hide", "enlarge")) }
        

        let mentions = index.mentions(in: words)
        if says("quiz", "test me", "ask me a question", "ask me questions") { return .quiz(mentions.first.flatMap { pick($0.ids, for: clean) }) }
        // "The moon" alone is Earth's; "Saturn's moons" is about Saturn.
        var named = mentions.compactMap { pick($0.ids, for: clean) }
        if says("moons", "how many moons", "biggest moon", "largest moon") { let rest = named.filter { $0 != "moon" }; named = rest }
        // "Jupiter's moon Io" names one moon, not three things.
        if says("moon"), !says("compare", "than", "or", "versus", "vs"), named.contains(where: { $0 != "moon" && store.object($0)?.kind == .moon }) { named.removeAll { $0 == "moon" } }
        if says("the sun", "around the sun", "from the sun", "from sun", "to the sun"), named.count > 1 { named = named.filter { $0 != "sun" } + ["sun"] }
        // "Jupiter's moon Io" is about Io; "the Great Red Spot on Jupiter" is about the spot.
        if named.count == 2, let inner = named.first(where: { n in named.contains { $0 != n && isInside(n, $0) } }), !says("compare", "between", "than", "or", "versus", "vs", "how far") { named = [inner] }
        let objectWords = Set(mentions.filter { $0.ids.contains { store.object($0) != nil } }.flatMap { words[$0.range] }.filter { !["planet", "star", "galaxy", "nebula"].contains($0) }.map(SearchIndex.stem))
        let pointing = says("this", "that", "it", "its", "there", "here", "them", "the other one", "these")
        let focus = context.focus

        // Modes.
        let toRoom = says("in my room", "in the room", "augmented reality", "in ar", "ar mode", "ar view", "view in ar", "use ar", "on my table", "in front of me", "in my house", "in ar mode") || isJust("ar", "a r", "start ar", "open ar")
        if toRoom || (starts("put", "place") && says("on the table", "here", "in my room", "on the floor")) { return .place(named.first { store.object($0) != nil }) }
        if isJust("2d", "two d", "2 d", "to d", "too d", "flat", "flat map", "two dimensions", "show 2d", "switch to 2d", "go to 2d", "2d mode", "2d view", "go 2d", "in 2d", "show it in 2d", "flat view") { return .mode(.flat) }
        if isJust("3d", "three d", "3 d", "three dimensions", "show 3d", "switch to 3d", "go to 3d", "3d mode", "3d view", "go 3d", "in 3d", "show it in 3d", "free d") { return .mode(.space) }

        if says("landing sites", "craters on", "places on", "what can i see on", "show places", "show pins"), let on = named.first(where: { !(store.object($0)?.features ?? []).isEmpty }) ?? focus { return .places(on: on) }

        // Comparing.
        if says("compare", "versus", "vs", "difference between", "compared to", "compared with", "next to") {
            let named = named.filter { store.object($0) != nil }
            if named.count >= 2 { return .compare(named[0], named[1]) }
            if named.isEmpty, !mentions.isEmpty { return .question(text) }
            if let one = named.first, let f = focus, f != one { return .compare(f, one) }
            if named.count == 1, named[0] != "earth" { return .compare(named[0], "earth") }
            if named.isEmpty, context.recent.count >= 2 { return .compare(context.recent[0], context.recent[1]) }
        }
        if says("which is", "which one is", "which ones", "whichs", "which of them", "which world is") || (named.count >= 2 && says("or")), let (a, more) = comparative(clean) {
            var among = named
            if among.count < 2 { among += context.recent.filter { !among.contains($0) } }
            if among.count < 2, let f = focus, !among.contains(f) { among.append(f) }
            if among.count >= 2 { return .which(a, more: more, among: Array(among.prefix(named.count >= 2 ? named.count : 2))) }
        }
        // "Is it bigger than Earth?"
        if says("than"), let (a, more) = comparative(clean) {
            var among = named
            if among.count == 1, let f = focus, f != among[0] { among.insert(f, at: 0) }
            if among.count >= 2 { return .which(a, more: more, among: Array(among.prefix(2))) }
        }
        let isCommand = starts("show", "find", "open", "go", "take", "fly", "put", "compare", "visit", "bring", "zoom")
        if !isCommand, !(named.isEmpty && pointing && attribute(clean) != nil), let r = ready(for: clean, names: objectWords) { return .ready(r) }
        // "What are Saturn's rings made of?" is about the rings, not the planet.
        if says("rings"), says("made of", "made from", "made out of") { return .question(text) }
        if let s = superlative(clean) { return s }
        if starts("how many"), let kind = kind(in: clean), named.isEmpty, !pointing || kind == .planet { return .count(kind) }

        // Distance between two places.
        if says("how far", "distance", "how long does it take to get", "how close"), named.count >= 2 { return .between(named[0], named[1]) }
        if says("how far", "distance"), let one = named.first, pointing || says("from here"), let f = focus, f != one, says("from " + (index.record(one)?.title.lowercased() ?? "")) || says("to") { return .between(f, one) }

        // Lens.
        if says("look inside", "see inside", "show inside", "show the inside", "cut it open", "open it up", "whats inside", "what is inside", "cross section", "what are the layers", "interior", "the layers of", "layers of") {
            return .lens(.interior, on: named.first { store.object($0) != nil } ?? focus)
        }
        if says("heat map", "temperature map", "thermal", "show temperature", "show the temperature", "show heat") { return .lens(.temperature, on: named.first ?? focus) }
        if says("close the lens", "lens off", "turn off the lens", "outside again", "surface again", "close it up") { return .lens(nil, on: focus) }

        // Journeys.
        if says("tour", "journey", "lesson", "teach me", "guide me", "guided"), !starts("what", "how", "why") {
            return .journey(journey(clean, about: named.first))
        }

        // Scale.
        if isJust("zoom out", "go further out", "further out", "pull back", "zoom way out", "step back") { return .zoom(-1) }
        if isJust("zoom in", "closer", "go closer", "get closer", "zoom closer") { return .zoom(1) }
        let moving = starts("show me", "show", "go to", "take me to", "zoom out to", "zoom in to", "zoom to", "fly to", "back to", "see", "view") || words.count <= 3
        if says("center of the galaxy", "centre of the galaxy", "middle of the galaxy", "center of the milky way", "centre of the milky way", "middle of the milky way", "center of our galaxy", "centre of our galaxy"), moving || starts("whats at", "what is at") {
            return moving ? .goTo("sagittarius-a-star") : .identify("sagittarius-a-star")
        }
        if moving {
            if says("inner planets", "inner solar system") { return .scale(.inner) }
            if says("solar system", "all the planets", "whole system") { return .scale(.solarSystem) }
            if says("nearby stars", "nearest stars", "the stars", "neighbouring stars", "neighboring stars") { return .scale(.stars) }
            if says("milky way", "our galaxy", "the galaxy") { return .scale(.galaxy) }
            if says("universe", "everything", "cosmos") { return .scale(.universe) }
        }

        // Someone said two things that sound alike.
        if let vague = mentions.first(where: { $0.score < 0.8 }), named.count == 1, let a = pick(vague.ids, for: clean) {
            let options = [a] + index.search(words[vague.range].joined(separator: " "), limit: 6).filter { $0.score >= 5 }.map(\.record.id).filter { $0 != a && store.object($0) != nil }
            if options.count > 1 { return .choose(Array(options.prefix(3)), text) }
        }

        let subject = named.first ?? (pointing || context.lastAttribute != nil || words.count <= 6 ? focus : nil)

        // "And Mars?", "what about Mars?"
        if let n = named.first, starts("and", "what about", "how about", "same for", "and what about", "and how about"), let a = context.lastAttribute, attribute(clean) == nil { return .attribute(a, of: n) }

        if let a = attribute(clean) {
            // "How far away is Mars" beats a general article, but "why is the sky blue" is a topic.
            if let first = named.first(where: { store.object($0) != nil }) { return .attribute(a, of: first) }
            if named.isEmpty, let s = subject, pointing || isShort(words), store.object(s) != nil || (a == .size && isFeature(s)) { return .attribute(a, of: s) }
        }

        if says("take me there", "go there", "fly there", "show me it", "show it to me", "show me that", "open it", "open this", "go to it") , let f = focus { return .goTo(f) }
        if starts("go to", "take me to", "fly to", "show me", "show", "open", "visit", "find", "where is", "wheres", "travel to", "go", "lets go to", "lets see", "bring me to", "see", "look at", "point to", "zoom in on", "zoom into", "zoom to"), let n = named.first { return .goTo(n) }

        if says("what is this", "whats this", "what is that", "whats that", "what am i looking at", "what am i pointing at", "which one is this", "who is this", "tell me about this", "tell me about it", "tell me about that", "about this", "what is it", "whats it", "what is this one", "name this", "identify this") || (pointing && starts("what is", "whats", "what are") && named.isEmpty && words.count <= 6) {
            return focus.map(Intent.identify) ?? .question(text)
        }

        if says("who is", "who was", "whos"), let n = named.first, case .person? = index.record(n) { return .identify(n) }
        if let n = named.first {
            let covered = mentions.reduce(0) { $0 + $1.range.count }
            let rest = words.filter { !TextTools.common.contains($0) }.count - covered
            // Only a name, or "tell me about" a name.
            if rest <= 0, words.count - covered <= 5, !starts("why", "how", "when", "who", "did", "does", "will", "can") { return .identify(n) }
        }
        return .question(text)
    }

    // MARK: Pieces

    private func isInside(_ a: String, _ b: String) -> Bool { a.hasPrefix(b + ".") || store.object(a)?.parent == b && b != "sun" }

    private func has(_ text: String, _ phrase: String) -> Bool { (" " + text + " ").contains(" " + phrase + " ") }
    private func isFeature(_ id: String) -> Bool { if case .feature? = index.record(id) { true } else { false } }
    private func isShort(_ words: [String]) -> Bool { words.count <= 8 }

    /// One name can belong to several things: Titan the moon, Mercury the planet, Atlas the moon or the star.
    private func pick(_ ids: [String], for text: String) -> String? {
        guard ids.count > 1 else { return ids.first }
        func rank(_ id: String) -> Int {
            guard let r = index.record(id) else { return 99 }
            if case .feature = r { return has(text, "crater") || has(text, "sea") || has(text, "mount") ? 0 : 7 }
            if case .person = r { return text.hasPrefix("who") ? 0 : 8 }
            if case .term = r { return 10 }
            if case .topic = r { return has(text, "what") || has(text, "why") || has(text, "how") ? 2 : 6 }
            if case .mission = r { return has(text, "mission") || has(text, "spacecraft") || has(text, "launch") ? 0 : 7 }
            if case .constellation = r { return has(text, "constellation") ? 0 : 9 }
            guard case .object(let o) = r else { return 8 }
            switch o.kind {
            case .planet: return 1
            case .star: return id == "sun" ? 1 : 4
            case .dwarfPlanet: return 3
            case .moon: return has(text, "moon") ? 0 : 3
            case .galaxy: return has(text, "galaxy") ? 0 : 4
            default: return 5
            }
        }
        return ids.min { rank($0) < rank($1) }
    }

    func attribute(_ t: String) -> Attribute? {
        func s(_ p: String...) -> Bool { p.contains { has(t, $0) } }
        if s("how many moons", "moons does", "have moons", "has moons", "have a moon", "any moons", "number of moons", "its moons", "moons") { return .moons }
        if s("ring", "rings") { return .rings }
        if s("how old", "age", "when was it formed", "how long ago did it form", "when did it form", "how was it formed") { return .age }
        if s("who discovered", "who found", "discovered", "when was it found", "discovery", "discoverer") { return .discovery }
        if s("how long is a day", "length of a day", "day length", "how long are days", "long is a day", "how long does it take to spin", "how fast does it spin", "spin", "how long is the day", "rotate", "rotation", "how long is one day") { return .dayLength }
        if s("take to go around", "to go around", "how long is a year", "length of a year", "long is a year", "year on", "how long is one year", "how long does it take to orbit", "go around the sun", "go round the sun", "orbit the sun", "how long to orbit", "around the sun", "orbital period", "how long is its year") { return .yearLength }
        if s("gravity", "how much would i weigh", "what would i weigh", "weigh there", "would i weigh", "how high could i jump", "do i weigh") { return .gravity }
        if s("could i live", "can i live", "could we live", "can we live", "could you live", "live there", "live on", "alive", "is there life", "life on", "aliens", "stand on", "could i stand", "survive", "habitable", "walk on") { return .life }
        if s("how hot", "how cold", "temperature", "how warm", "is it hot", "is it cold", "hot is", "cold is", "degrees") { return .temperature }
        if s("how big", "how large", "how wide", "how small", "size", "diameter", "radius", "how tall", "big is", "circumference") { return .size }
        if s("how heavy", "mass", "how much does it weigh", "weigh", "heavy is") { return .mass }
        if s("density", "how dense", "would it float", "float in water") { return .density }
        if s("how far", "distance", "how close", "how near", "far away", "far is", "how long would it take to get", "how long does it take to get", "how long to get", "light take") { return .distance }
        if s("escape velocity", "how fast to leave", "how fast would i need to go to leave") { return .escape }
        if has(t, "how fast") && s("spin") { return .dayLength }
        if s("how fast", "speed", "how quickly", "velocity") { return .speed }
        if s("tilt", "tilted", "seasons", "on its side", "axis") { return .tilt }
        if s("made of", "made from", "made out of", "atmosphere", "air", "breathe", "composition", "what gas", "gases", "consist") { return .composition }
        if s("inside", "core", "layers", "mantle") { return .inside }
        if s("why is it so bright", "how bright", "brightness", "magnitude", "bright is") { return .brightness }
        if s("what color", "what colour", "why is it red", "why is it blue", "why is it orange", "why is it yellow", "why is it white", "why is it green", "why is it that color", "color", "colour") || (has(t, "why") && s("red", "blue", "orange", "yellow", "white", "green", "brown", "grey", "gray")) { return .color }
        if s("been there", "visited", "missions", "spacecraft", "has anyone been", "sent to", "landed on", "who went", "probes", "rovers") { return .missions }
        if s("what does it orbit", "does it orbit", "what does it go around") { return .orbits }
        return nil
    }

    private func comparative(_ t: String) -> (Attribute, Bool)? {
        let table: [(String, Attribute, Bool)] = [
            ("bigger", .size, true), ("larger", .size, true), ("smaller", .size, false), ("wider", .size, true), ("heavier", .mass, true), ("lighter", .mass, false), ("more massive", .mass, true),
            ("hotter", .temperature, true), ("warmer", .temperature, true), ("colder", .temperature, false), ("cooler", .temperature, false),
            ("further", .distance, true), ("farther", .distance, true), ("closer", .distance, false), ("nearer", .distance, false),
            ("older", .age, true), ("younger", .age, false), ("denser", .density, true), ("faster", .speed, true), ("slower", .speed, false),
            ("more moons", .moons, true), ("fewer moons", .moons, false), ("stronger gravity", .gravity, true), ("more gravity", .gravity, true), ("weaker gravity", .gravity, false), ("less gravity", .gravity, false),
            ("longer day", .dayLength, true), ("shorter day", .dayLength, false), ("longer year", .yearLength, true), ("shorter year", .yearLength, false), ("brighter", .brightness, true)]
        return table.first { has(t, $0.0) }.map { ($0.1, $0.2) }
    }

    private func superlative(_ t: String) -> Intent? {
        let table: [(String, Attribute, Bool)] = [
            ("biggest", .size, true), ("largest", .size, true), ("smallest", .size, false), ("tiniest", .size, false), ("heaviest", .mass, true), ("most massive", .mass, true), ("lightest", .mass, false),
            ("hottest", .temperature, true), ("warmest", .temperature, true), ("coldest", .temperature, false), ("furthest", .distance, true), ("farthest", .distance, true), ("most distant", .distance, true),
            ("closest", .distance, false), ("nearest", .distance, false), ("most moons", .moons, true), ("fastest", .speed, true), ("slowest", .speed, false), ("densest", .density, true),
            ("least dense", .density, false), ("longest day", .dayLength, true), ("shortest day", .dayLength, false), ("longest year", .yearLength, true), ("shortest year", .yearLength, false),
            ("strongest gravity", .gravity, true), ("most gravity", .gravity, true), ("weakest gravity", .gravity, false), ("oldest", .age, true), ("youngest", .age, false), ("brightest", .brightness, true)]
        guard let hit = table.first(where: { has(t, $0.0) }), let k = kind(in: t) else { return nil }
        return .superlative(hit.1, most: hit.2, kind: k)
    }

    private func kind(in t: String) -> ObjectKind? {
        let table: [(String, ObjectKind)] = [("dwarf planet", .dwarfPlanet), ("exoplanet", .exoplanet), ("planet of another star", .exoplanet), ("planet", .planet), ("moon", .moon), ("asteroid", .asteroid), ("comet", .comet),
                                             ("black hole", .blackHole), ("neutron star", .neutronStar), ("white dwarf", .whiteDwarf), ("star", .star), ("galaxy", .galaxy), ("galaxies", .galaxy), ("nebula", .nebula), ("constellation", .unknown)]
        return table.first { has(t, $0.0) || has(t, $0.0 + "s") || has(t, $0.0 + "e") }?.1
    }

    private func journey(_ t: String, about id: String?) -> String? {
        let asked = Set(TextTools.words(t)).subtracting(TextTools.common).subtracting(["tour", "journey", "lesson", "teach", "guide", "guided", "begin"])
        guard !asked.isEmpty else { return nil }
        func score(_ l: Lesson) -> Int { (id != nil && l.steps.contains { $0.ref == id } ? 2 : 0) + asked.intersection(TextTools.words(l.title + " " + (l.goal ?? "") + " " + l.id)).count }
        return store.lessons.max { score($0) < score($1) }.flatMap { score($0) > 0 ? $0.id : nil }
    }

    /// A date someone said, only when a day, month or year is really in the sentence.
    private func date(in text: String, now: Date) -> Date? {
        let lower = text.lowercased()
        if let y = lower.firstMatch(of: /\b(1[6-9]\d\d|2[0-3]\d\d)\b/), !lower.contains(/january|february|march|april|\bmay\b|june|july|august|september|october|november|december/) {
            return Calendar(identifier: .gregorian).date(from: DateComponents(year: Int(y.1), month: 1, day: 1, hour: 12))
        }
        guard lower.contains(/january|february|\bmarch\b|april|\bmay \d|\d(st|nd|rd|th)? may|june|july|august|september|october|november|december|tomorrow|yesterday|next (week|month|year)|last (week|month|year)|\d+\/\d+/) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        for (phrase, unit, n) in [("next week", Calendar.Component.day, 7), ("last week", .day, -7), ("next month", .month, 1), ("last month", .month, -1), ("next year", .year, 1), ("last year", .year, -1), ("tomorrow", .day, 1), ("yesterday", .day, -1)] where lower.contains(phrase) {
            return calendar.date(byAdding: unit, value: n, to: now)
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        return detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date
    }
}
