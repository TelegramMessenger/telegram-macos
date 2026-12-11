import Foundation
import LoomCore

public final class LoomUpdateStore {
    public typealias Verify = (_ content: Data, _ signature: Data, _ publicKey: Data) -> Bool

    public struct Configuration {
        public let flavour: String
        public let appBuild: String
        public let abi: String
        public let publicKey: Data
        public let directory: URL
        public let bundles: URL?
        private let legacyCacheRoot: URL?

        public init?(flavour: String, appBuild: String, abi: String, publicKey: String, directory: URL, bundles: URL?, legacyCacheRoot: URL? = nil) {
            guard !flavour.isEmpty, !appBuild.isEmpty, abi.count == 64,
                  [flavour, appBuild].allSatisfy({ $0 != "." && $0 != ".." && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") } && $0.count <= 32 }),
                  let key = Data(base64Encoded: publicKey), key.count == 32 else { return nil }
            self.flavour = flavour
            self.appBuild = appBuild
            self.abi = abi
            self.publicKey = key
            self.directory = directory
            self.bundles = bundles
            self.legacyCacheRoot = legacyCacheRoot
        }

        func importLegacyCache(into root: URL) {
            guard let legacyCacheRoot else { return }
            let manager = FileManager.default
            let parent = root.appendingPathComponent(flavour, isDirectory: true)
            let target = parent.appendingPathComponent(appBuild, isDirectory: true)
            let old = legacyCacheRoot.appendingPathComponent(root.lastPathComponent, isDirectory: true)
                .appendingPathComponent(flavour, isDirectory: true).appendingPathComponent(appBuild, isDirectory: true)
            guard !manager.fileExists(atPath: target.path), manager.fileExists(atPath: old.path) else { return }
            let staging = parent.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
            defer { try? manager.removeItem(at: staging) }
            do {
                try manager.createDirectory(at: parent, withIntermediateDirectories: true)
                try manager.copyItem(at: old, to: staging)
                try manager.moveItem(at: staging, to: target)
            } catch {
                if !manager.fileExists(atPath: target.path) {
                    NSLog("Loom could not import %@: %@", old.path, error.localizedDescription)
                }
            }
        }

        var buildDirectory: URL {
            directory.appendingPathComponent(flavour, isDirectory: true).appendingPathComponent(appBuild, isDirectory: true)
        }
    }

    public struct Installation: Equatable {
        public let revision: Int64
        public let changed: Set<String>
        public let accepted: [String]
        public let rejected: [String: String]
    }

    private struct Served {
        let url: URL
        let sha256: String
    }

    public let configuration: Configuration
    public var onChange: ((Set<String>) -> Void)?
    public var onProblem: ((String) -> Void)?

    private let verify: Verify
    private let lock = NSLock()
    private let activated = DispatchSemaphore(value: 0)
    private var activationDone = false
    private var activationStarted = false
    private var servedBeforeActivation = false
    private var served: [String: Served] = [:]
    private var revision: Int64 = 0
    private var rejected: [String: String] = [:]
    private var bundledScreens: [String: URL]?

    var verifier: Verify { verify }

    public init(configuration: Configuration, verify: @escaping Verify) {
        self.configuration = configuration
        self.verify = verify
    }

    public var installedRevision: Int64 {
        waitForActivation()
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    public var activeRevision: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    public func servedHash(id: String) -> String? {
        waitForActivation()
        lock.lock()
        defer { lock.unlock() }
        return served[id]?.sha256
    }

    public var servedScreens: [String] {
        lock.lock()
        defer { lock.unlock() }
        return served.keys.sorted()
    }

    public var servedHashes: [String: String] {
        waitForActivation()
        lock.lock()
        defer { lock.unlock() }
        return served.mapValues { $0.sha256 }
    }

    public func noteIndex(sequence: Int64) -> Bool {
        let folder = configuration.buildDirectory
        let url = folder.appendingPathComponent(LoomUpdateStore.indexRecord)
        lock.lock()
        defer { lock.unlock() }
        var kept: Int64 = 0
        if let data = try? Data(contentsOf: url), let object = try? LoomUpdateFormat.object(data, limit: 4096), let value = try? LoomUpdateFormat.integer(object, "sequence") {
            kept = value
        }
        guard sequence >= kept else { return false }
        guard sequence > kept else { return true }
        let record = try? JSONSerialization.data(withJSONObject: ["sequence": NSNumber(value: sequence)], options: [])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? record?.write(to: url, options: .atomic)
        return true
    }

    static let indexRecord = "index.json"

    public var status: (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        return (configuration.flavour, configuration.appBuild, revision, served.count, rejected)
    }

    public func activate(on queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated)) {
        lock.lock()
        guard !activationStarted else {
            lock.unlock()
            return
        }
        activationStarted = true
        lock.unlock()
        queue.async { [self] in
            activateNow()
        }
    }

    public func activateNow() {
        lock.lock()
        activationStarted = true
        lock.unlock()
        configuration.importLegacyCache(into: configuration.directory)
        let loaded = loadActive()
        lock.lock()
        served = loaded.served
        revision = loaded.revision
        rejected = loaded.rejected
        let first = !activationDone
        activationDone = true
        let missed = servedBeforeActivation
        servedBeforeActivation = false
        lock.unlock()
        removeOldRevisions(keeping: loaded.revision, keepStaging: true)
        if first {
            activated.signal()
        }
        if missed && !loaded.served.isEmpty {
            onChange?(Set(loaded.served.keys))
        }
    }

    private func waitForActivation() {
        lock.lock()
        let done = activationDone
        let started = activationStarted
        let timedOut = servedBeforeActivation
        lock.unlock()
        guard !done, started, !timedOut else { return }
        if activated.wait(timeout: .now() + 0.5) == .success {
            activated.signal()
            return
        }
        lock.lock()
        if !activationDone {
            servedBeforeActivation = true
        }
        lock.unlock()
    }

    public func binary(id: String) -> Data? {
        waitForActivation()
        lock.lock()
        let entry = served[id]
        lock.unlock()
        guard let entry else { return nil }
        guard let data = try? Data(contentsOf: entry.url, options: .mappedIfSafe), data.count <= LoomUpdateFormat.maxFile,
              LoomUpdateFormat.sha256(data) == entry.sha256 else {
            report(id: id, problem: "the downloaded screen changed on disk")
            return nil
        }
        return data
    }

    public func report(id: String, problem: String) {
        lock.lock()
        let removed = served.removeValue(forKey: id) != nil
        rejected[id] = problem
        lock.unlock()
        onProblem?("Loom update: \(id) falls back to the app's screen: \(problem)")
        if removed {
            onChange?([id])
        }
    }

    @discardableResult
    public func install(archive: Data, update: LoomUpdateIndex.Update) throws -> Installation {
        guard archive.count == update.size, archive.count <= LoomUpdateFormat.maxArchive else { throw LoomUpdateError("the archive is \(archive.count) bytes, not \(update.size)") }
        guard LoomUpdateFormat.sha256(archive) == update.sha256 else { throw LoomUpdateError("the archive's SHA-256 does not match the index") }
        guard verify(archive, update.signature, configuration.publicKey) else { throw LoomUpdateError("the archive's signature does not verify") }
        let current = installedRevision
        guard update.revision > current else { throw LoomUpdateError("revision \(update.revision) is not newer than the installed \(current)") }
        let files = try LoomUpdateArchive.files(archive)
        guard let manifestData = files[LoomUpdateArchive.manifestName] else { throw LoomUpdateError("the archive has no manifest") }
        let manifest = try LoomUpdateManifest.parse(manifestData)
        try check(manifest, revision: update.revision)
        guard Set(files.keys) == Set(manifest.files.map { $0.id + ".loomb" } + [LoomUpdateArchive.manifestName]) else {
            throw LoomUpdateError("the archive's files are not the manifest's")
        }
        var accepted: [String: Data] = [:]
        var rejected: [String: String] = [:]
        for file in manifest.files {
            guard let data = files[file.id + ".loomb"], data.count == file.size, LoomUpdateFormat.sha256(data) == file.sha256 else {
                throw LoomUpdateError("\(file.id) does not match its manifest entry")
            }
            if let problem = validate(id: file.id, data: data) {
                rejected[file.id] = problem
            } else {
                accepted[file.id] = data
            }
        }
        lock.lock()
        bundledScreens = nil
        lock.unlock()
        let folder = configuration.buildDirectory
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let screens = staging.appendingPathComponent("screens", isDirectory: true)
        do {
            try manager.createDirectory(at: screens, withIntermediateDirectories: true)
            try archive.write(to: staging.appendingPathComponent("archive.zip"))
            try Data(update.signature.base64EncodedString().utf8).write(to: staging.appendingPathComponent("signature"))
            for (id, data) in accepted {
                try data.write(to: screens.appendingPathComponent(id + ".loomb"))
            }
            let record = try JSONSerialization.data(withJSONObject: ["accepted": accepted.keys.sorted(), "rejected": rejected], options: [.sortedKeys])
            try record.write(to: staging.appendingPathComponent("accepted.json"))
            let target = folder.appendingPathComponent(String(update.revision), isDirectory: true)
            try? manager.removeItem(at: target)
            try manager.moveItem(at: staging, to: target)
            let active = try JSONSerialization.data(withJSONObject: ["revision": NSNumber(value: update.revision)], options: [])
            try active.write(to: folder.appendingPathComponent("active.json"), options: .atomic)
        } catch {
            try? manager.removeItem(at: staging)
            throw LoomUpdateError("can't store revision \(update.revision): \(error.localizedDescription)")
        }
        let sha = Dictionary(uniqueKeysWithValues: manifest.files.map { ($0.id, $0.sha256) })
        let next = Dictionary(uniqueKeysWithValues: accepted.keys.map { id in
            (id, Served(url: folder.appendingPathComponent(String(update.revision)).appendingPathComponent("screens").appendingPathComponent(id + ".loomb"), sha256: sha[id] ?? ""))
        })
        lock.lock()
        let previous = served
        served = next
        revision = update.revision
        self.rejected = rejected
        lock.unlock()
        var changed = Set<String>()
        for id in Set(previous.keys).union(next.keys) where previous[id]?.sha256 != next[id]?.sha256 {
            changed.insert(id)
        }
        removeOldRevisions(keeping: update.revision)
        for (id, problem) in rejected.sorted(by: { $0.key < $1.key }) {
            onProblem?("Loom update r\(update.revision): \(id) falls back to the app's screen: \(problem)")
        }
        if !changed.isEmpty {
            onChange?(changed)
        }
        return Installation(revision: update.revision, changed: changed, accepted: accepted.keys.sorted(), rejected: rejected)
    }

    private func check(_ manifest: LoomUpdateManifest, revision: Int64) throws {
        guard manifest.flavour == configuration.flavour, manifest.appBuild == configuration.appBuild else {
            throw LoomUpdateError("the update is for \(manifest.flavour) \(manifest.appBuild), not \(configuration.flavour) \(configuration.appBuild)")
        }
        guard manifest.abi == configuration.abi else { throw LoomUpdateError("the update was built for another Loom ABI") }
        guard manifest.revision == revision else { throw LoomUpdateError("the manifest is revision \(manifest.revision), not \(revision)") }
    }

    func validate(id: String, data: Data) -> String? {
        if LoomUpdateFormat.isProtected(id) { return "protected: always from the app bundle" }
        guard let url = bundledScreen(id), let bundledData = try? Data(contentsOf: url) else { return "not in this build" }
        let candidate: Document
        let bundled: Document
        do {
            candidate = try Document(data: data, limits: .bundled)
        } catch {
            return "does not decode: \(error)"
        }
        do {
            bundled = try Document(data: bundledData, limits: .bundled)
        } catch {
            return "the app's own screen does not decode"
        }
        if bundled.meta["sensitive"]?.isTruthy == true || candidate.meta["sensitive"]?.isTruthy == true {
            return "sensitive: always from the app bundle"
        }
        let names = Set(candidate.state.map { $0.name })
        let missing = bundled.state.map { $0.name }.filter { !names.contains($0) }
        if !missing.isEmpty { return "missing state: " + missing.joined(separator: ", ") }
        return nil
    }

    private func bundledScreen(_ id: String) -> URL? {
        lock.lock()
        if let known = bundledScreens {
            lock.unlock()
            return known[id]
        }
        lock.unlock()
        let found = LoomUpdateStore.bundledScreens(in: configuration.bundles)
        lock.lock()
        bundledScreens = found
        lock.unlock()
        return found[id]
    }

    static func bundledScreens(in root: URL?) -> [String: URL] {
        var found: [String: URL] = [:]
        let manager = FileManager.default
        if let root, let bundles = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for bundle in bundles where bundle.pathExtension == "bundle" {
                let folder = bundle.appendingPathComponent("Contents/Resources/Loom", isDirectory: true)
                for file in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "loomb" {
                    found[file.deletingPathExtension().lastPathComponent] = file
                }
            }
        }
        return found
    }

