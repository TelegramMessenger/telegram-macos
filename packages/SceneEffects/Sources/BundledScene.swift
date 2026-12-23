import Foundation

struct BundledScene {
    private let assets: URL
    private var textures: [String: URL?] = [:]

    init?(at url: URL, assets: URL?) {
        guard url.isFileURL, let assets, assets.isFileURL else { return nil }
        self.assets = assets.resolvingSymlinksInPath()
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path != self.assets.path else { return nil }
    }

    mutating func resolve(_ value: Any?) -> URL? {
        guard let name = value as? String, !name.isEmpty, !name.hasPrefix("/"), !name.hasSuffix("/"),
              !name.contains(":"), !name.contains("\\"), !name.contains("\0") else { return nil }
        let path = name.hasPrefix("../") ? (name as NSString).lastPathComponent : name
        if let cached = textures[path] { return cached }
        let file = texture(at: path)
        textures.updateValue(file, forKey: path)
        return file
    }

    private func texture(at path: String) -> URL? {
        let file = assets.appendingPathComponent(path, isDirectory: false).standardizedFileURL.resolvingSymlinksInPath()
        guard file.pathComponents.starts(with: assets.pathComponents),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return file
    }
}
