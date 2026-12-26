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
            let manager = FileManager.default
            for folder in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                guard folder.lastPathComponent == flavour else {
                    try? manager.removeItem(at: folder)
                    continue
                }
                for build in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where build.lastPathComponent != appBuild {
                    try? manager.removeItem(at: build)
                }
            }
        }

        func buildDirectory(in root: URL) -> URL {
            root.appendingPathComponent(flavour, isDirectory: true).appendingPathComponent(appBuild, isDirectory: true)
        }

        var buildDirectory: URL {
            buildDirectory(in: directory)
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

        func verifyTarget(flavour: String, appBuild: String, abi: String, revision: Int64, expectedRevision: Int64, what: String, plural: Bool = false) throws {
            let verb = plural ? "are" : "is", built = plural ? "were" : "was"
            guard flavour == self.flavour, appBuild == self.appBuild else { throw LoomUpdateError("the \(what) \(verb) for \(flavour) \(appBuild), not \(self.flavour) \(self.appBuild)") }
            guard abi == self.abi else { throw LoomUpdateError("the \(what) \(built) built for another Loom ABI") }
            guard revision == expectedRevision else { throw LoomUpdateError("the \(what) \(verb) revision \(revision), not \(expectedRevision)") }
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

    private let verify: Verify
    private let lock = NSLock()
    private let folders = NSLock()
    private let activated = DispatchSemaphore(value: 0)
    private var activationDone = false
    private var activationStarted = false
    private var servedBeforeActivation = false
    private var served: [String: Served] = [:]
    private var revision: Int64 = 0
    private var rejected: [String: String] = [:]
    private var strings: [String: String] = [:]
    private var skins: [String: Served] = [:]
    private var bundledScreens: [String: URL]?
    private var armed: Set<String> = []
    private var opening: Set<String> = []
    private let guardQueue = DispatchQueue(label: "org.telegram.loom-updates.guard", qos: .utility)

    var verifier: Verify { verify }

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
        return locked { revision }
    }

    var revisionForUpdate: Int64? {
        activate()
        waitForActivation()
        return locked { activationDone ? revision : nil }
    }

    public var activeRevision: Int64 {
        locked { revision }
    }

    public func servedHash(id: String) -> String? {
        waitForActivation()
        return locked { served[id]?.sha256 }
    }

    public var servedScreens: [String] {
        locked { served.keys.sorted() }
    }

    public func isAdded(id: String) -> Bool {
        waitForActivation()
        return locked { served[id]?.added == true }
    }

    public func string(_ key: String) -> String? {
        locked { strings.isEmpty ? nil : strings[key] }
    }

    public var skinIDs: [String] {
        waitForActivation()
        return locked { skins.keys.sorted() }
    }

    private func verifiedFile(_ entry: Served, limit: Int, options: Data.ReadingOptions = []) -> Data? {
        guard let data = try? Data(contentsOf: entry.url, options: options), data.count <= limit, LoomUpdateFormat.sha256(data) == entry.sha256 else { return nil }
        return data
    }

    public func skin(id: String) -> (data: Data, signature: Data)? {
        waitForActivation()
        guard let entry = locked({ skins[id] }) else { return nil }
        guard let data = verifiedFile(entry, limit: LoomUpdateFormat.maxSkin),
              let signature = try? Data(contentsOf: entry.url.appendingPathExtension("sig")), signature.count == 64 else {
            reportSkin(id: id, problem: "the downloaded skin changed on disk")
            return nil
        }
        return (data, signature)
    }

    public func reportSkin(id: String, problem: String) {
        let removed = locked {
            let removed = skins.removeValue(forKey: id) != nil
            rejected["skin " + id] = problem
            return removed
        }
        onProblem?("Loom update: the \(id) skin falls back to the app's: \(problem)")
        if removed {
            onSkins?()
        }
    }

    public var servedHashes: [String: String] {
        waitForActivation()
        return locked { served.mapValues { $0.sha256 } }
    }

    public func noteIndex(sequence: Int64) -> Bool {
        let url = configuration.buildDirectory.appendingPathComponent(LoomUpdateStore.indexRecord)
        return locked {
            var kept: Int64 = 0
            if let data = try? Data(contentsOf: url), let object = try? LoomUpdateFormat.object(data, limit: 4096), let value = try? LoomUpdateFormat.integer(object, "sequence") {
                kept = value
            }
            guard sequence >= kept else { return false }
            guard sequence > kept else { return true }
            try? LoomUpdateFormat.writeJSON(["sequence": NSNumber(value: sequence)], to: url, options: [], createDirectory: true)
            return true
        }
    }

    static let indexRecord = "index.json"

    public var status: (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]) {
        locked { (configuration.flavour, configuration.appBuild, revision, served.count, rejected) }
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
            served = loaded.served
            revision = loaded.revision
            rejected = loaded.rejected
            strings = loaded.strings
            skins = loaded.skins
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
        guard let entry = locked({ served[id] }) else { return nil }
        guard let data = verifiedFile(entry, limit: LoomUpdateFormat.maxFile, options: .mappedIfSafe) else {
            report(id: id, problem: "the downloaded screen changed on disk")
            return nil
        }
        arm(id: id)
        return data
    }

    static let openingRecord = "opening.json"
    static let crashedRecord = "crashed.json"

    private func arm(id: String) {
        guard let state = locked({ () -> ([String], Int64)? in
            guard guardSeconds > 0, !armed.contains(id) else { return nil }
            armed.insert(id)
            opening.insert(id)
            return (opening.sorted(), revision)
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
            return (opening.sorted(), revision)
        }) else { return }
        writeOpening(state.0, revision: state.1)
    }

    private func writeOpening(_ ids: [String], revision: Int64) {
        let url = configuration.buildDirectory.appendingPathComponent(LoomUpdateStore.openingRecord)
        guard !ids.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? LoomUpdateFormat.writeJSON(["revision": NSNumber(value: revision), "ids": ids], to: url, createDirectory: true)
    }

    private func screensOpenAtCrash(revision: Int64) -> [String] {
        let url = configuration.buildDirectory.appendingPathComponent(LoomUpdateStore.openingRecord)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url), let object = try? LoomUpdateFormat.object(data, limit: 1 << 16),
              (try? LoomUpdateFormat.integer(object, "revision")) == revision else { return [] }
        return (object["ids"] as? [String] ?? []).filter(LoomUpdateFormat.isValidScreenId)
    }

    public func report(id: String, problem: String) {
        let removed = locked {
            let removed = served.removeValue(forKey: id) != nil
            rejected[id] = problem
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
        let files = try LoomUpdateArchive.files(archive)
        guard let manifestData = files[LoomUpdateArchive.manifestName] else { throw LoomUpdateError("the archive has no manifest") }
        let manifest = try LoomUpdateManifest.parse(manifestData)
        try configuration.verifyTarget(flavour: manifest.flavour, appBuild: manifest.appBuild, abi: manifest.abi, revision: manifest.revision, expectedRevision: update.revision, what: "update")
        let skinMembers = manifest.skins.flatMap { [LoomUpdateArchive.skinName($0.id), LoomUpdateArchive.skinSignatureName($0.id)] }
        guard Set(files.keys) == Set(manifest.files.map { $0.id + ".loomb" } + skinMembers + [LoomUpdateArchive.manifestName]) else {
            throw LoomUpdateError("the archive's files are not the manifest's")
        }
        var acceptedSkins: [String: (data: Data, signature: Data)] = [:]
        var skinProblems: [String: String] = [:]
        for skin in manifest.skins {
            guard let data = files[LoomUpdateArchive.skinName(skin.id)], data.count == skin.size, LoomUpdateFormat.sha256(data) == skin.sha256,
                  let signature = files[LoomUpdateArchive.skinSignatureName(skin.id)] else {
                throw LoomUpdateError("the \(skin.id) skin does not match its manifest entry")
            }
            guard signature.count == 64 else {
                skinProblems["skin " + skin.id] = "its signature is not 64 bytes"
                continue
            }
            if let problem = validateSkin.map({ $0(skin.id, data, signature) }) ?? "this app takes no skins from updates" {
                skinProblems["skin " + skin.id] = problem
            } else {
                acceptedSkins[skin.id] = (data, signature)
            }
        }
        var accepted: [String: Data] = [:]
        var rejected: [String: String] = [:]
        var added = Set<String>()
        for file in manifest.files {
            guard let data = files[file.id + ".loomb"], data.count == file.size, LoomUpdateFormat.sha256(data) == file.sha256 else {
                throw LoomUpdateError("\(file.id) does not match its manifest entry")
            }
            if let problem = validate(id: file.id, data: data, added: file.added) {
                rejected[file.id] = problem
            } else {
                accepted[file.id] = data
                if file.added && bundledScreen(file.id) == nil { added.insert(file.id) }
            }
        }
        locked { bundledScreens = nil }
        let folder = configuration.buildDirectory
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let screens = staging.appendingPathComponent("screens", isDirectory: true)
        folders.lock()
        do {
            try manager.createDirectory(at: screens, withIntermediateDirectories: true)
            try archive.write(to: staging.appendingPathComponent("archive.zip"))
            try Data(update.signature.base64EncodedString().utf8).write(to: staging.appendingPathComponent("signature"))
            for (id, data) in accepted {
                try data.write(to: screens.appendingPathComponent(id + ".loomb"))
            }
            if !acceptedSkins.isEmpty {
                let skinFolder = staging.appendingPathComponent("skins", isDirectory: true)
                try manager.createDirectory(at: skinFolder, withIntermediateDirectories: true)
                for (id, skin) in acceptedSkins {
                    try skin.data.write(to: skinFolder.appendingPathComponent(id + ".tgskin"))
                    try skin.signature.write(to: skinFolder.appendingPathComponent(id + ".tgskin.sig"))
                }
            }
            rejected.merge(skinProblems) { first, _ in first }
            try LoomUpdateFormat.writeJSON(["accepted": accepted.keys.sorted(), "added": added.sorted(), "skins": acceptedSkins.keys.sorted(), "rejected": rejected], to: staging.appendingPathComponent("accepted.json"), atomic: false)
            let target = folder.appendingPathComponent(String(update.revision), isDirectory: true)
            try? manager.removeItem(at: target)
            try manager.moveItem(at: staging, to: target)
            try LoomUpdateFormat.writeJSON(["revision": NSNumber(value: update.revision)], to: folder.appendingPathComponent("active.json"), options: [])
        } catch {
            folders.unlock()
            try? manager.removeItem(at: staging)
            throw LoomUpdateError("can't store revision \(update.revision): \(error.localizedDescription)")
        }
        let sha = Dictionary(uniqueKeysWithValues: manifest.files.map { ($0.id, $0.sha256) })
        let next = Dictionary(uniqueKeysWithValues: accepted.keys.map { id in
            (id, Served(url: folder.appendingPathComponent(String(update.revision)).appendingPathComponent("screens").appendingPathComponent(id + ".loomb"), sha256: sha[id] ?? "", added: added.contains(id)))
        })
        let skinSHA = Dictionary(uniqueKeysWithValues: manifest.skins.map { ($0.id, $0.sha256) })
        let nextSkins = Dictionary(uniqueKeysWithValues: acceptedSkins.keys.map { id in
            (id, Served(url: folder.appendingPathComponent(String(update.revision)).appendingPathComponent("skins").appendingPathComponent(id + ".tgskin"), sha256: skinSHA[id] ?? ""))
        })
        let (previous, previousStrings, previousSkins) = locked { () -> ([String: Served], [String: String], [String: String]) in
            let state = (served, strings, skins.mapValues(\.sha256))
            served = next
            revision = update.revision
            self.rejected = rejected
            strings = manifest.strings
            skins = nextSkins
            armed = []
            return state
        }
        folders.unlock()
        let stringsChanged = previousStrings != manifest.strings
        let skinsChanged = previousSkins != nextSkins.mapValues(\.sha256)
        var changed = Set<String>()
        for id in Set(previous.keys).union(next.keys) where previous[id]?.sha256 != next[id]?.sha256 {
            changed.insert(id)
        }
        removeOldRevisions(keeping: update.revision)
        for (id, problem) in rejected.sorted(by: { $0.key < $1.key }) {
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
        return Installation(revision: update.revision, changed: changed, accepted: accepted.keys.sorted(), rejected: rejected, added: added.sorted(),
                            stringsChanged: stringsChanged, skins: acceptedSkins.keys.sorted(), skinsChanged: skinsChanged)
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
        let activeURL = folder.appendingPathComponent("active.json")
        guard FileManager.default.fileExists(atPath: activeURL.path) else {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(LoomUpdateStore.openingRecord))
            return Loaded()
        }
        do {
            let active = try LoomUpdateFormat.object(try Data(contentsOf: activeURL), limit: 4096)
            let revision = try LoomUpdateFormat.integer(active, "revision")
            let base = folder.appendingPathComponent(String(revision), isDirectory: true)
            guard let text = String(data: try Data(contentsOf: base.appendingPathComponent("signature")), encoding: .utf8),
                  let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), signature.count == 64 else {
                throw LoomUpdateError("the installed archive's signature does not verify")
            }
            let archive = try configuration.loadSignedArchive(at: base.appendingPathComponent("archive.zip"), signature: signature, verify: verify, what: "installed archive's")
            guard let manifestData = try LoomUpdateArchive.files(archive, only: [LoomUpdateArchive.manifestName])[LoomUpdateArchive.manifestName] else {
                throw LoomUpdateError("the installed archive has no manifest")
            }
            let manifest = try LoomUpdateManifest.parse(manifestData)
            try configuration.verifyTarget(flavour: manifest.flavour, appBuild: manifest.appBuild, abi: manifest.abi, revision: manifest.revision, expectedRevision: revision, what: "update")
            let record = try LoomUpdateFormat.object(try Data(contentsOf: base.appendingPathComponent("accepted.json")), limit: LoomUpdateFormat.maxManifest)
            let accepted = Set(record["accepted"] as? [String] ?? [])
            let added = Set(record["added"] as? [String] ?? [])
            let acceptedSkins = Set(record["skins"] as? [String] ?? [])
            var rejected = record["rejected"] as? [String: String] ?? [:]
            let crashedURL = base.appendingPathComponent(LoomUpdateStore.crashedRecord)
            var crashed = Set((try? LoomUpdateFormat.object(try Data(contentsOf: crashedURL), limit: 1 << 16))?["ids"] as? [String] ?? [])
            let fresh = Set(screensOpenAtCrash(revision: revision)).subtracting(crashed)
            if !fresh.isEmpty {
                crashed.formUnion(fresh)
                try? LoomUpdateFormat.writeJSON(["ids": crashed.sorted()], to: crashedURL)
                for id in fresh.sorted() {
                    onProblem?("Loom update r\(revision): \(id) falls back to the app's screen: the app quit while it was opening")
                }
            }
            var served: [String: Served] = [:]
            for file in manifest.files where accepted.contains(file.id) {
                if crashed.contains(file.id) {
                    rejected[file.id] = "the app quit while it was opening"
                    continue
                }
                served[file.id] = Served(url: base.appendingPathComponent("screens").appendingPathComponent(file.id + ".loomb"), sha256: file.sha256, added: added.contains(file.id))
            }
            var skins: [String: Served] = [:]
            for skin in manifest.skins where acceptedSkins.contains(skin.id) {
                skins[skin.id] = Served(url: base.appendingPathComponent("skins").appendingPathComponent(skin.id + ".tgskin"), sha256: skin.sha256)
            }
            return Loaded(served: served, revision: revision, rejected: rejected, strings: manifest.strings, skins: skins)
        } catch {
            onProblem?("Loom update: the installed revision is not used: \(error)")
            try? FileManager.default.removeItem(at: activeURL)
            return Loaded()
        }
    }

    private func removeOldRevisions(keeping revision: Int64, keepStaging: Bool = false) {
        let folder = configuration.buildDirectory
        let manager = FileManager.default
        for item in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.lastPathComponent
            if name == "active.json" || name == LoomUpdateStore.indexRecord || name == LoomUpdateStore.openingRecord || name == String(revision) || (keepStaging && name.hasPrefix(".staging-")) { continue }
            try? manager.removeItem(at: item)
        }
    }

    func removeOtherBuilds() {
        configuration.removeOtherBuilds(in: configuration.directory)
        folders.lock()
        defer { folders.unlock() }
        lock.lock()
        let current = revision
        lock.unlock()
        removeOldRevisions(keeping: current, keepStaging: true)
    }
}
