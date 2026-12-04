import Foundation
import LoomUI
import LoomPlugins

public struct StudioItem: Codable, Equatable {
    public struct Version: Codable, Equatable {
        public let version: String
        public let date: Date
        public let summary: String
        public let grants: [String]
        let digest: String?
    }

    public let id: String
    public var name: String
    public var versions: [Version]
    public var removed: Bool

    public var current: Version? { versions.last }
}

extension LoomPluginRecord {
    func matchesStudioBuild(_ expectedDigest: String?) -> Bool {
        signer == nil && developmentFolder == nil && digest == expectedDigest
    }
}

final class BuildLedger {
    struct PendingInstall: Codable {
        let id: String
        let name: String
        let version: String
        let summary: String
        let digest: String
    }

    struct Index: Codable {
        var items: [String: StudioItem] = [:]
        var pending: PendingInstall?
    }

    static let maxVersions = 30

    let root: URL
    private var index: Index

    init(root: URL, prepared: Index? = nil) {
        self.root = root
        index = prepared ?? (try? Self.read(root)) ?? Index()
    }

    static func read(_ root: URL) throws -> Index {
        let url = root.appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: url), data.count <= 4 * 1024 * 1024 else { return Index() }
        var index: Index
        do {
            index = try LoomPluginMetadata.decode(Index.self, from: data)
        } catch let error as LoomCompilation.Failure where error.transient {
            throw error
        } catch let error as LoomPluginMetadataPending {
            throw error
        } catch {
            return Index()
        }
        index.items = index.items.filter { DraftStore.validPluginID($0.key) }
        return index
    }

    var items: [StudioItem] {
        index.items.values.sorted { ($0.current?.date ?? .distantPast) > ($1.current?.date ?? .distantPast) }
    }

    func item(_ id: String) -> StudioItem? { index.items[id] }

    func digest(of item: StudioItem) -> String? {
        guard let version = item.current else { return nil }
        if let digest = version.digest { return digest }
        guard let files = snapshot(item.id, version: version.version) else { return nil }
        return LoomPluginPackage.hash(DraftStore.packageFiles(files))
    }

    func stage(_ package: LoomPluginPackage, summary: String, files: [String: Data]) throws {
        let id = package.manifest.id
        let version = package.manifest.version.description
        let url = snapshotURL(id: id, version: version)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(files).write(to: url, options: .atomic)
        var next = index
        next.pending = PendingInstall(id: id, name: package.manifest.name, version: version, summary: summary, digest: package.digest)
        do {
            try save(next)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func reconcile(with registry: LoomPluginRegistry) throws {
        var next = index
        var expired: [URL] = []
        if let pending = index.pending {
            if let record = registry.record(pending.id), record.matchesStudioBuild(pending.digest) {
                var item = next.items[pending.id] ?? StudioItem(id: pending.id, name: pending.name, versions: [], removed: false)
                item.name = pending.name
                item.removed = false
                item.versions.append(StudioItem.Version(version: pending.version, date: Date(), summary: pending.summary,
                                                        grants: record.grants.sorted(), digest: pending.digest))
                expired = item.versions.dropLast(Self.maxVersions).map { snapshotURL(id: item.id, version: $0.version) }
                item.versions = Array(item.versions.suffix(Self.maxVersions))
                next.items[item.id] = item
            } else {
                expired = [snapshotURL(id: pending.id, version: pending.version)]
            }
            next.pending = nil
        }
        for (id, var item) in next.items {
            item.removed = registry.record(id)?.matchesStudioBuild(digest(of: item)) != true
            next.items[id] = item
        }
        guard next.items != index.items || index.pending != nil else { return }
        try save(next)
        for url in expired { try? FileManager.default.removeItem(at: url) }
    }

    func snapshot(_ id: String, version: String) -> [String: Data]? {
        guard DraftStore.validPluginID(id), (try? LoomPluginVersion(version)) != nil,
              let files = StudioSnapshot.read(snapshotURL(id: id, version: version)) else { return nil }
        if let digest = index.items[id]?.versions.first(where: { $0.version == version })?.digest,
           LoomPluginPackage.hash(DraftStore.packageFiles(files)) != digest { return nil }
        return files
    }

    private func snapshotURL(id: String, version: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true).appendingPathComponent(version + ".plist")
    }

    private func save(_ next: Index) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(next).write(to: root.appendingPathComponent("index.json"), options: .atomic)
        index = next
    }
}
