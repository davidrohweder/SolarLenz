import SwiftUI

/// Every kind of thing in the app, in one order from home to the edge of the universe.
nonisolated struct AtlasGroup: Identifiable, Sendable {
    var name: String
    var kinds: [ObjectKind]
    var id: String { name }
    static let all: [AtlasGroup] = [
        .init(name: "The Sun and planets", kinds: [.planet]),
        .init(name: "Dwarf planets", kinds: [.dwarfPlanet]),
        .init(name: "Moons", kinds: [.moon]),
        .init(name: "Asteroids", kinds: [.asteroid]),
        .init(name: "Comets and visitors", kinds: [.comet, .interstellarObject]),
        .init(name: "Belts and clouds", kinds: [.region, .kuiperObject]),
        .init(name: "Stars", kinds: [.star, .brownDwarf, .whiteDwarf, .neutronStar]),
        .init(name: "Planets of other stars", kinds: [.exoplanet]),
        .init(name: "Nebulae", kinds: [.nebula]),
        .init(name: "Star clusters", kinds: [.starCluster]),
        .init(name: "Black holes", kinds: [.blackHole]),
        .init(name: "Galaxies", kinds: [.galaxy]),
        .init(name: "The universe", kinds: [.cosmicStructure]),
    ]
    func objects(_ store: ContentStore) -> [SpaceObject] {
        let list = store.objects.filter { kinds.contains($0.kind) && !($0.id == "sun" && name == "Stars") }
        if name == "The Sun and planets" { return [store.object("sun")].compactMap { $0 } + store.planets }
        if name == "Moons" {
            let hosts = store.planets.map(\.id) + ["pluto"]
            return list.sorted { a, b in (hosts.firstIndex(of: a.parent ?? "") ?? 99, -(a.radiusKm ?? 0)) < (hosts.firstIndex(of: b.parent ?? "") ?? 99, -(b.radiusKm ?? 0)) }
        }
        return list.sorted { a, b in (a.sky?.distanceLy ?? 0, -(a.radiusKm ?? 0), a.name) < (b.sky?.distanceLy ?? 0, -(b.radiusKm ?? 0), b.name) }
    }
}

struct AtlasView: View {
    @Environment(Explorer.self) private var explorer
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.xxl) {
                ForEach(AtlasGroup.all) { group in
                    let list = group.objects(explorer.store)
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        NavigationLink(value: Route.category(group.name)) {
                            HStack { Text(group.name).font(.heading); Spacer(); Text("\(list.count)").monospacedDigit().foregroundStyle(Theme.secondary); Image(systemName: "chevron.right").foregroundStyle(Theme.secondary) }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(.isHeader)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: Theme.Space.m) { ForEach(list.prefix(14)) { AtlasTile(object: $0).frame(width: 128) } }.padding(.horizontal, Theme.Space.l)
                        }
                        .scrollIndicators(.hidden).padding(.horizontal, -Theme.Space.l)
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionTitle("More to read")
                    ForEach(["Missions", "People", "Big ideas", "Constellations", "History", "Sky events", "Words"], id: \.self) { n in
                        NavigationLink(value: Route.category(n)) {
                            HStack { Text(n).font(.headline); Spacer(); Image(systemName: "chevron.right").foregroundStyle(Theme.secondary) }.frame(minHeight: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(Theme.line)
                    }
                }
            }
            .padding(Theme.Space.l).padding(.bottom, 110)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight)
        .navigationTitle("Atlas")
    }
}

