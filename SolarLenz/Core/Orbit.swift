import Foundation
import simd

/// Positions of bodies from their orbital elements, in the units of the semi-major axis given.
/// Axes follow the J2000 ecliptic: x to the equinox, z to the ecliptic north pole.
nonisolated enum OrbitMath {
    static let kmPerAu = 149_597_870.7
    static let j2000 = 2_451_545.0

    static func julianDate(_ date: Date) -> Double { date.timeIntervalSince1970 / 86_400 + 2_440_587.5 }

    /// Elements at one moment, angles in degrees.
    struct Elements: Equatable {
        var a = 1.0, e = 0.0, i = 0.0, node = 0.0, argPeri = 0.0, meanAnomaly = 0.0
    }

    /// Nil when the content doesn't describe an orbit.
    static func elements(_ orbit: SpaceObject.Orbit, at jd: Double) -> Elements? {
        let e0 = orbit.eccentricity ?? 0
        guard var a = orbit.semiMajorAxisAu ?? orbit.semiMajorAxisKm.map({ $0 / kmPerAu })
                ?? orbit.perihelionAu.map({ $0 / (1 - e0) }) else { return nil }
        var el = Elements(a: a, e: e0, i: orbit.inclinationDeg ?? 0, node: orbit.ascendingNodeDeg ?? 0,
                          argPeri: orbit.argPeriapsisDeg ?? 0, meanAnomaly: orbit.meanAnomalyDeg ?? 0)
        if let rate = orbit.perCentury, let l0 = orbit.meanLongitudeDeg, let p0 = orbit.longPerihelionDeg {
            let t = (jd - j2000) / 36_525
            a += rate.a * t
            let peri = p0 + rate.peri * t
            el.a = a
            el.e = e0 + rate.e * t
            el.i += rate.i * t
            el.node += rate.node * t
            el.argPeri = peri - el.node
            el.meanAnomaly = l0 + rate.L * t - peri
        } else if e0 >= 1, let perihelion = orbit.perihelionJD {
            // Mean motion of a hyperbola about the Sun, degrees per day.
            el.meanAnomaly = 0.9856076686 / pow(abs(a), 1.5) * (jd - perihelion)
        } else if let period = orbit.periodDays, period != 0 {
            el.meanAnomaly += 360 * (jd - (orbit.epochJD ?? j2000)) / period
        }
        return el
    }

    static func eccentricAnomaly(meanDeg: Double, e: Double) -> Double {
        let m = remainder(meanDeg, 360) * .pi / 180
        var x = e < 0.8 ? m : (m < 0 ? -Double.pi : .pi)
        for _ in 0..<60 {
            let step = (x - e * sin(x) - m) / (1 - e * cos(x))
            x -= step
            if abs(step) < 1e-12 { break }
        }
        return x
    }

    static func hyperbolicAnomaly(meanDeg: Double, e: Double) -> Double {
        let m = meanDeg * .pi / 180
        var h = asinh(m / e)
        for _ in 0..<60 {
            let step = (e * sinh(h) - h - m) / (e * cosh(h) - 1)
            h -= step
            if abs(step) < 1e-12 { break }
        }
        return h
    }

    static func position(_ el: Elements) -> SIMD3<Double> {
        if el.e >= 1 {
            let h = hyperbolicAnomaly(meanDeg: el.meanAnomaly, e: el.e), a = abs(el.a)
            return rotate(a * (el.e - cosh(h)), a * sqrt(el.e * el.e - 1) * sinh(h), el)
        }
        return point(el, eccentric: eccentricAnomaly(meanDeg: el.meanAnomaly, e: el.e))
    }

    static func position(_ orbit: SpaceObject.Orbit, at jd: Double) -> SIMD3<Double>? { elements(orbit, at: jd).map(position) }

    /// The whole ellipse, evenly spaced in eccentric anomaly and starting at the body itself.
    static func path(_ el: Elements, points: Int) -> [SIMD3<Double>] {
        guard el.e < 1 else {
            let start = max(-1.6, -acosh(max(1, 40 / abs(el.a) + el.e) / el.e))
            return (0..<points).map {
                let h = start + (-2 * start) * Double($0) / Double(points - 1), a = abs(el.a)
                return rotate(a * (el.e - cosh(h)), a * sqrt(el.e * el.e - 1) * sinh(h), el)
            }
        }
        let start = eccentricAnomaly(meanDeg: el.meanAnomaly, e: el.e)
        return (0..<points).map { point(el, eccentric: start - 2 * .pi * Double($0) / Double(points)) }
    }

    private static func point(_ el: Elements, eccentric x: Double) -> SIMD3<Double> {
        rotate(el.a * (cos(x) - el.e), el.a * sqrt(1 - el.e * el.e) * sin(x), el)
    }

    private static func rotate(_ x: Double, _ y: Double, _ el: Elements) -> SIMD3<Double> {
        let w = el.argPeri * .pi / 180, o = el.node * .pi / 180, i = el.i * .pi / 180
        let (cw, sw, co, so, ci, si) = (cos(w), sin(w), cos(o), sin(o), cos(i), sin(i))
        return [(cw * co - sw * so * ci) * x + (-sw * co - cw * so * ci) * y,
                (cw * so + sw * co * ci) * x + (-sw * so + cw * co * ci) * y,
                sw * si * x + cw * si * y]
    }

    // MARK: Directions

    static let obliquity = 23.439_291 * Double.pi / 180

    /// Unit vector on the ecliptic axes for a sky position.
    static func direction(raDeg: Double, decDeg: Double) -> SIMD3<Double> {
        let ra = raDeg * .pi / 180, dec = decDeg * .pi / 180
        let q = SIMD3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))
        return [q.x, cos(obliquity) * q.y + sin(obliquity) * q.z, -sin(obliquity) * q.y + cos(obliquity) * q.z]
    }

    /// Ecliptic axes (z up) to the scene's axes (y up).
    static func scene(_ v: SIMD3<Double>) -> SIMD3<Float> { [Float(v.x), Float(v.z), Float(-v.y)] }

    /// Which way a globe is turned: its north pole and its spin at `jd`, in scene axes.
    static func orientation(_ pole: SpaceObject.Pole, at jd: Double) -> simd_quatf {
        let north = simd_normalize(scene(direction(raDeg: pole.raDeg, decDeg: pole.decDeg)))
        // The prime meridian is measured from where the body's equator crosses the celestial equator.
        let node = simd_normalize(scene(direction(raDeg: pole.raDeg + 90, decDeg: 0)))
        let w = ((pole.w0Deg ?? 0) + (pole.wDegPerDay ?? 0) * (jd - j2000)).truncatingRemainder(dividingBy: 360)
        let base = simd_float3x3(columns: (node, north, simd_cross(node, north)))
        return simd_quatf(base) * simd_quatf(angle: Float(w * .pi / 180), axis: [0, 1, 0])
    }
}
