import SwiftUI
import simd

/// The printed atlas: flat circles on the chosen world's colour.
struct FlatMapView: View {
    enum Layout: String, CaseIterable, Identifiable { case order = "Order", size = "Size", distance = "Distance"; var id: String { rawValue } }
    @Environment(Explorer.self) private var explorer
    @State private var layout = Layout.order

    var body: some View {
        let o = explorer.selected ?? explorer.store.object("sun")!
        ZStack {
            o.palette.field.ignoresSafeArea()
            VStack(spacing: Theme.Space.m) {
                Picker("Layout", selection: $layout) { ForEach(Layout.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .environment(\.colorScheme, o.palette.inkHex == "#FFFFFF" ? .dark : .light)
                    .padding(.horizontal, Theme.Space.l)
                switch layout {
                case .order: FlatOrder(ink: o.palette.ink)
                case .size: FlatSizes(ink: o.palette.ink)
                case .distance: FlatDistances(ink: o.palette.ink)
                }
                SelectionCard(object: o).padding(.horizontal, Theme.Space.l)
            }
            .padding(.vertical, Theme.Space.s)
        }
        .animation(Theme.fade, value: explorer.selection)
    }
}

private struct FlatDot: Identifiable { var id: String; var name: String; var point: CGPoint; var radius: CGFloat; var color: Color; var label = CGPoint.zero }

/// Orbits seen from above, evenly spread so that every one can be seen. Each planet is on its true side of the Sun.
private struct FlatOrder: View {
    @Environment(Explorer.self) private var explorer
    let ink: Color
    private var bodies: [SpaceObject] { explorer.store.planets + ["ceres", "pluto"].compactMap(explorer.store.object) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: explorer.rate == 0)) { _ in
            GeometryReader { g in
                let dots = place(in: g.size), c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                ZStack {
                    Canvas { ctx, _ in
                        for d in dots where d.id != "sun" {
                            let r = hypot(d.point.x - c.x, d.point.y - c.y)
                            let dash: [CGFloat] = ["ceres", "pluto"].contains(d.id) ? [3, 5] : []
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(ink.opacity(d.id == explorer.selection ? 1 : 0.45)),
                                       style: StrokeStyle(lineWidth: d.id == explorer.selection ? 2.5 : 1.2, dash: dash))
                        }
                        for d in dots {
                            let box = CGRect(x: d.point.x - d.radius, y: d.point.y - d.radius, width: d.radius * 2, height: d.radius * 2)
                            ctx.fill(Path(ellipseIn: box), with: .color(d.color))
                            ctx.stroke(Path(ellipseIn: box), with: .color(ink), lineWidth: d.id == explorer.selection ? 3 : 1.5)
                        }
                    }
                    .accessibilityHidden(true)
                    ForEach(dots) { d in FlatButton(dot: d, ink: ink) }
                }
            }
        }
    }
    private func place(in size: CGSize) -> [FlatDot] {
        let outer = min(size.width, size.height) / 2 - 22, c = CGPoint(x: size.width / 2, y: size.height / 2), jd = OrbitMath.julianDate(explorer.date)
        let list = bodies.compactMap { o in o.orbit.flatMap { OrbitMath.elements($0, at: jd) }.map { (o, $0) } }.sorted { $0.1.a < $1.1.a }
        var dots = [FlatDot(id: "sun", name: "Sun", point: c, radius: 15, color: Color(hex: "#FFC53D"))]
        for (i, (o, el)) in list.enumerated() {
            let p = OrbitMath.position(el), a = atan2(p.y, p.x), r = 32 + (outer - 32) * CGFloat(i) / CGFloat(max(list.count - 1, 1))
            let big: CGFloat = (o.radiusKm ?? 0) > 20_000 ? 12 : (o.radiusKm ?? 0) > 4_000 ? 8 : 6
            dots.append(FlatDot(id: o.id, name: o.name, point: CGPoint(x: c.x + r * cos(a), y: c.y - r * sin(a)), radius: big, color: Color(hex: o.color)))
        }
        // Names go where they cover nothing: below, right, left or above.
        var taken = dots.map { CGRect(x: $0.point.x - $0.radius, y: $0.point.y - $0.radius, width: $0.radius * 2, height: $0.radius * 2) }
        for i in dots.indices {
            let d = dots[i], w = CGFloat(d.name.count) * 7.6, h: CGFloat = 17, out = d.radius + 5
            let spots = [CGPoint(x: 0, y: out + h / 2), CGPoint(x: out + w / 2, y: 0), CGPoint(x: -out - w / 2, y: 0), CGPoint(x: 0, y: -out - h / 2)]
            func box(_ s: CGPoint) -> CGRect { CGRect(x: d.point.x + s.x - w / 2, y: d.point.y + s.y - h / 2, width: w, height: h) }
            let free = spots.first { s in let b = box(s); return b.minX > 2 && b.maxX < size.width - 2 && !taken.contains { $0.intersects(b) } } ?? spots[0]
            dots[i].label = free
            taken.append(box(free))
        }
        return dots
    }
}

