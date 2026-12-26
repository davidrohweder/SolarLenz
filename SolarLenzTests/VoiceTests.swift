import XCTest
@testable import SolarLenz

/// Runs the sentences the content team wrote through the same code the microphone uses.
final class VoiceTests: XCTestCase {
    struct Case: Decodable { var say: String; var pointedAt: String?; var current: String?; var intent: [String]; var target: String?; var attribute: String?; var other: String? }
    struct File: Decodable { var items: [Case] }

    static let store = ContentStore.shared
    static let index = SearchIndex(store)
    let understanding = Understanding(store: store, index: index)
    let engine = AnswerEngine(store: store, index: index, miles: false)

    private func name(_ i: Intent) -> (String, String?) {
        func clean(_ s: String?) -> String? { s?.replacingOccurrences(of: "constellation-", with: "constellation:") }
        switch i {
        case .goTo(let t): return ("show", clean(t))
        case .identify(let t): return ("describe", clean(t))
        case .attribute(_, let t): return ("attribute", t)
        case .compare(let a, _): return ("compare", a)
        case .which(_, _, let l): return ("compare", l.first)
        case .place(let t): return ("placeAR", t)
        case .lens(_, let t): return ("inside", t)
        case .quiz(let t): return ("quiz", t)
        case .journey(let t): return ("lesson", t)
        case .places(let t): return ("features", t)
        case .ready(let r): return ("answer", r.ref)
        case .simpler: return ("level", nil)
        case .more: return ("more", nil)
        case .again: return ("repeat", nil)
        case .stop: return ("stop", nil)
        case .back: return ("navigate", nil)
        case .zoom: return ("zoom", nil)
        case .faster: return ("timeControl", nil)
        case .superlative, .count, .help, .between: return ("answer", nil)
        case .question: return ("question", nil)
        default: return ("\(i)", nil)
        }
    }

    func testContentSentences() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "voice-tests", withExtension: "json"))
        let cases = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).items
        var wrong: [String] = []
        for c in cases {
            let intent = understanding.parse(c.say, context: TalkContext(target: c.pointedAt ?? c.current))
            var (got, target) = name(intent)
            var allowed = Set(c.intent)
            // Flying somewhere and showing it are the same action here, and so are naming and describing.
            if allowed.contains("travel") { allowed.insert("show") }
            if allowed.contains("identify") { allowed.insert("describe") }
            if got == "question" {
                let found = engine.lookUp(c.say, about: c.pointedAt ?? c.current, level: .student)
                got = found == nil ? "notUnderstood" : "answer"
                target = found?.about.first
                if found != nil { allowed.formUnion(allowed.intersection(["describe"]).isEmpty ? [] : ["answer"]) }
            }
            let isRight = allowed.contains(got) && (c.target == nil || target == nil || target == c.target || got == "lesson")
            if !isRight { wrong.append("\"\(c.say)\" gave \(got) \(target ?? "-"), wanted \(c.intent.joined(separator: "/")) \(c.target ?? "-")") }
        }
        print("VOICE \(cases.count - wrong.count)/\(cases.count)")
        wrong.forEach { print("VOICE-MISS", $0) }
        XCTAssertGreaterThanOrEqual(Double(cases.count - wrong.count) / Double(cases.count), 0.97, wrong.joined(separator: "\n"))
    }

    func testMisheardNames() {
        for (said, id) in [("show me sat urn", "saturn"), ("go to you're a nuss", "uranus"), ("tell me about beetle juice", "betelgeuse"), ("take me to jupitor", "jupiter"), ("show me gannymede", "ganymede"), ("where is plutoe", "pluto")] {
            let (_, target) = name(understanding.parse(said, context: TalkContext()))
            XCTAssertEqual(target, id, said)
        }
    }

    func testConversationKeepsContext() {
        var talk = TalkContext(target: "saturn")
        XCTAssertEqual(understanding.parse("how big is it", context: talk), .attribute(.size, of: "saturn"))
        talk.lastAttribute = .size
        talk.remember(["saturn"])
        talk.target = nil
        XCTAssertEqual(understanding.parse("and Mars?", context: talk), .attribute(.size, of: "mars"))
        talk.remember(["mars"])
        XCTAssertEqual(understanding.parse("which one is hotter", context: talk), .which(.temperature, more: true, among: ["mars", "saturn"]))
        XCTAssertEqual(understanding.parse("take me there", context: talk), .goTo("mars"))
        XCTAssertEqual(understanding.parse("compare it with Earth", context: talk), .compare("mars", "earth"))
    }

    func testCommands() {
        let none = TalkContext()
        XCTAssertEqual(understanding.parse("zoom out", context: none), .zoom(-1))
        XCTAssertEqual(understanding.parse("show me the Milky Way", context: none), .scale(.galaxy))
        XCTAssertEqual(understanding.parse("switch to 2D", context: none), .mode(.flat))
        XCTAssertEqual(understanding.parse("hide the labels", context: none), .labels(false))
        guard case .date(let d) = understanding.parse("go to 20 July 1969", context: none) else { return XCTFail("no date") }
        XCTAssertEqual(Calendar.current.component(.year, from: d), 1969)
    }

    func testNeverInventsAnAnswer() {
        XCTAssertNil(engine.lookUp("what is the best pizza topping", about: "mars", level: .student))
        XCTAssertNil(engine.lookUp("banana sandwich", about: nil, level: .student))
    }
}
