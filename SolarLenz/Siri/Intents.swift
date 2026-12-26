import AppIntents

/// The worlds and things that Siri and Shortcuts know by name.
struct SpaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Space object"
    static let defaultQuery = SpaceQuery()
    var id: String
    var name: String
    var tagline: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(tagline)") }
}

struct SpaceQuery: EntityStringQuery {
    @MainActor private func entity(_ o: SpaceObject) -> SpaceEntity { SpaceEntity(id: o.id, name: o.name, tagline: o.tagline) }
    @MainActor func entities(for identifiers: [String]) async throws -> [SpaceEntity] { identifiers.compactMap { Explorer.shared.store.object($0).map(entity) } }
    @MainActor func entities(matching string: String) async throws -> [SpaceEntity] {
        Explorer.shared.index.search(string, limit: 8).compactMap { if case .object(let o) = $0.record { entity(o) } else { nil } }
    }
    @MainActor func suggestedEntities() async throws -> [SpaceEntity] {
        let s = Explorer.shared.store
        return (["sun", "moon", "pluto", "titan", "europa"].compactMap(s.object) + s.planets).map(entity)
    }
}

struct ShowInSpace: AppIntent {
    static let title: LocalizedStringResource = "Show something in space"
    static let description = IntentDescription("Flies to a planet, moon, star or galaxy in SolarLenz.")
    static let openAppWhenRun = true
    @Parameter(title: "Object") var object: SpaceEntity
    static var parameterSummary: some ParameterSummary { Summary("Show \(\.$object)") }
    @MainActor func perform() async throws -> some IntentResult {
        Explorer.shared.prefs.hasChosenLevel = true
        Explorer.shared.fly(to: object.id)
        return .result()
    }
}

struct AskSolarLenz: AppIntent {
    static let title: LocalizedStringResource = "Ask about space"
    static let description = IntentDescription("Answers a question about space from SolarLenz's own facts.")
    @Parameter(title: "Question", requestValueDialog: "What would you like to know about space?") var question: String
    static var parameterSummary: some ParameterSummary { Summary("Ask \(\.$question)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let x = Explorer.shared, engine = AnswerEngine(store: x.store, index: x.index, miles: x.prefs.miles)
        let intent = Understanding(store: x.store, index: x.index).parse(question, context: TalkContext())
        let found: Answer? = switch intent {
        case .identify(let id), .goTo(let id): engine.identify(id, level: x.prefs.level)
        case .attribute(let a, let id): engine.attribute(a, of: id, level: x.prefs.level)
        case .compare(let a, let b): engine.compare(a, b)
        case .between(let a, let b): engine.between(a, b)
        case .superlative(let a, let most, let kind): engine.superlative(a, most: most, kind: kind)
        case .count(let k): engine.count(k)
        case .ready(let r): engine.ready(r)
        default: engine.lookUp(question, about: nil, level: x.prefs.level)
        }
        let text = (found ?? engine.unknown).text
        return .result(value: text, dialog: "\(text)")
    }
}

struct SolarLenzShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShowInSpace(), phrases: ["Show \(\.$object) in \(.applicationName)", "Go to \(\.$object) in \(.applicationName)"], shortTitle: "Show in space", systemImageName: "globe.americas.fill")
        AppShortcut(intent: AskSolarLenz(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"], shortTitle: "Ask about space", systemImageName: "text.bubble.fill")
    }
}
