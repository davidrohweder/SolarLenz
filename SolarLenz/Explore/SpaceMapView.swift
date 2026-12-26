import Combine
import RealityKit
import SwiftUI

/// The live 3D map.
struct SpaceMapView: UIViewRepresentable {
    let explorer: Explorer
    let talk: Talk
    /// Heights covered by controls, so that the subject and the names stay clear of them.
    var top: CGFloat, bottom: CGFloat
    var isActive: Bool

    func makeUIView(context: Context) -> SpaceMapUIView { SpaceMapUIView(explorer, talk) }
    func updateUIView(_ view: SpaceMapUIView, context: Context) {
        if view.overlay.insetTop != top { view.overlay.insetTop = top; view.setNeedsLayout() }
        view.overlay.insetBottom = bottom
        view.isActive = isActive
    }
}

final class SpaceMapUIView: UIView, UIGestureRecognizerDelegate {
    private let explorer: Explorer, talk: Talk, prefs: Preferences
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let scene: SpaceScene
    private let sky = SkyDome.make(radius: 2400)
    private let rig = CameraRig(near: 0.02, far: 6000, fieldOfView: 50)
    let overlay = MapOverlay()
    private var updates: (any Cancellable)?
    var isActive = true

    // What the map last showed, to notice changes made by touch, voice or a link.
    private var shownScale: ScaleStep, shownSelection = "", shownFlight = 0, shownZoom = 0
    private var isNear = false
    private var held: String?
    private var pinchedStep = false
    private var projected: [(id: String, point: CGPoint, radius: CGFloat, depth: Float)] = []
    private var lastAccessibility = Date.distantPast

