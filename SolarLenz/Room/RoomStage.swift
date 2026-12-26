import ARKit
import Combine
import CoreLocation
import RealityKit
import SwiftUI

/// The camera view: finds a surface, puts worlds on it, and names whatever the phone points at.
@Observable
final class RoomStage: NSObject, ARSessionDelegate, CLLocationManagerDelegate {
    enum Phase { case finding, ready, placed, interrupted }
    struct Edge: Equatable { var name: String; var angle: Double }

    private(set) var phase = Phase.finding
    private(set) var hint: String?
    /// What is under the ring at the centre of the screen.
    private(set) var aimed: String?
    private(set) var aimedName: String?
    private(set) var aimedNote: String?
    private(set) var edge: Edge?
    private(set) var isNearSun = false
    private(set) var takesLong = false
    private(set) var needsLocation = false

    @ObservationIgnored let view: ARView
    @ObservationIgnored let overlay = MapOverlay()
    @ObservationIgnored private let explorer: Explorer
    @ObservationIgnored private let anchor = AnchorEntity(world: .zero)
    @ObservationIgnored private let ring = ModelEntity()
    @ObservationIgnored private let stage = Entity()
    @ObservationIgnored private var updates: (any Cancellable)?
    @ObservationIgnored private var layout = RoomLayout.tabletop
    /// Everything that can be pointed at, with its place in the room and its size.
    @ObservationIgnored private var things: [Thing] = []
    @ObservationIgnored private var world: World?
    @ObservationIgnored private var worlds: [World] = []
    @ObservationIgnored private var dome: Entity?
    @ObservationIgnored private var sky: RealSky?
    @ObservationIgnored private let locator = CLLocationManager()
    @ObservationIgnored private var here: CLLocationCoordinate2D?
    @ObservationIgnored private var spun: Float = 0
    @ObservationIgnored private var size: Float = 1
    @ObservationIgnored private var nudge: Float = 0
    @ObservationIgnored private var surface: SIMD3<Float>?
    @ObservationIgnored private var began = Date.now
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private let isPreview: Bool
    @ObservationIgnored private var lensOn: LensLayer?

