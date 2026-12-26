import RealityKit
import SwiftUI

/// Two worlds side by side at their true relative sizes.
struct CompareView: View {
    @Environment(Explorer.self) private var explorer
    let left: SpaceObject, right: SpaceObject
    @Environment(\.dynamicTypeSize) private var type

    private var rows: [(String, String, String)] {
        let e = AnswerEngine(store: explorer.store, index: explorer.index, miles: explorer.prefs.miles)
        let wanted: [(String, Attribute)] = [("Width", .size), ("Mass", .mass), ("Gravity", .gravity), ("Temperature", .temperature), ("Day", .dayLength), ("Year", .yearLength), ("Moons", .moons), ("Density", .density), ("Distance", .distance)]
        return wanted.compactMap { t, a in
            guard let x = e.value(a, left), let y = e.value(a, right) else { return nil }
            func clean(_ s: String) -> String { for p in [" across", "about ", "a day of ", "a year of "] { if s.contains(p) { return Say.sentence(s.replacingOccurrences(of: p, with: "")) } }; return Say.sentence(s) }
            return (t, clean(e.words(a, x)), clean(e.words(a, y)))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                GeometryReader { g in
                    let a = left.radiusKm ?? 1, b = right.radiusKm ?? 1, big = max(a, b)
                    let full = min(g.size.width * 0.44, 150.0), ra = max(full * a / big, 1.5), rb = max(full * b / big, 1.5)
                    HStack(spacing: 0) {
                        FlatPlanet(object: left, radius: left.id == "saturn" ? ra * 0.45 : ra / 1.05, ink: left.palette.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background(left.palette.field).clipped()
                        FlatPlanet(object: right, radius: right.id == "saturn" ? rb * 0.45 : rb / 1.05, ink: right.palette.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background(right.palette.field).clipped()
                    }
                }
                .frame(height: 330)
                .accessibilityElement().accessibilityLabel(AnswerEngine(store: explorer.store, index: explorer.index, miles: explorer.prefs.miles).compare(left.id, right.id)?.text ?? "")
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    HStack(alignment: .firstTextBaseline) {
                        NavigationLink(value: Route.world(left.id)) { Text(left.name).foregroundStyle(left.palette.glow) }.frame(maxWidth: .infinity, alignment: .leading)
                        NavigationLink(value: Route.world(right.id)) { Text(right.name).foregroundStyle(right.palette.glow) }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.heading)
                    if left.id == "saturn" || right.id == "saturn" { Text("Saturn is drawn smaller here to fit its rings.").font(.footnote).foregroundStyle(Theme.secondary) }
                    ForEach(rows, id: \.0) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.0).font(.footnote).foregroundStyle(Theme.secondary)
                            HStack(alignment: .top) {
                                Text(r.1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(r.2).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.headline)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(r.0). \(left.name): \(r.1). \(right.name): \(r.2)")
                        Divider().overlay(Theme.line)
                    }
                }
                .padding(.horizontal, Theme.Space.l)
            }
            .padding(.bottom, 110)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight)
        .navigationTitle("Compare").toolbarTitleDisplayMode(.inline)
    }
}

/// Shared frame for pages that are mostly reading.
struct ReadingPage<Top: View, Content: View>: View {
    @Environment(Explorer.self) private var explorer
    let title: String, kind: String
    var related: [String] = []
    var sources: [String] = []
    var spoken: String
    @ViewBuilder var top: Top
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                top
                Text(kind).font(.subheadline).foregroundStyle(Theme.secondary)
                Text(title).font(.display).accessibilityAddTraits(.isHeader)
                ListenButton(text: spoken).buttonStyle(.bordered).controlSize(.large)
                content.lineSpacing(4)
                let list = related.compactMap { explorer.store[$0] }
                if !list.isEmpty {
                    SectionTitle("Keep exploring").padding(.top, Theme.Space.l)
                    ForEach(list) { r in Button { explorer.open(r.id) } label: { RecordRow(record: r) }.buttonStyle(.plain) }
                }
                SourcesView(ids: sources).padding(.top, Theme.Space.l)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(Theme.Space.l).padding(.bottom, 110)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight).toolbarTitleDisplayMode(.inline)
    }
}

