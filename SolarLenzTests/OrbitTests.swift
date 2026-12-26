import XCTest
import simd
@testable import SolarLenz

final class OrbitTests: XCTestCase {
    let store = ContentStore.shared
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Double {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return OrbitMath.julianDate(c.date(from: DateComponents(year: y, month: m, day: d))!)
    }

    func testJulianDate() { XCTAssertEqual(date(2000, 1, 1), 2_451_544.5, accuracy: 1e-6) }

    func testKeplerSolver() {
        for e in [0.0, 0.2, 0.7, 0.97] {
            for m in stride(from: -170.0, through: 170, by: 35) {
                let x = OrbitMath.eccentricAnomaly(meanDeg: m, e: e)
                XCTAssertEqual(x - e * sin(x), m * .pi / 180, accuracy: 1e-9)
            }
        }
    }

    /// Mars was closest to Earth for almost 60,000 years on 27 August 2003, at 0.3727 au.
    func testMarsIn2003() throws {
        let mars = try XCTUnwrap(store.object("mars")?.orbit), earth = try XCTUnwrap(store.object("earth")?.orbit), t = date(2003, 8, 27)
        let d = simd_length(OrbitMath.position(mars, at: t)! - OrbitMath.position(earth, at: t)!)
        XCTAssertEqual(d, 0.3727, accuracy: 0.002)
    }

    /// Jupiter and Saturn met in the sky on 21 December 2020, a tenth of a degree apart.
    func testGreatConjunction() throws {
        let t = date(2020, 12, 21), here = OrbitMath.position(try XCTUnwrap(store.object("earth")?.orbit), at: t)!
        let a = OrbitMath.position(store.object("jupiter")!.orbit!, at: t)! - here, b = OrbitMath.position(store.object("saturn")!.orbit!, at: t)! - here
        let degrees = acos(simd_dot(simd_normalize(a), simd_normalize(b))) * 180 / .pi
        XCTAssertLessThan(degrees, 0.4)
    }

    func testPathStartsAtTheBody() {
        let el = OrbitMath.elements(store.object("mars")!.orbit!, at: OrbitMath.j2000)!
        XCTAssertLessThan(simd_length(OrbitMath.path(el, points: 64)[0] - OrbitMath.position(el)), 1e-9)
    }

    func testOrientationIsARotation() {
        let q = OrbitMath.orientation(store.object("earth")!.pole!, at: OrbitMath.j2000)
        XCTAssertEqual(q.length, 1, accuracy: 1e-4)
        // Earth's north pole leans 23.4 degrees from the scene's up axis.
        XCTAssertEqual(acos(q.act([0, 1, 0]).y) * 180 / .pi, 23.44, accuracy: 0.05)
    }
}
