import Foundation
import LoomApp
import TelegramRust

public final class LoomUpdateStore {
    public typealias Verify = (_ content: Data, _ signature: Data, _ publicKey: Data) -> Bool

    public struct Configuration {
        public let flavour: String
        public let appBuild: String
        public let abi: String
        public let publicKey: Data
        public let directory: URL
        public let bundles: URL?

        public init?(flavour: String, appBuild: String, abi: String, publicKey: String, directory: URL, bundles: URL?) {
            guard !flavour.isEmpty, !appBuild.isEmpty, abi.count == 64,
                  [flavour, appBuild].allSatisfy({ $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") } && $0.count <= 32 }),
                  let key = Data(base64Encoded: publicKey), key.count == 32 else { return nil }
            self.flavour = flavour
            self.appBuild = appBuild
            self.abi = abi
            self.publicKey = key
            self.directory = directory
            self.bundles = bundles
        }

        func removeOtherBuilds(in root: URL) {
            var input = [UInt8]()
            input.append(path: root)
            input.append(counted: flavour.utf8)
            input.append(counted: appBuild.utf8)
            _ = telegram_screen_updates_sources(3, input, input.count)
        }

        func buildDirectory(in root: URL) -> URL {
            root.appendingPathComponent(flavour, isDirectory: true).appendingPathComponent(appBuild, isDirectory: true)
        }

        var buildDirectory: URL {
            buildDirectory(in: directory)
        }

        func appendTarget(to input: inout [UInt8]) {
            for text in [flavour, appBuild, abi] {
                input.append(counted: text.utf8)
            }
        }

        func verifyArchive(_ archive: Data, size: Int, sha256: String, signature: Data, verify: Verify, what: String, plural: Bool = false) throws {
            let verb = plural ? "are" : "is", possessive = plural ? "'" : "'s"
            guard archive.count == size, archive.count <= LoomUpdateFormat.maxArchive else { throw LoomUpdateError("the \(what) \(verb) \(archive.count) bytes, not \(size)") }
            guard LoomUpdateFormat.sha256(archive) == sha256 else { throw LoomUpdateError("the \(what)\(possessive) SHA-256 does not match the index") }
            guard verify(archive, signature, publicKey) else { throw LoomUpdateError("the \(what)\(possessive) signature does not verify") }
        }

        func loadSignedArchive(at url: URL, signature: Data, verify: Verify, what: String) throws -> Data {
            let archive = try Data(contentsOf: url, options: .mappedIfSafe)
            guard archive.count <= LoomUpdateFormat.maxArchive, verify(archive, signature, publicKey) else { throw LoomUpdateError("the \(what) signature does not verify") }
            return archive
        }
    }

    public struct Installation: Equatable {
        public let revision: Int64
        public let changed: Set<String>
        public let accepted: [String]
        public let rejected: [String: String]
        public var added: [String] = []
        public var stringsChanged = false
        public var skins: [String] = []
        public var skinsChanged = false
    }

    private struct Served {
        let url: URL
        let sha256: String
        var added = false
    }

    private struct Loaded {
        var served: [String: Served] = [:]
        var revision: Int64 = 0
        var rejected: [String: String] = [:]
        var strings: [String: String] = [:]
        var skins: [String: Served] = [:]
    }

    public let configuration: Configuration
    public var onChange: ((Set<String>) -> Void)?
    public var onProblem: ((String) -> Void)?
    public var onStrings: (() -> Void)?
    public var onSkins: (() -> Void)?
    public var validateSkin: ((_ id: String, _ data: Data, _ signature: Data) -> String?)?
    public var guardSeconds: TimeInterval = 5

    let verify: Verify
    private let lock = NSLock()
    private let folders = NSLock()
    private let activated = DispatchSemaphore(value: 0)
    private var activationDone = false
    private var activationStarted = false
    private var servedBeforeActivation = false
    private var active = Loaded()
    private var bundledScreens: [String: URL]?
    private var armed: Set<String> = []
    private var opening: Set<String> = []
    private let guardQueue = DispatchQueue(label: "org.telegram.loom-updates.guard", qos: .utility)

    public init(configuration: Configuration, verify: @escaping Verify) {
        self.configuration = configuration
        self.verify = verify
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var installedRevision: Int64 {
        waitForActivation()
        return activeRevision
    }

    var revisionForUpdate: Int64? {
        activate()
        waitForActivation()
        return locked { activationDone ? active.revision : nil }
    }

    public var activeRevision: Int64 {
        locked { active.revision }
    }

    public func servedHash(id: String) -> String? {
        waitForActivation()
        return locked { active.served[id]?.sha256 }
    }

    public var servedScreens: [String] {
        locked { active.served.keys.sorted() }
    }

    public func isAdded(id: String) -> Bool {
        waitForActivation()
        return locked { active.served[id]?.added == true }
    }

    public func string(_ key: String) -> String? {
        locked { active.strings.isEmpty ? nil : active.strings[key] }
    }

    public var skinIDs: [String] {
        waitForActivation()
        return locked { active.skins.keys.sorted() }
    }

    private func verifiedFile(_ entry: Served, limit: Int, options: Data.ReadingOptions = []) -> Data? {
        guard let data = try? Data(contentsOf: entry.url, options: options), data.count <= limit, LoomUpdateFormat.sha256(data) == entry.sha256 else { return nil }
        return data
    }

    public func skin(id: String) -> (data: Data, signature: Data)? {
        waitForActivation()
        guard let entry = locked({ active.skins[id] }) else { return nil }
        guard let data = verifiedFile(entry, limit: LoomUpdateFormat.maxSkin),
              let signature = try? Data(contentsOf: entry.url.appendingPathExtension("sig")), signature.count == 64 else {
            reportSkin(id: id, problem: "the downloaded skin changed on disk")
            return nil
        }
        return (data, signature)
    }

    public func reportSkin(id: String, problem: String) {
        let removed = locked {
            let removed = active.skins.removeValue(forKey: id) != nil
            active.rejected["skin " + id] = problem
            return removed
        }
        onProblem?("Loom update: the \(id) skin falls back to the app's: \(problem)")
        if removed {
            onSkins?()
        }
    }

    public var servedHashes: [String: String] {
        waitForActivation()
        return locked { active.served.mapValues { $0.sha256 } }
    }

    public func noteIndex(sequence: Int64) -> Bool {
        var input = [UInt8]()
        input.append(path: configuration.buildDirectory)
        input.append(littleEndian: sequence)
        return locked { telegram_screen_updates_store(0, input, input.count).bytes == [0, 1] }
    }

    public var status: (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]) {
        locked { (configuration.flavour, configuration.appBuild, active.revision, active.served.count, active.rejected) }
    }

    public func activate(on queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated)) {
        guard locked({
            guard !activationStarted else { return false }
            activationStarted = true
            return true
        }) else { return }
        queue.async { [self] in activateNow() }
    }

