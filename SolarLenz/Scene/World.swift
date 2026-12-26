import Metal
import RealityKit
import UIKit

/// What the Lens shows.
nonisolated enum LensLayer: String, CaseIterable, Identifiable, Sendable {
    case interior, temperature
    var id: String { rawValue }
    var title: String { self == .interior ? "Inside" : "Temperature" }
}

/// What the shaders in Worlds.metal need to know. Four numbers at a time, so that both sides agree on the layout.
nonisolated struct Look: Equatable {
    var sun = SIMD4<Float>(0, 0, 0, 0)
    var lens = SIMD4<Float>(0, 0, -1, 2)
    var air = SIMD4<Float>(0, 0, 0, 0)
    var edge = SIMD4<Float>(0, 0, 0, 0)
    var surface = SIMD4<Float>(0, 0.05, 0, 0)
    var show = SIMD4<Float>(0, 0, 0, 0)
    var rings = SIMD4<Float>(0, 0, 0, 0)
}

/// Loads the shaders and textures once and hands out copies.
@MainActor
final class MaterialLibrary {
    static let shared = MaterialLibrary()
    enum Shader: String { case world = "worldSurface", clouds = "cloudSurface", air = "airSurface", rings = "ringSurface" }
    private var shaders: [Shader: CustomMaterial] = [:]
    private let code = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary()
    // Worlds load side by side and ask for the same things, so the work itself is shared.
    private var files: [String: Task<TextureResource?, Never>] = [:]
    private var drawn: [String: Task<TextureResource?, Never>] = [:]

    func shader(_ name: Shader) -> CustomMaterial? {
        if let m = shaders[name] { return m }
        guard let code else { Log.scene.error("No shaders in the app"); return nil }
        do {
            var m = try CustomMaterial(surfaceShader: .init(named: name.rawValue, in: code), lightingModel: .unlit)
            if name != .world {
                m.blending = .transparent(opacity: .init(scale: 1))
                m.writesDepth = false
            }
            shaders[name] = m
            return m
        } catch {
            Log.scene.error("Shader \(name.rawValue) failed: \(String(describing: error))")
            return nil
        }
    }

    /// Starts reading a map without waiting for it. Asking for it again joins the same work.
    @discardableResult
    func fetch(_ url: URL, raw: Bool = false) -> Task<TextureResource?, Never> {
        if let t = files[url.path] { return t }
        let work = Task { () -> TextureResource? in
            do { return try await TextureResource(contentsOf: url, options: .init(semantic: raw ? .raw : .color, mipmapsMode: .allocateAndGenerateAll)) } catch {
                Log.scene.error("Texture \(url.lastPathComponent) failed: \(String(describing: error))")
                return nil
            }
        }
        files[url.path] = work
        return work
    }
    func texture(_ url: URL, raw: Bool = false) async -> TextureResource? { await fetch(url, raw: raw).value }

    @discardableResult
    func paint(_ key: String, raw: Bool = false, draw: @escaping () -> CGImage) -> Task<TextureResource?, Never> {
        if let t = drawn[key] { return t }
        let work = Task { () -> TextureResource? in
            do { return try await TextureResource(image: draw(), withName: nil, options: .init(semantic: raw ? .raw : .color, mipmapsMode: .allocateAndGenerateAll)) } catch {
                Log.scene.error("Drawing \(key) failed: \(String(describing: error))")
                return nil
            }
        }
        drawn[key] = work
        return work
    }
    func texture(_ key: String, raw: Bool = false, draw: @escaping () -> CGImage) async -> TextureResource? { await paint(key, raw: raw, draw: draw).value }

    /// Frees full-size maps when memory is short. Small drawn textures stay.
    func trim() { files = [:] }
}

/// One globe in the scene, with its clouds, air, rings, glow and inside.
@MainActor
final class World {
    let object: SpaceObject
    /// Place and size. One unit is the world's radius.
    let root = Entity()
    /// Turned to the world's tilt and spin.
    let spin = Entity()
    private let globe = ModelEntity()
    private var clouds: ModelEntity?, air: ModelEntity?, rings: ModelEntity?, glow: ModelEntity?, slice: ModelEntity?, measured: Entity?
    private var look = Look()
    private(set) var isLoaded = false
    /// The Lens waits for this, so that it never opens onto an empty picture.
    private var isComplete = false
    private var lens: (direction: SIMD3<Float>, cosine: Float, layer: LensLayer)?

