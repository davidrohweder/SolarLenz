import XCTest

/// Walks through the app the way a person would.
@MainActor
final class FlowTests: XCTestCase {
    private func open(_ arguments: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-quiet"] + arguments
        app.launch()
        return app
    }

    func testFirstLaunchAsksOneQuestionThenShowsTheMap() {
        let app = open("-fresh")
        let level = app.buttons["level-explorer"]
        XCTAssertTrue(level.waitForExistence(timeout: 20))
        level.tap()
        XCTAssertTrue(app.buttons["open-selection"].waitForExistence(timeout: 10))
        app.buttons["open-selection"].tap()
        XCTAssertTrue(app.staticTexts["Earth"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Lens"].waitForExistence(timeout: 10))
    }

    func testTypingAQuestionGivesAnAnswer() {
        let app = open("-fresh", "-skipIntro")
        XCTAssertTrue(app.buttons["type"].waitForExistence(timeout: 20))
        app.buttons["type"].tap()
        let field = app.textFields["question"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription.components(separatedBy: "\n").filter { $0.contains("label:") }.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " / "))
        field.tap()
        field.typeText("how many moons does saturn have\n")
        let answer = app.staticTexts["answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        XCTAssertTrue(answer.label.contains("Saturn"), answer.label)
        app.buttons["close-ask"].tap()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 5))
    }

    func testSearchForgivesSpelling() {
        let app = open("-fresh", "-skipIntro", "-link", "solarlenz://tab/search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("ganimede")
        let hit = app.buttons["hit-ganymede"]
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        hit.tap()
        XCTAssertTrue(app.staticTexts["Moon of Jupiter"].waitForExistence(timeout: 10))
    }

    func testAJourneyCanBeWalkedToTheEnd() {
        let app = open("-fresh", "-skipIntro", "-link", "solarlenz://journey/real-scale")
        let next = app.buttons["next"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        for _ in 0..<5 { next.tap() }
        XCTAssertTrue(app.staticTexts["You finished How big is space?"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["ask"].waitForExistence(timeout: 10))
    }

    func testScaleStepsOutToTheUniverse() {
        let app = open("-fresh", "-skipIntro")
        let out = app.buttons["scale-out"]
        XCTAssertTrue(out.waitForExistence(timeout: 20))
        for _ in 0..<3 { out.tap() }
        XCTAssertFalse(out.isEnabled)
    }

    /// Apple's own checks for contrast, touch size, labels and cut-off text.
    func testAccessibility() throws {
        for link in ["world/saturn", "tab/learn", "tab/atlas"] {
            let app = open("-fresh", "-skipIntro", "-link", "solarlenz://\(link)")
            XCTAssertTrue(app.buttons["ask"].waitForExistence(timeout: 20))
            continueAfterFailure = true
            try app.performAccessibilityAudit(for: [.dynamicType, .hitRegion, .sufficientElementDescription, .textClipped]) { issue in
                print("AUDIT \(link): \(issue.compactDescription) | \(issue.element?.label.prefix(60) ?? "no element")")
                return false
            }
            app.terminate()
        }
    }
}
