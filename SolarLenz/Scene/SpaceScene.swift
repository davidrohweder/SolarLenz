import RealityKit
import UIKit

/// One selectable thing in the map.
final class MapNode {
    let object: SpaceObject
    let entity: Entity
    let world: World?
    /// Radius in scene units before any enlargement.
    var radius: Float
    /// Lower numbers keep their label when space is tight.
    let rank: Int
    var boost: Float = 1
    var position: SIMD3<Float> { entity.position(relativeTo: nil) }
    var size: Float { radius * boost }

    init(_ object: SpaceObject, entity: Entity, world: World?, radius: Float, rank: Int) {
        (self.object, self.entity, self.world, self.radius, self.rank) = (object, entity, world, radius, rank)
    }
}

/// Everything on the map, one stage for each step of the Scale. Used by the 3D map and by the table-top in AR.
final class SpaceScene {
    enum Stage: CaseIterable { case solar, stars, galaxy, universe
        init(_ step: ScaleStep) { self = switch step { case .inner, .solarSystem: .solar; case .stars: .stars; case .galaxy: .galaxy; case .universe: .universe } }
    }

    let root = Entity()
    let store: ContentStore
    private(set) var stage: Stage
    private var roots: [Stage: Entity] = [:]
    private var nodes: [Stage: [String: MapNode]] = [:]
    private var built: Set<Stage> = []
    private var fades: [(entity: Entity, from: Float, to: Float, zoomFrom: Float, zoomTo: Float, elapsed: Float, seconds: Float)] = []
    private var placedJD = 0.0
    private(set) var orbits: [Path] = []
    private(set) var orbitVersion = 0
    var enlargement: Float = 1 { didSet { if enlargement != oldValue { resize() } } }
    var trueSizes = false { didSet { if trueSizes != oldValue { resize() } } }

    /// A line on the map, starting at the body and running back the way it came.
    struct Path { var id: String; var points: [SIMD3<Float>]; var closed: Bool; /// Dwarf planets, whose tilted paths would hide the planets'.
        var isFaint: Bool }

    init(store: ContentStore = .shared, step: ScaleStep) {
        self.store = store
        stage = Stage(step)
        for s in Stage.allCases {
            let e = Entity()
            e.isEnabled = s == stage
            root.addChild(e)
            roots[s] = e
        }
        build(stage)
    }

    var current: [MapNode] { Array(nodes[stage]!.values) }
    func node(_ id: String) -> MapNode? { nodes[stage]?[id] }

    // MARK: Squeezing distances

    /// Planets are squeezed towards each other so that Mercury and Pluto fit one screen. Directions stay true.
    static func squeeze(_ au: SIMD3<Double>) -> SIMD3<Float> {
        let r = simd_length(au)
        return r < 1e-9 ? .zero : OrbitMath.scene(au / r) * Float(10 * pow(r, 0.42))
    }
    static func squeezeStars(_ ly: Double) -> Float { Float(9 * log(1 + ly / 4)) }
    static func squeezeUniverse(_ ly: Double) -> Float { Float(8 * max(0.6, log10(ly / 10_000))) }

    private static func radius(_ o: SpaceObject) -> Float {
        if o.id == "sun" { return 2.1 }
        let earths = (o.radiusKm ?? 300) / 6371
        return Float(max(0.06, 0.55 * pow(earths, o.kind == .moon ? 0.55 : 0.42)))
    }
    /// On the same scale as the Sun.
    private static func trueRadius(_ o: SpaceObject) -> Float { Float((o.radiusKm ?? 1) / 695_700 * 2.1) }

    private func resize() {
        for n in nodes[.solar]?.values.map({ $0 }) ?? [] {
            n.radius = trueSizes ? Self.trueRadius(n.object) : Self.radius(n.object)
            n.boost = trueSizes ? 1 : n.object.id == "sun" ? 1 + (enlargement - 1) * 0.5 : enlargement
            n.entity.scale = .one * n.size
        }
        placedJD = 0
    }

