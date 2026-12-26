import Foundation

/// A record of any type, for search results and links.
nonisolated enum Record: Hashable, Identifiable, Sendable {
    case object(SpaceObject), feature(SpaceObject.Feature, on: SpaceObject), topic(Topic), mission(Mission), person(Person), term(GlossaryTerm), constellation(Constellation), event(TimelineEntry)

    var id: String {
        switch self {
        case .object(let x): x.id
        case .feature(let x, _): x.id
        case .topic(let x): x.id
        case .mission(let x): x.id
        case .person(let x): x.id
        case .term(let x): "term-" + x.id
        case .constellation(let x): "constellation-" + x.id
        case .event(let x): "event-" + x.id
        }
    }
    var title: String {
        switch self {
        case .object(let x): x.name
        case .feature(let x, _): x.name
        case .topic(let x): x.title
        case .mission(let x): x.name
        case .person(let x): x.name
        case .term(let x): x.term
        case .constellation(let x): x.name
        case .event(let x): x.title
        }
    }
    var kindLabel: String {
        switch self {
        case .object(let x): x.kind.label
        case .feature(let x, let on): "\(Say.sentence(x.type ?? "place")) on \(on.nameInSentence)"
        case .topic: "Topic"
        case .mission: "Mission"
        case .person: "Person"
        case .term: "Word"
        case .constellation: "Constellation"
        case .event(let x): x.year.map(String.init) ?? "History"
        }
    }
    /// One line for lists.
    var line: String {
        switch self {
        case .object(let x): x.tagline
        case .feature(let x, _): x.note ?? ""
        case .topic(let x): x.spoken ?? x.text.student
        case .mission(let x): x.highlight ?? x.summary ?? ""
        case .person(let x): x.summary ?? x.field ?? ""
        case .term(let x): x.definition
        case .constellation(let x): x.meaning ?? ""
        case .event(let x): x.text ?? ""
        }
    }
    /// What to say out loud.
    var spoken: String {
        switch self {
        case .object(let x): x.spoken
        case .feature(let x, _): "\(x.name). \(x.note ?? "")"
        case .topic(let x): x.spoken ?? x.text.explorer
        case .mission(let x): x.spoken ?? x.summary ?? x.name
        case .person(let x): x.spoken ?? x.summary ?? x.name
        case .term(let x): "\(x.term): \(x.definition)"
        case .constellation(let x): x.spoken ?? x.name
        case .event(let x): x.text ?? x.title
        }
    }
    var aliases: [String] {
        switch self {
        case .object(let x): x.aliases ?? []
        case .topic(let x): x.aliases ?? []
        case .feature(let x, _): x.aliases ?? []
        default: []
        }
    }
    var sourceIDs: [String] {
        switch self {
        case .object(let x): x.sources ?? []
        case .feature(_, let on): on.sources ?? []
        case .topic(let x): x.sources ?? []
        case .mission(let x): x.sources ?? []
        default: []
        }
    }
    /// Everything worth searching.
    var body: String {
        switch self {
        case .object(let x):
            ([x.tagline, x.spoken, x.summary.student, x.summary.expert] + (x.facts ?? []) + (x.sections ?? []).flatMap { [$0.title, $0.text.student] }).joined(separator: " ")
        case .topic(let x): [x.spoken ?? "", x.text.student, x.text.expert].joined(separator: " ")
        case .mission(let x): [x.summary ?? "", x.highlight ?? "", x.agency ?? "", (x.crew ?? []).joined(separator: " ")].joined(separator: " ")
        default: line
        }
    }
}

