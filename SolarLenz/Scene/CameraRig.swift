import RealityKit
import UIKit

/// A camera that circles a point. Everything that moves the view goes through here, so moves can be eased, thrown and interrupted.
@MainActor
final class CameraRig {
    struct Pose: Equatable {
        var focus = SIMD3<Float>.zero
        var yaw: Float = 0
        var pitch: Float = 0.35
        var distance: Float = 5
    }

    let anchor = AnchorEntity(world: .zero)
    let camera = PerspectiveCamera()
    private(set) var pose = Pose()
    var distanceLimits: ClosedRange<Float> = 0.01...10_000
    var pitchLimits: ClosedRange<Float> = -1.5...1.5
    /// Slides the picture so that the subject sits in the free part of the screen. 0.2 lifts it by a fifth of the height.
    var lift: Float = 0

    private var flight: (from: Pose, to: Pose, elapsed: Float, duration: Float, done: (() -> Void)?)?
    private var throwYaw: Float = 0, throwPitch: Float = 0
    private(set) var spin: Float = 0

    init(near: Float = 0.01, far: Float = 6000, fieldOfView: Float = 50) {
        camera.camera = PerspectiveCameraComponent(near: near, far: far, fieldOfViewInDegrees: fieldOfView)
        camera.camera.fieldOfViewOrientation = .vertical
        anchor.addChild(camera)
        apply()
    }

    var isFlying: Bool { flight != nil }
    var position: SIMD3<Float> { camera.position(relativeTo: nil) }

    func set(_ pose: Pose) { flight = nil; self.pose = clamp(pose); apply() }

    func fly(to target: Pose, seconds: Double, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled, done: (() -> Void)? = nil) {
        throwYaw = 0; throwPitch = 0
        var target = clamp(target)
        // Turn the short way round.
        target.yaw = pose.yaw + remainder(target.yaw - pose.yaw, 2 * .pi)
        guard !reduceMotion, seconds > 0 else { set(target); done?(); return }
        flight = (pose, target, 0, Float(seconds), done)
    }

    /// Keeps looking at something that moves.
    func follow(_ focus: SIMD3<Float>) {
        if flight != nil { flight!.to.focus = focus } else if pose.focus != focus { pose.focus = focus; apply() }
    }

    func turn(yaw: Float, pitch: Float) {
        flight = nil
        pose.yaw += yaw
        pose.pitch += pitch
        pose = clamp(pose)
        apply()
    }
    func throwTurn(yaw: Float, pitch: Float) { throwYaw = yaw; throwPitch = pitch }
    func stopThrow() { throwYaw = 0; throwPitch = 0 }

    func zoom(by factor: Float) {
        flight = nil
        pose.distance /= max(factor, 0.01)
        pose = clamp(pose)
        apply()
    }

    /// Slides the point being circled, for two-finger drags. Units are fractions of the screen height.
    func pan(x: Float, y: Float, limit: Float) {
        flight = nil
        let span = 2 * pose.distance * tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        let o = camera.orientation(relativeTo: nil)
        pose.focus -= (o.act([1, 0, 0]) * x - o.act([0, 1, 0]) * y) * span
        if simd_length(pose.focus) > limit { pose.focus = simd_normalize(pose.focus) * limit }
        apply()
    }

    func update(_ dt: Float) {
        if var f = flight {
            f.elapsed += dt
            let t = min(f.elapsed / f.duration, 1), s = t * t * t * (t * (6 * t - 15) + 10)
            // Distance changes by ratio, so long journeys feel even.
            pose = Pose(focus: simd_mix(f.from.focus, f.to.focus, .init(repeating: s)), yaw: f.from.yaw + (f.to.yaw - f.from.yaw) * s,
                        pitch: f.from.pitch + (f.to.pitch - f.from.pitch) * s,
                        distance: exp(log(f.from.distance) + (log(f.to.distance) - log(f.from.distance)) * s))
            flight = f
            if t >= 1 { let done = f.done; flight = nil; done?() }
            apply()
        } else if abs(throwYaw) + abs(throwPitch) > 0.002 {
            pose.yaw += throwYaw * dt
            pose.pitch += throwPitch * dt
            let fade = exp(-dt * 3.2)
            throwYaw *= fade
            throwPitch *= fade
            pose = clamp(pose)
            apply()
        }
    }

    private func clamp(_ p: Pose) -> Pose {
        var p = p
        p.distance = min(max(p.distance, distanceLimits.lowerBound), distanceLimits.upperBound)
        p.pitch = min(max(p.pitch, pitchLimits.lowerBound), pitchLimits.upperBound)
        return p
    }

    private func apply() {
        let turn = simd_quatf(angle: pose.yaw, axis: [0, 1, 0]) * simd_quatf(angle: -pose.pitch, axis: [1, 0, 0])
        let span = 2 * pose.distance * tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        camera.orientation = turn
        camera.position = pose.focus + turn.act([0, -lift * span, pose.distance])
    }
}
