import Foundation

public final class LoomBaselineSources {
    public enum Step: String {
        case index
        case download
        case verify
    }

    public enum Failure: Error, Equatable {
        case channelUnavailable
        case notPublished
        case downloadFailed
        case invalid(String)
    }

    public struct Screen: Equatable {
        public let id: String
        public let source: URL
        public let binary: URL
        public let matchesBuild: Bool
    }

    public struct UpdatedScreen: Equatable {
        public let id: String
        public let source: URL
        public let sha256: String
    }

    public struct Revision: Equatable {
        public let revision: Int64
        public let commit: String
        public let screens: [UpdatedScreen]
        public var digests: [String: String] = [:]
    }

    public struct Catalog: Equatable {
        public let commit: String
        public let screens: [Screen]
        public var revision: Revision? = nil
        public var digests: [String: String] = [:]

        public func digest(of url: URL) -> String? {
            let path = url.standardizedFileURL.path
            if let digest = revision?.digests[path] ?? digests[path] { return digest }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolved != path else { return nil }
            return revision?.digests[resolved] ?? digests[resolved]
        }

        public func verifiedData(_ url: URL) -> Data? {
            guard let expected = digest(of: url), let data = try? Data(contentsOf: url), LoomUpdateFormat.sha256(data) == expected else { return nil }
            return data
        }

        public func sources(served: [String: String]) -> [String: URL] {
            var found: [String: URL] = [:]
            for screen in screens where screen.matchesBuild && served[screen.id] == nil {
                found[screen.id] = screen.source
            }
            for screen in revision?.screens ?? [] where served[screen.id] == screen.sha256 {
                found[screen.id] = screen.source
            }
            return found
        }

        public func covers(served: [String: String]) -> Bool {
            if served.isEmpty { return true }
            guard let updated = revision?.screens, served.count <= updated.count else { return false }
            if served.count <= 4 {
                return served.allSatisfy { id, sha256 in
                    updated.contains { $0.id == id && $0.sha256 == sha256 }
                }
            }
            var remaining = served.count
            for screen in updated {
                guard let digest = served[screen.id] else { continue }
                guard digest == screen.sha256 else { return false }
                remaining -= 1
                if remaining == 0 { return true }
            }
            return false
        }
    }

    private enum FileKind {
        case document
        case companion
    }

    private struct Unpacked {
        let manifest: LoomSourcesManifest
        let target: URL
        let documents: [String: [String]]
        let digests: [String: String]
    }

    private struct Kept {
        let archive: String
        let record: String
        let folder: String
    }

    private static let baselineFiles = Kept(archive: "archive.zip", record: "baseline.json", folder: "sources")
    private static let revisionFiles = Kept(archive: "revision.zip", record: "revision.json", folder: "revision-sources")

    private final class Request {
        private enum State {
            case active
            case queued
            case finished
        }

        private let lock = NSLock()
        private var state = State.active
        private var current: (() -> Void)?
        private var timeout: DispatchSourceTimer?