    // MARK: Building

    private func build(_ s: Stage) {
        guard built.insert(s).inserted else { return }
        nodes[s] = [:]
        switch s {
        case .solar: buildSolar()
        case .stars: buildStars()
        case .galaxy: buildGalaxy()
        case .universe: buildUniverse()
        }
    }

    private func add(_ n: MapNode, to s: Stage) {
        roots[s]!.addChild(n.entity)
        n.entity.scale = .one * n.size
        nodes[s]![n.object.id] = n
    }

    private func buildSolar() {
        for o in store.objects where Stage(Explorer.scale(for: o, store: store)) == .solar {
            if o.kind == .region { addRegion(o); continue }
            guard o.id == "sun" || o.orbit != nil else { continue }
            let w = World(o)
            let rank = switch o.kind { case .star: 0; case .planet: 1; case .dwarfPlanet: 2; case .moon: 3; default: 4 }
            add(MapNode(o, entity: w.root, world: w, radius: Self.radius(o), rank: rank), to: .solar)
            if rank < 2 { Task { await w.load() } }
        }
        resize()
    }

    private func addRegion(_ o: SpaceObject) {
        let label = Entity()
        var spot = SIMD3<Float>(0, 0, 0)
        if let inner = o.region?.innerAu, let outer = o.region?.outerAu, inner > 0 {
            var rng = SeededRandom(o.id)
            let isTrojan = o.id.contains("trojan"), far = inner > 10
            let count = far ? 1500 : 1100
            var specks: [MeshFactory.Speck] = []
            for _ in 0..<count {
                let r = rng.next(in: inner...outer)
                var a = rng.next(in: 0...(2 * .pi))
                if isTrojan { a = (Bool.random(using: &rng) ? 1 : -1) * .pi / 3 + (rng.next(in: -1...1) + rng.next(in: -1...1)) * 0.22 }
                let tilt = (rng.next(in: -1...1) + rng.next(in: -1...1)) * (far ? 0.10 : 0.07)
                specks.append(.init(position: Self.squeeze([r * cos(a), r * sin(a), r * tilt]), size: Float(rng.next(in: 0.025...0.06)) * (far ? 2.2 : 1.1), shade: Float(rng.next(in: 0.4...0.9))))
            }
            let cloud = specksEntity(specks, eye: nil, opacity: o.region?.shape == "shell" ? 0.25 : 0.5)
            roots[.solar]!.addChild(cloud)
            if isTrojan { trojans = cloud }
            let angle = Double(SeededRandom(o.id).peek() % 628) / 100
            let r = (inner + outer) / 2
            spot = Self.squeeze([r * cos(angle), r * sin(angle), 0])
        } else if let outer = o.region?.outerAu {
            // A bubble around everything is named at its edge, not on the Sun.
            spot = Self.squeeze([0, -outer, 0])
        }
        label.position = spot
        add(MapNode(o, entity: label, world: nil, radius: 0.35, rank: 5), to: .solar)
        if isTrojanRegion(o) { trojanLabel = label }
    }
    private func isTrojanRegion(_ o: SpaceObject) -> Bool { o.id.contains("trojan") }
    private var trojans: Entity?, trojanLabel: Entity?

    private func specksEntity(_ specks: [MeshFactory.Speck], eye: SIMD3<Float>?, opacity: Float, additive: Bool = true) -> Entity {
        let e = ModelEntity()
        guard let mesh = MeshFactory.specks(specks, eye: eye) else { return e }
        Task {
            guard let t = await MaterialLibrary.shared.texture("dots", draw: { Painter.dots(Painter.starColors) }) else { return }
            e.model = ModelComponent(mesh: mesh, materials: [await World.additive(t, opacity: opacity)])
        }
        return e
    }