/// Everything the app knows, read once from the files in Content.
nonisolated final class ContentStore: Sendable {
    static let shared = ContentStore(folder: Bundle.main.url(forResource: "Content", withExtension: nil) ?? Bundle.main.bundleURL)

    let objects: [SpaceObject]
    let topics: [Topic]
    let missions: [Mission]
    let people: [Person]
    let timeline: [TimelineEntry]
    let skyEvents: [SkyEvent]
    let lessons: [Lesson]
    let quiz: [String: QuizQuestion]
    let quizList: [QuizQuestion]
    let glossary: [GlossaryTerm]
    let constellations: [Constellation]
    let sources: [String: Source]
    let answers: [ReadyAnswer]
    /// Extra spoken names for records, from search-index.json.
    let terms: [String: [String]]
    let problems: [String]
    private let byID: [String: Record]
    private let childIDs: [String: [SpaceObject]]

    /// A question the content already answers word for word.
    struct ReadyAnswer: Sendable, Hashable {
        var questions: [String], answer: String, answerImperial: String?, ref: String?
        func text(miles: Bool) -> String { miles ? answerImperial ?? answer : answer }
    }

    init(folder: URL) {
        var problems: [String] = []
        /// Reads each item on its own, so that one bad record can't empty a whole screen.
        func items<T: Decodable>(_ file: String, _ type: T.Type) -> [T] {
            guard let data = try? Data(contentsOf: folder.appending(path: file)) else { problems.append("\(file): missing"); return [] }
            guard let list = try? JSONDecoder().decode(Lossy<T>.self, from: data) else { problems.append("\(file): unreadable"); return [] }
            problems += list.errors.map { "\(file): \($0)" }
            return list.items
        }
        objects = items("objects-solar-system.json", SpaceObject.self) + items("objects-beyond.json", SpaceObject.self)
        topics = items("topics.json", Topic.self)
        missions = items("missions.json", Mission.self)
        people = items("people.json", Person.self)
        timeline = items("timeline.json", TimelineEntry.self)
        skyEvents = items("sky-events.json", SkyEvent.self)
        lessons = items("lessons.json", Lesson.self)
        quizList = items("quiz.json", QuizQuestion.self)
        quiz = Dictionary(quizList.map { ($0.id, $0) }) { a, _ in a }
        glossary = items("glossary.json", GlossaryTerm.self)
        constellations = items("constellations.json", Constellation.self)
        sources = Dictionary(items("sources.json", Source.self).map { ($0.id, $0) }) { a, _ in a }
        struct Terms: Codable { var id: String; var type: String?; var terms: [String]? }
        terms = Dictionary(items("search-index.json", Terms.self).map { t in
            let id = switch t.type {
            case "term": t.id.hasPrefix("term-") ? t.id : "term-" + t.id
            case "constellation": "constellation-" + t.id.replacingOccurrences(of: "constellation:", with: "")
            default: t.id
            }
            return (id, t.terms ?? [])
        }) { $0 + $1 }
        answers = Self.readAnswers(folder.appending(path: "voice.json"))

        var index: [String: Record] = [:]
        for o in objects { index[o.id] = .object(o) }
        for t in topics where index[t.id] == nil { index[t.id] = .topic(t) }
        for m in missions where index[m.id] == nil { index[m.id] = .mission(m) }
        for p in people where index[p.id] == nil { index[p.id] = .person(p) }
        for o in objects { for f in o.features ?? [] { index[f.id] = .feature(f, on: o) } }
        byID = index
        childIDs = Dictionary(grouping: objects.filter { $0.parent != nil }) { $0.parent! }
            .mapValues { $0.sorted { ($0.order ?? 999, $0.name) < ($1.order ?? 999, $1.name) } }
        self.problems = problems
        for p in problems { Log.content.error("\(p)") }
    }

    private struct Lossy<T: Decodable>: Decodable {
        var items: [T] = [], errors: [String] = []
        enum Keys: String, CodingKey { case items }
        struct Skip: Decodable {}
        init(from decoder: Decoder) throws {
            var list = try decoder.container(keyedBy: Keys.self).nestedUnkeyedContainer(forKey: .items)
            while !list.isAtEnd {
                do { items.append(try list.decode(T.self)) } catch {
                    errors.append("item \(list.currentIndex): \(error)")
                    _ = try? list.decode(Skip.self)
                }
            }
        }
    }

    /// Ready answers, read leniently because each may hold one question or several.
    private static func readAnswers(_ url: URL) -> [ReadyAnswer] {
        guard let data = try? Data(contentsOf: url), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["answers"] as? [[String: Any]] else { return [] }
        return list.compactMap { a in
            guard let questions = a["questions"] as? [String], let text = a["answer"] as? String else { return nil }
            return ReadyAnswer(questions: questions, answer: text, answerImperial: a["answerImperial"] as? String, ref: a["ref"] as? String)
        }
    }

    subscript(id: String) -> Record? { byID[id] }
    func object(_ id: String?) -> SpaceObject? { if let id, case .object(let o)? = byID[id] { o } else { nil } }
    func children(of id: String) -> [SpaceObject] { childIDs[id] ?? [] }
    func moons(of id: String) -> [SpaceObject] { children(of: id).filter { $0.kind == .moon } }
    func missions(to id: String) -> [Mission] {
        missions.filter { $0.targets?.contains(id) ?? false }.sorted { ($0.launched ?? "") < ($1.launched ?? "") }
    }
    func objects(_ kinds: ObjectKind...) -> [SpaceObject] { objects.filter { kinds.contains($0.kind) } }
    var planets: [SpaceObject] { objects(.planet).sorted { ($0.order ?? 0) < ($1.order ?? 0) } }

    func sourceLabels(_ ids: [String]) -> [String] { ids.compactMap { sources[$0]?.label } }

    var allRecords: [Record] {
        objects.map(Record.object) + objects.flatMap { o in (o.features ?? []).map { Record.feature($0, on: o) } } + topics.map(Record.topic) + missions.map(Record.mission) + people.map(Record.person)
            + glossary.map(Record.term) + constellations.map(Record.constellation) + timeline.map(Record.event)
    }
}