private struct FlatButton: View {
    @Environment(Explorer.self) private var explorer
    let dot: FlatDot
    let ink: Color
    var body: some View {
        Button { explorer.selection == dot.id ? explorer.open(dot.id) : explorer.select(dot.id); SoundStage.shared.play(.select) } label: {
            Color.clear.frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .center) {
            Text(dot.name).font(.footnote.weight(explorer.selection == dot.id ? .bold : .medium)).foregroundStyle(ink).fixedSize().offset(x: dot.label.x, y: dot.label.y).allowsHitTesting(false)
        }
        .position(dot.point)
        .accessibilityLabel(dot.name)
        .accessibilityAddTraits(explorer.selection == dot.id ? .isSelected : [])
    }
}

/// True relative sizes, side by side.
private struct FlatSizes: View {
    @Environment(Explorer.self) private var explorer
    let ink: Color
    var body: some View {
        GeometryReader { g in
            let sun = explorer.store.object("sun"), list = explorer.store.planets + ["moon", "pluto", "ceres"].compactMap(explorer.store.object)
            let scale = (g.size.height - 70) / 2 / 69_911.0
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .center, spacing: 26) {
                        if let sun {
                            // Only the edge of the Sun fits.
                            item(sun, width: 90) {
                                let r = 695_700 * scale
                                Circle().fill(Color(hex: "#FFC53D")).overlay(Circle().stroke(ink, lineWidth: 1.5)).frame(width: r * 2, height: r * 2).offset(x: 45 - r).frame(width: 90, height: g.size.height - 60, alignment: .center).clipped()
                            }
                        }
                        ForEach(list) { o in
                            let r = max((o.radiusKm ?? 1000) * scale, 2)
                            item(o, width: max(r * 2, 64)) { FlatPlanet(object: o, radius: r, ink: ink, isSelected: o.id == explorer.selection) }.id(o.id)
                        }
                    }
                    .padding(.horizontal, Theme.Space.l)
                    .frame(height: g.size.height)
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(explorer.selection, anchor: .center) }
            }
        }
    }
    private func item(_ o: SpaceObject, width: CGFloat, @ViewBuilder _ shape: () -> some View) -> some View {
        Button { explorer.selection == o.id ? explorer.open(o.id) : explorer.select(o.id); SoundStage.shared.play(.select) } label: {
            VStack(spacing: 8) {
                shape()
                Text(o.name).font(.footnote.weight(o.id == explorer.selection ? .bold : .medium)).foregroundStyle(ink).fixedSize()
            }
            .frame(minWidth: width, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(o.name)
        .accessibilityValue(AnswerEngine(store: explorer.store, index: explorer.index, miles: explorer.prefs.miles).attribute(.size, of: o.id)?.text ?? "")
    }
}

/// A planet as a flat print: one colour, simple bands, a plain ring.
struct FlatPlanet: View {
    let object: SpaceObject
    let radius: CGFloat
    let ink: Color
    var isSelected = false
    var body: some View {
        let ringed = object.id == "saturn", w = radius * (ringed ? 4.7 : 2) + 6
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), box = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
            let ring = Path(ellipseIn: CGRect(x: c.x - radius * 2.05, y: c.y - radius * 0.55, width: radius * 4.1, height: radius * 1.1))
            if ringed { ctx.stroke(ring, with: .color(ink.opacity(0.9)), lineWidth: radius * 0.34); ctx.stroke(ring, with: .color(Color(hex: "#EFDCA6")), lineWidth: radius * 0.30) }
            ctx.fill(Path(ellipseIn: box), with: .color(Color(hex: object.color)))
            if (object.radiusKm ?? 0) > 20_000 {
                var inner = ctx
                inner.clip(to: Path(ellipseIn: box))
                for (y, h) in [(-0.55, 0.16), (-0.18, 0.22), (0.30, 0.18), (0.62, 0.10)] { inner.fill(Path(CGRect(x: box.minX, y: c.y + radius * y, width: radius * 2, height: radius * h)), with: .color(ink.opacity(0.14))) }
            }
            ctx.stroke(Path(ellipseIn: box), with: .color(ink), lineWidth: isSelected ? 3 : 1.5)
            if ringed {
                var front = ctx
                front.clip(to: Path(CGRect(x: 0, y: c.y, width: size.width, height: size.height)))
                front.stroke(ring, with: .color(ink.opacity(0.9)), lineWidth: radius * 0.34)
                front.stroke(ring, with: .color(Color(hex: "#EFDCA6")), lineWidth: radius * 0.30)
            }
        }
        .frame(width: w, height: radius * 2 + 6)
        .accessibilityHidden(true)
    }
}