    private func buildStars() {
        // Our own Sun in the middle.
        var list = store.objects.filter { Stage(Explorer.scale(for: $0, store: store)) == .stars && $0.kind != .region && $0.sky?.distanceLy != nil }
        if let sun = store.object("sun") { list.append(sun) }
        var used: [String: Int] = [:]
        for o in list {
            let isStar = o.kind != .exoplanet
            let w = World(o)
            let radius: Float = isStar ? Float(min(1.1, 0.32 * pow(o.physical?.radiusSolar ?? 0.8, 0.22))) : Float(min(0.16, 0.07 * pow((o.radiusKm ?? 6371) / 6371, 0.35)))
            let rank = o.id == "sun" ? 0 : isStar ? ((o.sky?.magnitude ?? 5) < 1.5 || (o.sky?.distanceLy ?? 99) < 12 ? 1 : 2) : 3
            let n = MapNode(o, entity: w.root, world: w, radius: radius, rank: rank)
            if let s = o.sky, let ly = s.distanceLy, o.id != "sun" {
                var p = OrbitMath.scene(OrbitMath.direction(raDeg: s.raDeg, decDeg: s.decDeg)) * Self.squeezeStars(ly)
                if !isStar {
                    // Planets sit in a row beside their star.
                    let host = o.parent ?? "\(s.raDeg)", k = used[host, default: 0]
                    used[host] = k + 1
                    let a = Float(k) * 2.4
                    p += SIMD3(cos(a), 0.15, sin(a)) * (0.75 + Float(k) * 0.24)
                }
                w.root.position = p
            }
            add(n, to: .stars)
            if rank < 2 { Task { await w.load() } }
        }
        // Lines down to the plane help the eye judge depth.
        if let cloud = store.object("oort-cloud") {
            var rng = SeededRandom("oort")
            let specks = (0..<700).map { _ in MeshFactory.Speck(position: rng.unitVector() * Float(rng.next(in: 1.5...2.3)), size: 0.022, shade: 0.2) }
            roots[.stars]!.addChild(specksEntity(specks, eye: nil, opacity: 0.4))
            let e = Entity()
            e.position = [0, 1.9, 0]
            add(MapNode(cloud, entity: e, world: nil, radius: 0.3, rank: 4), to: .stars)
        }
    }

    /// Thousand-light-year units, with the Milky Way's centre at the origin and the Sun 26.7 units out.
    static let sunInGalaxy = SIMD3<Float>(26.7, 0, 0)
    static func galactic(_ s: SpaceObject.Sky) -> SIMD3<Float> {
        let d = OrbitMath.direction(raDeg: s.raDeg, decDeg: s.decDeg)
        let up = OrbitMath.direction(raDeg: 192.859, decDeg: 27.128), centre = OrbitMath.direction(raDeg: 266.405, decDeg: -28.936)
        let side = simd_cross(up, centre), r = (s.distanceLy ?? 0) / 1000
        return sunInGalaxy + SIMD3(Float(-simd_dot(d, centre) * r), Float(simd_dot(d, up) * r), Float(simd_dot(d, side) * r))
    }