    struct Thing { var id: String; var name: String; var entity: Entity; var radius: Float; var rank: Int; var color: UIColor }

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    init(_ explorer: Explorer, preview: Bool = false) {
        self.explorer = explorer
        isPreview = preview
        view = ARView(frame: .zero, cameraMode: preview ? .nonAR : .ar, automaticallyConfigureSession: false)
        super.init()
        overlay.frame = view.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(overlay)
        view.scene.addAnchor(anchor)
        anchor.addChild(stage)
        let lamp = DirectionalLight()
        lamp.light.intensity = 2500
        lamp.look(at: .zero, from: [-1, 2, 1.5], relativeTo: nil)
        anchor.addChild(lamp)
        ring.model = ModelComponent(mesh: MeshFactory.ring(inner: 0.085, outer: 0.1), materials: [UnlitMaterial(color: UIColor(hex: "#FFD27A"))])
        ring.isEnabled = false
        anchor.addChild(ring)
        locator.delegate = self
        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.tick(Float(e.deltaTime)) }
        if preview {
            view.environment.background = .color(UIColor(hex: "#4A4640"))
            let camera = PerspectiveCamera(), eye = AnchorEntity(world: .zero)
            camera.camera.fieldOfViewInDegrees = 62
            camera.look(at: [0, -0.18, -1], from: .zero, relativeTo: nil)
            eye.addChild(camera)
            view.scene.addAnchor(eye)
        } else { view.session.delegate = self }
    }

    func stop() {
        updates?.cancel()
        recovery?.cancel()
        view.session.pause()
        locator.stopUpdatingLocation()
    }

    // MARK: Layouts

    func show(_ next: RoomLayout, restart: Bool = false) {
        let wasSky = layout == .sky
        layout = next
        clear()
        began = .now
        takesLong = false
        if !isPreview {
            let c = ARWorldTrackingConfiguration()
            c.worldAlignment = next == .sky ? .gravityAndHeading : .gravity
            c.planeDetection = next == .sky ? [] : [.horizontal]
            c.environmentTexturing = next == .sky ? .none : .automatic
            if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth), next == .tabletop || next == .oneWorld { c.frameSemantics.insert(.personSegmentationWithDepth) }
            // The Sky layout needs its axes turned to north, which means starting again.
            view.session.run(c, options: restart || wasSky != (next == .sky) ? [.resetTracking, .removeExistingAnchors] : [])
        }
        if next == .sky {
            phase = .ready
            askWhere()
        } else {
            phase = .finding
            if isPreview { place(at: next == .scaleWalk ? [0, 0, -0.6] : [0, -0.42, -1.0]) } else if let surface, !restart, wasSky == false { place(at: surface) }
        }
    }

    func startAgain() { surface = nil; show(layout, restart: true) }

    private func clear() {
        stage.children.removeAll()
        things = []
        world = nil
        worlds = []
        dome = nil
        sky = nil
        (spun, size, nudge) = (0, 1, 0)
        stage.transform = .identity
        overlay.resetLabels()
        (aimed, aimedName, aimedNote, edge, isNearSun) = (nil, nil, nil, nil, false)
    }

    /// Puts the layout where the ring is, or in front of the phone when no surface can be found.
    func placeHere() {
        if ring.isEnabled { place(at: ring.position(relativeTo: nil)) } else {
            let m = view.cameraTransform.matrix, ahead = -SIMD3(m.columns.2.x, 0, m.columns.2.z)
            place(at: view.cameraTransform.translation + simd_normalize(ahead) * 1.1 - [0, 0.35, 0])
        }
    }

    private func place(at p: SIMD3<Float>) {
        surface = p
        clear()
        phase = .placed
        ring.isEnabled = false
        hint = nil
        stage.position = p
        let m = view.cameraTransform.matrix
        switch layout {
        case .tabletop: buildTable()
        case .oneWorld: showWorld(explorer.selection)
        case .scaleWalk:
            // Runs straight ahead, at the height of a table held out in front.
            let ahead = isPreview ? SIMD3<Float>(0, 0, -1) : simd_normalize(SIMD3(-m.columns.2.x, 0, -m.columns.2.z))
            stage.position.y = isPreview ? -0.25 : view.cameraTransform.translation.y - 0.45
            stage.orientation = simd_quatf(from: [0, 0, -1], to: ahead)
            buildWalk()
        case .sky: break
        }
        // Grows into place.
        if !UIAccessibility.isReduceMotionEnabled, !isPreview {
            var t = stage.transform
            let full = t
            t.scale = .one * 0.02
            stage.transform = t
            stage.move(to: full, relativeTo: anchor, duration: 0.6, timingFunction: .easeOut)
        }
        SoundStage.shared.play(.place)
    }

    private func add(_ o: SpaceObject, radius: Float, at p: SIMD3<Float>, rank: Int, to parent: Entity) -> World {
        let w = World(o)
        w.root.position = p
        w.root.scale = .one * radius
        parent.addChild(w.root)
        worlds.append(w)
        things.append(Thing(id: o.id, name: o.name, entity: w.root, radius: radius, rank: rank, color: UIColor(hex: o.palette.glowHex)))
        return w
    }

    /// The Solar System on a table, 80 cm across, with the planets where they are today.
    private func buildTable() {
        let height: Float = 0.10, jd = OrbitMath.julianDate(explorer.date), store = explorer.store
        let list = store.planets.compactMap { o in o.orbit.flatMap { OrbitMath.elements($0, at: jd) }.map { (o, $0) } }
        guard let outer = list.map(\.1.a).max(), let sun = store.object("sun") else { return }
        let k = 0.38 / pow(Float(outer), 0.42)
        func flat(_ p: SIMD3<Double>) -> SIMD3<Float> {
            let r = max(simd_length(p), 1e-9), s = OrbitMath.scene(p / r) * pow(Float(r), 0.42) * k
            return s + [0, height, 0]
        }
        let table = Entity()
        stage.addChild(table)
        let s = add(sun, radius: 0.028, at: [0, height, 0], rank: 0, to: table)
        Task { await s.load() }
        for (o, el) in list {
            let points = OrbitMath.path(el, points: 160).map(flat)
            if let mesh = MeshFactory.tube(points, radius: 0.0007) {
                var m = UnlitMaterial(color: UIColor(hex: o.palette.glowHex))
                m.blending = .transparent(opacity: 0.55)
                table.addChild(ModelEntity(mesh: mesh, materials: [m]))
            }
            let r = 0.0052 * pow(Float((o.radiusKm ?? 6000) / 6371), 0.42)
            let w = add(o, radius: r, at: flat(OrbitMath.position(el)), rank: 1, to: table)
            Task { await w.load() }
        }
        table.addChild(shadow(0.42))
    }

    /// The Sun as a 10 cm ball and everything else to the same scale, planets in one straight line.
    private func buildWalk() {
        let perKm: Float = 0.05 / 695_700, store = explorer.store
        guard let sun = store.object("sun") else { return }
        let s = add(sun, radius: 0.05, at: .zero, rank: 0, to: stage)
        Task { await s.load() }
        var far: Float = 1
        for o in store.planets {
            guard let au = o.orbit?.semiMajorAxisAu, let r = o.radiusKm else { continue }
            far = Float(au * OrbitMath.kmPerAu) * perKm
            let w = add(o, radius: Float(r) * perKm, at: [0, 0, -far], rank: 1, to: stage)
            Task { await w.load() }
        }
        var line = UnlitMaterial(color: UIColor(hex: "#FFF6E8"))
        line.blending = .transparent(opacity: 0.35)
        let bar = ModelEntity(mesh: .generateBox(size: [0.0016, 0.0016, far]), materials: [line])
        bar.position = [0, -0.07, -far / 2]
        stage.addChild(bar)
        hint = "Look around you before you walk"
        Task { try? await Task.sleep(for: .seconds(6)); if self.layout == .scaleWalk { self.hint = nil } }
    }

    /// One globe, 30 cm across, floating above the surface.
    func showWorld(_ id: String) {
        guard layout == .oneWorld, phase == .placed, let o = explorer.store.object(id), world?.object.id != id else { return }
        for w in worlds { w.root.removeFromParent() }
        stage.children.removeAll()
        worlds = []
        things = []
        overlay.resetLabels()
        let w = add(o, radius: 0.15, at: [0, 0.24, 0], rank: 0, to: stage)
        world = w
        spun = w.front
        lensOn = nil
        stage.addChild(shadow(0.17))
        Task { await w.load(); w.light(from: self.sunPlace) }
    }
    private var sunPlace: SIMD3<Float> { stage.position + [-6, 3, 5] }

    private func shadow(_ radius: Float) -> Entity {
        let e = ModelEntity()
        e.position.y = 0.002
        Task {
            guard let t = await MaterialLibrary.shared.texture("shadow", draw: { Painter.glow(.black, core: 0.1) }) else { return }
            var m = UnlitMaterial()
            m.color = .init(tint: .black, texture: .init(t))
            m.blending = .transparent(opacity: .init(scale: 0.55, texture: .init(t)))
            e.model = ModelComponent(mesh: .generatePlane(width: radius * 2.4, depth: radius * 2.4), materials: [m])
        }
        return e
    }

    // MARK: The real sky

    private func askWhere() {
        if isPreview { here = .init(latitude: 40, longitude: -100); buildSky(); return }
        switch locator.authorizationStatus {
        case .notDetermined: locator.requestWhenInUseAuthorization()
        case .denied, .restricted: needsLocation = true
        default:
            needsLocation = false
            hint = "Finding which way you're facing"
            locator.desiredAccuracy = kCLLocationAccuracyThreeKilometers
            locator.requestLocation()
            if let known = locator.location?.coordinate { here = known; buildSky() }
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { if layout == .sky, sky == nil { askWhere() } }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let c = locations.last?.coordinate { here = c; if layout == .sky { buildSky() } }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Log.scene.error("Location: \(String(describing: error))")
        if here == nil, layout == .sky { hint = "I can't tell where you are yet. Move outside or near a window." }
    }

    private func buildSky() {
        guard let here, layout == .sky else { return }
        let old = nudge
        clear()
        nudge = old
        let sky = RealSky(latitude: here.latitude, longitude: here.longitude, date: .now), far: Float = 60
        self.sky = sky
        hint = "Point your phone at the sky"
        Task { try? await Task.sleep(for: .seconds(5)); if self.layout == .sky { self.hint = nil } }
        let dome = SkyDome.make(radius: far), store = explorer.store
        dome.orientation = sky.rotation
        stage.addChild(dome)
        self.dome = dome
        var lines = UnlitMaterial(color: UIColor(hex: "#8CC2FF"))
        lines.blending = .transparent(opacity: 0.45)
        for (_, all) in SkyLines.all {
            for l in all where l.count > 1 {
                for (a, b) in zip(l, l.dropFirst()) {
                    let p = a * far, q = b * far, e = ModelEntity(mesh: Self.stick, materials: [lines])
                    e.position = (p + q) / 2
                    e.scale = [1, 1, simd_length(q - p)]
                    e.orientation = simd_quatf(from: [0, 0, 1], to: simd_normalize(q - p))
                    dome.addChild(e)
                }
            }
        }
        func mark(_ id: String, _ name: String, _ d: SIMD3<Float>, _ rank: Int, _ color: UIColor) {
            let e = Entity()
            e.position = d * far
            dome.addChild(e)
            things.append(Thing(id: id, name: name, entity: e, radius: 0.1, rank: rank, color: color))
        }
        for o in store.planets + ["sun", "moon"].compactMap(store.object) {
            guard let d = sky.direction(of: o, store: store) else { continue }
            mark(o.id, o.name, d, 0, UIColor(hex: o.palette.glowHex))
            // Large enough to see, always facing you.
            let w = World(o), r: Float = o.id == "sun" || o.id == "moon" ? 1.1 : 0.55
            w.root.scale = .one * r
            w.root.position = d * far * 0.97
            dome.addChild(w.root)
            worlds.append(w)
            Task { await w.load(); w.light(from: o.id == "sun" ? .zero : dome.convert(position: (sky.direction(of: store.object("sun")!, store: store) ?? d) * 400, to: nil)) }
        }
        for o in store.objects where o.sky != nil && o.id != "sun" {
            guard let d = sky.direction(of: o, store: store) else { continue }
            let m = o.sky?.magnitude ?? 99
            let rank = o.kind == .star ? (m < 1.6 ? 1 : m < 3 ? 2 : 3) : m < 6 ? 2 : 4
            mark(o.id, o.name, d, rank, UIColor(hex: o.palette.glowHex))
        }
        for c in store.constellations {
            guard let ra = c.raDeg, let dec = c.decDeg else { continue }
            mark(c.id, c.name, simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: ra, decDeg: dec))), 3, UIColor(hex: "#8CC2FF"))
        }
    }
    private static let stick = MeshResource.generateBox(size: [0.05, 0.05, 1])

    // MARK: Every frame

    private func tick(_ dt: Float) {
        guard view.bounds.height > 40 else { return }
        if phase == .finding || phase == .ready, layout != .sky { find() }
        guard phase == .placed || layout == .sky else { overlay.drawLabels([], selected: ""); overlay.drawPointer(at: nil, radius: 0, color: .white, isHeld: false); return }
        if let w = world {
            if explorer.selection != w.object.id { showWorld(explorer.selection); return }
            if !UIAccessibility.isReduceMotionEnabled, explorer.roomLens == nil { spun += 5 * .pi / 180 * dt }
            let tilt = simd_quatf(angle: -Float((w.object.physical?.axialTiltDeg).map { $0 > 90 ? 180 - $0 : $0 } ?? 0) * .pi / 180, axis: [0, 0, 1])
            w.spin.orientation = tilt * simd_quatf(angle: spun, axis: [0, 1, 0])
            w.light(from: sunPlace)
            lens(w)
        } else if layout != .sky, let s = worlds.first(where: { $0.isStar }) {
            let p = s.root.position(relativeTo: nil)
            for w in worlds where !w.isStar { w.light(from: p) }
        }
        dome?.orientation = simd_quatf(angle: nudge, axis: [0, 1, 0]) * (sky?.rotation ?? simd_quatf(angle: 0, axis: [0, 1, 0]))
        look()
    }

    private func find() {
        guard !isPreview else { return }
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if let hit = view.raycast(from: centre, allowing: .existingPlaneGeometry, alignment: .horizontal).first ?? view.raycast(from: centre, allowing: .estimatedPlane, alignment: .horizontal).first {
            ring.transform = Transform(matrix: hit.worldTransform)
            if !ring.isEnabled { ring.isEnabled = true; phase = .ready; SoundStage.shared.play(.found) }
        } else if ring.isEnabled { ring.isEnabled = false; phase = .finding }
        let slow = Date.now.timeIntervalSince(began) > 8
        if slow != takesLong { takesLong = slow }
    }

    private func lens(_ w: World) {
        guard let layer = explorer.roomLens else { if lensOn != nil { lensOn = nil; w.setLens(nil) }; return }
        lensOn = layer
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let ray = view.ray(through: c), let edge = view.ray(through: CGPoint(x: c.x + 90, y: c.y)) else { return }
        w.setLens(layer, direction: ray.direction, cosine: simd_dot(ray.direction, edge.direction))
    }

    /// A point's place on screen, or nil when it is behind the phone.
    private func onScreen(_ p: SIMD3<Float>, _ eye: Transform) -> CGPoint? {
        guard simd_dot(p - eye.translation, eye.matrix.columns.2.xyz) < -0.01 else { return nil }
        return view.project(p)
    }

    private func look() {
        let eye = view.cameraTransform, ahead = -eye.matrix.columns.2.xyz, centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let focal = Float(view.bounds.height) * 0.8
        var labels: [MapOverlay.Label] = [], best: (Thing, CGFloat)?, selectedPoint: CGPoint?, selected: Thing?
        for t in things {
            let p = t.entity.position(relativeTo: nil)
            if t.id == explorer.selection { selected = t }
            guard let q = onScreen(p, eye) else { continue }
            let away = simd_length(p - eye.translation), r = CGFloat(t.radius * stage.scale.x / max(away, 0.01) * focal)
            let miss: CGFloat
            if layout == .sky {
                miss = CGFloat(acos(min(max(simd_dot(simd_normalize(p - eye.translation), ahead), -1), 1))) * 180 / .pi
                // Planets and bright stars win over the constellation behind them.
                if miss < 8, best.map({ miss + CGFloat(t.rank) * 1.2 < $0.1 }) ?? true { best = (t, miss + CGFloat(t.rank) * 1.2) }
            } else {
                miss = hypot(q.x - centre.x, q.y - centre.y) - r
                if miss < 34, best.map({ miss < $0.1 }) ?? true { best = (t, miss) }
            }
            if t.id == explorer.selection { selectedPoint = q }
            guard view.bounds.insetBy(dx: -30, dy: -30).contains(q) else { continue }
            if layout == .sky, t.rank > 3 || p.y < 0 && t.rank > 1 { continue }
            if layout == .oneWorld { continue }
            let far = layout == .scaleWalk && t.id != "sun" ? "  " + metres(simd_length(SIMD3(p.x - eye.translation.x, 0, p.z - eye.translation.z))) : ""
            labels.append(.init(id: t.id, text: t.name, point: q, radius: max(r, 5), rank: t.rank, color: t.color))
            if !far.isEmpty { overlay.setText(t.name + far, for: t.id) }
        }
        var aim = best?.0.id, name = best?.0.name, note: String?
        if let w = world, let hit = place(on: w, through: centre) {
            if let f = hit { aim = f.id; name = f.name }
            if explorer.roomLens == .interior, let l = layer(of: w, at: centre) { name = l.name; note = l.note; aim = w.object.id }
        }
        if layout == .sky, let t = best?.0 {
            let d = simd_normalize(t.entity.position(relativeTo: nil) - eye.translation)
            note = d.y < 0 ? "Below the horizon" : "In the \(RealSky.compass(d))"
        }
        if layout == .scaleWalk, let t = best?.0, let o = explorer.store.object(t.id), let r = o.radiusKm { note = String(format: "%.1f mm wide at this size", r * 2 * 0.05 / 695_700 * 1000) }
        if aim != aimed { aimed = aim; if aim != nil { SoundStage.shared.play(.tick) } }
        if name != aimedName { aimedName = name }
        if note != aimedNote { aimedNote = note }
        overlay.drawLabels(labels, selected: aim ?? "")
        // The ring closes round what it has found.
        let target = layout == .oneWorld ? nil : best.flatMap { onScreen($0.0.entity.position(relativeTo: nil), eye) }
        overlay.drawPointer(at: target ?? centre, radius: target == nil ? 14 : 16, color: best?.0.color ?? .white, isHeld: false)

        let near = things.first { $0.id == "sun" }.map { simd_dot(simd_normalize($0.entity.position(relativeTo: nil) - eye.translation), ahead) > cos(20 * .pi / 180) } ?? false
        let warns = layout == .sky && near
        if warns != isNearSun { isNearSun = warns }
        // An arrow at the edge leads back to whatever is chosen but out of sight.
        var arrow: Edge?
        if let s = selected ?? things.first(where: { $0.rank == 0 }), layout != .sky || selected != nil, selectedPoint.map({ !view.bounds.contains($0) }) ?? true || selected == nil && best == nil {
            let v = eye.matrix.inverse * SIMD4(s.entity.position(relativeTo: nil), 1)
            if !(selected == nil && onScreen(s.entity.position(relativeTo: nil), eye).map(view.bounds.contains) ?? false) { arrow = Edge(name: s.name, angle: (Double(atan2(-v.y, v.x)) * 180 / .pi / 5).rounded() * 5) }
        }
        if arrow != edge { edge = arrow }
    }
    private func metres(_ m: Float) -> String { Preferences.shared.miles ? "\(Int((m * 3.28084).rounded())) ft" : m < 10 ? String(format: "%.1f m", m) : "\(Int(m.rounded())) m" }

    // MARK: Pointing

    private func hit(_ w: World, _ p: CGPoint) -> (point: SIMD3<Float>, origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard let ray = view.ray(through: p) else { return nil }
        let c = w.root.position(relativeTo: nil), r = w.root.scale(relativeTo: nil).x, o = (ray.origin - c) / r, d = simd_normalize(ray.direction)
        let b = simd_dot(o, d), q = b * b - simd_length_squared(o) + 1
        guard q >= 0, -b - sqrt(q) > 0 else { return nil }
        return (o + d * (-b - sqrt(q)), o, d)
    }
    /// Nil when the globe isn't there; an empty inner value when it is, but no named place is.
    private func place(on w: World, through p: CGPoint) -> SpaceObject.Feature?? {
        guard let h = hit(w, p) else { return .none }
        let q = w.spin.orientation(relativeTo: nil).inverse.act(h.point)
        return .some(PlaceFinder.feature(lat: Double(asin(min(max(q.y, -1), 1))) * 180 / .pi, lon: Double(atan2(-q.z, q.x)) * 180 / .pi, on: w.object))
    }
    private func layer(of w: World, at p: CGPoint) -> SpaceObject.Layer? {
        guard let h = hit(w, p) else { return nil }
        let normal = simd_normalize(h.origin), t = -simd_dot(h.origin, normal) / simd_dot(h.direction, normal), r = Double(simd_length(h.origin + h.direction * t))
        return (w.object.layers ?? []).sorted { $0.outerRadiusFraction < $1.outerRadiusFraction }.first { r <= $0.outerRadiusFraction }
    }

    /// What a finger is on.
    func thing(at p: CGPoint) -> String? {
        if let w = world { return place(on: w, through: p).map { $0?.id ?? w.object.id } }
        let eye = view.cameraTransform
        return things.compactMap { t in onScreen(t.entity.position(relativeTo: nil), eye).map { (t.id, hypot($0.x - p.x, $0.y - p.y) + CGFloat(t.rank) * 4) } }.filter { $0.1 < 44 }.min { $0.1 < $1.1 }?.0
    }

    // MARK: Moving things

    func drag(to p: CGPoint, by dx: CGFloat) {
        if layout == .sky { nudge += Float(dx) * 0.0022; return }
        guard phase == .placed, layout != .scaleWalk else { return }
        if let hit = view.raycast(from: p, allowing: .estimatedPlane, alignment: .horizontal).first { surface = hit.worldTransform.columns.3.xyz; stage.position = surface! }
    }
    func rotate(_ a: Float) { guard phase == .placed, layout != .sky else { return }; if world == nil { stage.orientation = stage.orientation * simd_quatf(angle: -a, axis: [0, 1, 0]) } else { spun -= a } }
    func scale(_ k: Float) {
        guard phase == .placed, layout == .tabletop || layout == .oneWorld else { return }
        size = min(max(size * k, 0.3), 6)
        stage.scale = .one * size
    }

    // MARK: Session

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        switch camera.trackingState {
        case .normal: if phase == .interrupted { resume() }; hint = nil
        case .limited(.excessiveMotion): hint = "Try moving your phone more slowly"
        case .limited(.insufficientFeatures): hint = layout == .sky ? nil : "Try turning on more lights, or point at something with a pattern"
        case .limited(.relocalizing): hint = "Point your phone back to where you were"
        case .limited: hint = layout == .sky ? "Hold your phone still for a moment" : "Move your phone slowly to find a table or the floor"
        case .notAvailable: hint = "Starting the camera"
        }
    }
    func sessionWasInterrupted(_ session: ARSession) { phase = .interrupted; stage.isEnabled = false; hint = "Paused" }
    func sessionInterruptionEnded(_ session: ARSession) {
        hint = "Point your phone back to where you were"
        recovery = Task { try? await Task.sleep(for: .seconds(10)); if !Task.isCancelled, self.phase == .interrupted { self.takesLong = true } }
    }
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { layout != .sky }
    func session(_ session: ARSession, didFailWithError error: any Error) {
        Log.scene.error("AR: \(String(describing: error))")
        phase = .interrupted
        takesLong = true
        hint = "The camera stopped. Tap Start again."
    }
    private func resume() { recovery?.cancel(); stage.isEnabled = true; takesLong = false; phase = layout == .sky ? .ready : things.isEmpty ? .finding : .placed }
}

nonisolated extension SIMD4<Float> { var xyz: SIMD3<Float> { [x, y, z] } }
