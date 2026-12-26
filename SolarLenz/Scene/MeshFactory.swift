import RealityKit
import simd

/// Shapes the app builds itself, so that textures line up with real longitudes.
enum MeshFactory {
    private static var cache: [String: MeshResource] = [:]

    private static func cached(_ key: String, _ make: () -> MeshDescriptor) -> MeshResource {
        if let mesh = cache[key] { return mesh }
        let mesh = (try? MeshResource.generate(from: [make()])) ?? .generateSphere(radius: 1)
        cache[key] = mesh
        return mesh
    }

    /// Point on a unit globe. North is +y, longitude 0 is +x, and east runs towards -z.
    static func globePoint(lat: Float, lon: Float) -> SIMD3<Float> {
        [cos(lat) * cos(lon), sin(lat), -cos(lat) * sin(lon)]
    }

    /// A globe for equirectangular maps with longitude 0 in the centre.
    static func globe(detail: Int = 96) -> MeshResource {
        cached("globe\(detail)") {
            let rows = detail / 2
            var p: [SIMD3<Float>] = [], t: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], index: [UInt32] = []
            for r in 0...rows {
                let v = Float(r) / Float(rows), lat = (v - 0.5) * .pi
                for c in 0...detail {
                    let u = Float(c) / Float(detail), lon = (u - 0.5) * 2 * .pi
                    p.append(globePoint(lat: lat, lon: lon))
                    t.append([-sin(lon), 0, -cos(lon)])
                    uv.append([u, v])
                }
            }
            let w = UInt32(detail + 1)
            for r in 0..<UInt32(rows) {
                for c in 0..<UInt32(detail) {
                    let a = r * w + c
                    index += [a, a + 1, a + w + 1, a, a + w + 1, a + w]
                }
            }
            var d = MeshDescriptor(name: "globe")
            d.positions = .init(p)
            d.normals = .init(p)
            d.tangents = .init(t)
            d.textureCoordinates = .init(uv)
            d.primitives = .triangles(index)
            return d
        }
    }

    /// A lumpy body, for worlds too small to pull themselves round.
    static func rock(seed: UInt64) -> MeshResource {
        cached("rock\(seed)") {
            let detail = 48, rows = 24
            var rng = SeededRandom(seed: seed)
            let waves = (0..<14).map { i -> (SIMD3<Float>, Float, Float) in
                let f = Float(1.2 + Double(i) * 0.45)
                return (rng.unitVector() * f, Float(rng.next(in: 0...6.28)), 0.16 / f)
            }
            func height(_ n: SIMD3<Float>) -> Float { 1 + waves.reduce(0) { $0 + sin(simd_dot(n, $1.0) * 2 + $1.1) * $1.2 } }
            var p: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], t: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], index: [UInt32] = []
            for r in 0...rows {
                let v = Float(r) / Float(rows), lat = (v - 0.5) * .pi
                for c in 0...detail {
                    let u = Float(c) / Float(detail), lon = (u - 0.5) * 2 * .pi
                    let n = globePoint(lat: lat, lon: lon)
                    p.append(n * height(n))
                    // Slope of the height field, by sampling either side.
                    let a = simd_normalize(abs(n.y) < 0.95 ? simd_cross([0, 1, 0], n) : simd_cross([1, 0, 0], n)), b = simd_cross(n, a)
                    let e: Float = 0.03
                    func s(_ d: SIMD3<Float>) -> SIMD3<Float> { let q = simd_normalize(n + d * e); return q * height(q) }
                    nrm.append(simd_normalize(simd_cross(s(a) - s(-a), s(b) - s(-b))))
                    t.append([-sin(lon), 0, -cos(lon)])
                    uv.append([u, v])
                }
            }
            let w = UInt32(detail + 1)
            for r in 0..<UInt32(rows) {
                for c in 0..<UInt32(detail) {
                    let a = r * w + c
                    index += [a, a + 1, a + w + 1, a, a + w + 1, a + w]
                }
            }
            var d = MeshDescriptor(name: "rock")
            d.positions = .init(p)
            d.normals = .init(nrm)
            d.tangents = .init(t)
            d.textureCoordinates = .init(uv)
            d.primitives = .triangles(index)
            return d
        }
    }

    /// A flat ring in the equator plane. u runs from the inner edge to the outer edge.
    static func ring(inner: Float, outer: Float) -> MeshResource {
        cached("ring\(inner)-\(outer)") {
            let n = 180
            var p: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], index: [UInt32] = []
            for i in 0...n {
                let a = Float(i) / Float(n) * 2 * .pi, d = SIMD3<Float>(cos(a), 0, sin(a))
                p += [d * inner, d * outer]
                uv += [[0.001, 0.5], [0.999, 0.5]]
                if i < n {
                    let k = UInt32(i * 2)
                    index += [k, k + 2, k + 1, k + 1, k + 2, k + 3]
                }
            }
            var d = MeshDescriptor(name: "ring")
            d.positions = .init(p)
            d.normals = .init(p.map { _ in SIMD3<Float>(0, 1, 0) })
            d.textureCoordinates = .init(uv)
            d.primitives = .triangles(index)
            return d
        }
    }

    /// A thin closed tube along `points`, for orbits drawn in a room.
    static func tube(_ points: [SIMD3<Float>], radius: Float, closed: Bool = true) -> MeshResource? {
        guard points.count > 2 else { return nil }
        let sides = 5, n = points.count
        var p: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], index: [UInt32] = []
        for i in 0..<n {
            let next = points[closed ? (i + 1) % n : min(i + 1, n - 1)], last = points[closed ? (i + n - 1) % n : max(i - 1, 0)]
            let along = simd_normalize(next - last)
            let side = simd_normalize(simd_cross(along, abs(along.y) < 0.9 ? [0, 1, 0] : [1, 0, 0])), up = simd_cross(side, along)
            for s in 0..<sides {
                let a = Float(s) / Float(sides) * 2 * .pi, d = side * cos(a) + up * sin(a)
                p.append(points[i] + d * radius)
                nrm.append(d)
            }
        }
        for i in 0..<(closed ? n : n - 1) {
            for s in 0..<sides {
                let a = UInt32(i * sides + s), b = UInt32(i * sides + (s + 1) % sides)
                let c = UInt32((i + 1) % n * sides + s), d = UInt32((i + 1) % n * sides + (s + 1) % sides)
                index += [a, b, c, b, d, c]
            }
        }
        var d = MeshDescriptor(name: "tube")
        d.positions = .init(p)
        d.normals = .init(nrm)
        d.primitives = .triangles(index)
        return try? MeshResource.generate(from: [d])
    }

    struct Speck { var position: SIMD3<Float>; var size: Float; var shade: Float }

    /// Many small squares in one mesh, each facing `eye` (or outwards both ways when nil). `shade` picks a column of the texture strip.
    static func specks(_ specks: [Speck], eye: SIMD3<Float>?) -> MeshResource? {
        guard !specks.isEmpty else { return nil }
        var p: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], index: [UInt32] = []
        let corners: [SIMD2<Float>] = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
        for speck in specks {
            let planes: [SIMD3<Float>] = eye.map { [simd_normalize($0 - speck.position)] } ?? [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
            for n in planes {
                let side = simd_normalize(simd_cross(abs(n.y) < 0.9 ? [0, 1, 0] : [1, 0, 0], n)), up = simd_cross(n, side)
                let k = UInt32(p.count)
                let column = (min(max(speck.shade, 0), 0.999) * 8).rounded(.down)
                for c in corners {
                    p.append(speck.position + (side * c.x + up * c.y) * speck.size)
                    uv.append([(column + 0.5 + c.x * 0.48) / 8, 0.5 + c.y * 0.48])
                }
                index += [k, k + 1, k + 2, k, k + 2, k + 3]
            }
        }
        var d = MeshDescriptor(name: "specks")
        d.positions = .init(p)
        d.textureCoordinates = .init(uv)
        d.primitives = .triangles(index)
        return try? MeshResource.generate(from: [d])
    }
}

/// The same "random" shapes every time, on every phone.
nonisolated struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    init(_ text: String) { self.init(seed: text.utf8.reduce(5381) { ($0 << 5) &+ $0 &+ UInt64($1) }) }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(in range: ClosedRange<Double>) -> Double { .random(in: range, using: &self) }
    mutating func unitVector() -> SIMD3<Float> {
        let z = next(in: -1...1), a = next(in: 0...(2 * .pi)), r = sqrt(1 - z * z)
        return [Float(r * cos(a)), Float(z), Float(r * sin(a))]
    }
}
