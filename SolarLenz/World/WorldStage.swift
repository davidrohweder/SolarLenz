import Combine
import RealityKit
import SwiftUI

/// Finds which named place a point on a globe belongs to.
nonisolated enum PlaceFinder {
    static func angle(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = Double.pi / 180
        let c = sin(lat1 * r) * sin(lat2 * r) + cos(lat1 * r) * cos(lat2 * r) * cos((lon1 - lon2) * r)
        return acos(min(max(c, -1), 1)) / r
    }
    /// The smallest place that contains the point, or nil.
    static func feature(lat: Double, lon: Double, on o: SpaceObject) -> SpaceObject.Feature? {
        guard let radius = o.radiusKm else { return nil }
        return (o.features ?? []).filter { f in
            guard let a = f.latDeg, let b = f.lonDeg else { return false }
            let reach = max((f.diameterKm ?? 0) / 2 / radius * 180 / .pi, 5)
            return angle(lat, lon, a, b) <= reach
        }.min { ($0.diameterKm ?? 0) < ($1.diameterKm ?? 0) }
    }
}

/// Lets SwiftUI buttons move the view, for people who can't or don't want to use gestures.
@Observable
final class StageControl {
    enum Command: Equatable { case turn(Float), zoom(Float), face(String), home }
    private(set) var pending: [Command] = []
    var legend = ""
    func send(_ c: Command) { pending.append(c) }
    func take() -> [Command] { defer { if !pending.isEmpty { pending = [] } }; return pending }
}

/// One world on black: drag to turn, pinch to zoom, touch a place, and the Lens.
struct WorldStage: UIViewRepresentable {
    let object: SpaceObject
    var control: StageControl?
    var layer: LensLayer?
    /// Centre of the Lens in the view, or nil for the whole world.
    var lensCentre: CGPoint?
    var lensRadius: CGFloat = 100
    var showsPlaces = false
    var place: String?
    var isGround = false
    /// How much of the height the world fills.
    var fill: CGFloat = 0.8
    var spins = true
    var onTouch: ((SpaceObject.Feature?) -> Void)?
    var onHold: ((String) -> Void)?
    var onRelease: (() -> Void)?

    func makeUIView(context: Context) -> WorldStageUIView { WorldStageUIView(object, fill: fill) }
    func updateUIView(_ view: WorldStageUIView, context: Context) { view.show(self) }
    static func dismantleUIView(_ view: WorldStageUIView, coordinator: ()) { view.stop() }
}

final class WorldStageUIView: UIView, UIGestureRecognizerDelegate {
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let object: SpaceObject
    private let world: World
    private let rig: CameraRig
    private let overlay = MapOverlay()
    private var updates: (any Cancellable)?
    private var settings: WorldStage?
    private let fill: CGFloat
    private var isPlaced = false, placedDistance: Float = 1, turned: Float = 0, isHeld = false, heldPoint: CGPoint?, shownPlace: String?, isGround = false
    private let axis: simd_quatf
    private let sun: SIMD3<Float> = [-60, 22, 46]

