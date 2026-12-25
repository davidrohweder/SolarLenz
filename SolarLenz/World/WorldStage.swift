import Combine
import RealityKit
import SwiftUI

/// One world on black: drag to turn, pinch to zoom, and the Lens.
struct WorldStage: UIViewRepresentable {
    let object: SpaceObject
    var layer: LensLayer?
    /// Centre of the Lens in the view, or nil for the whole world.
    var lensCentre: CGPoint?
    var lensRadius: CGFloat = 100

    func makeUIView(context: Context) -> WorldStageUIView { WorldStageUIView(object) }
    func updateUIView(_ view: WorldStageUIView, context: Context) {
        view.lensLayer = layer
        view.lensCentre = lensCentre
        view.lensRadius = lensRadius
    }
}

final class WorldStageUIView: UIView {
    private let arView = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    private let world: World
    private let rig: CameraRig
    private var updates: (any Cancellable)?
    var lensLayer: LensLayer?, lensCentre: CGPoint?, lensRadius: CGFloat = 100

    init(_ object: SpaceObject) {
        world = World(object)
        rig = CameraRig(near: 0.05, far: 500, fieldOfView: 34)
        super.init(frame: .zero)
        arView.environment.background = .color(.black)
        arView.frame = bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(arView)
        Bloom.attach(to: arView)
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(world.root)
        arView.scene.addAnchor(anchor)
        arView.scene.addAnchor(rig.anchor)
        if let pole = object.pole { world.spin.orientation = OrbitMath.orientation(pole, at: OrbitMath.julianDate(.now)) } else {
            world.spin.orientation = simd_quatf(angle: Float(object.physical?.axialTiltDeg ?? 0) * .pi / 180, axis: [0, 0, 1])
        }
        rig.distanceLimits = 2.2...14
        let ringed = !(object.rings ?? []).isEmpty && object.id == "saturn"
        rig.set(.init(yaw: 0, pitch: 0.18, distance: ringed ? 9 : 4.9))
        Task {
            await world.load()
            world.light(from: [-60, 18, 55])
        }
        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in self?.tick(Float(event.deltaTime)) }
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag)))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch)))
    }
    required init?(coder: NSCoder) { nil }

    private func tick(_ dt: Float) {
        rig.update(dt)
        if !UIAccessibility.isReduceMotionEnabled, lensLayer == nil {
            world.spin.orientation = world.spin.orientation * simd_quatf(angle: 4 * .pi / 180 * dt, axis: [0, 1, 0])
        }
        guard let lensLayer else { world.setLens(nil); return }
        if let c = lensCentre, let ray = arView.ray(through: c), let edge = arView.ray(through: CGPoint(x: c.x + lensRadius, y: c.y)) {
            world.setLens(lensLayer, direction: ray.direction, cosine: simd_dot(ray.direction, edge.direction))
        } else { world.setLens(lensLayer) }
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self), v = g.velocity(in: self)
        g.setTranslation(.zero, in: self)
        let k: Float = 0.0065
        rig.turn(yaw: -Float(t.x) * k, pitch: Float(t.y) * k)
        if g.state == .ended { rig.throwTurn(yaw: -Float(v.x) * k, pitch: Float(v.y) * k) }
    }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) { rig.zoom(by: Float(g.scale)); g.scale = 1 }
}
