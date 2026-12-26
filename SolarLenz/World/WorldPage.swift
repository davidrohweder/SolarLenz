import SwiftUI

/// Everything about one object, in the same order for every object.
struct WorldPage: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    let object: SpaceObject
    @State private var control = StageControl()
    @State private var place: String?
    @State private var showsPlaces = false
    @State private var showsAllMoons = false

    private var store: ContentStore { explorer.store }
    private var engine: AnswerEngine { AnswerEngine(store: store, index: explorer.index, miles: prefs.miles) }
    private var isGlobe: Bool { ![.nebula, .starCluster, .galaxy, .cosmicStructure, .region, .blackHole].contains(object.kind) }

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    hero(height: max(300, (screen.size.height + screen.safeAreaInsets.top) * 0.52))
                    intro.padding(.horizontal, Theme.Space.l)
                    band
                    VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                        story
                        inside
                        family
                        missions
                        compare
                        related
                        SourcesView(ids: object.sources ?? [])
                    }
                    .padding(.horizontal, Theme.Space.l)
                }
                .padding(.bottom, 110)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.space)
        .foregroundStyle(Theme.sunlight)
        .tint(object.palette.glow)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Show on the map", systemImage: "scope") { explorer.fly(to: object.id) } }
        }
        .onAppear {
            explorer.prefs.visit(object.id)
            if let p = explorer.place { showsPlaces = true; place = p.isEmpty ? nil : p; explorer.clearPlace() }
        }
    }

    // MARK: Top

    @ViewBuilder private func hero(height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            if isGlobe {
                WorldStage(object: object, control: control, showsPlaces: showsPlaces, place: place, fill: 0.66,
                           onTouch: { f in withAnimation(Theme.tap) { place = f?.id }; if f != nil { SoundStage.shared.play(.select) } },
                           onHold: { talk.beginHold(target: $0) }, onRelease: { talk.endHold() })
                    // Keeps the caption readable over bright suns, and ends their glow softly.
                    .overlay(alignment: .bottom) { LinearGradient(colors: [.clear, .black.opacity(0.75), .black], startPoint: .top, endPoint: .bottom).frame(height: 96).allowsHitTesting(false) }
            } else if let image = MediaStore.shared.image(MediaStore.shared.visual(object.id)?.art, maxPixels: 1400) {
                Color.black.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                    .overlay(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom))
                    .accessibilityElement().accessibilityLabel("Picture of \(object.name)")
                    .onLongPressGesture(minimumDuration: 0.5) { talk.beginHold(target: object.id); talk.endHold() }
            } else { Portrait(object: object, size: 220).frame(maxWidth: .infinity, maxHeight: .infinity) }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if let f = object.features?.first(where: { $0.id == place }) {
                    PlaceCard(feature: f, object: object) { withAnimation(Theme.tap) { place = nil } }
                }
                HStack {
                    if let l = MediaStore.shared.label(object.id) { Text(l).font(.footnote).foregroundStyle(Theme.secondary).shadow(color: .black, radius: 3) }
                    Spacer()
                    if !(object.features ?? []).filter({ $0.lonDeg != nil }).isEmpty {
                        Toggle(isOn: $showsPlaces.animation(Theme.tap)) { Label("Places", systemImage: "mappin.and.ellipse") }.toggleStyle(.button).buttonStyle(.bordered).accessibilityIdentifier("places")
                    }
                }
            }
            .padding(.horizontal, Theme.Space.l)
        }
        .frame(height: height)
        .background(.black)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text(object.name).font(.display).foregroundStyle(object.palette.glow).accessibilityAddTraits(.isHeader)
                Text(kindLine).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Text(object.tagline).font(.title3)
            Flow {
                if hasLens { Button { explorer.select(object.id); explorer.cover = .lens(object.id); SoundStage.shared.play(.lensOn) } label: { Label("Lens", systemImage: "camera.filters") } }
                if RoomView.isSupported, isGlobe { Button { explorer.select(object.id); explorer.cover = .room(.oneWorld) } label: { Label("View in AR", systemImage: "arkit") } }
                ListenButton(text: object.summary[prefs.level])
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
    }
    private var kindLine: String {
        if object.candidate == true { return object.kind.label + ", not yet confirmed" }
        if object.kind == .moon, let p = store.object(object.parent) { return "Moon of \(p.nameInSentence)" }
        return object.kind.label
    }
    private var hasLens: Bool { isGlobe && (!(object.layers ?? []).isEmpty || object.physical?.temperatureC != nil) }

    // MARK: Figures

    private struct Figure: Identifiable { var title: String; var value: String; var note: String? = nil; var id: String { title } }
    private var figures: [Figure] {
        let p = object.physical, earth = store.object("earth"), isEarth = object.id == "earth"
        var list: [Figure] = []
        func ratio(_ v: Double, _ e: Double?) -> String? { isEarth || e == nil ? nil : "\(Say.number(v / e!, digits: 2)) × Earth" }
        if let ly = p?.diameterLy { list.append(.init(title: "Width", value: Say.lightYears(ly))) } else if let r = object.radiusKm { list.append(.init(title: "Width", value: Say.distance(km: r * 2, miles: prefs.miles), note: ratio(r, earth?.radiusKm))) }
        if let ly = object.sky?.distanceLy, object.id != "sun" { list.append(.init(title: "Distance from us", value: Say.lightYears(ly))) } else if object.kind == .moon, let km = object.orbit?.semiMajorAxisKm { list.append(.init(title: "From \(store.object(object.parent)?.nameInSentence ?? "its planet")", value: Say.distance(km: km, miles: prefs.miles))) } else if let au = object.orbit?.semiMajorAxisAu, au > 0 { list.append(.init(title: "From the Sun", value: Say.distance(km: au * OrbitMath.kmPerAu, miles: prefs.miles), note: isEarth ? nil : "\(Say.number(au, digits: 2)) × Earth's")) }
        if let t = p?.temperatureC?.mean { list.append(.init(title: "Average temperature", value: Say.temperature(t, miles: prefs.miles), note: isEarth ? nil : earth?.physical?.temperatureC?.mean.map { "Earth: \(Say.temperature($0, miles: prefs.miles))" })) } else if let k = p?.temperatureK { list.append(.init(title: "Temperature", value: Say.temperature(k - 273.15, miles: prefs.miles))) }
        if let h = p?.dayLengthHours ?? p?.rotationHours, object.kind != .star { list.append(.init(title: "Length of a day", value: Say.duration(hours: h), note: isEarth ? nil : ratio(abs(h), 24))) }
        if let d = object.orbit?.periodDays { list.append(.init(title: object.kind == .moon ? "One trip around" : "Length of a year", value: Say.duration(days: abs(d)), note: isEarth || object.kind == .moon ? nil : ratio(abs(d), 365.25))) }
        if let g = p?.gravityMs2 { list.append(.init(title: "Gravity", value: "\(Say.number(g / 9.81, digits: 2)) g", note: isEarth ? nil : "Earth: 1 g")) }
        if let m = p?.massSolar, object.id != "sun" { list.append(.init(title: "Mass", value: "\(Say.number(m, digits: 2)) Suns")) }
        if let n = p?.knownMoons, object.kind == .planet { list.append(.init(title: "Known moons", value: "\(n)")) }
        if let a = p?.ageGyr { list.append(.init(title: "Age", value: Say.number(a * 1e9, digits: 2) + " years")) }
        return Array(list.prefix(prefs.level == .expert ? 8 : 4))
    }

    @ViewBuilder private var band: some View {
        if !figures.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.l, alignment: .topLeading)], alignment: .leading, spacing: Theme.Space.xl) {
                ForEach(figures) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.subheadline)
                        Text(f.value).font(.figure).fixedSize(horizontal: false, vertical: true)
                        if let n = f.note { Text(n).font(.footnote) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .foregroundStyle(object.palette.ink)
            .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(object.palette.field)
        }
    }

    // MARK: Story

    private var story: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            @Bindable var prefs = prefs
            Picker("Reading level", selection: $prefs.level) { ForEach(ReadingLevel.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Text(object.summary[prefs.level]).font(.body).lineSpacing(4)
            ForEach(object.sections ?? [], id: \.title) { s in
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionTitle(s.title)
                    Text(s.text[prefs.level]).lineSpacing(4)
                }
            }
            if let facts = object.facts, !facts.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle("Good to know")
                    ForEach(facts, id: \.self) { f in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                            Circle().fill(object.palette.glow).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text(f).lineSpacing(3)
                        }
                    }
                }
            }
            if let gases = object.atmosphere?.gases, !gases.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle(object.kind == .star ? "What it's made of" : "Air")
                    ForEach(gases, id: \.name) { g in
                        HStack {
                            Text(g.name)
                            Spacer()
                            if let p = g.percent { Text(p < 0.01 ? "trace" : Say.number(p) + "%").monospacedDigit().foregroundStyle(Theme.secondary) }
                        }
                        .overlay(alignment: .bottomLeading) { GeometryReader { r in Capsule().fill(object.palette.glow).frame(width: max(2, r.size.width * min((g.percent ?? 0) / 100, 1)), height: 3).offset(y: r.size.height + 4) } }
                        .padding(.bottom, 8)
                        .accessibilityElement(children: .combine)
                    }
                    if let n = object.atmosphere?.note { Text(n).font(.subheadline).foregroundStyle(Theme.secondary) }
                }
            }
            if let d = object.discovery, d.by != nil || d.year != nil {
                Text(engine.attribute(.discovery, of: object.id)?.text ?? "").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private var inside: some View {
        if let layers = object.layers, layers.count > 1 {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                SectionTitle("Inside")
                CrossSection(object: object, layers: layers)
            }
        }
    }

    @ViewBuilder private var family: some View {
        let children = store.children(of: object.id).filter { object.id == "sun" ? [.planet, .dwarfPlanet].contains($0.kind) : true }
        let host = object.parent.flatMap { store.object($0) }
        if !children.isEmpty || !(object.rings ?? []).isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                SectionTitle(object.id == "sun" ? "Worlds around it" : object.kind == .star ? "Its planets" : (object.rings ?? []).isEmpty ? "Moons" : children.isEmpty ? "Rings" : "Moons and rings")
                if !children.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: Theme.Space.l) { ForEach(children) { ObjectTile(object: $0) } }.padding(.horizontal, Theme.Space.l)
                    }
                    .scrollIndicators(.hidden).padding(.horizontal, -Theme.Space.l)
                    if let n = object.physical?.knownMoons, n > children.count { Text("\(children.count) of \(n) known moons are shown here.").font(.footnote).foregroundStyle(Theme.secondary) }
                }
                if let rings = object.rings, !rings.isEmpty {
                    ForEach(rings, id: \.name) { r in
                        HStack { Text(r.name); Spacer(); Text(Say.distance(km: r.outerKm - r.innerKm, miles: prefs.miles) + " wide").foregroundStyle(Theme.secondary) }.font(.subheadline).accessibilityElement(children: .combine)
                    }
                }
            }
        }
        if let host, object.kind == .moon || object.kind == .exoplanet {
            NavigationLink(value: Route.world(host.id)) { HStack { Portrait(object: host, size: 44); Text("Goes around \(host.nameInSentence)"); Spacer(); Image(systemName: "chevron.right").foregroundStyle(Theme.secondary) }.padding(Theme.Space.m).card() }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var missions: some View {
        let all = store.missions(to: object.id)
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SectionTitle("Missions")
                ForEach(showsAllMoons ? all : Array(all.suffix(5).reversed())) { m in
                    NavigationLink(value: Route.mission(m.id)) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) { Text(m.name).font(.headline); Text(m.highlight ?? m.summary ?? "").font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.leading) }
                            Spacer()
                            Text(String((m.launched ?? "").prefix(4))).font(.subheadline).monospacedDigit().foregroundStyle(Theme.secondary)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Theme.line)
                }
                if all.count > 5 { Button(showsAllMoons ? "Show fewer" : "Show all \(all.count)") { withAnimation(Theme.panel) { showsAllMoons.toggle() } }.frame(minHeight: 44) }
            }
        }
    }

    @ViewBuilder private var compare: some View {
        let others = ["earth", "moon", "jupiter", "sun", "mars"].filter { $0 != object.id }.compactMap(store.object)
        if object.radiusKm != nil, isGlobe {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SectionTitle("Compare")
                Flow {
                    ForEach(others) { o in NavigationLink(value: Route.compare(object.id, o.id)) { Text("With \(o.nameInSentence)") }.buttonStyle(.bordered).controlSize(.large) }
                }
            }
        }
    }

    @ViewBuilder private var related: some View {
        let list = (object.related ?? []).compactMap { store[$0] }.filter { if case .mission = $0 { false } else { true } }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionTitle("Keep exploring")
                ForEach(list) { r in Button { explorer.open(r.id) } label: { RecordRow(record: r) }.buttonStyle(.plain) }
            }
        }
    }
}