    init(_ object: SpaceObject, fill: CGFloat) {
        self.object = object
        self.fill = fill
        world = World(object)
        rig = CameraRig(near: 0.05, far: 900, fieldOfView: 30)
        axis = simd_quatf(angle: -Float((object.physical?.axialTiltDeg).map { $0 > 90 ? 180 - $0 : $0 } ?? 0) * .pi / 180, axis: [0, 0, 1])
        super.init(frame: .zero)
        backgroundColor = .black
        arView.environment.background = .color(.black)
        for v in [arView, overlay] { v.frame = bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(v) }
        Bloom.attach(to: arView)
        let anchor = AnchorEntity(world: .zero), lamp = DirectionalLight()
        lamp.light.intensity = 2800
        lamp.look(at: .zero, from: sun, relativeTo: nil)
        anchor.addChild(lamp)
        anchor.addChild(world.root)
        anchor.addChild(SkyDome.make(radius: 400))
        arView.scene.addAnchor(anchor)
        arView.scene.addAnchor(rig.anchor)
        turned = world.front
        world.spin.orientation = axis
        Task { [weak self] in
            await self?.world.load()
            guard let self else { return }
            world.light(from: sun)
        }
        #if DEBUG
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self else { return }
            Log.scene.error("STAGE \(object.id) view \(String(describing: self.frame)) ar \(String(describing: self.arView.frame)) window \(self.window != nil) placed \(self.isPlaced) distance \(self.rig.pose.distance) turned \(self.turned) settings \(self.settings != nil) scale \(self.arView.contentScaleFactor)")
        }
        #endif
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.tick(Float(e.deltaTime)) }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag)), pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap)), hold = UILongPressGestureRecognizer(target: self, action: #selector(hold))
        hold.minimumPressDuration = 0.5
        for g in [pan, pinch, tap, hold] { g.delegate = self; addGestureRecognizer(g) }
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "\(object.name) in 3D. \(object.tagline)"
    }
    required init?(coder: NSCoder) { nil }

    func stop() { updates?.cancel(); updates = nil }

    func show(_ s: WorldStage) {
        settings = s
        if s.isGround != isGround { isGround = s.isGround; Task { await world.showGround(s.isGround) } }
        if s.place != shownPlace { shownPlace = s.place; if let p = s.place { face(p) } }
    }

    private var home: CameraRig.Pose {
        let ringed = object.id == "saturn"
        let half = tan(rig.camera.camera.fieldOfViewInDegrees * .pi / 360), aspect = Float(bounds.width / max(bounds.height, 1))
        let radius: Float = ringed ? 2.42 : 1
        let d = max(radius / (half * aspect * 0.86), (ringed ? 1.45 : 1) / (half * Float(fill)))
        return .init(yaw: 0, pitch: ringed ? 0.30 : 0.10, distance: d)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // SwiftUI may lay the view out before it has a width.
        guard bounds.height > 40, bounds.width > 40 else { return }
        let h = home
        if isPlaced, abs(h.distance - placedDistance) > placedDistance * 0.02 {
            // The view changed shape, so stand where the world fills it as before.
            rig.distanceLimits = h.distance * 0.32...h.distance * 2.2
            var pose = rig.pose
            pose.distance *= h.distance / placedDistance
            placedDistance = h.distance
            rig.set(pose)
        }
        if !isPlaced {
            isPlaced = true
            placedDistance = h.distance
            rig.distanceLimits = h.distance * 0.32...h.distance * 2.2
            rig.pitchLimits = -1.35...1.35
            var start = h
            start.distance *= 1.35
            start.yaw = -0.6
            rig.set(start)
            rig.fly(to: h, seconds: 1.4)
        }
    }

    private func tick(_ dt: Float) {
        guard isPlaced, let s = settings else { return }
        for c in s.control?.take() ?? [] {
            var pose = rig.pose
            switch c {
            case .turn(let a): pose.yaw += a; rig.fly(to: pose, seconds: 0.4)
            case .zoom(let k): pose.distance /= k; rig.fly(to: pose, seconds: 0.4)
            case .face(let id): face(id)
            case .home: rig.fly(to: home, seconds: 0.6)
            }
        }
        rig.update(dt)
        // Turning stops while someone looks closely, so that places stay under their finger.
        if s.spins, !UIAccessibility.isReduceMotionEnabled, s.layer == nil, !s.showsPlaces, !isHeld, s.place == nil { turned += 4 * .pi / 180 * dt }
        world.spin.orientation = axis * simd_quatf(angle: turned, axis: [0, 1, 0])
        if let layer = s.layer {
            if let c = s.lensCentre, let ray = arView.ray(through: c), let edge = arView.ray(through: CGPoint(x: c.x + s.lensRadius, y: c.y)) {
                world.setLens(layer, direction: ray.direction, cosine: simd_dot(ray.direction, edge.direction))
                describe(layer, ray.origin, ray.direction)
            } else {
                world.setLens(layer)
                if let c = s.lensCentre ?? Optional(CGPoint(x: bounds.midX, y: bounds.midY)), let ray = arView.ray(through: c) { describe(layer, ray.origin, ray.direction) }
            }
        } else { world.setLens(nil) }
        draw(s)
    }

    /// Names what is under the centre of the Lens.
    private func describe(_ layer: LensLayer, _ origin: SIMD3<Float>, _ direction: SIMD3<Float>) {
        guard let control = settings?.control else { return }
        var text = "Move the Lens over \(object.nameInSentence)"
        switch layer {
        case .interior:
            // The cut runs through the centre, facing the camera.
            let normal = simd_normalize(origin), t = -simd_dot(origin, normal) / simd_dot(direction, normal)
            let r = Double(simd_length(origin + direction * t))
            if r <= 1, let l = (object.layers ?? []).sorted(by: { $0.outerRadiusFraction < $1.outerRadiusFraction }).first(where: { r <= $0.outerRadiusFraction }) {
                text = l.name + (l.note.map { ". " + $0 } ?? "")
            }
        case .temperature:
            if let (lat, _) = hit(origin, direction) {
                let t = object.physical?.temperatureC, mean = t?.mean ?? object.physical?.temperatureK.map { $0 - 273.15 } ?? 0
                let high = t?.max ?? mean, low = t?.min ?? mean
                text = "About " + Say.temperature(((low + (high - low) * pow(cos(lat * .pi / 180), 0.7)) / 5).rounded() * 5, miles: Preferences.shared.miles) + (high - low > 25 ? ", estimated from its warmest and coldest" : "")
            }
        }
        if control.legend != text {
            if !control.legend.isEmpty { SoundStage.shared.play(.tick) }
            control.legend = text
        }
    }

    /// Latitude and longitude where a ray meets the globe.
    private func hit(_ origin: SIMD3<Float>, _ direction: SIMD3<Float>) -> (Double, Double)? {
        let d = simd_normalize(direction), b = simd_dot(origin, d), c = simd_length_squared(origin) - 1, q = b * b - c
        guard q >= 0, -b - sqrt(q) > 0 else { return nil }
        let p = world.spin.orientation.inverse.act(origin + d * (-b - sqrt(q)))
        return (Double(asin(min(max(p.y, -1), 1))) * 180 / .pi, Double(atan2(-p.z, p.x)) * 180 / .pi)
    }

    private func worldPoint(_ f: SpaceObject.Feature) -> SIMD3<Float>? {
        guard let lat = f.latDeg, let lon = f.lonDeg else { return nil }
        return world.spin.orientation.act(MeshFactory.globePoint(lat: Float(lat) * .pi / 180, lon: Float(lon) * .pi / 180))
    }

    private func face(_ id: String) {
        guard let f = object.features?.first(where: { $0.id == id }), let p = worldPoint(f) else { return }
        var pose = home
        pose.yaw = atan2(p.x, p.z)
        pose.pitch = asin(min(max(p.y, -1), 1)) * 0.85
        pose.distance *= 0.72
        rig.fly(to: pose, seconds: 1)
    }

    private func draw(_ s: WorldStage) {
        let projector = Projector(camera: rig.camera.transformMatrix(relativeTo: nil), size: bounds.size, verticalFieldOfView: rig.camera.camera.fieldOfViewInDegrees)
        let glow = UIColor(hex: object.palette.glowHex), eye = simd_normalize(rig.position)
        var labels: [MapOverlay.Label] = [], pointer: CGPoint?
        for f in object.features ?? [] where s.showsPlaces || f.id == s.place {
            guard let p = worldPoint(f), simd_dot(p, eye) > 0.28, let (q, _) = projector.point(p) else { continue }
            if f.id == s.place { pointer = q }
            labels.append(.init(id: f.id, text: f.name, point: q, radius: 4, rank: (f.diameterKm ?? 0) > 900 ? 2 : 3, color: glow))
        }
        overlay.drawPins(labels.map { ($0.point, $0.id == s.place) }, color: glow)
        overlay.drawLabels(labels, selected: s.place ?? "")
        overlay.drawPointer(at: heldPoint ?? pointer, radius: 8, color: glow, isHeld: isHeld)
    }

    // MARK: Touch

    private func place(at p: CGPoint) -> SpaceObject.Feature? {
        guard let ray = arView.ray(through: p), let (lat, lon) = hit(ray.origin, ray.direction) else { return nil }
        return PlaceFinder.feature(lat: lat, lon: lon, on: object)
    }
    @objc private func tap(_ g: UITapGestureRecognizer) { settings?.onTouch?(place(at: g.location(in: self))) }
    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard let onHold = settings?.onHold else { return }
            isHeld = true
            heldPoint = g.location(in: self)
            onHold(place(at: heldPoint!)?.id ?? object.id)
        case .ended, .cancelled, .failed:
            if isHeld { isHeld = false; heldPoint = nil; settings?.onRelease?() }
        default: break
        }
    }
    @objc private func drag(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self), v = g.velocity(in: self), k = 0.0068 * rig.pose.distance / max(home.distance, 0.1)
        g.setTranslation(.zero, in: self)
        if g.state == .began { rig.stopThrow() }
        rig.turn(yaw: -Float(t.x) * k, pitch: Float(t.y) * k)
        if g.state == .ended { rig.throwTurn(yaw: -Float(v.x) * k, pitch: Float(v.y) * k) }
    }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) { rig.zoom(by: Float(g.scale)); g.scale = 1 }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer, pan.location(in: self).x > 24 else { return !(g is UIPanGestureRecognizer) }
        // On a page that scrolls, an up or down drag belongs to the page.
        let v = pan.velocity(in: self)
        return fill > 0.79 && settings?.spins == false || abs(v.x) > abs(v.y) * 0.8
    }
}
