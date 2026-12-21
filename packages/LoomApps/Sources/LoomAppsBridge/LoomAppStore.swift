import Foundation
import LoomAppsCore

public struct LoomAppStoreError: LocalizedError, Equatable {
    public let code: String
    public let message: String
    public var errorDescription: String? { message }

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

public final class LoomAppStore {
    public struct Record: Equatable {
        public let manifest: LoomAppManifest
        public let approved: Set<String>
    }

    public static let maximumApps = 64
    public let root: URL
    private let fileManager = FileManager.default

    public init(root: URL) {
        self.root = root
    }

    public static func starterSource(title: String) -> String {
        """
        import telegram
        import plugin

        VStack(spacing: 8, alignment: .leading) {
            Text("\(title.replacingOccurrences(of: "\"", with: "'"))").font(.title).bold().id("title")
            Text("Edit main.loom and this window updates live.").color(.secondary)
        }.padding(16).fillWidth()

        """
    }

    public func list() -> [Record] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().prefix(Self.maximumApps).compactMap { name in
            guard LoomAppManifest.validID(name), let manifest = try? manifest(name) else { return nil }
            return Record(manifest: manifest, approved: approved(name))
        }
    }

    public func exists(_ id: String) -> Bool {
        LoomAppManifest.validID(id) && fileManager.fileExists(atPath: file(id, "manifest.json").path)
    }

    public func manifest(_ id: String) throws -> LoomAppManifest {
        do {
            return try LoomAppManifest(json: read(id, "manifest.json", limit: LoomAppManifest.maximumManifestBytes))
        } catch let error as LoomAppStoreError {
            throw error
        } catch {
            throw LoomAppStoreError("invalid_manifest", "The app's manifest.json is invalid.")
        }
    }

    public func source(_ id: String) throws -> String {
        let data = try read(id, "main.loom", limit: LoomAppManifest.maximumSourceBytes)
        guard let text = String(data: data, encoding: .utf8), LoomAppManifest.validSource(text) else {
            throw LoomAppStoreError("invalid_source", "main.loom must be UTF-8 text up to 256 KiB.")
        }
        return text
    }

    public func icon(_ id: String) -> Data? {
        guard let data = try? read(id, "icon.png", limit: LoomAppManifest.maximumIconBytes), LoomAppManifest.validIcon(data) else { return nil }
        return data
    }

    public func approved(_ id: String) -> Set<String> {
        guard let data = try? read(id, "approved.json", limit: 4096),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return Set(list).intersection(LoomAppManifest.allowedPermissions)
    }

    public func approve(_ id: String, _ permissions: Set<String>) throws {
        let list = permissions.intersection(LoomAppManifest.allowedPermissions).sorted()
        try write(id, "approved.json", JSONSerialization.data(withJSONObject: list))
    }

    public func stamp(_ id: String) -> String? {
        guard let values = try? file(id, "main.loom").resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate, let size = values.fileSize else { return nil }
        return "\(date.timeIntervalSinceReferenceDate):\(size)"
    }

    public func save(_ manifest: LoomAppManifest, source: String? = nil, icon: Data? = nil) throws {
        if !exists(manifest.id) {
            guard list().count < Self.maximumApps else { throw LoomAppStoreError("app_limit", "There are already \(Self.maximumApps) apps.") }
        }
        if let icon, !LoomAppManifest.validIcon(icon) {
            throw LoomAppStoreError("invalid_icon", "The icon must be a PNG from 16 to 1024 pixels a side and at most 256 KiB.")
        }
        if let source, !LoomAppManifest.validSource(source) {
            throw LoomAppStoreError("invalid_source", "main.loom must be UTF-8 text up to 256 KiB.")
        }
        try prepare(manifest.id)
        let previous = try? self.manifest(manifest.id)
        try write(manifest.id, "manifest.json", manifest.json())
        if let source {
            try write(manifest.id, "main.loom", Data(source.utf8))
        } else if !fileManager.fileExists(atPath: file(manifest.id, "main.loom").path) {
            try write(manifest.id, "main.loom", Data(Self.starterSource(title: manifest.title).utf8))
        }
        if let icon {
            try write(manifest.id, "icon.png", icon)
        }
        if previous != nil {
            try approve(manifest.id, approved(manifest.id).intersection(manifest.permissions))
        }
    }

    public func writeSource(_ id: String, _ source: String) throws {
        guard exists(id) else { throw LoomAppStoreError("unknown_app", "No app \(id).") }
        guard LoomAppManifest.validSource(source) else {
            throw LoomAppStoreError("invalid_source", "main.loom must be UTF-8 text up to 256 KiB.")
        }
        try write(id, "main.loom", Data(source.utf8))
    }

    private func file(_ id: String, _ name: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true).appendingPathComponent(name, isDirectory: false)
    }

    private func prepare(_ id: String) throws {
        let folder = root.appendingPathComponent(id, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func read(_ id: String, _ name: String, limit: Int) throws -> Data {
        guard LoomAppManifest.validID(id) else { throw LoomAppStoreError("unknown_app", "Invalid app id.") }
        let url = file(id, name)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard let values, values.isRegularFile == true, values.isSymbolicLink != true else {
            throw LoomAppStoreError("unknown_app", "No \(name) for app \(id).")
        }
        guard let size = values.fileSize, size <= limit else { throw LoomAppStoreError("too_large", "\(name) is too large.") }
        return try Data(contentsOf: url)
    }

    private func write(_ id: String, _ name: String, _ data: Data) throws {
        guard LoomAppManifest.validID(id) else { throw LoomAppStoreError("unknown_app", "Invalid app id.") }
        try data.write(to: file(id, name), options: .atomic)
    }
}
