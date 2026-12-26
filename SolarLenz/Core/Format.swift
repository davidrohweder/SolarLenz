import Foundation

/// Numbers in words people can picture.
nonisolated enum Say {
    static var usesMiles: Bool { Locale.current.measurementSystem != .metric }

    static func number(_ v: Double, digits: Int = 3) -> String {
        if v == 0 { return "0" }
        let a = abs(v)
        for (size, word) in [(1e12, "trillion"), (1e9, "billion"), (1e6, "million")] where a >= size {
            return (v / size).formatted(.number.precision(.significantDigits(1...digits))) + " " + word
        }
        if a >= 1000 { return rounded(v, digits).formatted(.number.precision(.fractionLength(0))) }
        return v.formatted(.number.precision(.significantDigits(1...digits)))
    }
    private static func rounded(_ v: Double, _ digits: Int) -> Double {
        let p = pow(10, floor(log10(abs(v))) - Double(digits - 1))
        return (v / p).rounded() * p
    }

    static func distance(km: Double, miles: Bool = usesMiles) -> String {
        if km > 9.4607e12 * 0.2 { return lightYears(km / 9.4607e12) }
        return miles ? number(km * 0.621371) + " miles" : number(km) + " km"
    }
    static func lightYears(_ ly: Double) -> String { number(ly) + (ly == 1 ? " light-year" : " light-years") }

    static func temperature(_ c: Double, miles: Bool = usesMiles) -> String {
        let v = miles ? c * 9 / 5 + 32 : c
        return number(v.rounded(), digits: 4).replacingOccurrences(of: "-", with: "\u{2212}") + (miles ? " °F" : " °C")
    }

    static func duration(hours: Double) -> String {
        let h = abs(hours)
        if h < 1 { return number(h * 60) + " minutes" }
        if h < 48 {
            let whole = Int(h), minutes = Int(((h - Double(whole)) * 60).rounded())
            let hoursText = whole == 1 ? "1 hour" : "\(whole) hours"
            return minutes == 0 ? hoursText : "\(hoursText) \(minutes) minutes"
        }
        return duration(days: h / 24)
    }
    static func duration(days: Double) -> String {
        if days < 2 { return duration(hours: days * 24) }
        if days < 700 { return number(days) + " days" }
        return number(days / 365.25) + " years"
    }

    static func lightTime(km: Double) -> String {
        let s = km / 299_792.458
        if s < 90 { return number(s, digits: 2) + " seconds" }
        if s < 5400 { return number(s / 60, digits: 2) + " minutes" }
        return number(s / 3600, digits: 2) + " hours"
    }

    /// "about 11 times as wide as Earth", "about half as wide as Earth".
    static func ratio(_ r: Double, _ adjective: String, than other: String) -> String {
        switch r {
        case 0.97...1.03: "almost exactly as \(adjective) as \(other)"
        case 1.03..<1.95: "about \(number((r - 1) * 100, digits: 2)) percent more, compared with \(other)"
        case 1.95...: "about \(number(r, digits: r < 10 ? 2 : 3)) times as \(adjective) as \(other)"
        case 0.45..<0.55: "about half as \(adjective) as \(other)"
        case 0.3..<0.37: "about a third as \(adjective) as \(other)"
        case 0.23..<0.28: "about a quarter as \(adjective) as \(other)"
        case 0.1..<0.97: "about \(number(r * 100, digits: 2)) percent as \(adjective) as \(other)"
        default: "only 1/\(number(1 / max(r, 1e-30), digits: 2)) as \(adjective) as \(other)"
        }
    }

    static func list(_ items: [String]) -> String { items.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }
    static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}