    var isStar: Bool { [.star, .brownDwarf, .whiteDwarf, .neutronStar].contains(object.kind) }

    /// Worlds much smaller than Mimas are too light to be round.
    private var isRound: Bool { (object.radiusKm ?? 1000) > 190 || [.whiteDwarf, .neutronStar].contains(object.kind) }

    init(_ object: SpaceObject) {
        self.object = object
        root.name = object.id
        root.addChild(spin)
        spin.addChild(globe)
        globe.model = ModelComponent(mesh: isRound ? MeshFactory.globe() : MeshFactory.rock(seed: UInt64(object.id.utf8.reduce(0) { $0 &+ Int($1) })),
                                     materials: [UnlitMaterial(color: UIColor(hex: object.color).shifted(brightness: -0.5))])
        if !isRound, let d = object.physical?.dimensionsKm, d.count == 3, let longest = d.max(), longest > 0 {
            globe.scale = [Float(d[0] / longest), Float(d[2] / longest), Float(d[1] / longest)]
        }
        // A touch target that is never smaller than the world and carries its id.
        root.components.set(CollisionComponent(shapes: [.generateSphere(radius: 1)]))
    }

    /// How far to turn a world so that its best-known side faces the viewer first.
    var front: Float {
        let longitude: Float = switch object.id {
        case "earth": -70
        case "mars": -70
        case "pluto": 180
        default: 0
        }
        return -.pi / 2 - longitude * .pi / 180
    }

    private struct Air { var color: SIMD3<Float>; var strength: Float; var soft: Float }
    private var airStyle: Air? {
        switch object.id {
        case "earth": Air(color: [0.30, 0.58, 1.0], strength: 0.85, soft: 0.10)
        case "venus": Air(color: [1.0, 0.86, 0.60], strength: 0.75, soft: 0.22)
        case "mars": Air(color: [0.95, 0.66, 0.48], strength: 0.32, soft: 0.05)
        case "jupiter": Air(color: [0.95, 0.82, 0.66], strength: 0.30, soft: 0.10)
        case "saturn": Air(color: [0.98, 0.88, 0.66], strength: 0.32, soft: 0.10)
        case "uranus": Air(color: [0.62, 0.93, 0.97], strength: 0.45, soft: 0.12)
        case "neptune": Air(color: [0.36, 0.52, 1.0], strength: 0.55, soft: 0.12)
        case "titan": Air(color: [1.0, 0.68, 0.30], strength: 0.85, soft: 0.25)
        case "pluto": Air(color: [0.50, 0.66, 1.0], strength: 0.25, soft: 0.04)
        default: nil
        }
    }

