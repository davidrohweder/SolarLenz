import FoundationModels
import Observation
import SwiftUI

/// The conversation: what is being asked about, what was heard, and what to say back.
@Observable
final class Talk {
    enum State: Equatable { case ready, listening, thinking, answering, followUp, choosing([String]), notUnderstood, tooQuiet, noWords, refused, typing, help }

    let explorer: Explorer
    private(set) var state: State = .ready
    /// Words as they are heard.
    private(set) var heard = ""
    private(set) var question = ""
    private(set) var answer: Answer?
    /// What was done, such as "Going to Saturn".
    private(set) var action: String?
    private(set) var context = TalkContext()
    private(set) var level: Float = 0
    private(set) var isPreparing = false
    /// AR sets this to whatever is under the aiming ring.
    @ObservationIgnored var aim: (() -> String?)?
    /// Moves a journey along, when one is open.
    @ObservationIgnored var journeyControl: ((Intent) -> Bool)?

    @ObservationIgnored private let listener = Listener()
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var reply: Task<Void, Never>?
    @ObservationIgnored private var isHolding = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var toldUpTo = ""
    private let understanding: Understanding
    private var engine: AnswerEngine { AnswerEngine(store: explorer.store, index: explorer.index, miles: explorer.prefs.miles) }

    init(_ explorer: Explorer) {
        self.explorer = explorer
        understanding = Understanding(store: explorer.store, index: explorer.index)
    }

    var isOpen: Bool { state != .ready }
    var target: Record? { (context.focus ?? explorer.selection).flatMap { explorer.index.record($0) } }

    /// Questions that work for what is on screen.
    var suggestions: [String] {
        guard let r = target else { return ["What can I say?", "Show me Saturn", "Go to the Milky Way"] }
        let name = r.title
        guard case .object(let o) = r else { return ["Tell me more", "Show me Saturn", "What can I say?"] }
        var list: [String] = []
        if o.spokenFact("size", miles: false) != nil || o.radiusKm != nil { list.append("How big is \(name)?") }
        if o.layers?.isEmpty == false { list.append("What's inside \(name)?") }
        if (o.physical?.knownMoons ?? 0) > 0 { list.append("How many moons does \(name) have?") }
        if o.sky != nil || o.parent == "sun" { list.append("How far is \(name)?") }
        if o.physical?.temperatureC != nil { list.append("How hot is \(name)?") }
        if o.id != "earth" { list.append("Compare \(name) with Earth") }
        return Array((list + ["Tell me about \(name)"]).prefix(3))
    }

    // MARK: Starting and stopping

    func ask() {
        switch state {
        case .listening: finishListening()
        case .followUp where !heard.isEmpty: finishListening()
        case .answering: Speaker.shared.stop(); listen(target: nil)
        default: listen(target: nil)
        }
    }

    func beginHold(target: String) {
        isHolding = true
        listen(target: target)
    }
    func endHold() {
        guard isHolding else { return }
        isHolding = false
        // A very quick lift still deserves an answer: say what it is.
        if heard.isEmpty { let id = context.target; Task { try? await Task.sleep(for: .milliseconds(450)); if self.state == .listening, self.heard.isEmpty { self.session?.cancel(); self.listener.cancel(); if let id { self.respond(to: "What is this?", intent: .identify(id)) } } else { self.finishListening() } } } else { finishListening() }
    }

    /// Touching something in the room says what it is, in words on screen and aloud.
    func point(at id: String) {
        cameFromKeys = true
        context.target = id
        respond(to: "What is this?", intent: .identify(id))
    }

    func close() {
        session?.cancel()
        reply?.cancel()
        listener.cancel()
        Speaker.shared.stop()
        isHolding = false
        (state, heard, action) = (.ready, "", nil)
    }
    func type() { session?.cancel(); listener.cancel(); Speaker.shared.stop(); state = .typing }

    private func listen(target: String?, isFollowUp: Bool = false) {
        session?.cancel()
        reply?.cancel()
        Speaker.shared.stop()
        cameFromKeys = false
        // Fixed now, so that a drifting phone can't change the question.
        context.target = target ?? aim?() ?? pageTarget ?? (isFollowUp ? context.recent.first : explorer.selection)
        heard = ""
        if !isFollowUp { action = nil }
        state = isFollowUp ? .followUp : .listening
        if !isFollowUp { SoundStage.shared.play(.listen) }
        session = Task { await run(isFollowUp: isFollowUp) }
    }