    private func buildGalaxy() {
        var rng = SeededRandom("milky way")
        var specks: [MeshFactory.Speck] = []
        func gauss() -> Double { (rng.next(in: -1...1) + rng.next(in: -1...1) + rng.next(in: -1...1)) / 1.7 }
        let pitch = tan(12.5 * Double.pi / 180)
        for i in 0..<9000 {
            var x = 0.0, z = 0.0, y = 0.0, shade = 0.0, size = 0.0
            if i < 2100 {
                // Bar and bulge: old, warm stars.
                let r = abs(gauss()) * 9, a = rng.next(in: 0...(2 * .pi))
                let bx = r * cos(a) * 1.35, bz = r * sin(a) * 0.62, t = -27.0 * .pi / 180
                (x, z, y) = (bx * cos(t) - bz * sin(t), bx * sin(t) + bz * cos(t), gauss() * 2.6 * exp(-r / 8))
                (shade, size) = (rng.next(in: 0.62...0.92), rng.next(in: 0.10...0.26))
            } else {
                let r = 9 + 43 * pow(rng.next(in: 0...1), 0.8)
                let arm = Double(i % 4) * .pi / 2 + (i % 2 == 0 ? 0 : 0.18), spread = i % 5 == 0 ? 1.6 : 0.30
                let a = arm + log(r / 9) / pitch + gauss() * spread * (9 / r + 0.35)
                (x, z, y) = (r * cos(a), -r * sin(a), gauss() * 0.7)
                (shade, size) = (i % 5 == 0 ? rng.next(in: 0.45...0.8) : rng.next(in: 0.0...0.42), rng.next(in: 0.08...0.24) * (1.15 - r / 90))
            }
            specks.append(.init(position: [Float(x), Float(y), Float(z)], size: Float(size), shade: Float(shade)))
        }
        roots[.galaxy]!.addChild(specksEntity(specks, eye: [0, 400, 0], opacity: 0.85))
        // Soft light between the stars.
        let haze = ModelEntity()
        haze.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        roots[.galaxy]!.addChild(haze)
        Task {
            guard let t = await MaterialLibrary.shared.texture("haze", draw: { Painter.glow(UIColor(hex: "#FFDDA8"), core: 0.02) }) else { return }
            haze.model = ModelComponent(mesh: .generatePlane(width: 62, height: 62), materials: [await World.additive(t, opacity: 0.55)])
        }

        for o in store.objects where Stage(Explorer.scale(for: o, store: store)) == .galaxy {
            if o.id == "milky-way" {
                let e = Entity()
                e.position = [-16, 3, 14]
                add(MapNode(o, entity: e, world: nil, radius: 1, rank: 1), to: .galaxy)
            } else if let s = o.sky {
                let p = o.id == "sagittarius-a-star" ? SIMD3<Float>.zero : Self.galactic(s)
                add(picture(o, at: p, size: o.kind == .nebula ? 0.75 : 0.65, rank: o.kind == .blackHole ? 1 : 2), to: .galaxy)
            }
        }
        if let sun = store.object("sun") {
            let w = World(sun)
            w.root.position = Self.sunInGalaxy
            add(MapNode(sun, entity: w.root, world: w, radius: 0.22, rank: 0), to: .galaxy)
            Task { await w.load() }
        }
    }

    /// A deep-space object drawn as a glowing picture that always faces us.
    private func picture(_ o: SpaceObject, at p: SIMD3<Float>, size: Float, rank: Int) -> MapNode {
        let e = Entity(), card = ModelEntity()
        e.name = o.id
        e.position = p
        card.components.set(BillboardComponent())
        e.addChild(card)
        if let path = MediaStore.shared.visual(o.id)?.art {
            Task {
                guard let t = await MaterialLibrary.shared.texture("card-\(path)", draw: { Painter.vignette(path, color: UIColor(hex: o.color)) }) else { return }
                card.model = ModelComponent(mesh: .generatePlane(width: 2, height: 2), materials: [await World.additive(t)])
            }
        } else {
            Task {
                guard let t = await MaterialLibrary.shared.texture("glow-\(o.color)", draw: { Painter.glow(UIColor(hex: o.color)) }) else { return }
                card.model = ModelComponent(mesh: .generatePlane(width: 2, height: 2), materials: [await World.additive(t)])
            }
        }
        return MapNode(o, entity: e, world: nil, radius: size, rank: rank)
    }