struct TopicPage: View {
    @Environment(Preferences.self) private var prefs
    let topic: Topic
    var body: some View {
        @Bindable var prefs = prefs
        ReadingPage(title: topic.title, kind: topic.category ?? "Topic", related: topic.related ?? [], sources: topic.sources ?? [], spoken: topic.text[prefs.level]) { EmptyView() } content: {
            Picker("Reading level", selection: $prefs.level) { ForEach(ReadingLevel.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Text(topic.text[prefs.level]).font(.title3)
        }
    }
}

struct MissionPage: View {
    let mission: Mission
    /// The bundled spacecraft models and the missions that flew them.
    var model: URL? {
        let names = ["voyager-1": "voyager", "voyager-2": "voyager", "cassini-huygens": "cassini", "cassini": "cassini", "hubble": "hubble-space-telescope", "james-webb": "james-webb-space-telescope", "curiosity": "mars-rover", "perseverance": "mars-rover", "apollo-11": "apollo-lunar-module", "parker-solar-probe": "parker-solar-probe", "juno": "juno", "new-horizons": "new-horizons", "sputnik-1": "sputnik-1", "iss": "iss", "international-space-station": "iss"]
        return MediaStore.shared.url("models/\(names[mission.id] ?? mission.id).usdz")
    }
    var body: some View {
        ReadingPage(title: mission.name, kind: [mission.agency, status].compactMap { $0 }.joined(separator: ", "), related: mission.targets ?? [], sources: mission.sources ?? [], spoken: mission.spoken ?? mission.summary ?? mission.name) {
            if let model { ModelStage(url: model).frame(height: 300).background(.black).accessibilityLabel("3D model of \(mission.name)") }
        } content: {
            if let h = mission.highlight { Text(h).font(.title3) }
            if let s = mission.summary { Text(s) }
            if let l = mission.launched { LabeledContent("Launched", value: day(l)) }
            if let e = mission.ended { LabeledContent("Ended", value: day(e)) }
            if let c = mission.crew, !c.isEmpty { LabeledContent("Crew", value: Say.list(c)) }
        }
    }
    private var status: String? {
        switch mission.status { case "active": "working now"; case "completed": "completed"; case "lost": "lost"; case "enRoute": "on its way"; case "planned": "planned"; default: nil }
    }
    private func day(_ s: String) -> String { (try? Date(s, strategy: .iso8601.year().month().day())).map { $0.formatted(.dateTime.day().month(.wide).year().locale(Locale.current)) } ?? s }
}

struct PersonPage: View {
    let person: Person
    var body: some View {
        ReadingPage(title: person.name, kind: [person.field, years].compactMap { $0 }.joined(separator: ", "), related: person.related ?? [], spoken: person.spoken ?? person.summary ?? person.name) { EmptyView() } content: {
            Text(person.summary ?? "").font(.title3)
        }
    }
    private var years: String? {
        guard let b = person.born else { return nil }
        func y(_ s: String) -> String { Int(s).map { $0 < 0 ? "\(-$0) BC" : "\($0)" } ?? String(s.prefix(4)) }
        return person.died.map { "\(y(b)) to \(y($0))" } ?? "born \(y(b))"
    }
}

struct ConstellationPage: View {
    let constellation: Constellation
    private var months: String? { constellation.bestMonth.flatMap(Int.init).map { Calendar.current.monthSymbols[($0 - 1) % 12] } }
    var body: some View {
        ReadingPage(title: constellation.name, kind: "Constellation", spoken: constellation.spoken ?? constellation.name) {
            ConstellationDrawing(constellation: constellation).frame(height: 320)
        } content: {
            Text(constellation.spoken ?? "").font(.title3)
            if let m = constellation.meaning { LabeledContent("Meaning", value: m) }
            if let s = constellation.brightestStar { LabeledContent("Brightest star", value: s) }
            if let months { LabeledContent("Best seen in the evening", value: months) }
        }
    }
}

/// A star chart drawn from the catalogue.
struct ConstellationDrawing: View {
    let constellation: Constellation
    var body: some View {
        Canvas { ctx, size in
            guard let ra0 = constellation.raDeg, let dec0 = constellation.decDeg else { return }
            let lines = SkyLines.all[constellation.id] ?? []
            let c = OrbitMath.scene(OrbitMath.direction(raDeg: ra0, decDeg: dec0))
            let pole = OrbitMath.scene(OrbitMath.direction(raDeg: 0, decDeg: 90))
            let west = simd_normalize(simd_cross(c, pole)), north = simd_cross(west, c)
            func flat(_ d: SIMD3<Float>) -> CGPoint? { let k = simd_dot(d, c); return k > 0.3 ? CGPoint(x: CGFloat(simd_dot(d, west) / k), y: CGFloat(-simd_dot(d, north) / k)) : nil }
            let drawn = lines.map { $0.compactMap(flat) }, all = drawn.flatMap { $0 }
            guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max() else { return }
            let k = min(size.width / max(x1 - x0, 0.1), size.height / max(y1 - y0, 0.1)) * 0.76
            func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: size.width / 2 + (p.x - (x0 + x1) / 2) * k, y: size.height / 2 + (p.y - (y0 + y1) / 2) * k) }
            for s in SkyDome.stars where s.magnitude < 5.5 {
                guard let p = flat(s.direction).map(screen), CGRect(origin: .zero, size: size).contains(p) else { continue }
                let r = CGFloat(max(0.6, 3.6 - s.magnitude * 0.6))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(Color(uiColor: Painter.starColors[min(Int(s.color * 8), 7)])))
                if let n = s.name, s.magnitude < 2.6 { ctx.draw(Text(n).font(.footnote).foregroundStyle(Theme.secondary), at: CGPoint(x: p.x, y: p.y + 13)) }
            }
            for l in drawn { var path = Path(); path.addLines(l.map(screen)); ctx.stroke(path, with: .color(Theme.sunlight.opacity(0.4)), lineWidth: 1.2) }
        }
        .accessibilityLabel("Star chart of \(constellation.name)")
    }
}