    /// The object whose page or Lens is open.
    private var pageTarget: String? {
        if case .lens(let id)? = explorer.cover { return id }
        guard explorer.cover == nil else { return nil }
        return switch explorer.paths[explorer.tab]?.last { case .world(let id)?, .topic(let id)?, .mission(let id)?, .person(let id)?: id; default: nil }
    }

    /// Names worth expecting: what is on screen first, then the best known.
    private var vocabulary: [String] {
        let store = explorer.store
        var names: [String] = []
        if let id = context.focus {
            let near: [String] = [id] + store.children(of: id).prefix(12).map(\.id)
            for o in near.compactMap({ store.object($0) }) {
                names.append(o.name)
                names += (o.features ?? []).prefix(10).map(\.name)
            }
        }
        for o in store.objects {
            let isBigMoon = o.kind == .moon && (o.radiusKm ?? 0) > 400
            if o.kind == .planet || o.kind == .dwarfPlanet || isBigMoon { names.append(o.name) }
        }
        return names + ["SolarLenz", "Betelgeuse", "Andromeda", "Proxima Centauri", "TRAPPIST", "Pleiades", "Kuiper belt", "Oort cloud", "exoplanet", "nebula"]
    }

    private func run(isFollowUp: Bool) async {
        isPreparing = !isFollowUp
        let words: AsyncThrowingStream<Listener.Heard, Error>
        do { words = try await listener.start(vocabulary: vocabulary) } catch {
            isPreparing = false
            guard !Task.isCancelled else { return }
            if case Listener.Problem.refused = error { state = .refused } else if isFollowUp { state = .answering } else {
                Log.voice.error("Listening failed: \(String(describing: error))")
                state = .noWords
            }
            return
        }
        isPreparing = false
        if Task.isCancelled { listener.cancel(); return }

        let began = ContinuousClock.now
        var changed = began
        // Watches for the pause that ends a question.
        let watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                level = listener.level
                let now = ContinuousClock.now
                if isHolding { continue }
                if !heard.isEmpty, now - changed > .milliseconds(isComplete(heard) ? 900 : 1500) { await listener.finish(); return }
                if heard.isEmpty, now - began > .seconds(isFollowUp ? 8 : 7) { listener.cancel(); return }
            }
        }
        var settled = "", others: [String] = []
        do {
            for try await part in words {
                if Task.isCancelled { break }
                if part.isFinal { settled += part.text; heard = settled; others += part.others } else { heard = settled + part.text }
                heard = heard.trimmingCharacters(in: .whitespaces)
                if state == .followUp, !heard.isEmpty { state = .listening; answer = nil; action = nil }
                changed = .now
            }
        } catch { Log.voice.error("Recognition stopped: \(String(describing: error))") }
        watch.cancel()
        level = 0
        guard !Task.isCancelled else { return }
        let noise = listener.averageLevel
        listener.cancel()
        if heard.isEmpty {
            if isFollowUp { state = .ready; return }
            SoundStage.shared.play(.unsure)
            state = noise > 0.55 ? .tooQuiet : .noWords
            return
        }
        respond(to: best(of: [heard] + others))
    }

    private func finishListening() { Task { await listener.finish() } }

    /// Sentences that sound finished need less waiting.
    private func isComplete(_ s: String) -> Bool {
        switch understanding.parse(s, context: context) { case .question, .nothing, .choose: false; default: !["the", "of", "to", "and", "is", "a", "with", "me"].contains(TextTools.words(s).last ?? "") }
    }
    /// The first version of what was heard that makes sense.
    private func best(of versions: [String]) -> String {
        versions.first { v in switch understanding.parse(v, context: context) { case .nothing, .choose: false; case .question(let q): engine.lookUp(q, about: context.focus, level: explorer.prefs.level) != nil; default: true } } ?? versions[0]
    }

    // MARK: Understanding and answering

    /// Handles a question from the microphone, the keyboard, a suggestion or Siri.
    func respond(to text: String, intent given: Intent? = nil) {
        session?.cancel()
        listener.cancel()
        reply?.cancel()
        Speaker.shared.stop()
        question = text
        heard = text
        answer = nil
        action = nil
        if context.target == nil { context.target = aim?() ?? pageTarget ?? explorer.selection }
        reply = Task { await think(text, given ?? understanding.parse(text, context: context)) }
    }

    private func think(_ text: String, _ intent: Intent) async {
        let level = explorer.prefs.level
        switch intent {
        case .question(let q):
            if let a = engine.lookUp(q, about: context.focus, level: level) { await deliver(a); return }
            state = .thinking
            if let a = await ModelAnswers.answer(q, about: context.focus, engine: engine, level: level) {
                if !Task.isCancelled { await deliver(a) }
                return
            }
            guard !Task.isCancelled else { return }
            await fail(text)
        case .nothing: await fail(text)
        case .choose(let ids, _):
            SoundStage.shared.play(.unsure)
            state = .choosing(ids)
        case .help: state = .help
        case .no, .stop:
            if journeyControl?(.stop) != true, intent == .stop, explorer.rate != 0 { explorer.pause() }
            close()
        default:
            failures = 0
            if let (a, what) = perform(intent, level: level) {
                action = what
                if let a { await deliver(a) } else { await done() }
            } else { await deliver(missing(intent)) }
        }
    }

    private func missing(_ intent: Intent) -> Answer {
        var a = engine.unknown
        if case .attribute(_, let id) = intent, let o = explorer.store.object(id) {
            a = Answer(text: "I don't have a reliable figure for that. Here's what I do know. \(o.spoken(miles: explorer.prefs.miles))", about: [id], sources: o.sources ?? [])
        }
        return a
    }

    /// Does what was asked. Returns what to say and a short note of what was done, or nil when it can't be answered.
    func perform(_ intent: Intent, level: ReadingLevel) -> (Answer?, String?)? {
        let x = explorer, e = engine
        func name(_ id: String) -> String { x.index.record(id)?.title ?? id }
        func inSentence(_ id: String) -> String { x.store.object(id)?.nameInSentence ?? name(id) }
        switch intent {
        case .goTo(let id):
            guard let r = x.index.record(id) else { return nil }
            switch r {
            case .object(let o):
                x.undoable { x.fly(to: id) }
                return (Answer(text: o.tagline.hasSuffix(".") ? o.tagline : o.tagline + ".", about: [id], sources: o.sources ?? []), "Going to \(o.nameInSentence)")
            case .feature(let f, let on):
                x.undoable { x.showPlace(f.id, on: on.id) }
                return (e.identify(id, level: level), "Showing \(f.name) on \(on.nameInSentence)")
            case .topic, .mission, .person:
                x.undoable { x.open(id) }
                return (e.identify(id, level: level), "Opening \(r.title)")
            case .constellation:
                return (e.identify(id, level: level), nil)
            default: return (e.identify(id, level: level), nil)
            }
        case .identify(let id): return (e.identify(id, level: level), nil)
        case .ready(let r): return (e.ready(r), nil)
        case .attribute(let a, let id):
            context.lastAttribute = a
            if a == .inside, x.store.object(id)?.layers?.isEmpty == false { return perform(.lens(.interior, on: id), level: level) }
            guard let found = e.attribute(a, of: id, level: level, now: x.date) ?? e.lookUp(question, about: id, level: level) else { return nil }
            return (found, nil)
        case .between(let a, let b): return e.between(a, b, now: x.date).map { ($0, nil) }
        case .compare(let a, let b):
            guard x.store.object(a) != nil, x.store.object(b) != nil else { return nil }
            x.undoable { x.cover = nil; x.paths[x.tab, default: []].append(.compare(a, b)) }
            return (e.compare(a, b), "\(Say.sentence(inSentence(a))) beside \(inSentence(b))")
        case .which(let a, let more, let among):
            context.lastAttribute = a
            return e.which(a, more: more, among: among).map { ($0, nil) }
        case .superlative(let a, let most, let kind): return e.superlative(a, most: most, kind: kind).map { ($0, nil) }
        case .count(let kind): return e.count(kind).map { ($0, nil) }
        case .mode(let m):
            x.undoable { x.show(m) }
            return (nil, m == .room ? "Opening AR" : "Switched to \(m.rawValue)")
        case .place(let id):
            let id = id ?? context.focus.flatMap { x.store.object($0)?.id } ?? x.selection
            x.undoable { x.select(id); x.cover = .room(.oneWorld) }
            return (nil, "Putting \(inSentence(id)) in your room")
        case .places(let id):
            x.undoable { x.showPlace(nil, on: id) }
            let places = x.store.object(id)?.features ?? []
            return (Answer(text: "Here are \(places.count) places on \(inSentence(id)). Touch one to hear about it.", about: [id]), "Showing places on \(inSentence(id))")
        case .scale(let s):
            x.undoable { x.show(.space); x.setScale(s) }
            return (Answer(text: s.title + ". " + s.width + "."), "Showing \(s == .universe ? "the universe" : s == .galaxy ? "the Milky Way" : s.title.lowercased())")
        case .zoom(let n):
            x.zoom(n)
            return (nil, n > 0 ? "Zooming in" : "Zooming out")
        case .lens(let layer, let id):
            guard let layer else { x.undoable { x.roomLens = nil; if case .lens? = x.cover { x.cover = nil } }; return (nil, "Lens closed") }
            guard let id = id ?? Optional(x.selection), let o = x.store.object(id) else { return nil }
            guard layer == .interior ? o.layers?.isEmpty == false : o.physical?.temperatureC != nil || o.physical?.temperatureK != nil else { return nil }
            x.undoable { x.select(id); x.lensLayer = layer; if case .room? = x.cover { x.cover = .room(.oneWorld); x.roomLens = layer } else { x.cover = .lens(id) } }
            return (e.attribute(layer == .interior ? .inside : .temperature, of: id, level: level), layer == .interior ? "Looking inside \(o.nameInSentence)" : "Showing temperature")
        case .date(let d):
            x.undoable { x.setDate(d); if x.cover == nil { x.show(x.mode) } }
            return (nil, "The planets on \(d.formatted(date: .long, time: .omitted))")
        case .timeNow: x.undoable { x.goLive() }; return (nil, "Back to today")
        case .faster: x.undoable { x.changeSpeed(1) }; return (nil, "Faster: " + x.speedText)
        case .slower: x.undoable { x.changeSpeed(-1) }; return (nil, "Slower: " + x.speedText)
        case .pause: x.undoable { x.pause() }; return (nil, "Paused")
        case .play: x.undoable { x.play() }; return (nil, "Playing: " + x.speedText)
        case .journey(let id):
            guard let l = x.store.lessons.first(where: { $0.id == id }) ?? x.store.lessons.first else { return nil }
            x.undoable { x.cover = .journey(l.id) }
            return (nil, "Starting \(l.title)")
        case .quiz(let id):
            x.undoable { x.cover = .quiz(id ?? "") }
            return (nil, "Quiz time")
        case .next, .back:
            if journeyControl?(intent) == true { return (nil, nil) }
            if intent == .back {
                x.undoable { if x.cover != nil { x.cover = nil } else if !(x.paths[x.tab] ?? []).isEmpty { x.paths[x.tab]!.removeLast() } }
                return (nil, "Went back")
            }
            let order = x.store.planets.map(\.id), i = order.firstIndex(of: x.selection) ?? -1
            return perform(.goTo(order[(i + 1) % order.count]), level: level)
        case .again: return (answerBefore ?? e.identify(context.focus ?? x.selection, level: level), nil)
        case .simpler:
            let levels = ReadingLevel.allCases, now = levels.firstIndex(of: level)!, next = levels[max(now - 1, 0)]
            x.undoable { x.prefs.level = next }
            return (context.focus.map { e.identify($0, level: next) }, next == level ? "Already the simplest" : "Simpler words")
        case .more:
            guard let id = context.focus else { return nil }
            let a = e.more(id, level: level, after: toldUpTo)
            return (a, nil)
        case .undo: return x.undo() ? (nil, "Undone") : (Answer(text: "There's nothing to undo."), nil)
        case .labels(let on): x.undoable { x.prefs.showsLabels = on }; return (nil, on ? "Names on" : "Names off")
        case .orbits(let on): x.undoable { x.prefs.showsOrbits = on }; return (nil, on ? "Orbits on" : "Orbits off")
        case .trueSizes(let on): x.undoable { x.prefs.trueSizes = on }; return (nil, on ? "True sizes" : "Sizes enlarged")
        case .sound(let on):
            x.prefs.speaksAnswers = on
            x.prefs.ambienceVolume = on ? 0.5 : 0
            SoundStage.shared.volumeChanged()
            return (nil, on ? "Sound on" : "Sound off")
        case .yes: return perform(.more, level: level)
        case .no, .stop, .help, .question, .choose, .nothing: return nil
        }
    }

    private var answerBefore: Answer?

    private func deliver(_ a: Answer) async {
        guard !Task.isCancelled else { return }
        answer = a
        answerBefore = a
        if a.known { failures = 0 }
        context.remember(a.about)
        context.target = nil
        context.lastQuestion = question
        toldUpTo += a.text
        if toldUpTo.count > 6000 { toldUpTo = String(toldUpTo.suffix(3000)) }
        // Light up what the answer is about.
        if let main = a.about.first(where: { explorer.store.object($0) != nil }), explorer.cover == nil, explorer.paths[explorer.tab, default: []].isEmpty, case .explore = explorer.tab,
           Explorer.scale(for: explorer.store.object(main)!, store: explorer.store, current: explorer.scale) == explorer.scale { explorer.select(main) }
        state = .answering
        SoundStage.shared.play(.understood)
        UIAccessibility.post(notification: .announcement, argument: a.text)
        if explorer.prefs.speaksAnswers, !UIAccessibility.isVoiceOverRunning {
            let finished = await Speaker.shared.say(a.text)
            guard finished, !Task.isCancelled else { return }
            await listenAgain()
        }
    }

    /// An action with nothing to say: show what was done, then step aside.
    private func done() async {
        guard !Task.isCancelled else { return }
        context.target = nil
        guard action != nil else { close(); return }
        state = .answering
        SoundStage.shared.play(.understood)
        try? await Task.sleep(for: .seconds(2.2))
        if !Task.isCancelled, answer == nil { close() }
    }

    private func listenAgain() async {
        guard explorer.prefs.followUp, !Listener.isRefused, state == .answering, wasSpoken else { return }
        SoundStage.shared.play(.tick)
        listen(target: context.recent.first, isFollowUp: true)
    }
    /// Only a conversation that began by voice carries on by voice.
    @ObservationIgnored private var wasSpoken: Bool { !cameFromKeys }
    @ObservationIgnored private var cameFromKeys = false
    func respondFromKeys(_ text: String) { cameFromKeys = true; respond(to: text) }
    func choose(_ id: String) {
        let intent = understanding.parse(question.isEmpty ? "tell me about this" : question, context: context)
        if case .choose = intent { respond(to: question, intent: TextTools.normalize(question).contains("how") ? .identify(id) : .goTo(id)) } else { respond(to: question, intent: .identify(id)) }
    }

    private func fail(_ text: String) async {
        failures += 1
        SoundStage.shared.play(.unsure)
        // After two misses, stop asking people to repeat themselves.
        if failures >= 2 { state = .help } else { state = .notUnderstood }
    }

}

