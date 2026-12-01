import Foundation

public struct HarnessIntegration: Codable, Equatable {
    public struct Secret: Codable, Equatable {
        public var name: String
        public var reason: String
    }

    public var id: String
    public var name: String
    public var summary: String
    public var secrets: [Secret]
    public var setup: String
    public var guide: String
    public var custom: Bool

    public init(id: String, name: String, summary: String, secrets: [Secret], setup: String, guide: String, custom: Bool) {
        self.id = id
        self.name = name
        self.summary = summary
        self.secrets = secrets
        self.setup = setup
        self.guide = guide
        self.custom = custom
    }

    public func json(installed: Date?, storedSecrets: [String]) -> [String: Any] {
        var json: [String: Any] = ["id": id, "name": name, "summary": summary, "custom": custom, "installed": installed != nil, "secrets": secrets.map { ["name": $0.name, "reason": $0.reason, "stored": storedSecrets.contains($0.name)] }]
        if let installed {
            json["installed_at"] = ISO8601DateFormatter().string(from: installed)
        }
        return json
    }
}

public final class Integrations {
    public static let maximumCustom = 40
    public static let maximumScript = 32 * 1024
    public static let defaults = [GuestMiniApps.pluginId]

    private struct Stored: Codable {
        var custom: [HarnessIntegration] = []
        var installed: [String: Date] = [:]
        var declined: [String]?
    }

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal
    private var stored = Stored()
    private var removedAt: [String: Date] = [:]
    private var manifestCache: (stamp: [String], manifests: [PluginManifest])?
    private(set) var loads = 0
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal) {
        self.url = url
        self.journal = journal
        stored = StateFile.load(Stored.self, from: url, dates: true, journal: journal) ?? Stored()
    }

    public var userDirectory: URL? {
        return url?.deletingLastPathComponent().appendingPathComponent("plugins")
    }

    public var userManifests: [PluginManifest] {
        let stamp = Integrations.stamp(of: userDirectory)
        lock.lock()
        if let cached = manifestCache, cached.stamp == stamp {
            lock.unlock()
            return cached.manifests
        }
        lock.unlock()
        let builtIn = Set(Integrations.builtIn.map(\.id) + MacMCPServers.presets.map(\.id))
        let manifests = PluginLibrary.load(from: userDirectory).filter { !builtIn.contains($0.id) }
        lock.lock()
        manifestCache = (stamp, manifests)
        loads += 1
        lock.unlock()
        return manifests
    }

    static func stamp(of directory: URL?) -> [String] {
        guard let directory, let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return []
        }
        return urls.filter { $0.pathExtension == "md" }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.lastPathComponent)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? -1)"
        }.sorted()
    }

    public var all: [HarnessIntegration] {
        let files = userManifests.compactMap(\.integration).map { plugin -> HarnessIntegration in
            var plugin = plugin
            plugin.custom = true
            return plugin
        }
        let fileIds = Set(files.map(\.id))
        lock.lock()
        defer { lock.unlock() }
        return Integrations.builtIn + files + stored.custom.filter { !fileIds.contains($0.id) }
    }

    public var commands: [(plugin: PluginManifest, command: PluginCommand)] {
        return all.filter { installedAt($0.id) != nil }.compactMap { manifest($0.id) }.flatMap { plugin in plugin.commands.map { (plugin, $0) } }
    }

    public func manifest(_ id: String) -> PluginManifest? {
        if let file = (PluginLibrary.builtIn + userManifests).first(where: { $0.id == id }) {
            return file
        }
        return find(id).map { PluginManifest(id: $0.id, name: $0.name, summary: $0.summary, secrets: $0.secrets, setup: $0.setup, guide: $0.guide) }
    }

    public func save(markdown: String) -> Result<PluginManifest, HarnessFailure> {
        guard markdown.utf8.count <= Integrations.maximumScript * 2 else {
            return .failure(HarnessFailure("a plugin file is limited to 64 KB"))
        }
        let manifest: PluginManifest
        switch PluginManifest.parse(markdown) {
        case let .success(value):
            manifest = value
        case let .failure(error):
            return .failure(error)
        }
        guard !PluginLibrary.builtIn.contains(where: { $0.id == manifest.id }) else {
            return .failure(HarnessFailure("\(manifest.id) is a built-in plugin; pick another id"))
        }
        guard let directory = userDirectory else {
            return .failure(HarnessFailure("plugins can't be saved in this mode"))
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try manifest.markdown.write(to: directory.appendingPathComponent("\(manifest.id).md"), atomically: true, encoding: .utf8)
        } catch {
            return .failure(HarnessFailure("couldn't save the plugin: \(error.localizedDescription)"))
        }
        lock.lock()
        stored.custom.removeAll { $0.id == manifest.id }
        stored.installed[manifest.id] = nil
        saveLocked()
        lock.unlock()
        journal.log("integrations", "plugin file \(manifest.id).md saved")
        onChange?()
        return .success(manifest)
    }

    public func pendingDefaults() -> [HarnessIntegration] {
        lock.lock()
        let declined = Set(stored.declined ?? [])
        let installed = stored.installed
        lock.unlock()
        return Integrations.defaults.filter { !declined.contains($0) && installed[$0] == nil }.compactMap { id in Integrations.builtIn.first { $0.id == id } }
    }

    public func installedAt(_ id: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return stored.installed[id]
    }

    public func find(_ id: String) -> HarnessIntegration? {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.first { $0.id == key } ?? all.first { $0.name.lowercased() == key }
    }

    public static func validId(_ id: String) -> Bool {
        return id.range(of: "^[a-z0-9][a-z0-9-]{0,31}$", options: .regularExpression) != nil
    }

    public static func validSecretName(_ name: String) -> Bool {
        return name.range(of: "^[A-Z][A-Z0-9_]{1,63}$", options: .regularExpression) != nil
    }

    public func create(id rawId: String, name rawName: String, summary: String, secrets: [HarnessIntegration.Secret], setup: String, guide: String) -> Result<HarnessIntegration, HarnessFailure> {
        let id = rawId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Integrations.validId(id) else {
            return .failure(HarnessFailure("id must be lowercase letters, digits and '-', up to 32 characters"))
        }
        guard !name.isEmpty else {
            return .failure(HarnessFailure("name is required"))
        }
        guard !guide.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(HarnessFailure("guide is required: explain how to use the plugin"))
        }
        guard setup.utf8.count <= Integrations.maximumScript, guide.utf8.count <= Integrations.maximumScript else {
            return .failure(HarnessFailure("setup and guide are limited to 32 KB each"))
        }
        if let bad = secrets.first(where: { !Integrations.validSecretName($0.name) }) {
            return .failure(HarnessFailure("secret \(bad.name) must be an environment variable name like API_KEY"))
        }
        let plugin = HarnessIntegration(id: id, name: String(name.prefix(60)), summary: String(summary.prefix(200)), secrets: secrets, setup: setup, guide: guide, custom: true)
        lock.lock()
        guard !Integrations.builtIn.contains(where: { $0.id == id }) else {
            lock.unlock()
            return .failure(HarnessFailure("\(id) is a built-in plugin"))
        }
        if let index = stored.custom.firstIndex(where: { $0.id == id }) {
            stored.custom[index] = plugin
            stored.installed[id] = nil
        } else {
            guard stored.custom.count < Integrations.maximumCustom else {
                lock.unlock()
                return .failure(HarnessFailure("there are already \(Integrations.maximumCustom) custom plugins; remove one first"))
            }
            stored.custom.append(plugin)
        }
        saveLocked()
        lock.unlock()
        journal.log("integrations", "custom plugin \(id) saved")
        onChange?()
        return .success(plugin)
    }

    @discardableResult
    public func markInstalled(_ id: String, _ installed: Bool, startedAt: Date? = nil) -> Bool {
        lock.lock()
        if installed, let startedAt, let removed = removedAt[id], removed >= startedAt {
            lock.unlock()
            journal.log("integrations", "\(id) was removed while it installed; it stays removed")
            return false
        }
        stored.installed[id] = installed ? Date() : nil
        if installed {
            stored.declined?.removeAll { $0 == id }
        }
        saveLocked()
        lock.unlock()
        journal.log("integrations", "\(id) \(installed ? "installed" : "not installed")")
        onChange?()
        return true
    }

    @discardableResult
    public func remove(_ id: String) -> Bool {
        var deletedFile = false
        for file in PluginLibrary.files(in: userDirectory) where file.manifest.id == id {
            deletedFile = (try? FileManager.default.removeItem(at: file.url)) != nil || deletedFile
        }
        lock.lock()
        removedAt[id] = Date()
        let wasInstalled = stored.installed.removeValue(forKey: id) != nil
        let before = stored.custom.count
        stored.custom.removeAll { $0.id == id }
        let declines = Integrations.defaults.contains(id) && !(stored.declined ?? []).contains(id)
        if declines {
            stored.declined = (stored.declined ?? []) + [id]
        }
        let changed = deletedFile || wasInstalled || declines || stored.custom.count != before
        if changed {
            saveLocked()
        }
        lock.unlock()
        if changed {
            journal.log("integrations", "\(id) removed")
            onChange?()
        }
        return changed
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(stored).write(to: url, options: .atomic)
    }

    public static var builtIn: [HarnessIntegration] {
        return PluginLibrary.builtIn.compactMap(\.integration)
    }
}
