import SwiftUI

struct RootView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    @State private var isSettled = false

    var body: some View {
        @Bindable var explorer = explorer
        TabView(selection: $explorer.tab) {
            Tab("Explore", systemImage: "globe.americas.fill", value: AppTab.explore) { stack(.explore) { ExploreView() } }
            Tab("Learn", systemImage: "book.fill", value: AppTab.learn) { stack(.learn) { LearnView() } }
            Tab("Atlas", systemImage: "square.grid.2x2.fill", value: AppTab.atlas) { stack(.atlas) { AtlasView() } }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) { stack(.search) { SearchView() } }
        }
        .tabViewBottomAccessory { AskBar() }
        .overlay { if explorer.cover == nil { AskPanel() } }
        .fullScreenCover(item: $explorer.cover) { cover in
            Group {
                switch cover {
                case .room(let layout): RoomView(start: layout)
                case .lens(let id): if let o = explorer.store.object(id) { LensView(object: o) }
                case .journey(let id): if let l = explorer.store.lessons.first(where: { $0.id == id }) { JourneyView(lesson: l) }
                case .quiz(let about): QuizView(about: about.isEmpty ? nil : about)
                }
            }
            .overlay { AskPanel() }
            .environment(explorer).environment(talk).environment(prefs)
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $explorer.showsSettings) { SettingsView().environment(explorer).environment(prefs).preferredColorScheme(.dark) }
        .tint(Theme.sunlight)
        .preferredColorScheme(.dark)
        .onChange(of: ambience, initial: true) { _, names in SoundStage.shared.setAmbience(names) }
        // A page pushed before the map has first been drawn would keep an empty 3D view, so a link that starts the app waits a moment.
        .onOpenURL { url in Task { if !isSettled { try? await Task.sleep(for: .seconds(1)) }; explorer.open(url) } }
        .task { try? await Task.sleep(for: .seconds(1)); isSettled = true }
    }

    private func stack(_ tab: AppTab, @ViewBuilder _ root: () -> some View) -> some View {
        NavigationStack(path: explorer.path(tab)) {
            root().navigationDestination(for: Route.self) { route in
                switch route {
                case .world(let id): if let o = explorer.store.object(id) { WorldPage(object: o) }
                case .topic(let id): if case .topic(let t)? = explorer.store[id] { TopicPage(topic: t) }
                case .mission(let id): if case .mission(let m)? = explorer.store[id] { MissionPage(mission: m) }
                case .person(let id): if case .person(let p)? = explorer.store[id] { PersonPage(person: p) }
                case .compare(let a, let b): if let x = explorer.store.object(a), let y = explorer.store.object(b) { CompareView(left: x, right: y) }
                case .category(let name): CategoryView(name: name)
                case .sky(let id): if let c = explorer.store.constellations.first(where: { $0.id == id }) { ConstellationPage(constellation: c) }
                }
            }
        }
    }

    /// The sound of wherever we are.
    private var ambience: [String] {
        if case .world(let id)? = explorer.paths[explorer.tab]?.last, let o = explorer.store.object(id) { return Self.sound(of: o) }
        guard explorer.tab == .explore else { return ["gallery"] }
        return [["solar-system"], ["solar-system"], ["nearby-stars"], ["milky-way"], ["universe"]][explorer.scale.rawValue]
    }
    static func sound(of o: SpaceObject) -> [String] {
        switch o.kind {
        case .star: [o.id == "sun" ? "sun" : "nearby-stars"]
        case .neutronStar: ["pulsar"]
        case .blackHole: ["black-hole"]
        case .nebula: ["nebula"]
        case .galaxy, .cosmicStructure: ["universe"]
        case .starCluster, .exoplanet, .brownDwarf, .whiteDwarf: ["nearby-stars"]
        default: o.id == "earth" ? ["living-world"] : (o.radiusKm ?? 0) > 20_000 ? ["giant-world"] : o.kind == .moon || o.kind == .dwarfPlanet || o.kind == .kuiperObject ? ["icy-world"] : ["rocky-world"]
        }
    }
}
