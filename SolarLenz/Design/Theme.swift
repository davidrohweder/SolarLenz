import SwiftUI
import UIKit

/// Colour, type, spacing and motion from design/tokens.json.
nonisolated enum Theme {
    static let space = Color.black
    static let raised = Color(hex: "#141416")
    static let line = Color(hex: "#3A3A3E")
    static let sunlight = Color(hex: "#FFF6E8")
    static let secondary = Color(hex: "#BDB5A8")
    static let focus = Color(hex: "#FFD27A")
    static let success = Color(hex: "#8FE3B0")
    static let warning = Color(hex: "#FFB38A")

    enum Space { static let xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 40.0 }
    static let cardRadius = 22.0
    static let flySeconds = 1.6
    static let tap = Animation.spring(response: 0.30, dampingFraction: 0.85)
    static let panel = Animation.spring(response: 0.45, dampingFraction: 0.90)
    static let fade = Animation.easeInOut(duration: 0.25)

    /// A world's own colours: `field` for large flat areas, `ink` on top of it, `glow` on black.
    struct Palette: Equatable, Sendable {
        var fieldHex: String, inkHex: String, glowHex: String
        var field: Color { Color(hex: fieldHex) }
        var ink: Color { Color(hex: inkHex) }
        var glow: Color { Color(hex: glowHex) }
    }

    private static let palettes: [String: Palette] = [
        "sun": .init(fieldHex: "#FFC53D", inkHex: "#241500", glowHex: "#FFD27A"),
        "mercury": .init(fieldHex: "#B5ADA3", inkHex: "#1C1916", glowHex: "#CFC7BC"),
        "venus": .init(fieldHex: "#F0CF94", inkHex: "#2A1B05", glowHex: "#F5DCAE"),
        "earth": .init(fieldHex: "#1F5FBF", inkHex: "#FFFFFF", glowHex: "#8CC2FF"),
        "moon": .init(fieldHex: "#C9C9C6", inkHex: "#161616", glowHex: "#DEDEDA"),
        "mars": .init(fieldHex: "#B84A26", inkHex: "#FFFFFF", glowHex: "#FFA27D"),
        "ceres": .init(fieldHex: "#625E5B", inkHex: "#FFFFFF", glowHex: "#C2BDB8"),
        "jupiter": .init(fieldHex: "#D9A878", inkHex: "#2A1608", glowHex: "#EBC7A2"),
        "saturn": .init(fieldHex: "#DCC07A", inkHex: "#261C06", glowHex: "#EFDCA6"),
        "uranus": .init(fieldHex: "#9FDDE0", inkHex: "#06282B", glowHex: "#B9ECEE"),
        "neptune": .init(fieldHex: "#2B4BD1", inkHex: "#FFFFFF", glowHex: "#A3B5FF"),
        "pluto": .init(fieldHex: "#D8B9A4", inkHex: "#2B1A10", glowHex: "#EACFBD"),
        "stars": .init(fieldHex: "#F4EBDD", inkHex: "#1B1710", glowHex: "#FFF6E8"),
        "nebula": .init(fieldHex: "#7A2E5C", inkHex: "#FFFFFF", glowHex: "#F2A9D2"),
        "galaxy": .init(fieldHex: "#4A3A86", inkHex: "#FFFFFF", glowHex: "#C6B8FF"),
    ]

    static func palette(id: String, kind: ObjectKind, parent: String?) -> Palette {
        if let own = palettes[id] { return own }
        if kind == .moon, let parent, let p = palettes[parent] { return p }
        switch kind {
        case .star, .brownDwarf, .whiteDwarf, .neutronStar, .exoplanet, .starCluster: return palettes["stars"]!
        case .nebula: return palettes["nebula"]!
        case .galaxy, .blackHole, .cosmicStructure: return palettes["galaxy"]!
        default: return palettes["ceres"]!
        }
    }
}

extension SpaceObject {
    nonisolated var palette: Theme.Palette { Theme.palette(id: id, kind: kind, parent: parent) }
}

nonisolated extension UIColor {
    convenience init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x808080
        self.init(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

nonisolated extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }
}

extension Font {
    static let display = Font.largeTitle.weight(.bold).width(.expanded)
    static let heading = Font.title2.weight(.semibold).width(.expanded)
    static let figure = Font.title.weight(.semibold).width(.expanded).monospacedDigit()
    static let label = Font.subheadline.weight(.medium)
}