    private func buildUniverse() {
        // The cosmic web: galaxies strung along threads between nearby knots.
        var rng = SeededRandom("cosmic web")
        let knots = (0..<120).map { _ in rng.unitVector() * Float(58 * pow(rng.next(in: 0.12...1), 0.45)) }
        var specks: [MeshFactory.Speck] = []
        for (i, a) in knots.enumerated() {
            let near = knots.enumerated().filter { $0.offset != i }.sorted { simd_distance($0.element, a) < simd_distance($1.element, a) }.prefix(3)
            for (_, b) in near {
                let bend = rng.unitVector() * simd_distance(a, b) * 0.16
                for _ in 0..<22 {
                    let t = Float(rng.next(in: 0...1)), wide = 0.5 + 1.1 * abs(t - 0.5) * 2
                    specks.append(.init(position: a + (b - a) * t + bend * sin(t * .pi) + rng.unitVector() * wide * Float(rng.next(in: 0...1)),
                                        size: Float(rng.next(in: 0.05...0.17)), shade: Float(rng.next(in: 0...0.95))))
                }
            }
        }
        roots[.universe]!.addChild(specksEntity(specks, eye: nil, opacity: 0.55))
        var spare = 0
        for o in store.objects where Stage(Explorer.scale(for: o, store: store)) == .universe || o.id == "milky-way" {
            var p = SIMD3<Float>.zero
            if o.id != "milky-way" {
                if let s = o.sky, let ly = s.distanceLy, ly > 0 { p = OrbitMath.scene(OrbitMath.direction(raDeg: s.raDeg, decDeg: s.decDeg)) * Self.squeezeUniverse(ly) } else {
                    // Things all around us have no single direction, so they stand to one side.
                    let far: [String: Float] = ["local-group": 13, "laniakea": 33, "cosmic-web": 44, "cosmic-microwave-background": 54, "observable-universe": 56]
                    let a = Float(spare) * 1.3 + 0.6
                    spare += 1
                    p = SIMD3(cos(a), 0.35 - 0.2 * Float(spare), sin(a)) * (far[o.id] ?? 40)
                }
            }
            let size: Float = o.kind == .cosmicStructure ? 3.2 : o.id == "milky-way" ? 2.2 : 1.7
            add(picture(o, at: p, size: size, rank: o.id == "milky-way" ? 0 : o.id == "andromeda-galaxy" ? 1 : o.kind == .cosmicStructure ? 2 : 3), to: .universe)
        }
    }

    // MARK: Moving between steps

    func show(_ step: ScaleStep, animated: Bool) {
        let next = Stage(step)
        guard next != stage else { return }
        build(next)
        let outward = Stage.allCases.firstIndex(of: next)! > Stage.allCases.firstIndex(of: stage)!
        let old = roots[stage]!, new = roots[next]!
        stage = next
        orbitVersion += 1
        fades.removeAll { f in if f.entity === old || f.entity === new { return true }; if f.to == 0 { f.entity.isEnabled = false }; return false }
        new.isEnabled = true
        guard animated else {
            old.isEnabled = false
            new.scale = .one
            new.components.remove(OpacityComponent.self)
            return
        }
        // Leaving home, it shrinks to a point while the wider view closes in around it. Coming back does the reverse.
        fades.append((old, 1, 0, 1, outward ? 0.12 : 5, 0, 0.9))
        fades.append((new, 0, 1, outward ? 5 : 0.12, 1, 0, 1.2))
    }
    var isChangingStage: Bool { !fades.isEmpty }

    func update(_ dt: Float) {
        for i in fades.indices {
            fades[i].elapsed += dt
            let f = fades[i], t = min(f.elapsed / f.seconds, 1), s = t * t * (3 - 2 * t)
            f.entity.components.set(OpacityComponent(opacity: f.from + (f.to - f.from) * s))
            f.entity.scale = .one * exp(log(f.zoomFrom) + (log(f.zoomTo) - log(f.zoomFrom)) * s)
            if t >= 1 {
                f.entity.components.remove(OpacityComponent.self)
                f.entity.scale = .one
                f.entity.isEnabled = f.to > 0
            }
        }
        fades.removeAll { $0.elapsed >= $0.seconds }
    }

    // MARK: Where things are

