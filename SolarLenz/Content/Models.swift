import Foundation

/// The three reading levels every learning text is written in.
nonisolated enum ReadingLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case explorer, student, expert
    var id: String { rawValue }
    var title: String {
        switch self {
        case .explorer: "Simple"
        case .student: "Standard"
        case .expert: "Deep"
        }
    }
}

nonisolated struct Levels: Codable, Hashable, Sendable {
    var explorer: String
    var student: String
    var expert: String
    subscript(level: ReadingLevel) -> String {
        switch level {
        case .explorer: explorer
        case .student: student
        case .expert: expert
        }
    }
}

nonisolated enum ObjectKind: String, Codable, Sendable, CaseIterable {
    case star, planet, dwarfPlanet, moon, asteroid, kuiperObject, comet, interstellarObject, region
    case brownDwarf, whiteDwarf, neutronStar, blackHole, exoplanet, nebula, starCluster, galaxy, cosmicStructure
    case unknown

    init(from decoder: Decoder) throws {
        self = ObjectKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    var label: String {
        switch self {
        case .star: "Star"
        case .planet: "Planet"
        case .dwarfPlanet: "Dwarf planet"
        case .moon: "Moon"
        case .asteroid: "Asteroid"
        case .kuiperObject: "Kuiper belt object"
        case .comet: "Comet"
        case .interstellarObject: "Visitor from another star"
        case .region: "Region of space"
        case .brownDwarf: "Brown dwarf"
        case .whiteDwarf: "White dwarf"
        case .neutronStar: "Neutron star"
        case .blackHole: "Black hole"
        case .exoplanet: "Planet of another star"
        case .nebula: "Nebula"
        case .starCluster: "Star cluster"
        case .galaxy: "Galaxy"
        case .cosmicStructure: "Cosmic structure"
        case .unknown: "Object"
        }
    }
}

nonisolated struct SpaceObject: Codable, Identifiable, Hashable, Sendable {
    struct Section: Codable, Hashable, Sendable { var title: String; var text: Levels }
    struct Discovery: Codable, Hashable, Sendable { var by: String?; var year: Int?; var note: String? }
    struct Temperature: Codable, Hashable, Sendable { var min: Double?; var mean: Double?; var max: Double? }
    struct Physical: Codable, Hashable, Sendable {
        var radiusKm: Double?, equatorialRadiusKm: Double?, polarRadiusKm: Double?
        var dimensionsKm: [Double]?
        var massKg: Double?, densityGcm3: Double?, gravityMs2: Double?, escapeVelocityKms: Double?, albedo: Double?
        var rotationHours: Double?, dayLengthHours: Double?, axialTiltDeg: Double?
        var tidallyLocked: Bool?
        var temperatureC: Temperature?
        var surfacePressureBar: Double?
        var knownMoons: Int?
        var hasRings: Bool?
        var radiusSolar: Double?, massSolar: Double?, luminositySolar: Double?, temperatureK: Double?
        var spectralType: String?
        var ageGyr: Double?, radiusEarth: Double?, massEarth: Double?, diameterLy: Double?
    }
    struct Pole: Codable, Hashable, Sendable { var raDeg: Double; var decDeg: Double; var w0Deg: Double?; var wDegPerDay: Double? }
    struct Rates: Codable, Hashable, Sendable { var a = 0.0, e = 0.0, i = 0.0, L = 0.0, peri = 0.0, node = 0.0 }
    struct Orbit: Codable, Hashable, Sendable {
        var frame: String?
        var semiMajorAxisKm: Double?, semiMajorAxisAu: Double?, eccentricity: Double?, inclinationDeg: Double?
        var ascendingNodeDeg: Double?, argPeriapsisDeg: Double?, meanAnomalyDeg: Double?, epochJD: Double?
        var periodDays: Double?, speedKms: Double?
        var perCentury: Rates?
        var meanLongitudeDeg: Double?, longPerihelionDeg: Double?
        var perihelionAu: Double?, perihelionJD: Double?
        /// Only "good" positions may be called "where it is now".
        var positionAccuracy: String?
    }
    struct Sky: Codable, Hashable, Sendable {
        var raDeg: Double, decDeg: Double
        var distanceLy: Double?, magnitude: Double?
        var constellation: String?
    }
    struct Gas: Codable, Hashable, Sendable { var name: String; var percent: Double? }
    struct Atmosphere: Codable, Hashable, Sendable { var note: String?; var gases: [Gas]? }
    struct Layer: Codable, Hashable, Sendable { var name: String; var outerRadiusFraction: Double; var note: String?; var color: String? }
    struct Ring: Codable, Hashable, Sendable { var name: String; var innerKm: Double; var outerKm: Double; var opacity: Double? }
    /// A named place on a surface.
    struct Feature: Codable, Hashable, Identifiable, Sendable {
        var id: String, name: String
        var type: String?
        /// Some storms drift, so they have a latitude only.
        var latDeg: Double?, lonDeg: Double?
        var aliases: [String]?
        var diameterKm: Double?
        var note: String?, noteImperial: String?
        func text(miles: Bool) -> String? { miles ? noteImperial ?? note : note }
    }
    struct Region: Codable, Hashable, Sendable { var innerAu: Double?; var outerAu: Double?; var shape: String? }

    var id: String
    var kind: ObjectKind
    var name: String
    var tagline: String
    var spoken: String
    var summary: Levels
    var color: String
    var sources: [String]?

    var aliases: [String]?
    var say: String?
    var parent: String?
    var order: Int?
    var facts: [String]?
    var sections: [Section]?
    var candidate: Bool?
    var discovery: Discovery?
    var related: [String]?
    var physical: Physical?
    var pole: Pole?
    var orbit: Orbit?
    var sky: Sky?
    var atmosphere: Atmosphere?
    var layers: [Layer]?
    var rings: [Ring]?
    var features: [Feature]?
    var region: Region?
    /// Ready sentences for spoken answers, by question: size, distance, year, day and so on.
    var spokenFacts: [String: String]?, spokenFactsImperial: [String: String]?
    var spokenImperial: String?

    func spoken(miles: Bool) -> String { miles ? spokenImperial ?? spoken : spoken }
    func spokenFact(_ key: String, miles: Bool) -> String? { (miles ? spokenFactsImperial?[key] : nil) ?? spokenFacts?[key] }

    /// Radius in kilometres, from whichever unit the content gives.
    var radiusKm: Double? {
        if let r = physical?.radiusKm ?? physical?.equatorialRadiusKm { return r }
        if let d = physical?.dimensionsKm, !d.isEmpty { return d.reduce(0, +) / Double(d.count) / 2 }
        if let s = physical?.radiusSolar { return s * 695_700 }
        if let e = physical?.radiusEarth { return e * 6_371 }
        return nil
    }
    var massKg: Double? {
        physical?.massKg ?? physical?.massSolar.map { $0 * 1.98841e30 } ?? physical?.massEarth.map { $0 * 5.9722e24 }
    }
    var orbitsSun: Bool { parent == "sun" && orbit != nil }
    /// "the Moon" reads better than "The Moon" inside a sentence.
    /// "How big is the Sun?", but "How big is Saturn?"
    var nameInSentence: String {
        if name.hasPrefix("The ") { return "the " + name.dropFirst(4) }
        if ["sun", "moon", "milky-way"].contains(id) { return "the " + name }
        let kinds = ["nebula", "galaxy", "cluster", "supercluster", "belt", "cloud", "void", "group", "web", "background", "universe", "heliosphere", "trojans"]
        guard !name.contains("'s "), let last = name.lowercased().split(separator: " ").last, kinds.contains(String(last)) else { return name }
        return "the " + (name.contains(" ") && id != "observable-universe" ? name : name.lowercased())
    }
}

nonisolated struct Topic: Codable, Identifiable, Hashable, Sendable {
    var id: String, title: String
    var category: String?, aliases: [String]?, spoken: String?
    var text: Levels
    var related: [String]?, sources: [String]?
}

nonisolated struct Mission: Codable, Identifiable, Hashable, Sendable {
    var id: String, name: String
    var agency: String?, launched: String?, ended: String?, status: String?, type: String?
    var targets: [String]?, crew: String?
    var summary: String?, highlight: String?, asOf: String?, spoken: String?
    var sources: [String]?
}

nonisolated struct Person: Codable, Identifiable, Hashable, Sendable {
    var id: String, name: String
    var born: String?, died: String?, field: String?, summary: String?, spoken: String?, related: [String]?

    enum CodingKeys: String, CodingKey { case id, name, born, died, field, summary, spoken, related }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        born = c.textOrNumber(.born)
        died = c.textOrNumber(.died)
        field = try? c.decode(String.self, forKey: .field)
        summary = try? c.decode(String.self, forKey: .summary)
        spoken = try? c.decode(String.self, forKey: .spoken)
        related = try? c.decode([String].self, forKey: .related)
    }
}

