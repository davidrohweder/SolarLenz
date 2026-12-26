import Metal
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
            if name == "Metal" {
                do {
                    guard let device = MTLCreateSystemDefaultDevice(), let url = Bundle.main.url(forResource: "Lab", withExtension: "metallib") else { say("no metallib"); return }
                    var c = try CustomMaterial(surfaceShader: .init(named: "labSurface", in: try device.makeLibrary(URL: url)), lightingModel: .unlit)
                    c.baseColor.texture = .init(t)
                    globe.model?.materials = [c]
                    say("metal set")
                } catch { say("metal \(error)") }
                return
            }
            let shader = ["Sampler", "Small", "File", "Sphere"].contains(name) ? "LabTex" : "Lab" + name
            var m: ShaderGraphMaterial
            if name == "File" {
                do { m = try await ShaderGraphMaterial(named: "/Root/LabTex", from: "Shaders/LabTex.usda", in: .main) } catch { say("file \(error)"); return }
            } else {
                guard let found = await library.shader(shader) else { say("no shader"); return }
                m = found
            }
            say("shader \(ContinuousClock.now - began) \(m.parameterNames)")
            if name == "Sphere" { globe.model?.mesh = .generateSphere(radius: 1) }
            do {
                if name == "Sampler" {
                    let d = MTLSamplerDescriptor()
                    d.minFilter = .linear
                    d.magFilter = .linear
                    try m.setParameter(name: "ColorMap", value: .texture(.init(t, sampler: .init(d))))
                } else if name == "Small" {
                    let small = try await TextureResource(image: Painter.solid(.orange), withName: nil, options: .init(semantic: .color, mipmapsMode: .none))
                    try m.setParameter(name: "ColorMap", value: .textureResource(small))
                } else if name != "UV" { try m.setParameter(name: "ColorMap", value: .textureResource(t)) }
            } catch { say("parameter \(error)") }
            globe.model?.materials = [m]
            say("set \(ContinuousClock.now - began)")
        }
        return view
    }
}