extension Explorer {
    var speedText: String {
        switch rate {
        case 0: "paused"
        case ..<0.9: "one hour a second"
        case ..<1.5: "one day a second"
        case ..<8: "one week a second"
        case ..<31: "one month a second"
        case ..<130: "four months a second"
        default: "one year a second"
        }
    }
}

/// Free questions on phones with Apple's on-device model. The model may only choose among the app's records and rephrase them.
enum ModelAnswers {
    @Generable struct Grounded {
        @Guide(description: "The id of the record that answers the question, exactly as given, or none if no record answers it") var record: String
        @Guide(description: "One to three short sentences that answer the question using only that record") var answer: String
    }

    static func answer(_ question: String, about focus: String?, engine: AnswerEngine, level: ReadingLevel) async -> Answer? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        var records = engine.index.passages(question, limit: 4).map(\.record)
        if let f = focus.flatMap({ engine.index.record($0) }), !records.contains(f) { records.insert(f, at: 0) }
        guard !records.isEmpty else { return nil }
        let facts = records.map { r in
            var text = "[\(r.id)] \(r.title). \(r.body)"
            if case .object(let o) = r { text += " " + (o.spokenFacts ?? [:]).values.joined(separator: " ") }
            return String(text.prefix(1500))
        }.joined(separator: "\n\n")
        let reader = switch level { case .explorer: "a curious eight-year-old, in very plain words"; case .student: "a teenager, in plain words"; case .expert: "an adult who likes detail" }
        let session = LanguageModelSession(instructions: """
        You answer questions about space for \(reader). Use only the records given. \
        If they don't contain the answer, set record to none. Never add a fact or a number that isn't in the record.
        """)
        do {
            let r = try await session.respond(to: "Records:\n\(facts)\n\nQuestion: \(question)", generating: Grounded.self, options: GenerationOptions(temperature: 0.1)).content
            guard let used = records.first(where: { $0.id == r.record.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }), numbers(in: r.answer).isSubset(of: numbers(in: facts)) else { return nil }
            return Answer(text: r.answer, about: [used.id], sources: used.sourceIDs)
        } catch {
            Log.voice.error("On-device model: \(String(describing: error))")
            return nil
        }
    }

    /// A number that isn't in the records means that the model made something up.
    static func numbers(in s: String) -> Set<String> {
        Set(s.matches(of: /\d+(?:[.,]\d+)*/).map { String($0.output).replacingOccurrences(of: ",", with: "") })
    }
}
