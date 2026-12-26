import RealityKit
import UIKit

/// What the Lens shows.
nonisolated enum LensLayer: String, CaseIterable, Identifiable, Sendable {
    case interior, temperature
    var id: String { rawValue }
    var title: String { self == .interior ? "Inside" : "Temperature" }
}

/// Loads the shader graphs and textures once and hands out copies.
@MainActor
final class MaterialLibrary {
    static let shared = MaterialLibrary()
    // Worlds load side by side and ask for the same things, so the work itself is shared.
    private var shaders: [String: Task<ShaderGraphMaterial?, Never>] = [:]
    private var files: [String: Task<TextureResource?, Never>] = [:]
    private var textures: [String: TextureResource] = [:]

    func shader(_ name: String) async -> ShaderGraphMaterial? {
        if let s = shaders[name] { return await s.value }
        let work = Task { () -> ShaderGraphMaterial? in
            guard let url = Bundle.main.url(forResource: name, withExtension: "usda", subdirectory: "Shaders"),
                  let data = try? Data(contentsOf: url) else { Log.scene.error("Missing shader \(name)"); return nil }
            do { return try await ShaderGraphMaterial(named: "/Root/\(name)", from: data) } catch {
                Log.scene.error("Shader \(name) failed: \(String(describing: error))")
                return nil
            }
        }
        shaders[name] = work
        return await work.value
    }

    func texture(_ url: URL, raw: Bool = false) async -> TextureResource? {
        if let t = files[url.path] { return await t.value }
        let work = Task { () -> TextureResource? in
            do { return try await TextureResource(contentsOf: url, options: .init(semantic: raw ? .raw : .color, mipmapsMode: .allocateAndGenerateAll)) } catch {
                Log.scene.error("Texture \(url.lastPathComponent) failed: \(String(describing: error))")
                return nil
            }
        }
        files[url.path] = work
        return await work.value
    }

    func texture(_ key: String, raw: Bool = false, draw: () -> CGImage) async -> TextureResource? {
        if let t = textures[key] { return t }
        let t = try? await TextureResource(image: draw(), withName: nil, options: .init(semantic: raw ? .raw : .color, mipmapsMode: .allocateAndGenerateAll))
        textures[key] = t
        return t
    }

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
    private var clouds: ModelEntity?, air: ModelEntity?, rings: ModelEntity?, glow: ModelEntity?, inside: ModelEntity?
    private var ringSpan: (Float, Float) = (0, 0)
    private(set) var isLoaded = false
    private var lens: (direction: SIMD3<Float>, cosine: Float, layer: LensLayer)?
    private var sun = SIMD3<Float>.zero, isLit = false

