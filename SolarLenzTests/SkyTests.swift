import XCTest
import simd
@testable import SolarLenz

final class SkyTests: XCTestCase {
    let store = ContentStore.shared
    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func testThePoleStarIsAsHighAsTheLatitude() throws {
        let polaris = try XCTUnwrap(store.object("polaris"))
        for lat in [10.0, 40.8, 65] {
            let s = RealSky(latitude: lat, longitude: -77.9, date: date(2026, 12, 26, 3)), d = try XCTUnwrap(s.direction(of: polaris, store: store))
            XCTAssertEqual(s.altitude(d), lat, accuracy: 0.8)
            XCTAssertEqual(RealSky.compass(s.room(d)), "north")
        }
    }

    /// At Greenwich on the June solstice the Sun is highest just after 12:00 UT, at 90 - 51.48 + 23.44 degrees.
    func testTheSunAtNoon() throws {
        let sun = try XCTUnwrap(store.object("sun")), s = RealSky(latitude: 51.48, longitude: 0, date: date(2026, 6, 21, 12, 2))
        let d = try XCTUnwrap(s.direction(of: sun, store: store))
        XCTAssertEqual(s.altitude(d), 61.96, accuracy: 0.15)
        XCTAssertEqual(RealSky.compass(s.room(d)), "south")
        let morning = RealSky(latitude: 51.48, longitude: 0, date: date(2026, 3, 20, 7))
        XCTAssertEqual(RealSky.compass(morning.room(try XCTUnwrap(morning.direction(of: sun, store: store)))), "east")
    }

    /// The Moon stood in front of the Sun during the eclipse of 8 April 2024.
    func testTheMoonAtAnEclipse() {
        let jd = OrbitMath.julianDate(date(2024, 4, 8, 18, 18)), earth = OrbitMath.position(store.object("earth")!.orbit!, at: jd)!
        let angle = acos(simd_dot(simd_normalize(-earth), RealSky.moon(jd))) * 180 / .pi
        XCTAssertLessThan(angle, 1)
    }

    func testTheTurnMatchesTheDirections() {
        let s = RealSky(latitude: -33.9, longitude: 151.2, date: date(2026, 1, 5, 11)), d = simd_normalize(SIMD3<Float>(0.3, 0.5, -0.7))
        XCTAssertLessThan(simd_length(s.rotation.act(d) - s.room(d)), 1e-4)
        XCTAssertEqual(simd_length(s.rotation.vector), 1, accuracy: 1e-4)
    }

    func testTodayAlwaysHasSomethingTrueToSay() {
        for day in 0..<365 {
            let d = date(2027, 1, 1, 12).addingTimeInterval(Double(day) * 86_400)
            XCTAssertNotNil(Today.now(store, date: d))
        }
    }

    func testMoonPhaseNames() {
        XCTAssertEqual(MoonPhases.name(0), "New moon")
        XCTAssertEqual(MoonPhases.name(.pi), "Full moon")
        XCTAssertEqual(MoonPhases.name(-.pi / 2), "Last quarter")
    }

    func testEveryJourneyStopHasSomethingToShow() {
        let x = Explorer.shared
        for l in store.lessons { for s in l.steps {
            XCTAssertNotNil(x.index.record(s.ref), "\(l.id): \(s.ref)")
            XCTAssertNotNil(JourneyStage.object(for: s.ref, in: x), "\(l.id): \(s.ref)")
        } }
    }

    func testEveryObjectIsInTheAtlasOnce() {
        let all = AtlasGroup.all.flatMap { $0.objects(store).map(\.id) }
        XCTAssertEqual(all.count, Set(all).count)
        XCTAssertEqual(Set(store.objects.map(\.id)).subtracting(all), [])
    }

    func testQuizzesHaveFiveQuestions() {
        XCTAssertEqual(QuizView.pick("mars", store: store, level: .student).count, 5)
        XCTAssertEqual(QuizView.pick(nil, store: store, level: .explorer).count, 5)
        for l in store.lessons { XCTAssertFalse(QuizView.pick(l.id, store: store, level: .student).isEmpty, l.id) }
    }
}