nonisolated extension KeyedDecodingContainer {
    /// Years arrive as either 1610 or "1610-01-07".
    func textOrNumber(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        return nil
    }
}

nonisolated struct TimelineEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var year: Int?, date: String?
    var title: String
    var text: String?, related: [String]?
}

nonisolated struct SkyEvent: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var type: String?, subtype: String?, date: String?, peak: String?, text: String?, name: String?, `where`: String?
}

nonisolated struct Lesson: Codable, Identifiable, Hashable, Sendable {
    struct Step: Codable, Hashable, Sendable { var ref: String; var say: String; var view: String? }
    var id: String, title: String
    var level: String?, minutes: Int?, goal: String?
    var steps: [Step]
    var quiz: [String]?
}

nonisolated struct QuizQuestion: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var level: String?, about: String?
    var question: String, choices: [String], answer: Int
    var explain: String?
}

nonisolated struct GlossaryTerm: Codable, Identifiable, Hashable, Sendable {
    var id: String, term: String, definition: String
    var related: [String]?
}

nonisolated struct Constellation: Codable, Identifiable, Hashable, Sendable {
    var id: String, name: String
    var meaning: String?, brightestStar: String?, bestMonth: String?, spoken: String?
    var raDeg: Double?, decDeg: Double?

    enum CodingKeys: String, CodingKey { case id, name, meaning, brightestStar, bestMonth, spoken, raDeg, decDeg }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        meaning = try? c.decode(String.self, forKey: .meaning)
        brightestStar = try? c.decode(String.self, forKey: .brightestStar)
        bestMonth = c.textOrNumber(.bestMonth)
        spoken = try? c.decode(String.self, forKey: .spoken)
        raDeg = try? c.decode(Double.self, forKey: .raDeg)
        decDeg = try? c.decode(Double.self, forKey: .decDeg)
    }
}

nonisolated struct Source: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String?, name: String?, publisher: String?, url: String?
    var label: String { title ?? name ?? publisher ?? id }
}

nonisolated struct MediaAsset: Codable, Hashable, Sendable {
    var path: String
    var id: String?, kind: String?, role: String?, basis: String?, source: String?, sourceUrl: String?
    var license: String?, credit: String?, changes: String?, note: String?
    var innerKm: Double?, outerKm: Double?, loopStartFrame: Int64?, loopFrameCount: UInt32?
}