enum SkyLines {
    /// Lines of each constellation as directions in scene axes.
    static let all: [String: [[SIMD3<Float>]]] = {
        struct File: Decodable { struct C: Decodable { var id: String; var lines: [[[Double]]] }; var constellations: [C] }
        guard let url = MediaStore.shared.url("sky/constellation-lines.json"), let f = try? JSONDecoder().decode(File.self, from: Data(contentsOf: url)) else { return [:] }
        return Dictionary(f.constellations.map { ($0.id.lowercased(), $0.lines.map { $0.map { OrbitMath.scene(OrbitMath.direction(raDeg: $0[0], decDeg: $0[1])) } }) }) { $0 + $1 }
    }()
}

/// A spacecraft that can be turned around.
struct ModelStage: View {
    let url: URL
    @State private var holder = Entity()
    @State private var yaw: Float = 0.6
    @State private var start: Float?
    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 35
            camera.look(at: .zero, from: [0, 0.55, 2.1], relativeTo: nil)
            let sun = DirectionalLight(), fill = DirectionalLight()
            sun.light.intensity = 5200
            sun.look(at: .zero, from: [-2, 2, 2], relativeTo: nil)
            fill.light.intensity = 900
            fill.look(at: .zero, from: [2, 0.5, -1], relativeTo: nil)
            for e in [camera, sun, fill, holder] { content.add(e) }
            if let m = try? await Entity(contentsOf: url) {
                let box = m.visualBounds(relativeTo: nil)
                m.position = -box.center
                holder.scale = .one / max(box.extents.x, box.extents.y, box.extents.z, 0.001)
                holder.addChild(m)
            }
        } update: { _ in holder.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) }
        .gesture(DragGesture(minimumDistance: 8).onChanged { v in
            if start == nil { start = yaw }
            yaw = start! + Float(v.translation.width) * 0.01
        }.onEnded { _ in start = nil })
    }
}
