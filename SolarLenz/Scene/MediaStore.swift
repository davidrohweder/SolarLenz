import Foundation

/// Finds the pictures and sounds bundled in Media, and who made them.
@MainActor
final class MediaStore {
    static let shared = MediaStore()
    let assets: [MediaAsset]
    private let root: URL
    private var byPath: [String: MediaAsset] = [:]

    private init() {
        root = Bundle.main.url(forResource: "Media", withExtension: nil) ?? Bundle.main.bundleURL
        struct File: Codable { var assets: [MediaAsset] }
        let data = try? Data(contentsOf: root.appending(path: "manifest.json"))
        assets = data.flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.assets ?? []
        for asset in assets { byPath[asset.path] = asset }
    }

    /// Content ids use hyphens, file names use underscores.
    static func fileName(_ id: String) -> String { id.replacingOccurrences(of: "-", with: "_") }

    func url(_ path: String) -> URL? {
        let url = root.appending(path: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func first(_ stem: String, _ extensions: [String]) -> URL? {
        for ext in extensions { if let u = url("\(stem).\(ext)") { return u } }
        return nil
    }

    func texture(_ id: String, _ role: String) -> URL? { first("textures/\(Self.fileName(id))_\(role)", ["jpg", "png", "heic"]) }
    func portrait(_ id: String) -> URL? { first("portraits/\(Self.fileName(id))", ["png", "heic", "jpg"]) }
    func art(_ id: String) -> URL? { first("art/\(Self.fileName(id))", ["jpg", "png", "heic"]) }
    func model(_ id: String) -> URL? { first("models/\(Self.fileName(id))", ["usdz"]) }
    func sound(_ stem: String) -> URL? { first("sounds/\(stem)", ["m4a", "caf", "wav"]) }

    func asset(for url: URL) -> MediaAsset? {
        byPath[url.path.replacingOccurrences(of: root.path + "/", with: "")]
    }
    /// True when a picture is an artist's impression rather than an observation.
    func isIllustration(_ url: URL?) -> Bool {
        guard let basis = url.flatMap(asset(for:))?.basis else { return false }
        return basis == "illustration" || basis == "synthesized"
    }
}
