import Foundation
import Observation
import SwiftUI

nonisolated enum AppTab: String, Hashable, Codable, Sendable { case explore, learn, atlas, search }

/// Pages that can be pushed in any tab.
nonisolated enum Route: Hashable, Codable, Sendable {
    case world(String), topic(String), mission(String), person(String), compare(String, String), category(String), sky(String)
}

nonisolated enum RoomLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case tabletop, oneWorld, scaleWalk, sky
    var id: String { rawValue }
    var title: String { ["Tabletop", "One world", "Scale walk", "Real sky"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["table.furniture", "globe", "figure.walk", "sparkles"][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum Cover: Hashable, Identifiable, Sendable {
    case room(RoomLayout), lens(String), journey(String), quiz(String)
    /// One room for every layout, so that changing layout doesn't restart the camera.
    var id: String { switch self { case .room: "room"; case .lens(let o): "lens-" + o; case .journey(let l): "journey-" + l; case .quiz(let a): "quiz-" + a } }
}

/// The one place that knows what is on screen. Touch, voice, links and Siri all change it through the same functions,
/// which is what makes Undo and "it" work everywhere.
@Observable
final class Explorer {
    static let shared = Explorer()

    @ObservationIgnored let store: ContentStore
    @ObservationIgnored let index: SearchIndex
    @ObservationIgnored let prefs: Preferences

    // Where we are.
    var tab: AppTab = .explore
    var paths: [AppTab: [Route]] = [:]
    var cover: Cover?
    private(set) var selection = "earth"
    var mode: ViewMode = .space
    var scale: ScaleStep = .solarSystem
    var lensLayer: LensLayer = .interior
    /// The Lens in the room, when it is on.
    var roomLens: LensLayer?
    var showsTime = false
    var showsSettings = false
    /// Bumped to ask the map to fly to the selection, even if it is already selected.
    private(set) var flight = 0
    private(set) var zoomSteps = 0

    // When we are.
    var date = Date.now
    /// Simulated days per real second. Nil means live.
    var rate: Double = 0
    private(set) var isLive = true
    static let rates: [Double] = [1.0 / 24, 1, 7, 30, 120, 365]

    // The way back.
    private struct Place { var tab: AppTab, paths: [AppTab: [Route]], cover: Cover?, selection: String, mode: ViewMode, scale: ScaleStep, date: Date, rate: Double, isLive: Bool, labels: Bool, orbits: Bool, trueSizes: Bool, level: ReadingLevel }
    @ObservationIgnored private var lastPlace: Place?
    private(set) var canUndo = false
    @ObservationIgnored private var undoTimer: Task<Void, Never>?

    init(store: ContentStore = .shared, prefs: Preferences = .shared) {
        self.store = store
        self.prefs = prefs
        index = SearchIndex(store)
    }

    var selected: SpaceObject? { store.object(selection) }

    func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 }
    }

    // MARK: Undo

    /// Remember this place, then make a change that can be undone for five seconds.
    func undoable(_ change: () -> Void) {
        lastPlace = Place(tab: tab, paths: paths, cover: cover, selection: selection, mode: mode, scale: scale, date: date, rate: rate, isLive: isLive,
                          labels: prefs.showsLabels, orbits: prefs.showsOrbits, trueSizes: prefs.trueSizes, level: prefs.level)
        change()
        canUndo = true
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.canUndo = false }
        }
    }

    @discardableResult func undo() -> Bool {
        guard let p = lastPlace else { return false }
        (tab, paths, cover, selection, mode, scale, date, rate, isLive) = (p.tab, p.paths, p.cover, p.selection, p.mode, p.scale, p.date, p.rate, p.isLive)
        (prefs.showsLabels, prefs.showsOrbits, prefs.trueSizes, prefs.level) = (p.labels, p.orbits, p.trueSizes, p.level)
        lastPlace = nil
        canUndo = false
        flight += 1
        return true
    }

    // MARK: Moving

    func select(_ id: String) {
        guard store.object(id) != nil, id != selection else { return }
        selection = id
    }

    /// Shows an object on the live map, at whichever scale it can be seen.
    func fly(to id: String) {
        guard let o = store.object(id) else { return }
        if case .room? = cover {} else {
            cover = nil
            tab = .explore
            paths[.explore] = []
            if mode == .room { mode = .space }
            scale = Self.scale(for: o, store: store, current: scale)
        }
        selection = id
        flight += 1
        prefs.visit(id)
    }

    /// Opens the page about anything.
    func open(_ id: String, in tab: AppTab? = nil) {
        guard let record = store[id] else { return }
        let tab = tab ?? self.tab
        let route: Route? = switch record {
        case .object: .world(id)
        case .topic: .topic(id)
        case .mission: .mission(id)
        case .person: .person(id)
        default: nil
        }
        guard let route else { return }
        if case .object = record { selection = id; prefs.visit(id) }
        cover = nil
        self.tab = tab
        if paths[tab]?.last != route { paths[tab, default: []].append(route) }
    }

    /// Opens a world's page with its named places showing, turned to one of them.
    private(set) var place: String?
    func showPlace(_ id: String?, on world: String) {
        place = id ?? ""
        open(world)
    }
    func clearPlace() { place = nil }

    func setScale(_ step: ScaleStep) {
        guard step != scale else { return }
        scale = step
        if let o = selected, Self.scale(for: o, store: store, current: step) != step { selection = Self.home(of: step, store: store) }
    }
    func zoom(_ direction: Int) { zoomSteps += direction }

    func show(_ mode: ViewMode) {
        if mode == .room { cover = .room(.tabletop); return }
        if case .room? = cover { cover = nil }
        self.mode = mode
        tab = .explore
        paths[.explore] = []
    }

    static func home(of step: ScaleStep, store: ContentStore) -> String {
        let wish: [String] = switch step {
        case .inner: ["earth"]
        case .solarSystem: ["sun"]
        case .stars: ["proxima-centauri", "alpha-centauri-a", "sirius"]
        case .galaxy: ["milky-way", "sagittarius-a", "sagittarius-a-star"]
        case .universe: ["andromeda-galaxy", "andromeda"]
        }
        return wish.first { store.object($0) != nil } ?? "sun"
    }

    /// The step on which an object can be found. Keeps the current step when it is shown there too.
    static func scale(for o: SpaceObject, store: ContentStore, current: ScaleStep? = nil) -> ScaleStep {
        if o.id == "sun" { return current == .inner ? .inner : .solarSystem }
        if o.id == "milky-way" { return .galaxy }
        if o.id == "oort-cloud" { return .stars }
        if let ly = o.sky?.distanceLy {
            if ly > 120_000 || o.kind == .galaxy || o.kind == .cosmicStructure { return .universe }
            return [.nebula, .starCluster, .blackHole, .neutronStar].contains(o.kind) ? .galaxy : .stars
        }
        switch o.kind {
        case .galaxy, .cosmicStructure: return .universe
        case .nebula, .starCluster, .blackHole, .neutronStar: return .galaxy
        case .star, .exoplanet, .whiteDwarf, .brownDwarf: return .stars
        case .moon: return o.parent.flatMap(store.object).map { scale(for: $0, store: store, current: current) } ?? .solarSystem
        default:
            let far = o.orbit?.semiMajorAxisAu.map(abs) ?? o.region?.outerAu ?? 5
            if far > 3.6 || (o.orbit?.eccentricity ?? 0) > 0.7 { return .solarSystem }
            return current == .solarSystem && o.kind == .planet ? .solarSystem : .inner
        }
    }

    // MARK: Time

    func setDate(_ d: Date) { date = d; rate = 0; isLive = false }
    func goLive() { date = .now; rate = 0; isLive = true }
    func play() { isLive = false; if rate == 0 { rate = 1 } }
    func pause() { rate = 0; isLive = false }
    func changeSpeed(_ direction: Int) {
        isLive = false
        let i = Self.rates.firstIndex { $0 >= rate } ?? 0
        rate = rate == 0 ? 1 : Self.rates[min(max(i + direction, 0), Self.rates.count - 1)]
    }
    /// Called by whichever map is on screen.
    func tick(_ seconds: Double) {
        if rate != 0 { date.addTimeInterval(rate * 86_400 * seconds) } else if isLive, abs(date.timeIntervalSinceNow) > 20 { date = .now }
    }

    // MARK: Links

    /// solarlenz://world/saturn, solarlenz://room/tabletop, solarlenz://journey/grand-tour, solarlenz://ask
    func open(_ url: URL) {
        guard url.scheme == "solarlenz", let host = url.host() else { return }
        let id = url.pathComponents.dropFirst().first ?? ""
        switch host {
        case "world", "topic", "mission", "person": open(id)
        case "map": fly(to: id)
        case "room": cover = .room(RoomLayout(rawValue: id) ?? .tabletop)
        case "lens": if store.object(id) != nil { selection = id; cover = .lens(id) }
        case "journey": if store.lessons.contains(where: { $0.id == id }) { cover = .journey(id) }
        case "scale": if let n = Int(id), let s = ScaleStep(rawValue: n) { show(.space); setScale(s) }
        case "flat": show(.flat)
        case "tab": tab = AppTab(rawValue: id) ?? tab
        default: break
        }
    }
}