struct AtlasTile: View {
    let object: SpaceObject
    var body: some View {
        NavigationLink(value: Route.world(object.id)) {
            VStack(alignment: .leading, spacing: 0) {
                Portrait(object: object, size: 92).frame(maxWidth: .infinity).frame(height: 112)
                Text(object.name).font(.subheadline.weight(.semibold)).foregroundStyle(object.palette.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                    .padding(.horizontal, Theme.Space.m).padding(.bottom, Theme.Space.s)
            }
            .background(object.palette.field, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(object.name), \(object.kind.label)")
    }
}

struct CategoryView: View {
    @Environment(Explorer.self) private var explorer
    let name: String
    enum Order: String, CaseIterable { case usual = "Usual order", name = "Name", size = "Size" }
    @State private var order = Order.usual
    @State private var filter = ""

    var body: some View {
        let store = explorer.store
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                if let group = AtlasGroup.all.first(where: { $0.name == name }) {
                    let list = sorted(group.objects(store)).filter { matches($0.name) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Theme.Space.m)], spacing: Theme.Space.m) { ForEach(list) { AtlasTile(object: $0) } }
                    if list.isEmpty { nothing }
                } else {
                    switch name {
                    case "Missions": rows(store.missions.sorted { ($0.launched ?? "") < ($1.launched ?? "") }.map(Record.mission)) { r in if case .mission(let m) = r { String((m.launched ?? "").prefix(4)) } else { "" } }
                    case "People": rows(store.people.map(Record.person)) { _ in "" }
                    case "Constellations":
                        ForEach(store.constellations.filter { matches($0.name) }) { c in
                            NavigationLink(value: Route.sky(c.id)) { line(c.name, c.meaning ?? "") }.buttonStyle(.plain)
                        }
                    case "History":
                        ForEach(store.timeline.filter { matches($0.title) }) { e in
                            Button { if let id = e.related?.first(where: { store[$0] != nil }) { explorer.open(id) } } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(Self.year(e)).font(.figure).foregroundStyle(Theme.focus)
                                    Text(e.title).font(.headline)
                                    if let t = e.text { Text(t).foregroundStyle(Theme.secondary).multilineTextAlignment(.leading) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Theme.Space.s).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    case "Sky events":
                        ForEach(store.skyEvents.filter { $0.date == nil || $0.date! >= Date.now.formatted(.iso8601.year().month().day()) }) { e in
                            line(e.title, ([when(e), e.where, e.text] as [String?]).compactMap { $0 }.joined(separator: ". "))
                        }
                        Text("Never look at the Sun without eclipse glasses.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    case "Words": ForEach(store.glossary.filter { matches($0.term) }) { t in line(t.term, t.definition) }
                    default:
                        let groups = Dictionary(grouping: store.topics.filter { matches($0.title) }) { $0.category ?? "Other" }
                        ForEach(groups.keys.sorted(), id: \.self) { k in
                            SectionTitle(k).padding(.top, Theme.Space.m)
                            ForEach(groups[k]!) { t in NavigationLink(value: Route.topic(t.id)) { RecordRow(record: .topic(t)) }.buttonStyle(.plain) }
                        }
                    }
                }
            }
            .padding(Theme.Space.l).padding(.bottom, 110)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight)
        .navigationTitle(name).toolbarTitleDisplayMode(.inline)
        .searchable(text: $filter, prompt: "Filter")
        .toolbar {
            if AtlasGroup.all.contains(where: { $0.name == name }) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu { Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                }
            }
        }
    }
    private var nothing: some View { Text("Nothing here called \(filter).").foregroundStyle(Theme.secondary) }
    private func matches(_ s: String) -> Bool { filter.isEmpty || TextTools.normalize(s).contains(TextTools.normalize(filter)) }
    private func sorted(_ l: [SpaceObject]) -> [SpaceObject] {
        switch order { case .usual: l; case .name: l.sorted { $0.name < $1.name }; case .size: l.sorted { ($0.radiusKm ?? ($0.physical?.diameterLy ?? 0) * 4.7e12) > ($1.radiusKm ?? ($1.physical?.diameterLy ?? 0) * 4.7e12) } }
    }
    private func rows(_ l: [Record], _ note: @escaping (Record) -> String) -> some View {
        ForEach(l.filter { matches($0.title) }, id: \.id) { r in
            Button { explorer.open(r.id) } label: { HStack { RecordRow(record: r); Text(note(r)).monospacedDigit().foregroundStyle(Theme.secondary) } }.buttonStyle(.plain)
        }
    }
    private func line(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
    private func when(_ e: SkyEvent) -> String? {
        if let d = e.date.flatMap({ try? Date($0, strategy: .iso8601.year().month().day()) }) { return d.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)) }
        if let p = e.peak, let d = try? Date("2024-\(p)", strategy: .iso8601.year().month().day()) { return "Every year around " + d.formatted(Date.FormatStyle(timeZone: .gmt).day().month(.wide)) }
        return nil
    }
    static func year(_ e: TimelineEntry) -> String {
        guard let y = e.year ?? e.date.flatMap({ Int($0.prefix(4)) }) else { return "" }
        if y <= -1_000_000 { return Say.number(Double(-y)) + " years ago" }
        return y < 0 ? "\(-y) BC" : String(y)
    }
}