    public func activateNow() {
        locked { activationStarted = true }
        let loaded = loadActive()
        let (first, missed) = locked { () -> (Bool, Bool) in
            active = loaded
            let first = !activationDone
            activationDone = true
            let missed = servedBeforeActivation
            servedBeforeActivation = false
            return (first, missed)
        }
        if first { activated.signal() }
        if missed && !loaded.served.isEmpty { onChange?(Set(loaded.served.keys)) }
        if missed && !loaded.strings.isEmpty { onStrings?() }
        if missed && !loaded.skins.isEmpty { onSkins?() }
        removeOtherBuilds()
    }

    private func waitForActivation() {
        guard locked({ !activationDone && activationStarted && !servedBeforeActivation }) else { return }
        if activated.wait(timeout: .now() + 0.5) == .success {
            activated.signal()
            return
        }
        locked {
            if !activationDone { servedBeforeActivation = true }
        }
    }

    public func binary(id: String) -> Data? {
        waitForActivation()
        guard let entry = locked({ active.served[id] }) else { return nil }
        guard let data = verifiedFile(entry, limit: LoomUpdateFormat.maxFile, options: .mappedIfSafe) else {
            report(id: id, problem: "the downloaded screen changed on disk")
            return nil
        }
        arm(id: id)
        return data
    }

    private func arm(id: String) {
        guard let state = locked({ () -> ([String], Int64)? in
            guard guardSeconds > 0, !armed.contains(id) else { return nil }
            armed.insert(id)
            opening.insert(id)
            return (opening.sorted(), active.revision)
        }) else { return }
        writeOpening(state.0, revision: state.1)
        guardQueue.asyncAfter(deadline: .now() + guardSeconds) { [weak self] in
            self?.disarm(ids: [id])
        }
    }

    public func disarmAll() {
        disarm(ids: locked { opening })
    }

    private func disarm(ids: Set<String>) {
        guard let state = locked({ () -> ([String], Int64)? in
            let before = opening.count
            opening.subtract(ids)
            guard opening.count != before else { return nil }
            return (opening.sorted(), active.revision)
        }) else { return }
        writeOpening(state.0, revision: state.1)
    }