/// Choices and progress, kept on this phone only.
@Observable
final class Preferences {
    static let shared = Preferences()
    @ObservationIgnored private let d: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        d = defaults
        func flag(_ key: String, _ value: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? value }
        func level(_ key: String, _ value: Double) -> Double { defaults.object(forKey: key) as? Double ?? value }
        self.level = defaults.string(forKey: "level").flatMap(ReadingLevel.init) ?? .student
        hasChosenLevel = flag("hasChosenLevel", false)
        showsLabels = flag("showsLabels", true)
        showsOrbits = flag("showsOrbits", true)
        trueSizes = flag("trueSizes", false)
        haptics = flag("haptics", true)
        followUp = flag("followUp", true)
        speaksAnswers = flag("speaksAnswers", true)
        ambienceVolume = level("ambienceVolume", 0.5)
        effectsVolume = level("effectsVolume", 0.7)
        narrationVolume = level("narrationVolume", 1)
        miles = flag("miles", Say.usesMiles)
        visited = Set(defaults.stringArray(forKey: "visited") ?? [])
        finished = Set(defaults.stringArray(forKey: "finished") ?? [])
        recent = defaults.stringArray(forKey: "recent") ?? []
    }

    var level: ReadingLevel { didSet { d.set(level.rawValue, forKey: "level") } }
    var hasChosenLevel: Bool { didSet { d.set(hasChosenLevel, forKey: "hasChosenLevel") } }
    var showsLabels: Bool { didSet { d.set(showsLabels, forKey: "showsLabels") } }
    var showsOrbits: Bool { didSet { d.set(showsOrbits, forKey: "showsOrbits") } }
    var trueSizes: Bool { didSet { d.set(trueSizes, forKey: "trueSizes") } }
    var haptics: Bool { didSet { d.set(haptics, forKey: "haptics") } }
    var followUp: Bool { didSet { d.set(followUp, forKey: "followUp") } }
    var speaksAnswers: Bool { didSet { d.set(speaksAnswers, forKey: "speaksAnswers") } }
    var ambienceVolume: Double { didSet { d.set(ambienceVolume, forKey: "ambienceVolume") } }
    var effectsVolume: Double { didSet { d.set(effectsVolume, forKey: "effectsVolume") } }
    var narrationVolume: Double { didSet { d.set(narrationVolume, forKey: "narrationVolume") } }
    var miles: Bool { didSet { d.set(miles, forKey: "miles") } }
    private(set) var visited: Set<String> { didSet { d.set(Array(visited), forKey: "visited") } }
    private(set) var finished: Set<String> { didSet { d.set(Array(finished), forKey: "finished") } }
    private(set) var recent: [String] { didSet { d.set(recent, forKey: "recent") } }

    func visit(_ id: String) { if !visited.contains(id) { visited.insert(id) } }
    func finish(_ lesson: String) { finished.insert(lesson) }
    func remember(search id: String) { recent = Array(([id] + recent.filter { $0 != id }).prefix(8)) }
    func clearRecent() { recent = [] }
}

extension Preferences {
    /// Forgets everything, for tests.
    func reset() {
        (level, hasChosenLevel, showsLabels, showsOrbits, trueSizes) = (.student, false, true, true, false)
        clearRecent()
    }
}
