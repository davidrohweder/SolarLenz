import Foundation
import UIKit

/// Finds the pictures, models and sounds bundled in Media, and who made them.
final class MediaStore {
    static let shared = MediaStore()

    /// What exists for one object, from visuals.json.
    struct Visual: Codable, Sendable {
        var portrait: String?, map: String?, normal: String?, emission: String?, ring: String?, model: String?, art: String?
        var surfaceMap: String?, surfaceNormal: String?, surfacePortrait: String?
        var label: String?, note: String?, credit: String?
        /// A picture of this kind of thing, not of this very one.
        var shared: Bool?
    }

    let assets: [MediaAsset]
    private let root: URL
    private let visuals: [String: Visual]
    private let byPath: [String: MediaAsset]
    private let images = NSCache<NSString, UIImage>()

    private init() {
        let root = Bundle.main.url(forResource: "Media", withExtension: nil) ?? Bundle.main.bundleURL
        self.root = root
        struct Manifest: Codable { var assets: [MediaAsset] }
        struct Visuals: Codable { var visuals: [String: Visual] }
        func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
            do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appending(path: name))) } catch {
                Log.content.error("\(name): \(String(describing: error))")
                return nil
            }
        }
        assets = read("manifest.json", Manifest.self)?.assets ?? []
        visuals = read("visuals.json", Visuals.self)?.visuals ?? [:]
        byPath = Dictionary(assets.map { ($0.path, $0) }) { a, _ in a }
    }

    func visual(_ id: String) -> Visual? { visuals[id] }
    func asset(_ path: String) -> MediaAsset? { byPath[path] }

    func url(_ path: String?) -> URL? {
        guard let path else { return nil }
        let url = root.appending(path: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    /// A surface map: color, normal, night, clouds, roughness, ring.
    func texture(_ id: String, _ role: String) -> URL? {
        let v = visuals[id]
        let named: String? = switch role {
        case "color": v?.map
        case "normal": v?.normal
        case "night": v?.emission
        case "ring": v?.ring
        case "surface": v?.surfaceMap
        case "surface_normal": v?.surfaceNormal
        default: nil
        }
        return url(named) ?? url("textures/\(id)_\(role).jpg") ?? url("textures/\(id)_\(role).png")
    }
    func model(_ id: String) -> URL? { url(visuals[id]?.model) ?? url("models/\(id).usdz") }
    func sound(_ stem: String) -> URL? { url("sounds/\(stem).caf") ?? url("sounds/\(stem).m4a") }
    func portraitPath(_ id: String) -> String? { visuals[id]?.portrait ?? visuals[id]?.art }

    /// A picture sized for the screen, kept in memory while there is room.
    func image(_ path: String?, maxPixels: CGFloat = 1024) -> UIImage? {
        guard let path, let url = url(path) else { return nil }
        let key = "\(path)@\(Int(maxPixels))" as NSString
        if let image = images.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                       kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        images.setObject(image, forKey: key)
        return image
    }

    /// What to print beside a picture, so that nobody takes a drawing for a photograph.
    func label(_ id: String) -> String? { visuals[id]?.label }
}