    /// Puts every body where it is at `date`. Cheap to call each frame: it does nothing until the date has moved enough to see.
    func place(at date: Date, force: Bool = false) {
        let jd = OrbitMath.julianDate(date)
        guard stage == .solar, force || abs(jd - placedJD) > 0.0008 else { return }
        placedJD = jd
        let list = nodes[.solar]!
        for n in list.values where n.object.kind != .moon {
            guard let orbit = n.object.orbit else { continue }
            guard n.object.parent == "sun" || orbit.frame == "ecliptic" else { continue }
            if let p = OrbitMath.position(orbit, at: jd) { n.entity.position = Self.squeeze(p) }
            if let pole = n.object.pole { n.world?.spin.orientation = OrbitMath.orientation(pole, at: jd) } else if let h = n.object.physical?.rotationHours, h != 0 {
                n.world?.spin.orientation = simd_quatf(angle: Float((n.object.physical?.axialTiltDeg ?? 0) * .pi / 180), axis: [0, 0, 1])
                    * simd_quatf(angle: Float(((jd - OrbitMath.j2000) * 24 / h).truncatingRemainder(dividingBy: 1) * 2 * .pi), axis: [0, 1, 0])
            }
        }
        for n in list.values where n.object.kind == .moon {
            guard let host = n.object.parent.flatMap({ list[$0] }), let el = n.object.orbit.flatMap({ OrbitMath.elements($0, at: jd) }) else { continue }
            let p = moonOffset(el, of: n, around: host)
            n.entity.position = host.entity.position + p
            // Most moons keep one face towards their planet.
            let toHost = simd_normalize(-p), flat = simd_normalize(SIMD3(toHost.x, 0, toHost.z))
            n.world?.spin.orientation = simd_quatf(angle: atan2(-flat.z, flat.x), axis: [0, 1, 0])
        }
        if let j = list["jupiter"]?.entity.position {
            let turn = simd_quatf(angle: atan2(-j.z, j.x), axis: [0, 1, 0])
            trojans?.orientation = turn
            trojanLabel?.position = turn.act(SIMD3(cos(.pi / 3), 0, -sin(.pi / 3)) * simd_length(j))
        }
        for n in list.values { n.world?.light(from: list["sun"]?.position ?? .zero) }
        rebuildOrbits(jd)
    }

    private func moonOffset(_ el: OrbitMath.Elements, of n: MapNode, around host: MapNode) -> SIMD3<Float> {
        let p = OrbitMath.position(el), r = simd_length(p)
        return turnToEquator(OrbitMath.scene(p / max(r, 1e-12)), n, host) * moonDistance(n, host, stretch: Float(r / max(el.a, 1e-12)))
    }
    private func turnToEquator(_ v: SIMD3<Float>, _ n: MapNode, _ host: MapNode) -> SIMD3<Float> {
        guard n.object.orbit?.frame == "parentEquator", let pole = host.object.pole else { return v }
        return simd_quatf(from: [0, 1, 0], to: simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: pole.raDeg, decDeg: pole.decDeg)))).act(v)
    }
    /// Moons keep their order and their gaps grow outwards, but the whole family fits near its planet.
    private func moonDistance(_ n: MapNode, _ host: MapNode, stretch: Float) -> Float {
        let km = n.object.orbit?.semiMajorAxisKm ?? (n.object.orbit?.semiMajorAxisAu ?? 0.002) * OrbitMath.kmPerAu
        let radii = Float(km / (host.object.radiusKm ?? 1000))
        return host.size * (1.05 + 1.15 * log(max(radii, 1.05)) * 0.95) * (0.9 + 0.1 * stretch) + n.size * 0.5
    }

    private(set) var family: String?
    /// Shows the moons' paths around this body only.
    func showFamily(of id: String?) {
        guard id != family else { return }
        family = id
        for n in nodes[.solar]!.values where n.object.kind == .moon { n.entity.isEnabled = n.object.parent == id }
        placedJD = 0
    }

    private func rebuildOrbits(_ jd: Double) {
        let list = nodes[.solar]!
        orbits = list.values.compactMap { n in
            guard let orbit = n.object.orbit, let el = OrbitMath.elements(orbit, at: jd) else { return nil }
            if n.object.kind == .moon {
                guard n.object.parent == family, let host = list[n.object.parent!] else { return nil }
                let base = host.entity.position
                let points = OrbitMath.path(el, points: 72).map { p -> SIMD3<Float> in
                    let r = simd_length(p)
                    return base + turnToEquator(OrbitMath.scene(p / max(r, 1e-12)), n, host) * moonDistance(n, host, stretch: Float(r / max(el.a, 1e-12)))
                }
                return Path(id: n.object.id, points: points, closed: true, isFaint: false)
            }
            guard n.rank <= 2 || n.object.id == highlighted else { return nil }
            return Path(id: n.object.id, points: OrbitMath.path(el, points: el.e > 0.6 ? 260 : 140).map(Self.squeeze), closed: el.e < 1, isFaint: n.rank >= 2)
        }
        orbitVersion += 1
    }
    /// Comets and asteroids show their path only while they are selected.
    var highlighted: String? { didSet { if highlighted != oldValue { placedJD = 0 } } }

    /// Loads full textures for what is near or chosen.
    func loadDetail(_ ids: Set<String>) { for id in ids { if let w = node(id)?.world, !w.isLoaded { Task { await w.load(); self.placedJD = 0 } } } }
}