    private func writeOpening(_ ids: [String], revision: Int64) {
        var input = [UInt8]()
        input.append(path: configuration.buildDirectory)
        input.append(littleEndian: revision)
        input.append(counted: ids)
        _ = telegram_screen_updates_store(1, input, input.count)
    }

    public func report(id: String, problem: String) {
        let removed = locked {
            let removed = active.served.removeValue(forKey: id) != nil
            active.rejected[id] = problem
            return removed
        }
        onProblem?("Loom update: \(id) falls back to the app's screen: \(problem)")
        if removed {
            onChange?([id])
        }
    }

    @discardableResult
    public func install(archive: Data, update: LoomUpdateIndex.Update) throws -> Installation {
        try configuration.verifyArchive(archive, size: update.size, sha256: update.sha256, signature: update.signature, verify: verify, what: "archive")
        guard let current = revisionForUpdate else { throw LoomUpdateError("the installed revision is still loading") }
        guard update.revision > current else { throw LoomUpdateError("revision \(update.revision) is not newer than the installed \(current)") }
        var input = [UInt8]()
        configuration.appendTarget(to: &input)
        input.append(littleEndian: update.revision)
        input.append(contentsOf: archive)
        var reader = try TelegramRustReader(update: telegram_screen_updates_store(2, input, input.count).bytes)
        let strings = try reader.pairs()
        let folder = configuration.buildDirectory
        let target = folder.appendingPathComponent(String(update.revision), isDirectory: true)
        var next = Loaded(revision: update.revision, strings: strings)
        var accepted: [String] = []
        var added: [String] = []
        guard let fileCount = reader.items(of: 13) else { throw invalidUpdateReply }
        for _ in 0 ..< fileCount {
            guard let id = reader.string(), let sha256 = reader.string(), let isAdded = reader.u8(), let data = reader.slice() else { throw invalidUpdateReply }
            if let problem = validate(id: id, data: Data(data), added: isAdded != 0) {
                next.rejected[id] = problem
            } else {
                accepted.append(id)
                let isNew = isAdded != 0 && bundledScreen(id) == nil
                if isNew { added.append(id) }
                next.served[id] = Served(url: target.appendingPathComponent("screens").appendingPathComponent(id + ".loomb"), sha256: sha256, added: isNew)
            }
        }
        var skinIDs: [String] = []
        guard let skinCount = reader.items(of: 16) else { throw invalidUpdateReply }
        for _ in 0 ..< skinCount {
            guard let id = reader.string(), let sha256 = reader.string(), let data = reader.slice(), let signature = reader.slice() else { throw invalidUpdateReply }
            guard signature.count == 64 else {
                next.rejected["skin " + id] = "its signature is not 64 bytes"
                continue
            }
            if let problem = validateSkin.map({ $0(id, Data(data), Data(signature)) }) ?? "this app takes no skins from updates" {
                next.rejected["skin " + id] = problem
            } else {
                skinIDs.append(id)
                next.skins[id] = Served(url: target.appendingPathComponent("skins").appendingPathComponent(id + ".tgskin"), sha256: sha256)
            }
        }
        locked { bundledScreens = nil }
        accepted.sort()
        skinIDs.sort()
        added.sort()
        input = []
        input.append(path: folder)
        input.append(littleEndian: update.revision)
        input.append(counted: update.signature.base64EncodedString().utf8)
        for ids in [accepted, skinIDs, added] {
            input.append(counted: ids)
        }
        input.append(littleEndian: UInt32(next.rejected.count))
        for (id, problem) in next.rejected {
            input.append(counted: id.utf8)
            input.append(counted: problem.utf8)
        }
        input.append(contentsOf: archive)
        folders.lock()
        do {
            _ = try TelegramRustReader(update: telegram_screen_updates_store(3, input, input.count).bytes)
        } catch {
            folders.unlock()
            throw error
        }
        let previous = locked {
            let previous = active
            active = next
            armed = []
            return previous
        }
        folders.unlock()
        let stringsChanged = previous.strings != next.strings
        let skinsChanged = previous.skins.count != next.skins.count || next.skins.contains { previous.skins[$0.key]?.sha256 != $0.value.sha256 }
        var changed = Set<String>()
        for id in Set(previous.served.keys).union(next.served.keys) where previous.served[id]?.sha256 != next.served[id]?.sha256 {
            changed.insert(id)
        }
        removeOldRevisions(keeping: update.revision)
        for (id, problem) in next.rejected.sorted(by: { $0.key < $1.key }) {
            onProblem?("Loom update r\(update.revision): \(id) falls back to the app's screen: \(problem)")
        }
        if stringsChanged {
            onStrings?()
        }
        if skinsChanged {
            onSkins?()
        }
        if !changed.isEmpty {
            onChange?(changed)
        }
        return Installation(revision: update.revision, changed: changed, accepted: accepted, rejected: next.rejected, added: added,
                            stringsChanged: stringsChanged, skins: skinIDs, skinsChanged: skinsChanged)
    }