    func load() async {
        guard !isLoaded else { return }
        isLoaded = true
        let library = MaterialLibrary.shared, media = MediaStore.shared
        let id = object.id, began = ContinuousClock.now
        defer { Log.scene.notice("\(id) loaded in \(String(describing: ContinuousClock.now - began))") }
        if !isRound, let url = media.model(id), let model = try? await Entity(contentsOf: url) {
            // Measured shapes, such as comets that spacecraft have visited. Fit the longest side to the globe's width.
            let box = model.visualBounds(relativeTo: nil)
            let size = max(box.extents.x, box.extents.y, box.extents.z)
            let holder = Entity()
            holder.addChild(model)
            model.position -= box.center
            holder.scale = .one * (2 / max(size, 0.0001))
            spin.addChild(holder)
            globe.isEnabled = false
            measured = holder
            if let t = await inside()?.value { addSlice(t) }
            return
        }
        guard var m = library.shader(.world) else { return }
        func map(_ kind: String, raw: Bool = false) async -> TextureResource? {
            guard let url = media.texture(id, kind) else { return nil }
            return await library.texture(url, raw: raw)
        }
        // Each texture takes a few frames to arrive, so everything is asked for at once, colours first.
        let coloured = media.texture(id, "color").map { library.fetch($0) }
        let level = library.paint("flat", raw: true) { Painter.solid(UIColor(red: 0.5, green: 0.5, blue: 1, alpha: 1)) }
        let plain = library.paint("white", raw: true) { Painter.solid(.white) }
        let dark = library.paint("black") { Painter.solid(.black) }
        for (kind, raw) in [("normal", true), ("night", false), ("roughness", true), ("clouds", false), ("ring", false)] {
            if let url = media.texture(id, kind) { library.fetch(url, raw: raw) }
        }
        let heat = object.physical, warmed = library.paint("heat-\(id)") { Painter.heatMap(heat?.temperatureC, kelvin: heat?.temperatureK) }
        let opened = inside()
        var picture = await coloured?.value
        if picture == nil {
            let hex = object.color, banded = (object.radiusKm ?? 0) > 20_000
            picture = await library.texture("surface-\(id)") { Painter.surface(color: hex, seed: id, banded: banded) }
        }
        guard let color = picture, let flat = await level.value, let white = await plain.value, let black = await dark.value else { Log.scene.error("\(id) has no pictures"); return }
        m.baseColor.texture = .init(color)
        m.normal.texture = .init(flat)
        m.emissiveColor.texture = .init(black)
        m.roughness.texture = .init(white)
        m.custom.texture = .init(black)
        m.ambientOcclusion.texture = .init(black)
        if let a = airStyle { look.air = SIMD4(a.color, a.strength) }
        if isStar { look.edge = SIMD4(UIColor(hex: object.color).components * SIMD3(1, 0.5, 0.25), 1) }
        look.surface.y = airStyle?.soft ?? 0.05
        look.show.w = isRound ? 0 : 1
        // Show the world as soon as its colours are here, and add the finer maps when they arrive.
        globe.model?.materials = [m]
        applyLook()
        let relief = await map("normal", raw: true), night = await map("night"), rough = await map("roughness", raw: true)
        if let relief { m.normal.texture = .init(relief) }
        if let night { m.emissiveColor.texture = .init(night) }
        if let rough { m.roughness.texture = .init(rough) }
        if let warmth = await warmed.value { m.custom.texture = .init(warmth) }
        if let cut = await opened?.value { m.ambientOcclusion.texture = .init(cut) }
        look.surface = [relief == nil ? 0 : 1, look.surface.y, night == nil ? 0 : 1.3, rough == nil ? 0 : 0.55]
        globe.model?.materials = [m]
        isComplete = true
        applyLens()

        if isStar { await addGlow() } else {
            await addClouds()
            addAir()
            await addRings()
        }
        applyLens()
    }