    static let probe = UserDefaults.standard.string(forKey: "probe")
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
        let id = object.id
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
            await addInside()
            return
        }
        guard var m = await library.shader(isStar && Self.probe == "3" ? "Star" : "World") else { return }
        func set(_ name: String, _ t: TextureResource?) { if let t { m.put(name, t) } else { Log.scene.error("\(id) has no picture for \(name)") } }

        var color: TextureResource?
        if let url = media.texture(id, "color") { color = await library.texture(url) }
        if color == nil {
            let hex = object.color, banded = (object.radiusKm ?? 0) > 20_000
            color = await library.texture("surface-\(id)") { Painter.surface(color: hex, seed: id, banded: banded) }
        }
        set("ColorMap", color)
        let heat = object.physical
        set("ThermalMap", await library.texture("heat-\(id)") { Painter.heatMap(heat?.temperatureC, kelvin: heat?.temperatureK) })

        if isStar, Self.probe != "3" { m.put("Glowing", 1) }
        if isStar { m.put("EdgeColor", UIColor(hex: object.color).components * SIMD3(1, 0.5, 0.25)) }
        if Self.probe != "3" {
            let flat = await library.texture("flat", raw: true) { Painter.solid(UIColor(red: 0.5, green: 0.5, blue: 1, alpha: 1)) }
            let white = await library.texture("white") { Painter.solid(.white) }
            let black = await library.texture("black") { Painter.solid(.black) }
            if let url = media.texture(id, "normal"), let t = await library.texture(url, raw: true) {
                set("NormalMap", t)
                m.put("Relief", 1)
            } else { set("NormalMap", flat) }
            if let url = media.texture(id, "night"), let t = await library.texture(url) {
                set("NightMap", t)
                m.put("Night", 1.3)
            } else { set("NightMap", black) }
            if let url = media.texture(id, "roughness"), let t = await library.texture(url, raw: true) {
                set("RoughnessMap", t)
                m.put("Glint", 0.55)
            } else { set("RoughnessMap", white) }
            if let a = airStyle {
                m.put("Air", a.strength)
                m.put("AirColor", a.color)
                m.put("Softness", a.soft)
            }
        }
        globe.model?.materials = [m]

        if isStar { if Self.probe == nil { await addGlow() } } else {
            await addClouds()
            await addAir()
            await addRings()
        }
        await addInside()
        applySun()
        applyLens()
    }

    private func addClouds() async {
        guard let url = MediaStore.shared.texture(object.id, "clouds"), let t = await MaterialLibrary.shared.texture(url),
              var m = await MaterialLibrary.shared.shader("Clouds") else { return }
        m.put("ColorMap", t)
        let e = ModelEntity(mesh: MeshFactory.globe(), materials: [m])
        e.scale = .one * 1.008
        spin.addChild(e)
        clouds = e
    }

    private func addAir() async {
        guard let a = airStyle, var m = await MaterialLibrary.shared.shader("Air") else { return }
        m.put("AirColor", a.color)
        m.put("Air", a.strength)
        let e = ModelEntity(mesh: MeshFactory.globe(), materials: [m])
        e.scale = .one * 1.035
        spin.addChild(e)
        air = e
    }

    private func addRings() async {
        guard let list = object.rings, !list.isEmpty, let radius = object.radiusKm, var m = await MaterialLibrary.shared.shader("Rings") else { return }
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
        m.put("ColorMap", t)
        m.faceCulling = .none
        ringSpan = (Float(inner / radius), Float(outer / radius))
        let e = ModelEntity(mesh: MeshFactory.ring(inner: ringSpan.0, outer: ringSpan.1), materials: [m])
        spin.addChild(e)
        rings = e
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

    private func addInside() async {
        guard let layers = object.layers, !layers.isEmpty else { return }
        let hex = object.color
        guard let t = await MaterialLibrary.shared.texture("inside-\(object.id)", draw: { Painter.crossSection(layers, base: hex) }) else { return }
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        m.color = .init(tint: .white, texture: .init(t))
        m.opacityThreshold = 0.5
        let e = ModelEntity(mesh: .generatePlane(width: 1.98, height: 1.98), materials: [m])
        e.components.set(BillboardComponent())
        e.isEnabled = false
        root.addChild(e)
        inside = e
    }

    /// Venus and Titan hide their ground under cloud. This swaps the map for what radar and infrared have seen.
    func showGround(_ on: Bool) async {
        let media = MediaStore.shared
        guard let url = media.texture(object.id, on ? "surface" : "color"), let t = await MaterialLibrary.shared.texture(url) else { return }
        edit(globe) {
            $0.put("ColorMap", t)
            $0.put("Air", on ? 0.15 : airStyle?.strength ?? 0)
        }
        air?.isEnabled = !on
        guard on, let relief = media.texture(object.id, "surface_normal"), let n = await MaterialLibrary.shared.texture(relief, raw: true) else {
            edit(globe) { $0.put("Relief", 0) }
            return
        }
        edit(globe) { $0.put("NormalMap", n); $0.put("Relief", 1) }
    }

    var hasInterior: Bool { !(object.layers ?? []).isEmpty }
    var hasTemperature: Bool { object.physical?.temperatureC != nil || object.physical?.temperatureK != nil }

    // MARK: Changing things

    private func edit(_ entity: ModelEntity?, _ change: (inout ShaderGraphMaterial) -> Void) {
        guard let entity, var m = entity.model?.materials.first as? ShaderGraphMaterial else { return }
        change(&m)
        entity.model?.materials = [m]
    }

    /// Where the light comes from, in scene coordinates. Call again whenever the world or the Sun has moved.
    func light(from position: SIMD3<Float>) {
        guard position != sun || ringSpan.1 > 0 || !isLit else { return }
        isLit = isLoaded
        sun = position
        applySun()
    }

    private func applySun() {
        guard isLoaded else { return }
        let sun = sun, centre = root.position(relativeTo: nil)
        let axis = simd_normalize(spin.convert(direction: [0, 1, 0], to: nil)), radius = root.scale(relativeTo: nil).x, span = ringSpan
        for e in [clouds, air] { edit(e) { $0.put("SunPosition", sun) } }
        edit(globe) {
            $0.put("SunPosition", sun)
            $0.put("Axis", axis)
            guard span.1 > 0 else { return }
            $0.put("Centre", centre)
            $0.put("RingInner", span.0 * radius)
            $0.put("RingOuter", span.1 * radius)
        }
        edit(rings) {
            $0.put("SunPosition", sun)
            $0.put("Centre", centre)
            $0.put("Radius", radius)
        }
    }

    /// Shows a layer inside a cone from the camera. A cosine of -1 covers the whole world; nil turns the Lens off.
    func setLens(_ layer: LensLayer?, direction: SIMD3<Float> = [0, 0, -1], cosine: Float = -1) {
        let next = layer.map { (direction, cosine, $0) }
        guard next?.0 != lens?.direction || next?.1 != lens?.cosine || next?.2 != lens?.layer else { return }
        lens = next.map { (direction: $0.0, cosine: $0.1, layer: $0.2) }
        applyLens()
    }

    private func applyLens() {
        guard isLoaded else { return }
        let lens = lens
        let cut: Float = lens?.layer == .interior ? 1 : 0, heat: Float = lens?.layer == .temperature ? 1 : 0
        func aim(_ m: inout ShaderGraphMaterial) {
            m.put("LensDirection", lens?.direction ?? [0, 0, -1])
            m.put("LensCos", lens?.cosine ?? 2)
        }
        edit(globe) {
            aim(&$0)
            $0.put("Cut", cut)
            $0.put("Thermal", heat)
        }
        for e in [clouds, air] { edit(e) { aim(&$0); $0.put("Cut", lens == nil ? 0 : 1) } }
        inside?.isEnabled = cut == 1
    }
}

extension ShaderGraphMaterial {
    // A misspelt name or a wrong type would otherwise go unnoticed.
    private mutating func set(_ name: String, _ value: MaterialParameters.Value) {
        do { try setParameter(name: name, value: value) } catch { Log.scene.error("Shader value \(name): \(String(describing: error))") }
    }
    mutating func put(_ name: String, _ v: Float) { set(name, .float(v)) }
    mutating func put(_ name: String, _ v: SIMD3<Float>) { set(name, .simd3Float(v)) }
    mutating func put(_ name: String, _ v: TextureResource) { set(name, .textureResource(v)) }
}