/// True spacing on a line, with the time light takes.
private struct FlatDistances: View {
    @Environment(Explorer.self) private var explorer
    let ink: Color
    private let pointsPerAu: CGFloat = 170
    var body: some View {
        let list = (explorer.store.planets + ["ceres", "pluto"].compactMap(explorer.store.object)).compactMap { o in o.orbit?.semiMajorAxisAu.map { (o, CGFloat($0)) } }.sorted { $0.1 < $1.1 }
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(ink).frame(width: 40 * pointsPerAu, height: 1.5).offset(x: 40)
                        Button { explorer.select("sun") } label: { Circle().fill(Color(hex: "#FFC53D")).overlay(Circle().stroke(ink, lineWidth: 1.5)).frame(width: 56, height: 56) }.buttonStyle(.plain).offset(x: 12).accessibilityLabel("Sun")
                        ForEach(list, id: \.0.id) { o, au in
                            Button { explorer.selection == o.id ? explorer.open(o.id) : explorer.select(o.id); SoundStage.shared.play(.select) } label: {
                                VStack(spacing: 10) {
                                    Text(o.name).font(.headline)
                                    Circle().fill(Color(hex: o.color)).overlay(Circle().stroke(ink, lineWidth: o.id == explorer.selection ? 3 : 1.5)).frame(width: 26, height: 26)
                                    VStack(spacing: 2) {
                                        Text(Say.distance(km: Double(au) * OrbitMath.kmPerAu, miles: explorer.prefs.miles))
                                        Text("Light takes \(Say.lightTime(km: Double(au) * OrbitMath.kmPerAu))")
                                    }
                                    .font(.footnote)
                                }
                                .multilineTextAlignment(.center).foregroundStyle(ink).frame(width: 130).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: 40 + au * pointsPerAu - 65, y: au < 2 ? (o.id == "venus" || o.id == "mars" ? 84 : -84) : 14)
                            .id(o.id)
                        }
                    }
                    .frame(width: 41 * pointsPerAu, height: g.size.height, alignment: .leading)
                }
                .scrollIndicators(.visible)
                .overlay(alignment: .topLeading) { Text("Distances from the Sun, all to the same scale. Scroll to reach Pluto.").font(.footnote).foregroundStyle(ink).padding(.horizontal, Theme.Space.l) }
            }
        }
    }
}