    init(_ explorer: Explorer, _ talk: Talk) {
        (self.explorer, self.talk, prefs) = (explorer, talk, explorer.prefs)
        shownScale = explorer.scale
        shownFlight = explorer.flight
        shownZoom = explorer.zoomSteps
        scene = SpaceScene(store: explorer.store, step: explorer.scale)
        super.init(frame: .zero)
        backgroundColor = .black
        for v in [arView, overlay] { v.frame = bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(v) }
        arView.environment.background = .color(.black)
        // Measured rocks and comets use ordinary materials, so they need a lamp.
        let lamp = DirectionalLight()
        lamp.light.intensity = 2600
        lamp.look(at: .zero, from: [-3, 2, 4], relativeTo: nil)
        Bloom.attach(to: arView)
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(scene.root)
        anchor.addChild(sky)
        anchor.addChild(lamp)
        arView.scene.addAnchor(anchor)
        arView.scene.addAnchor(rig.anchor)
        scene.enlargement = Self.enlargement(explorer.scale)
        scene.place(at: explorer.date, force: true)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan))
        pan.maximumNumberOfTouches = 1
        let slide = UIPanGestureRecognizer(target: self, action: #selector(slide))
        slide.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap))
        double.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold))
        hold.minimumPressDuration = 0.5
        for g in [pan, slide, pinch, double, tap, hold] { g.delegate = self; addGestureRecognizer(g) }

        accessibilityLabel = "Map"
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.tick(Float(e.deltaTime)) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: SpaceMapUIView, _) in view.overlay.resetLabels() }
    }
    required init?(coder: NSCoder) { nil }

    private var isPlaced = false
    override func layoutSubviews() {
        super.layoutSubviews()
        // The title and the zoom buttons stand here.
        overlay.reserved = [CGRect(x: 0, y: 0, width: 260, height: overlay.insetTop + 90), CGRect(x: bounds.width - 80, y: 0, width: 80, height: overlay.insetTop + 170)]
        guard bounds.height > 100, bounds.width > 100, !isPlaced else { return }
        isPlaced = true
        rig.set(home(explorer.scale))
        // Arrive gently from a little farther out.
        var start = rig.pose
        start.distance *= 1.5
        start.yaw -= 0.5
        let end = rig.pose
        rig.set(start)
        rig.fly(to: end, seconds: 2.6)
        shownSelection = explorer.selection
    }

    // MARK: Views

    private static func enlargement(_ s: ScaleStep) -> Float { s == .solarSystem ? 2.5 : s == .inner ? 1.25 : 1 }

    /// How far back to stand so that `radius` fits across the screen.
    private func distance(fitting radius: Float) -> Float {
        let aspect = Float(bounds.width / max(bounds.height, 1)), half = tan(rig.camera.camera.fieldOfViewInDegrees * .pi / 360)
        return radius / min(half * aspect, half * 0.72)
    }

    private func home(_ step: ScaleStep) -> CameraRig.Pose {
        switch step {
        case .inner: .init(focus: .zero, yaw: 0.4, pitch: 0.82, distance: distance(fitting: 13.5))
        case .solarSystem: .init(focus: .zero, yaw: 0.4, pitch: 0.80, distance: distance(fitting: 45))
        case .stars: .init(focus: .zero, yaw: 0.2, pitch: 0.35, distance: distance(fitting: 17))
        case .galaxy: .init(focus: .zero, yaw: 0.5, pitch: 0.95, distance: distance(fitting: 47))
        case .universe: .init(focus: .zero, yaw: 0.2, pitch: 0.4, distance: distance(fitting: 48))
        }
    }

    private func close(_ n: MapNode) -> CameraRig.Pose {
        let ringed = n.object.id == "saturn"
        let family = n.object.kind == .planet && !explorer.store.moons(of: n.object.id).isEmpty
        let d = distance(fitting: n.size * (ringed ? 3.4 : family ? 2.8 : n.world == nil ? 1.6 : 2.3))
        // Look from the sunlit side, so that the world isn't a dark disc.
        let p = n.position
        let yaw = n.object.id == "sun" || explorer.scale.rawValue > 1 || simd_length(p) < 0.01 ? rig.pose.yaw : atan2(-p.x, -p.z) + 0.75
        return .init(focus: p, yaw: yaw, pitch: ringed ? 0.42 : 0.26, distance: d)
    }

    // MARK: Every frame

    private func tick(_ dt: Float) {
        guard isActive, isPlaced else { return }
        explorer.tick(Double(dt))
        follow()
        scene.trueSizes = prefs.trueSizes
        scene.update(dt)
        scene.place(at: explorer.date)
        if let n = scene.node(explorer.selection), isNear || !rig.isFlying { if isNear { rig.follow(n.position) } }
        rig.update(dt)
        sky.position = rig.position
        draw()
    }

    /// Notices what has changed in the shared state and moves there.
    private func follow() {
        let seconds = Theme.flySeconds
        var moved = false
        if explorer.scale != shownScale {
            let sameStage = SpaceScene.Stage(shownScale) == SpaceScene.Stage(explorer.scale)
            SoundStage.shared.play(explorer.scale.rawValue > shownScale.rawValue ? .scale : .scaleDown)
            shownScale = explorer.scale
            scene.enlargement = Self.enlargement(shownScale)
            scene.place(at: explorer.date, force: true)
            scene.show(shownScale, animated: !UIAccessibility.isReduceMotionEnabled)
            overlay.resetLabels()
            isNear = false
            if !sameStage { rig.set(home(shownScale)) } else { rig.fly(to: home(shownScale), seconds: 1.2) }
            moved = true
        }
        if explorer.flight != shownFlight {
            shownFlight = explorer.flight
            shownSelection = explorer.selection
            prepare(explorer.selection)
            if let n = scene.node(explorer.selection) {
                isNear = true
                rig.fly(to: close(n), seconds: moved ? seconds * 1.4 : seconds) { SoundStage.shared.play(.arrive) }
            } else { isNear = false; rig.fly(to: home(shownScale), seconds: seconds) }
        } else if explorer.selection != shownSelection {
            shownSelection = explorer.selection
            prepare(shownSelection)
            if !moved, let n = scene.node(shownSelection) {
                // Turn to it, but stay at a similar distance.
                isNear = true
                var pose = rig.pose
                pose.focus = n.position
                pose.distance = min(max(pose.distance, close(n).distance), home(shownScale).distance)
                rig.fly(to: pose, seconds: 0.9)
            }
        }
        if explorer.zoomSteps != shownZoom {
            let inwards = explorer.zoomSteps > shownZoom
            shownZoom = explorer.zoomSteps
            var pose = rig.pose
            pose.distance *= inwards ? 0.5 : 2
            if pose.distance > home(shownScale).distance * 1.5 { step(1) } else { rig.fly(to: pose, seconds: 0.6) }
        }
    }

    private func prepare(_ id: String) {
        guard let o = explorer.store.object(id) else { return }
        let family = o.kind == .moon ? o.parent : id
        scene.highlighted = id
        scene.showFamily(of: family)
        scene.loadDetail(Set([id, family ?? id] + explorer.store.moons(of: family ?? id).filter { ($0.radiusKm ?? 0) > 150 }.map(\.id)))
        scene.place(at: explorer.date, force: true)
    }

    private func draw() {
        let projector = Projector(camera: rig.camera.transformMatrix(relativeTo: nil), size: bounds.size, verticalFieldOfView: rig.camera.camera.fieldOfViewInDegrees)
        let family = scene.family
        projected = scene.current.compactMap { n in
            guard n.entity.isEnabled, let (p, depth) = projector.point(n.position) else { return nil }
            return (n.object.id, p, projector.pixels(n.size, at: depth), depth)
        }
        let nodes = Dictionary(scene.current.map { ($0.object.id, $0) }) { a, _ in a }
        let changing = scene.isChangingStage
        let paths = prefs.showsOrbits && scene.stage == .solar && !changing ? scene.orbits : []
        overlay.drawOrbits(paths, projector: projector, hiddenBy: projected, selected: explorer.selection) { id in UIColor(hex: nodes[id]?.object.palette.glowHex ?? "#FFFFFF") }

        var labels: [MapOverlay.Label] = []
        if prefs.showsLabels, !changing {
            let nearest = rig.pose.distance
            for s in projected {
                guard let n = nodes[s.id] else { continue }
                // Moons are named once their planet is large enough to look at.
                if n.object.kind == .moon {
                    guard n.object.parent == family, let host = projected.first(where: { $0.id == n.object.parent }), host.radius > 26 else { continue }
                    if s.radius < 1.2, s.id != explorer.selection { continue }
                }
                if n.rank >= 4, s.id != explorer.selection, n.object.kind != .region || nearest < 12 { continue }
                if n.rank == 2, scene.stage == .solar, shownScale == .inner, n.object.id != "ceres", s.id != explorer.selection { continue }
                if n.rank == 3, scene.stage == .stars, nearest > 9, s.id != explorer.selection { continue }
                labels.append(.init(id: s.id, text: n.object.name, point: s.point, radius: min(s.radius, bounds.width * 0.3), rank: n.rank, color: UIColor(hex: n.object.palette.glowHex)))
            }
        }
        overlay.drawLabels(labels, selected: explorer.selection)
        let target = held ?? explorer.selection
        if !changing, let s = projected.first(where: { $0.id == target }), s.radius < bounds.width * 0.28 || held != nil {
            overlay.drawPointer(at: s.point, radius: s.radius, color: UIColor(hex: nodes[target]?.object.palette.glowHex ?? "#FFFFFF"), isHeld: held != nil)
        } else { overlay.drawPointer(at: nil, radius: 0, color: .white, isHeld: false) }
        if lastAccessibility.timeIntervalSinceNow < -0.5 { lastAccessibility = .now; updateAccessibility() }
    }

    // MARK: Touch

    /// The object under a finger. Small things get a generous margin.
    private func object(at p: CGPoint) -> String? {
        projected.filter { s in
            guard let n = scene.node(s.id) else { return false }
            if n.object.kind == .moon, let host = projected.first(where: { $0.id == n.object.parent }), host.radius < 26 { return false }
            return hypot(s.point.x - p.x, s.point.y - p.y) < max(s.radius, 26)
        }.min { a, b in
            func cost(_ s: (id: String, point: CGPoint, radius: CGFloat, depth: Float)) -> CGFloat {
                hypot(s.point.x - p.x, s.point.y - p.y) / max(s.radius, 26) + CGFloat(scene.node(s.id)?.rank ?? 5) * 0.12
            }
            return cost(a) < cost(b)
        }?.id
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard let id = object(at: g.location(in: self)) else { return }
        if id == explorer.selection { explorer.open(id) } else {
            explorer.select(id)
            SoundStage.shared.play(.select)
        }
    }
    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if let id = object(at: g.location(in: self)) { explorer.fly(to: id) } else { explorer.zoom(1) }
    }

    /// Hold to ask: the question is about what the finger was on when it went down.
    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard let id = object(at: g.location(in: self)) else { return }
            held = id
            explorer.select(id)
            talk.beginHold(target: id)
        case .ended, .cancelled, .failed:
            if held != nil { held = nil; talk.endHold() }
        default: break
        }
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self), v = g.velocity(in: self), k: Float = 0.0055
        g.setTranslation(.zero, in: self)
        if g.state == .began { rig.stopThrow() }
        rig.turn(yaw: -Float(t.x) * k, pitch: Float(t.y) * k)
        if g.state == .ended { rig.throwTurn(yaw: -Float(v.x) * k, pitch: Float(v.y) * k) }
    }
    @objc private func slide(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        isNear = false
        rig.pan(x: Float(t.x / bounds.height), y: Float(t.y / bounds.height), limit: 60)
    }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { pinchedStep = false }
        guard g.state == .changed, !pinchedStep else { g.scale = 1; return }
        rig.zoom(by: Float(g.scale))
        g.scale = 1
        // Going past the end of a step moves to the next one.
        let usual = home(shownScale).distance
        if rig.pose.distance > usual * 1.55 { pinchedStep = true; step(1) } else if rig.pose.distance < usual * 0.06, let o = explorer.selected {
            if Explorer.scale(for: o, store: explorer.store, current: shownScale) != shownScale || shownScale.rawValue > 1 && ["sun", "milky-way"].contains(o.id) { pinchedStep = true; step(-1) }
        }
        let floor = scene.node(explorer.selection).map { $0.size * 1.5 } ?? 0.2
        if rig.pose.distance < floor { rig.zoom(by: rig.pose.distance / floor) }
    }
    private func step(_ n: Int) {
        guard let next = ScaleStep(rawValue: shownScale.rawValue + n) else { return }
        explorer.setScale(next)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer
    }
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        // Leave the edge to the system's swipe back.
        !(g is UIPanGestureRecognizer) || g.location(in: self).x > 24
    }

    // MARK: VoiceOver

    /// The map as a list, from the Sun outwards.
    private func updateAccessibility() {
        guard UIAccessibility.isVoiceOverRunning || ProcessInfo.processInfo.arguments.contains("-uitest") else { return }
        let engine = AnswerEngine(store: explorer.store, index: explorer.index, miles: prefs.miles)
        let nodes = scene.current.filter { $0.entity.isEnabled && ($0.rank <= 2 || $0.object.parent == scene.family || $0.object.id == explorer.selection) }
            .sorted { ($0.object.parent == "sun" || $0.object.id == "sun" ? 0 : 1, simd_length($0.position)) < ($1.object.parent == "sun" || $1.object.id == "sun" ? 0 : 1, simd_length($1.position)) }
        let old = Dictionary((accessibilityElements as? [NodeElement] ?? []).map { ($0.id, $0) }) { a, _ in a }
        accessibilityElements = nodes.map { n in
            let e = old[n.object.id] ?? NodeElement(n.object, container: self, distance: engine.attribute(.distance, of: n.object.id)?.text) { [weak self] action in
                guard let self else { return }
                switch action {
                case .select: explorer.select(n.object.id)
                case .open: explorer.open(n.object.id)
                case .room: explorer.select(n.object.id); explorer.cover = .room(.oneWorld)
                case .lens: explorer.select(n.object.id); explorer.cover = .lens(n.object.id)
                }
            }
            e.accessibilityTraits = n.object.id == explorer.selection ? [.button, .selected] : .button
            let s = projected.first { $0.id == n.object.id }, r = max(s?.radius ?? 22, 22), p = s?.point ?? .zero
            e.accessibilityFrameInContainerSpace = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            return e
        }
    }
}

private final class NodeElement: UIAccessibilityElement {
    enum Action { case select, open, room, lens }
    let id: String
    private let act: (Action) -> Void

    init(_ o: SpaceObject, container: Any, distance: String?, act: @escaping (Action) -> Void) {
        id = o.id
        self.act = act
        super.init(accessibilityContainer: container)
        accessibilityLabel = o.name
        accessibilityIdentifier = "map-\(o.id)"
        accessibilityValue = [o.kind.label, distance].compactMap { $0 }.joined(separator: ". ")
        accessibilityHint = "Selects it on the map"
        accessibilityCustomActions = ([("Open", Action.open), ("Lens", .lens)] + (RoomView.isSupported ? [("View in AR", .room)] : [])).map { name, a in UIAccessibilityCustomAction(name: name) { _ in act(a); return true } }
    }
    override func accessibilityActivate() -> Bool { act(.select); return true }
}