extension SeededRandom {
    func peek() -> UInt64 { var copy = self; return copy.next() }
}

/// The real sky around the map: the brightest stars from the catalogue, and the Milky Way's glow.
enum SkyDome {
    struct Star: Sendable { var direction: SIMD3<Float>; var magnitude: Float; var color: Float; var name: String? }

    static let stars: [Star] = {
        struct File: Decodable { var stars: [Row] }
        struct Row: Decodable {
            var ra = 0.0, dec = 0.0, mag = 0.0, bv = 0.6, name: String?
            init(from d: Decoder) throws {
                var c = try d.unkeyedContainer()
                _ = try? c.decode(Double.self)
                ra = try c.decode(Double.self)
                dec = try c.decode(Double.self)
                mag = try c.decode(Double.self)
                if !c.isAtEnd { if try c.decodeNil() {} else { bv = try c.decode(Double.self) } }
                if !c.isAtEnd { name = try? c.decode(String.self) }
            }
        }
        guard let url = MediaStore.shared.url("sky/stars.json"), let f = try? JSONDecoder().decode(File.self, from: Data(contentsOf: url)) else { return [] }
        return f.stars.map { Star(direction: OrbitMath.scene(OrbitMath.direction(raDeg: $0.ra, decDeg: $0.dec)), magnitude: Float($0.mag), color: Float(min(max(($0.bv + 0.2) / 2, 0), 0.99)), name: $0.name) }
    }()

    static func make(radius: Float) -> Entity {
        let root = Entity()
        let specks = stars.map { s in
            MeshFactory.Speck(position: s.direction * radius, size: radius * 0.0011 * pow(1.32, 4.5 - max(s.magnitude, -1)), shade: s.color)
        }
        let points = ModelEntity(), band = ModelEntity()
        root.addChild(points)
        root.addChild(band)
        Task {
            if let mesh = MeshFactory.specks(specks, eye: .zero), let t = await MaterialLibrary.shared.texture("dots", draw: { Painter.dots(Painter.starColors) }) {
                points.model = ModelComponent(mesh: mesh, materials: [await World.additive(t)])
            }
            if let url = MediaStore.shared.url("sky/band.jpg"), let t = await MaterialLibrary.shared.texture(url) {
                var m = await World.additive(t)
                m.faceCulling = .none
                band.model = ModelComponent(mesh: MeshFactory.globe(), materials: [m])
                band.scale = .one * radius * 1.02
            }
        }
        return root
    }
}