    /// Clouds, air and rings are see-through and share a centre, so they need to be told their order.
    private func shell(_ mesh: MeshResource, _ m: CustomMaterial, scale: Float, order: Int32) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [m])
        e.scale = .one * scale
        e.components.set(ModelSortGroupComponent(group: shells, order: order))
        spin.addChild(e)
        return e
    }
    private let shells = ModelSortGroup(depthPass: nil)

    private func addClouds() async {
        guard let url = MediaStore.shared.texture(object.id, "clouds"), let t = await MaterialLibrary.shared.texture(url),
              var m = MaterialLibrary.shared.shader(.clouds) else { return }
        m.baseColor.texture = .init(t)
        clouds = shell(MeshFactory.globe(), m, scale: 1.008, order: 1)
    }

    private func addAir() {
        guard airStyle != nil, let m = MaterialLibrary.shared.shader(.air) else { return }
        air = shell(MeshFactory.globe(), m, scale: 1.035, order: 2)
    }

    private func addRings() async {
        guard let list = object.rings, !list.isEmpty, let radius = object.radiusKm, var m = MaterialLibrary.shared.shader(.rings) else { return }
        // Saturn's far, faint rings would dwarf the planet; show what a telescope shows.
        let shown = list.filter { $0.outerKm < radius * 2.6 }
        let media = MediaStore.shared, picture = media.texture(object.id, "ring")
        let span = shown.isEmpty ? list : shown
        var inner = span.map(\.innerKm).min()!, outer = span.map(\.outerKm).max()!
        var t: TextureResource?
        if let picture {
            t = await MaterialLibrary.shared.texture(picture)
            if let a = media.visual(object.id)?.ring.flatMap(media.asset), let i = a.innerKm, let o = a.outerKm { (inner, outer) = (i, o) }
        }
        if t == nil {
            let hex = object.id == "saturn" ? "#E8D9B4" : "#B9B2AA"
            t = await MaterialLibrary.shared.texture("ring-\(object.id)") { Painter.ringStrip(span, inner: inner, outer: outer, color: hex) }
        }
        guard let t else { return }
        m.baseColor.texture = .init(t)
        m.faceCulling = .none
        look.rings = [Float(inner / radius), Float(outer / radius), 0, 0]
        rings = shell(MeshFactory.ring(inner: look.rings.x, outer: look.rings.y), m, scale: 1, order: 3)
    }

    private func addGlow() async {
        let hex = object.color
        guard let t = await MaterialLibrary.shared.texture("glow-\(hex)", draw: { Painter.glow(UIColor(hex: hex)) }) else { return }
        let e = ModelEntity(mesh: .generatePlane(width: 7, height: 7), materials: [await Self.additive(t)])
        e.components.set(BillboardComponent())
        root.addChild(e)
        glow = e
    }

    static func additive(_ texture: TextureResource, opacity: Float = 1) async -> UnlitMaterial {
        var d = UnlitMaterial.Program.Descriptor()
        d.blendMode = .add
        d.applyPostProcessToneMap = false
        var m = UnlitMaterial(program: await UnlitMaterial.Program(descriptor: d))
        m.color = .init(tint: .white, texture: .init(texture))
        m.blending = .transparent(opacity: .init(scale: opacity, texture: .init(texture)))
        m.writesDepth = false
        m.faceCulling = .none
        return m
    }

    private func inside() -> Task<TextureResource?, Never>? {
        guard let layers = object.layers, !layers.isEmpty else { return nil }
        let hex = object.color
        return MaterialLibrary.shared.paint("inside-\(object.id)") { Painter.crossSection(layers, base: hex) }
    }

    /// Measured rocks are ordinary models that the shader can't cut, so the slice takes their place.
    private func addSlice(_ picture: TextureResource) {
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        m.color = .init(tint: .white, texture: .init(picture))
        m.opacityThreshold = 0.5
        let e = ModelEntity(mesh: .generatePlane(width: 1.98, height: 1.98), materials: [m])
        e.components.set(BillboardComponent())
        e.isEnabled = false
        root.addChild(e)
        slice = e
    }

    /// Venus and Titan hide their ground under cloud. This swaps the map for what radar and infrared have seen.
    func showGround(_ on: Bool) async {
        let media = MediaStore.shared
        guard let url = media.texture(object.id, on ? "surface" : "color"), let t = await MaterialLibrary.shared.texture(url) else { return }
        var relief: TextureResource?
        if let url = media.texture(object.id, on ? "surface_normal" : "normal") { relief = await MaterialLibrary.shared.texture(url, raw: true) }
        guard var m = globe.model?.materials.first as? CustomMaterial else { return }
        m.baseColor.texture = .init(t)
        if let relief { m.normal.texture = .init(relief) }
        globe.model?.materials = [m]
        look.surface.x = relief == nil ? 0 : 1
        look.air.w = on ? 0.15 : airStyle?.strength ?? 0
        air?.isEnabled = !on
        clouds?.isEnabled = !on
        applyLook()
    }

    var hasInterior: Bool { !(object.layers ?? []).isEmpty }
    var hasTemperature: Bool { object.physical?.temperatureC != nil || object.physical?.temperatureK != nil }

    // MARK: Changing things

    private func applyLook() {
        guard isLoaded else { return }
        for e in [globe, clouds, air, rings] {
            guard let e, var m = e.model?.materials.first as? CustomMaterial else { continue }
            m.withMutableUniforms(ofType: Look.self, stage: .surfaceShader) { values, _ in values = look }
            e.model?.materials = [m]
        }
    }

    /// Where the light comes from, in scene coordinates. Call again whenever the Sun has moved.
    func light(from position: SIMD3<Float>) {
        let sun = SIMD4(position, 0)
        guard sun != look.sun else { return }
        look.sun = sun
        applyLook()
    }

    /// Shows a layer inside a cone from the camera. A cosine of -1 covers the whole world; nil turns the Lens off.
    func setLens(_ layer: LensLayer?, direction: SIMD3<Float> = [0, 0, -1], cosine: Float = -1) {
        let next = layer.map { (direction, cosine, $0) }
        guard next?.0 != lens?.direction || next?.1 != lens?.cosine || next?.2 != lens?.layer else { return }
        lens = next.map { (direction: $0.0, cosine: $0.1, layer: $0.2) }
        applyLens()
    }

    private func applyLens() {
        look.lens = SIMD4(lens?.direction ?? [0, 0, -1], lens?.cosine ?? 2)
        look.show.x = isComplete && lens?.layer == .interior ? 1 : 0
        look.show.y = isComplete && lens?.layer == .temperature ? 1 : 0
        look.show.z = lens == nil ? 0 : 1
        slice?.isEnabled = lens?.layer == .interior
        measured?.isEnabled = slice == nil || lens?.layer != .interior
        applyLook()
    }
}
