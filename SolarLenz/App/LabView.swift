import RealityKit
import SwiftUI

// Temporary: draws one globe with one shader, to find which part the simulator can't draw.
struct LabView: UIViewRepresentable {
    let name: String
    private func say(_ s: String) { Log.scene.error("LAB \(name) \(s)") }
    func updateUIView(_ v: ARView, context: Context) {}
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.darkGray)
        let anchor = AnchorEntity(world: .zero), camera = PerspectiveCamera(), globe = ModelEntity(mesh: MeshFactory.globe(), materials: [UnlitMaterial(color: .purple)])
        camera.look(at: .zero, from: [0, 0, 5], relativeTo: nil)
        anchor.addChild(camera)
        anchor.addChild(globe)
        view.scene.addAnchor(anchor)
        Task {
            let library = MaterialLibrary.shared, began = ContinuousClock.now
            guard name != "Plain", let url = MediaStore.shared.texture("earth", "color"), let t = await library.texture(url) else { return }
            say("texture \(ContinuousClock.now - began)")
            if name == "Glow" { globe.model?.materials = [await World.additive(t)]; return }
            guard var m = await library.shader(name == "World" ? name : "Lab" + name) else { say("no shader"); return }
            say("shader \(ContinuousClock.now - began) \(m.parameterNames)")
            for p in m.parameterNames where p.hasSuffix("Map") { m.put(p, t) }
            if name == "World" { m.put("SunPosition", SIMD3<Float>(-60, 22, 46)) }
            globe.model?.materials = [m]
            say("set \(ContinuousClock.now - began)")
        }
        return view
    }
}