        func startWatchdog(on queue: DispatchQueue, after interval: TimeInterval, fire: @escaping () -> Void) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard state == .active else { return false }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + interval)
            timer.setEventHandler(handler: fire)
            timeout = timer
            timer.resume()
            return true
        }

        func set(_ cancel: @escaping () -> Void) {
            lock.lock()
            guard state == .active else {
                lock.unlock()
                cancel()
                return
            }
            current = cancel
            lock.unlock()
        }

        var isDone: Bool {
            lock.lock()
            defer { lock.unlock() }
            return state != .active
        }

        func finish(queuingResult: Bool = false) -> Bool {
            lock.lock()
            guard state == .active || (state == .queued && !queuingResult) else {
                lock.unlock()
                return false
            }
            state = queuingResult ? .queued : .finished
            let current = self.current
            self.current = nil
            let timeout = self.timeout
            self.timeout = nil
            lock.unlock()
            timeout?.cancel()
            current?()
            return true
        }
    }

    private struct Fetch {
        let request: Request
        let progress: (Step) -> Void
        let completion: (Result<Catalog, Failure>) -> Void
    }

    public let configuration: LoomUpdateStore.Configuration
    public let directory: URL
    public var watchdog: TimeInterval = 11 * 60

    private let channel: LoomUpdateChannel
    private let verify: LoomUpdateStore.Verify
    private let deliver: (@escaping () -> Void) -> Void
    private let queue = DispatchQueue(label: "org.telegram.loom-sources", qos: .userInitiated)
    private var fetchedFor: [String: String]?

    public init(configuration: LoomUpdateStore.Configuration, directory: URL, channel: LoomUpdateChannel, verify: @escaping LoomUpdateStore.Verify,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.configuration = configuration
        self.directory = directory
        self.channel = channel
        self.verify = verify
        self.deliver = deliver
    }

    private var buildDirectory: URL {
        directory.appendingPathComponent(configuration.flavour, isDirectory: true).appendingPathComponent(configuration.appBuild, isDirectory: true)
    }

    public func cached(_ completion: @escaping (Catalog?) -> Void) {
        queue.async { [self] in
            let catalog = try? loadCached()
            deliver { completion(catalog) }
        }
    }

    public func sources(served: [String: String], _ completion: @escaping (Result<Catalog, Failure>) -> Void) -> () -> Void {
        let request = Request()
        queue.async { [self] in
            guard !request.isDone else { return }
            if let catalog = try? loadCached(), catalog.covers(served: served) || fetchedFor == served {
                deliver {
                    if request.finish() { completion(.success(catalog)) }
                }
                return
            }
            guard !request.isDone else { return }
            request.set(fetch(progress: { _ in }, completion: { [self] result in
                guard request.finish() else { return }
                if case .success = result {
                    queue.async { [self] in fetchedFor = served }
                }
                completion(result)
            }))
        }
        return { _ = request.finish() }
    }

    public func fetch(progress: @escaping (Step) -> Void, completion: @escaping (Result<Catalog, Failure>) -> Void) -> () -> Void {
        let request = Request()
        let fetch = Fetch(request: request, progress: progress, completion: completion)
        queue.async { [self] in
            guard request.startWatchdog(on: queue, after: watchdog, fire: { [self] in
                finish(.failure(.downloadFailed), fetch)
            }) else { return }
            guard report(.index, fetch) else { return }
            let cancel = channel.fetchIndex(flavour: configuration.flavour) { [self] data in
                queue.async { [self] in received(index: data, fetch) }
            }
            request.set(cancel)
        }
        return { _ = request.finish() }
    }

    private func report(_ step: Step, _ fetch: Fetch) -> Bool {
        deliver {
            if !fetch.request.isDone { fetch.progress(step) }
        }
        return !fetch.request.isDone
    }

    private func finish(_ result: Result<Catalog, Failure>, _ fetch: Fetch) {
        guard fetch.request.finish(queuingResult: true) else { return }
        deliver {
            if fetch.request.finish() { fetch.completion(result) }
        }
    }

    private func received(index data: Data?, _ fetch: Fetch) {
        guard !fetch.request.isDone else { return }
        guard let data else {
            finish(.failure(.channelUnavailable), fetch)
            return
        }
        let baseline: LoomUpdateIndex.Baseline
        let revision: LoomUpdateIndex.Sources?
        do {
            let index = try LoomUpdateIndex.parse(data, publicKey: configuration.publicKey, verify: verify, flavour: configuration.flavour)
            guard let build = index.build(flavour: configuration.flavour, appBuild: configuration.appBuild), build.abi == configuration.abi,
                  let published = build.baseline else {
                finish(.failure(.notPublished), fetch)
                return
            }
            baseline = published
            revision = build.update?.sources
        } catch {
            finish(.failure(.invalid("\(error)")), fetch)
            return
        }
        if keptSignature(LoomBaselineSources.baselineFiles) == baseline.signature, let catalog = try? loadBaseline() {
            continueWith(catalog, revision: revision, fetch)
            return
        }
        guard report(.download, fetch) else { return }
        let cancel = channel.fetchArchive(message: baseline.message) { [self] url in
            queue.async { [self] in received(archive: url, baseline: baseline, revision: revision, fetch) }
        }
        fetch.request.set(cancel)
    }

    private func received(archive url: URL?, baseline: LoomUpdateIndex.Baseline, revision: LoomUpdateIndex.Sources?, _ fetch: Fetch) {
        guard !fetch.request.isDone else {
            url.map(LoomUpdater.removeDownload)
            return
        }
        guard let url else {
            finish(.failure(.downloadFailed), fetch)
            return
        }
        let archive = LoomUpdater.read(download: url, size: baseline.size)
        LoomUpdater.removeDownload(url)
        guard report(.verify, fetch) else { return }
        let catalog: Catalog
        do {
            catalog = try install(archive: try archive.get(), baseline: baseline)
        } catch {
            finish(.failure(.invalid("\(error)")), fetch)
            return
        }
        continueWith(catalog, revision: revision, fetch)
    }

    private func continueWith(_ catalog: Catalog, revision: LoomUpdateIndex.Sources?, _ fetch: Fetch) {
        var catalog = catalog
        catalog.revision = try? loadRevision()
        guard let revision, keptSignature(LoomBaselineSources.revisionFiles) != revision.signature else {
            finish(.success(catalog), fetch)
            return
        }
        guard report(.download, fetch) else { return }
        let cancel = channel.fetchArchive(message: revision.message) { [self] url in
            queue.async { [self] in received(revisionArchive: url, sources: revision, catalog: catalog, fetch) }
        }
        fetch.request.set(cancel)
    }

    private func received(revisionArchive url: URL?, sources: LoomUpdateIndex.Sources, catalog: Catalog, _ fetch: Fetch) {
        guard !fetch.request.isDone else {
            url.map(LoomUpdater.removeDownload)
            return
        }
        guard let url else {
            finish(.success(catalog), fetch)
            return
        }
        let archive = LoomUpdater.read(download: url, size: sources.size)
        LoomUpdater.removeDownload(url)
        guard report(.verify, fetch) else { return }
        var updated = catalog
        if let data = try? archive.get(), let revision = try? installRevision(archive: data, sources: sources) {
            updated.revision = revision
        } else {
            updated.revision = try? loadRevision()
        }
        finish(.success(updated), fetch)
    }

    func install(archive: Data, baseline: LoomUpdateIndex.Baseline) throws -> Catalog {
        try check(archive, size: baseline.size, sha256: baseline.sha256, signature: baseline.signature, what: "sources")
        let catalog = baselineCatalog(try unpack(archive, kind: .baseline, into: LoomBaselineSources.baselineFiles.folder))
        try keep(archive, signature: baseline.signature, revision: nil, LoomBaselineSources.baselineFiles)
        removeOtherBuilds()
        return catalog
    }

    func installRevision(archive: Data, sources: LoomUpdateIndex.Sources) throws -> Revision {
        try check(archive, size: sources.size, sha256: sources.sha256, signature: sources.signature, what: "revision sources")
        let unpacked = try unpack(archive, kind: .revision, into: LoomBaselineSources.revisionFiles.folder, revision: sources.revision)
        let revision = revisionCatalog(unpacked)
        try keep(archive, signature: sources.signature, revision: sources.revision, LoomBaselineSources.revisionFiles)
        return revision
    }

    func loadCached() throws -> Catalog {
        var catalog = try loadBaseline()
        catalog.revision = try? loadRevision()
        return catalog
    }

    private func loadBaseline() throws -> Catalog {
        let archive = try keptArchive(LoomBaselineSources.baselineFiles)
        return baselineCatalog(try unpack(archive.data, kind: .baseline, into: LoomBaselineSources.baselineFiles.folder))
    }

    private func loadRevision() throws -> Revision {
        let archive = try keptArchive(LoomBaselineSources.revisionFiles)
        return revisionCatalog(try unpack(archive.data, kind: .revision, into: LoomBaselineSources.revisionFiles.folder, revision: archive.revision))
    }

    private func check(_ archive: Data, size: Int, sha256: String, signature: Data, what: String) throws {
        guard archive.count == size, archive.count <= LoomUpdateFormat.maxArchive else { throw LoomUpdateError("the \(what) are \(archive.count) bytes, not \(size)") }
        guard LoomUpdateFormat.sha256(archive) == sha256 else { throw LoomUpdateError("the \(what)' SHA-256 does not match the index") }
        guard verify(archive, signature, configuration.publicKey) else { throw LoomUpdateError("the \(what)' signature does not verify") }
    }

    private func keep(_ archive: Data, signature: Data, revision: Int64?, _ files: Kept) throws {
        let folder = buildDirectory
        var record: [String: Any] = ["abi": configuration.abi, "signature": signature.base64EncodedString()]
        if let revision {
            record["revision"] = NSNumber(value: revision)
        }
        do {
            try archive.write(to: folder.appendingPathComponent(files.archive), options: .atomic)
            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            try data.write(to: folder.appendingPathComponent(files.record), options: .atomic)
        } catch {
            throw LoomUpdateError("can't keep the sources: \(error.localizedDescription)")
        }
    }

    private func keptSignature(_ files: Kept) -> Data? {
        guard let data = try? Data(contentsOf: buildDirectory.appendingPathComponent(files.record)),
              let record = try? LoomUpdateFormat.object(data, limit: 4096) else { return nil }
        return keptSignature(in: record)
    }

    private func keptSignature(in record: [String: Any]) -> Data? {
        guard record["abi"] as? String == configuration.abi,
              let text = record["signature"] as? String, let signature = Data(base64Encoded: text), signature.count == 64 else {
            return nil
        }
        return signature
    }

    private func keptArchive(_ files: Kept) throws -> (data: Data, revision: Int64) {
        let folder = buildDirectory
        let record = try LoomUpdateFormat.object(try Data(contentsOf: folder.appendingPathComponent(files.record)), limit: 4096)
        guard let signature = keptSignature(in: record) else { throw LoomUpdateError("the kept sources are for another build") }
        let archive = try Data(contentsOf: folder.appendingPathComponent(files.archive), options: .mappedIfSafe)
        guard archive.count <= LoomUpdateFormat.maxArchive, verify(archive, signature, configuration.publicKey) else {
            throw LoomUpdateError("the kept sources' signature does not verify")
        }
        let revision = record["revision"] == nil ? 0 : try LoomUpdateFormat.integer(record, "revision")
        return (archive, revision)
    }

    private func unpack(_ archive: Data, kind: LoomSourcesManifest.Kind, into name: String, revision: Int64 = 0) throws -> Unpacked {
        let files = try LoomUpdateArchive.files(archive, kind: .sources)
        guard let manifestData = files[LoomUpdateArchive.manifestName] else { throw LoomUpdateError("the sources have no manifest") }
        let manifest = try LoomSourcesManifest.parse(manifestData)
        guard manifest.kind == kind else { throw LoomUpdateError("the sources are a \(manifest.kind.rawValue), not a \(kind.rawValue)") }
        guard manifest.flavour == configuration.flavour, manifest.appBuild == configuration.appBuild else {
            throw LoomUpdateError("the sources are for \(manifest.flavour) \(manifest.appBuild), not \(configuration.flavour) \(configuration.appBuild)")
        }
        guard manifest.abi == configuration.abi else { throw LoomUpdateError("the sources were built for another Loom ABI") }
        guard manifest.revision == revision else { throw LoomUpdateError("the sources are revision \(manifest.revision), not \(revision)") }
        let folder = buildDirectory
        let manager = FileManager.default
        let target = folder.appendingPathComponent(name, isDirectory: true)
        let staging = folder.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        var documents: [String: [String]] = [:]
        var digests: [String: String] = [:]
        let resolvedTarget = folder.resolvingSymlinksInPath().appendingPathComponent(name, isDirectory: true)
        let prefix = target.standardizedFileURL.path + "/"
        let resolvedPrefix = resolvedTarget.standardizedFileURL.path + "/"
        var directories = Set<Substring>()
        for item in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where item.lastPathComponent.hasPrefix(".staging-") {
            try? manager.removeItem(at: item)
        }
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            for (name, data) in files where name.hasPrefix(LoomUpdateArchive.sourcesPrefix) {
                let path = String(name.dropFirst(LoomUpdateArchive.sourcesPrefix.count))
                guard let kind = LoomBaselineSources.kind(of: path), let slash = path.lastIndex(of: "/") else { continue }
                let url = staging.appendingPathComponent(path, isDirectory: false)
                if directories.insert(path[..<slash]).inserted {
                    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                }
                try data.write(to: url)
                let digest = LoomUpdateFormat.sha256(data)
                digests[prefix + path] = digest
                if resolvedPrefix != prefix { digests[resolvedPrefix + path] = digest }
                if kind == .document {
                    let id = String(path[path.index(after: slash)...].dropLast(".loom".count))
                    documents[id, default: []].append(path)
                }
            }
            try? manager.removeItem(at: target)
            try manager.moveItem(at: staging, to: target)
        } catch {
            try? manager.removeItem(at: staging)
            throw LoomUpdateError("can't unpack the sources: \(error.localizedDescription)")
        }
        return Unpacked(manifest: manifest, target: target, documents: documents, digests: digests)
    }

    private static func path(of id: String, binary: URL, in documents: [String: [String]]) -> String? {
        let paths = documents[id] ?? []
        if paths.count == 1 { return paths.first }
        let bundle = binary.pathComponents.last { $0.hasSuffix(".bundle") }
        let package = bundle.flatMap { $0.split(separator: "_").first }.map(String.init) ?? ""
        return paths.first { $0.hasPrefix("packages/\(package)/") }
    }

    private func baselineCatalog(_ unpacked: Unpacked) -> Catalog {
        let recorded = Dictionary(unpacked.manifest.files.map { ($0.id, $0.sha256) }, uniquingKeysWith: { first, _ in first })
        var screens: [Screen] = []
        for (id, binary) in LoomUpdateStore.bundledScreens(in: configuration.bundles).sorted(by: { $0.key < $1.key }) {
            guard let path = LoomBaselineSources.path(of: id, binary: binary, in: unpacked.documents) else { continue }
            let bundled = try? Data(contentsOf: binary, options: .mappedIfSafe)
            let matches = recorded[id] != nil && bundled.map(LoomUpdateFormat.sha256) == recorded[id]
            screens.append(Screen(id: id, source: unpacked.target.appendingPathComponent(path), binary: binary, matchesBuild: matches))
        }
        return Catalog(commit: unpacked.manifest.commit, screens: screens, digests: unpacked.digests)
    }

    private func revisionCatalog(_ unpacked: Unpacked) -> Revision {
        let bundled = LoomUpdateStore.bundledScreens(in: configuration.bundles)
        var screens: [UpdatedScreen] = []
        for file in unpacked.manifest.files.sorted(by: { $0.id < $1.id }) {
            guard let binary = bundled[file.id], let path = LoomBaselineSources.path(of: file.id, binary: binary, in: unpacked.documents) else { continue }
            screens.append(UpdatedScreen(id: file.id, source: unpacked.target.appendingPathComponent(path), sha256: file.sha256))
        }
        return Revision(revision: unpacked.manifest.revision, commit: unpacked.manifest.commit, screens: screens, digests: unpacked.digests)
    }

    private static func kind(of path: String) -> FileKind? {
        let parts = path.split(separator: "/")
        guard parts.count == 5 || parts.count == 6, parts[0] == "packages", parts[2] == "Sources", parts[parts.count - 2] == "Loom",
              let name = parts.last else { return nil }
        if name.hasSuffix(".test.loom") || name.hasSuffix(".mock.loom") { return nil }
        if name.hasSuffix(".loom") { return .document }
        if name.hasSuffix(".mock.json") { return .companion }
        return nil
    }

    private func removeOtherBuilds() {
        let manager = FileManager.default
        for flavour in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            guard flavour.lastPathComponent == configuration.flavour else {
                try? manager.removeItem(at: flavour)
                continue
            }
            for build in (try? manager.contentsOfDirectory(at: flavour, includingPropertiesForKeys: nil)) ?? [] where build.lastPathComponent != configuration.appBuild {
                try? manager.removeItem(at: build)
            }
        }
    }
}