    private func loadActive() -> (served: [String: Served], revision: Int64, rejected: [String: String]) {
        let folder = configuration.buildDirectory
        let activeURL = folder.appendingPathComponent("active.json")
        guard FileManager.default.fileExists(atPath: activeURL.path) else { return ([:], 0, [:]) }
        do {
            let active = try LoomUpdateFormat.object(try Data(contentsOf: activeURL), limit: 4096)
            let revision = try LoomUpdateFormat.integer(active, "revision")
            let base = folder.appendingPathComponent(String(revision), isDirectory: true)
            let archive = try Data(contentsOf: base.appendingPathComponent("archive.zip"), options: .mappedIfSafe)
            guard archive.count <= LoomUpdateFormat.maxArchive,
                  let text = String(data: try Data(contentsOf: base.appendingPathComponent("signature")), encoding: .utf8),
                  let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), signature.count == 64,
                  verify(archive, signature, configuration.publicKey) else {
                throw LoomUpdateError("the installed archive's signature does not verify")
            }
            guard let manifestData = try LoomUpdateArchive.files(archive, only: [LoomUpdateArchive.manifestName])[LoomUpdateArchive.manifestName] else {
                throw LoomUpdateError("the installed archive has no manifest")
            }
            let manifest = try LoomUpdateManifest.parse(manifestData)
            try check(manifest, revision: revision)
            let record = try LoomUpdateFormat.object(try Data(contentsOf: base.appendingPathComponent("accepted.json")), limit: LoomUpdateFormat.maxManifest)
            let accepted = Set(record["accepted"] as? [String] ?? [])
            let rejected = record["rejected"] as? [String: String] ?? [:]
            var served: [String: Served] = [:]
            for file in manifest.files where accepted.contains(file.id) {
                served[file.id] = Served(url: base.appendingPathComponent("screens").appendingPathComponent(file.id + ".loomb"), sha256: file.sha256)
            }
            return (served, revision, rejected)
        } catch {
            onProblem?("Loom update: the installed revision is not used: \(error)")
            try? FileManager.default.removeItem(at: activeURL)
            return ([:], 0, [:])
        }
    }

    private func removeOldRevisions(keeping revision: Int64, keepStaging: Bool = false) {
        let folder = configuration.buildDirectory
        let manager = FileManager.default
        for item in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.lastPathComponent
            if name == "active.json" || name == LoomUpdateStore.indexRecord || name == String(revision) || (keepStaging && name.hasPrefix(".staging-")) { continue }
            try? manager.removeItem(at: item)
        }
    }
}