struct PlaceCard: View {
    @Environment(Preferences.self) private var prefs
    let feature: SpaceObject.Feature
    let object: SpaceObject
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.name).font(.headline).foregroundStyle(object.palette.glow)
                Text(feature.text(miles: prefs.miles) ?? Say.sentence(feature.type ?? "place")).font(.subheadline)
                if let d = feature.diameterKm { Text(Say.distance(km: d, miles: prefs.miles) + " across").font(.footnote).foregroundStyle(Theme.secondary) }
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
        .padding(.leading, Theme.Space.l).padding(.vertical, Theme.Space.m)
        .background(Theme.raised.opacity(0.95), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .accessibilityElement(children: .contain)
    }
}

struct ObjectTile: View {
    let object: SpaceObject
    var body: some View {
        NavigationLink(value: Route.world(object.id)) {
            VStack(spacing: 6) {
                Portrait(object: object, size: 84)
                Text(object.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(Theme.sunlight)
            }
            .frame(width: 100).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The layers of a world as a labelled slice.
struct CrossSection: View {
    let object: SpaceObject
    let layers: [SpaceObject.Layer]
    @State private var chosen: String?
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let sorted = layers.sorted { $0.outerRadiusFraction > $1.outerRadiusFraction }
        let shape = Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            for l in sorted {
                let q = r * l.outerRadiusFraction, box = CGRect(x: c.x - q, y: c.y - q, width: q * 2, height: q * 2)
                ctx.fill(Path(ellipseIn: box), with: .color(Color(hex: l.color ?? object.color).opacity(chosen == nil || chosen == l.name ? 1 : 0.35)))
                ctx.stroke(Path(ellipseIn: box), with: .color(chosen == l.name ? Theme.sunlight : .black.opacity(0.5)), lineWidth: chosen == l.name ? 3 : 1)
            }
        }
        .frame(width: 170, height: 170).accessibilityHidden(true)
        let list = VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(sorted, id: \.name) { l in
                Button { withAnimation(Theme.tap) { chosen = chosen == l.name ? nil : l.name }; SoundStage.shared.play(.tick) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        Circle().fill(Color(hex: l.color ?? object.color)).overlay(Circle().stroke(Theme.secondary, lineWidth: 1)).frame(width: 13, height: 13)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.name).font(.subheadline.weight(.semibold))
                            if let n = l.note { Text(n).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.leading) }
                        }
                    }
                    .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        if type.isAccessibilitySize { VStack(alignment: .leading) { shape; list } } else { HStack(alignment: .center, spacing: Theme.Space.l) { shape; list } }
    }
}
