import RealityKit
import UIKit

/// Small pictures the app draws itself: glows, cut-aways, heat maps and stand-in surfaces.
enum Painter {
    static func image(_ size: CGSize, opaque: Bool = false, _ draw: (CGContext) -> Void) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }.cgImage!
    }

    static func solid(_ color: UIColor) -> CGImage {
        image(CGSize(width: 4, height: 4), opaque: true) { $0.setFillColor(color.cgColor); $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
    }

    /// A soft round light that reaches zero well inside the edge.
    static func glow(_ color: UIColor, core: CGFloat = 0.16) -> CGImage {
        image(CGSize(width: 512, height: 512)) { c in
            var stops: [CGColor] = [], at: [CGFloat] = []
            for i in 0...24 {
                let t = CGFloat(i) / 24
                let fall = t < core ? 1 : pow(max(0, 1 - (t - core) / (1 - core)), 3.4)
                stops.append(color.withAlphaComponent(fall * 0.85).cgColor)
                at.append(t)
            }
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: at)!
            c.drawRadialGradient(g, startCenter: CGPoint(x: 256, y: 256), startRadius: 0, endCenter: CGPoint(x: 256, y: 256), endRadius: 256, options: [])
        }
    }

    /// Eight round dots side by side, one per star colour, for the speck meshes.
    static func dots(_ colors: [UIColor]) -> CGImage {
        image(CGSize(width: 512, height: 64)) { c in
            for (i, color) in colors.prefix(8).enumerated() {
                let centre = CGPoint(x: CGFloat(i) * 64 + 32, y: 32)
                let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [UIColor.white.cgColor, color.cgColor, color.withAlphaComponent(0.25).cgColor, color.withAlphaComponent(0).cgColor] as CFArray,
                                   locations: [0, 0.22, 0.5, 1])!
                c.saveGState()
                c.clip(to: CGRect(x: i * 64, y: 0, width: 64, height: 64))
                c.drawRadialGradient(g, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 31, options: [])
                c.restoreGState()
            }
        }
    }

    static let starColors: [UIColor] = ["#9DB4FF", "#BCD0FF", "#E3EAFF", "#FFFDF6", "#FFF1D6", "#FFDDB0", "#FFC58A", "#FF9E6B"].map { UIColor(hex: $0) }

    /// An illustration that fades out before its edges, so that it can float in space.
    static func vignette(_ path: String, color: UIColor) -> CGImage {
        guard let picture = MediaStore.shared.image(path, maxPixels: 512) else { return glow(color) }
        return image(CGSize(width: 512, height: 512)) { c in
            let k = 512 / min(picture.size.width, picture.size.height), w = picture.size.width * k, h = picture.size.height * k
            UIGraphicsPushContext(c)
            picture.draw(in: CGRect(x: (512 - w) / 2, y: (512 - h) / 2, width: w, height: h))
            UIGraphicsPopContext()
            c.setBlendMode(.destinationIn)
            let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor] as CFArray, locations: [0, 0.45, 1])!
            c.drawRadialGradient(fade, startCenter: CGPoint(x: 256, y: 256), startRadius: 0, endCenter: CGPoint(x: 256, y: 256), endRadius: 254, options: [.drawsAfterEndLocation])
        }
    }

    /// The inside of a world, seen as if cut through the middle.
    static func crossSection(_ layers: [SpaceObject.Layer], base: String) -> CGImage {
        image(CGSize(width: 1024, height: 1024)) { c in
            let centre = CGPoint(x: 512, y: 512)
            c.addEllipse(in: CGRect(x: 1, y: 1, width: 1022, height: 1022))
            c.clip()
            let sorted = layers.sorted { $0.outerRadiusFraction > $1.outerRadiusFraction }
            for (i, layer) in sorted.enumerated() {
                let r = 511 * CGFloat(layer.outerRadiusFraction)
                let color = layer.color.map { UIColor(hex: $0) } ?? UIColor(hex: base).shifted(brightness: CGFloat(i) * 0.12)
                let inner = 511 * CGFloat(i + 1 < sorted.count ? sorted[i + 1].outerRadiusFraction : 0)
                let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [color.shifted(brightness: 0.10).cgColor, color.shifted(brightness: -0.10).cgColor] as CFArray, locations: [0, 1])!
                c.saveGState()
                c.addEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
                c.clip()
                c.drawRadialGradient(g, startCenter: centre, startRadius: inner, endCenter: centre, endRadius: max(r, inner + 1), options: [.drawsBeforeStartLocation])
                c.restoreGState()
                c.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor)
                c.setLineWidth(2.5)
                c.strokeEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
            }
        }
    }

    /// One scale for every world, so that colours can be compared: deep blue is -230 °C, white is 480 °C and up.
    static func heatColor(_ celsius: Double) -> UIColor {
        let stops: [(Double, UIColor)] = [(-230, "#1B1464"), (-150, "#3D2CB0"), (-80, "#2F7FD6"), (0, "#57C7C2"), (20, "#8FDB8A"), (60, "#F6D34A"),
                                          (180, "#F28A2E"), (480, "#D6322A"), (1500, "#FF8A5C"), (6000, "#FFF4D6"), (20000, "#CFE0FF")].map { ($0.0, UIColor(hex: $0.1)) }
        guard let hi = stops.firstIndex(where: { $0.0 >= celsius }) else { return stops.last!.1 }
        guard hi > 0 else { return stops[0].1 }
        let (a, b) = (stops[hi - 1], stops[hi])
        return a.1.mixed(with: b.1, by: CGFloat((celsius - a.0) / (b.0 - a.0)))
    }

    /// Warmest at the equator, coldest at the poles, between the world's own limits.
    static func heatMap(_ t: SpaceObject.Temperature?, kelvin: Double?) -> CGImage {
        let mean = t?.mean ?? kelvin.map { $0 - 273 } ?? 0
        let high = t?.max ?? mean, low = t?.min ?? mean
        return image(CGSize(width: 4, height: 256), opaque: true) { c in
            for y in 0..<256 {
                let warmth = pow(cos((Double(y) / 255 - 0.5) * .pi), 0.7)
                c.setFillColor(heatColor(low + (high - low) * warmth).cgColor)
                c.fill(CGRect(x: 0, y: y, width: 4, height: 1))
            }
        }
    }

    /// A plausible surface in the world's own colour, where no map of it exists.
    static func surface(color: String, seed: String, banded: Bool) -> CGImage {
        let w = 512, h = 256
        var rng = SeededRandom(seed)
        let waves = (0..<26).map { i -> (SIMD3<Float>, Float, Float) in
            let f = Float(1.5 * pow(1.17, Double(i)))
            return (rng.unitVector() * f, Float(rng.next(in: 0...6.28)), 1 / pow(f, 0.75))
        }
        let base = UIColor(hex: color).components
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let lat = (0.5 - Float(y) / Float(h)) * .pi
            for x in 0..<w {
                var p = MeshFactory.globePoint(lat: lat, lon: (Float(x) / Float(w) - 0.5) * 2 * .pi)
                if banded { p = [p.x * 0.12, p.y * 2.6, p.z * 0.12] }
                var v: Float = 0
                for wave in waves { v += sin(simd_dot(p, wave.0) + wave.1) * wave.2 }
                let shade = 1 + max(-0.45, min(0.4, v * 0.11))
                let k = (y * w + x) * 4
                for c in 0..<3 { pixels[k + c] = UInt8(max(0, min(255, base[c] * shade * 255))) }
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// A strip from the inner edge of a ring system to the outer edge.
    static func ringStrip(_ rings: [SpaceObject.Ring], inner: Double, outer: Double, color: String) -> CGImage {
        image(CGSize(width: 1024, height: 8)) { c in
            for ring in rings {
                let a = (ring.innerKm - inner) / (outer - inner) * 1024, b = (ring.outerKm - inner) / (outer - inner) * 1024
                // Narrow rings still need a visible line.
                let width = max(b - a, 3)
                c.setFillColor(UIColor(hex: color).withAlphaComponent(CGFloat(max(ring.opacity ?? 0.4, 0.12))).cgColor)
                c.fill(CGRect(x: min(a, 1021), y: 0, width: width, height: 8))
            }
        }
    }
}

nonisolated extension UIColor {
    var components: SIMD3<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: nil)
        return [Float(r), Float(g), Float(b)]
    }
    func shifted(brightness: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s, brightness: min(max(b + brightness, 0), 1), alpha: a)
    }
    func mixed(with other: UIColor, by t: CGFloat) -> UIColor {
        let c = components + (other.components - components) * Float(t)
        return UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
}