    func validate(id: String, data: Data, added: Bool = false) -> String? {
        if LoomUpdateFormat.isProtected(id) { return "protected: always from the app bundle" }
        let bundledData = bundledScreen(id).flatMap { try? Data(contentsOf: $0) }
        guard bundledData != nil || added else { return "not in this build" }
        let candidate: Document
        do {
            candidate = try Document(data: data, limits: .bundled)
        } catch {
            return "does not decode: \(error)"
        }
        guard let bundledData else {
            return candidate.meta["sensitive"]?.isTruthy == true ? "sensitive: a new screen comes only with an app build" : nil
        }
        let bundled: Document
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
        if let known = locked({ bundledScreens }) { return known[id] }
        let found = LoomUpdateStore.bundledScreens(in: configuration.bundles)
        locked { bundledScreens = found }
        return found[id]
    }

    static func bundledScreens(in root: URL?) -> [String: URL] {
        var found: [String: URL] = [:]
        let manager = FileManager.default
        if let root, let bundles = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for bundle in bundles where ["bundle", "resources"].contains(bundle.pathExtension) {
                for file in ["Contents/Resources/Loom", "Loom"].flatMap({ (try? manager.contentsOfDirectory(at: bundle.appendingPathComponent($0, isDirectory: true), includingPropertiesForKeys: nil)) ?? [] }) where file.pathExtension == "loomb" {
                    found[file.deletingPathExtension().lastPathComponent] = file
                }
            }
        }
        return found
    }

    private func loadActive() -> Loaded {
        let folder = configuration.buildDirectory
        do {
            var input = [UInt8]()
            input.append(path: folder)
            var reader = try TelegramRustReader(update: telegram_screen_updates_store(4, input, input.count).bytes)
            guard let isInstalled = reader.u8() else { throw invalidUpdateReply }
            guard isInstalled != 0 else { return Loaded() }
            guard let revision = reader.word(Int64.self), let text = reader.string() else { throw invalidUpdateReply }
            guard let signature = Data(base64Encoded: text), signature.count == 64 else {
                throw LoomUpdateError("the installed archive's signature does not verify")
            }
            let base = folder.appendingPathComponent(String(revision), isDirectory: true)
            let archive = try configuration.loadSignedArchive(at: base.appendingPathComponent("archive.zip"), signature: signature, verify: verify, what: "installed archive's")
            configuration.appendTarget(to: &input)
            input.append(littleEndian: revision)
            input.append(contentsOf: archive)
            reader = try TelegramRustReader(update: telegram_screen_updates_store(5, input, input.count).bytes)
            var loaded = Loaded(revision: revision)
            for file in try reader.files() {
                let url = base.appendingPathComponent("screens").appendingPathComponent(file.id + ".loomb")
                loaded.served[file.id] = Served(url: url, sha256: file.sha256, added: file.added)
            }
            for skin in try reader.files() {
                loaded.skins[skin.id] = Served(url: base.appendingPathComponent("skins").appendingPathComponent(skin.id + ".tgskin"), sha256: skin.sha256)
            }
            loaded.rejected = try reader.pairs()
            loaded.strings = try reader.pairs()
            guard let freshCount = reader.items(of: 4) else { throw invalidUpdateReply }
            for _ in 0 ..< freshCount {
                guard let id = reader.string() else { throw invalidUpdateReply }
                onProblem?("Loom update r\(revision): \(id) falls back to the app's screen: the app quit while it was opening")
            }
            return loaded
        } catch {
            onProblem?("Loom update: the installed revision is not used: \(error)")
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("active.json"))
            return Loaded()
        }
    }

    private func removeOldRevisions(keeping revision: Int64, keepStaging: Bool = false) {
        var input = [UInt8]()
        input.append(path: configuration.buildDirectory)
        input.append(littleEndian: revision)
        input.append(keepStaging ? 1 : 0)
        _ = telegram_screen_updates_store(6, input, input.count)
    }

    func removeOtherBuilds() {
        configuration.removeOtherBuilds(in: configuration.directory)
        folders.lock()
        defer { folders.unlock() }
        removeOldRevisions(keeping: activeRevision, keepStaging: true)
    }
}
