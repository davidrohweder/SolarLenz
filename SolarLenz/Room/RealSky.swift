import Foundation
import simd

/// Works out what is where in the sky above a place on Earth.
nonisolated struct RealSky {
    let latitude: Double, longitude: Double
    let date: Date
    private let east: SIMD3<Float>, up: SIMD3<Float>, north: SIMD3<Float>

    init(latitude: Double, longitude: Double, date: Date) {
        (self.latitude, self.longitude, self.date) = (latitude, longitude, date)
        let d = OrbitMath.julianDate(date) - OrbitMath.j2000
        // How far the sky has turned over this place, in degrees.
        let turn = (280.460_618_37 + 360.985_647_366_29 * d + longitude).truncatingRemainder(dividingBy: 360)
        up = simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: turn, decDeg: latitude)))
        east = simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: turn + 90, decDeg: 0)))
        north = simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: turn + 180, decDeg: 90 - latitude)))
    }

    /// From the scene's fixed axes to the room: x points east, y up, z south.
    func room(_ d: SIMD3<Float>) -> SIMD3<Float> { [simd_dot(d, east), simd_dot(d, up), -simd_dot(d, north)] }
    /// The same turn as a rotation, for the dome of stars.
    var rotation: simd_quatf {
        simd_quatf(simd_float3x3(rows: [east, up, -north]))
    }
    func altitude(_ d: SIMD3<Float>) -> Double { Double(asin(min(max(simd_dot(simd_normalize(d), up), -1), 1))) * 180 / .pi }

    /// Which way to look from Earth, in the scene's axes. Nil when it isn't known well enough.
    func direction(of o: SpaceObject, store: ContentStore) -> SIMD3<Float>? {
        let jd = OrbitMath.julianDate(date)
        if o.id == "moon" { return simd_normalize(OrbitMath.scene(Self.moon(jd))) }
        if let s = o.sky { return simd_normalize(OrbitMath.scene(OrbitMath.direction(raDeg: s.raDeg, decDeg: s.decDeg))) }
        guard let earth = store.object("earth")?.orbit.flatMap({ OrbitMath.position($0, at: jd) }) else { return nil }
        if o.id == "sun" { return simd_normalize(OrbitMath.scene(-earth)) }
        guard o.parent == "sun", o.id != "earth", let p = o.orbit.flatMap({ OrbitMath.position($0, at: jd) }) else { return nil }
        return simd_normalize(OrbitMath.scene(p - earth))
    }

    /// The Moon's direction from its main motions, good to about half a degree.
    static func moon(_ jd: Double) -> SIMD3<Double> {
        let d = jd - OrbitMath.j2000, r = Double.pi / 180
        let mean = 218.316 + 13.176_396 * d, m = (134.963 + 13.064_993 * d) * r, f = (93.272 + 13.229_350 * d) * r
        let sun = (357.529 + 0.985_600_28 * d) * r, away = (297.850 + 12.190_749 * d) * r
        let lon = (mean + 6.289 * sin(m) + 1.274 * sin(2 * away - m) + 0.658 * sin(2 * away) - 0.186 * sin(sun)) * r
        let lat = (5.128 * sin(f) + 0.281 * sin(m + f) + 0.278 * sin(m - f)) * r
        return [cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat)]
    }

    static func compass(_ d: SIMD3<Float>) -> String {
        let a = (atan2(Double(d.x), Double(-d.z)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((a / 45).rounded()) % 8]
    }
}
