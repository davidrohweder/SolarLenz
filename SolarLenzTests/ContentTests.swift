import XCTest
@testable import SolarLenz

final class ContentTests: XCTestCase {
    let store = ContentStore.shared

    func testEverythingReads() {
        XCTAssertEqual(store.problems, [])
        XCTAssertEqual(store.planets.map(\.name), ["Mercury", "Venus", "Earth", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"])
        XCTAssertGreaterThan(store.objects.count, 200)
        XCTAssertFalse(store.lessons.isEmpty)
        XCTAssertFalse(store.answers.isEmpty)
    }

    func testLinksLeadSomewhere() {
        for lesson in store.lessons {
            for step in lesson.steps { XCTAssertNotNil(store[step.ref], "\(lesson.id) points at \(step.ref)") }
            for q in lesson.quiz ?? [] { XCTAssertNotNil(store.quiz[q], "\(lesson.id) asks \(q)") }
        }
        for q in store.quizList { XCTAssertTrue(q.choices.indices.contains(q.answer), q.id) }
    }

    func testEveryObjectHasAPlaceOnTheMap() {
        for o in store.objects { _ = Explorer.scale(for: o, store: store) }
        XCTAssertEqual(Explorer.scale(for: store.object("mars")!, store: store), .inner)
        XCTAssertEqual(Explorer.scale(for: store.object("titan")!, store: store), .solarSystem)
        XCTAssertEqual(Explorer.scale(for: store.object("sirius")!, store: store), .stars)
        XCTAssertEqual(Explorer.scale(for: store.object("orion-nebula")!, store: store), .galaxy)
        XCTAssertEqual(Explorer.scale(for: store.object("andromeda-galaxy")!, store: store), .universe)
    }

    func testSearchForgivesSpelling() {
        let index = SearchIndex(store)
        for (typed, id) in [("Halley", "halley"), ("red planet", "mars"), ("jupitr", "jupiter"), ("beetlegeuse", "betelgeuse"), ("andromeda gal", "andromeda-galaxy")] {
            XCTAssertTrue(index.search(typed, limit: 3).contains { $0.record.id == id }, typed)
        }
        XCTAssertTrue(index.search("zzzzqqq").isEmpty)
    }
}
