import Foundation
import TelegramRust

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

    private struct Unpacked {
        let commit: String
        let revision: Int64
        let digests: [String: String]
        let screens: [(id: String, source: URL, binary: URL, sha256: String, matches: Bool)]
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
        configuration.buildDirectory(in: directory)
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
            guard let build = index.matchingBuild(for: configuration), let published = build.baseline else {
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

    private func consumeDownload(_ url: URL?, size: Int, _ fetch: Fetch) -> Result<Data, Error>? {
        guard !fetch.request.isDone else {
            url.map(LoomUpdater.removeDownload)
            return nil
        }
        guard let url else { return nil }
        let archive = LoomUpdater.read(download: url, size: size)
        LoomUpdater.removeDownload(url)
        return report(.verify, fetch) ? archive : nil
    }

    private func received(archive url: URL?, baseline: LoomUpdateIndex.Baseline, revision: LoomUpdateIndex.Sources?, _ fetch: Fetch) {
        guard let archive = consumeDownload(url, size: baseline.size, fetch) else {
            if url == nil { finish(.failure(.downloadFailed), fetch) }
            return
        }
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
        let current = catalog
        guard report(.download, fetch) else { return }
        let cancel = channel.fetchArchive(message: revision.message) { [self] url in
            queue.async { [self] in received(revisionArchive: url, sources: revision, catalog: current, fetch) }
        }
        fetch.request.set(cancel)
    }

    private func received(revisionArchive url: URL?, sources: LoomUpdateIndex.Sources, catalog: Catalog, _ fetch: Fetch) {
        guard let archive = consumeDownload(url, size: sources.size, fetch) else {
            if url == nil { finish(.success(catalog), fetch) }
            return
        }
        var updated = catalog
        if let data = try? archive.get(), let revision = try? installRevision(archive: data, sources: sources) {
            updated.revision = revision
        } else {
            updated.revision = try? loadRevision()
        }
        finish(.success(updated), fetch)
    }

    func install(archive: Data, baseline: LoomUpdateIndex.Baseline) throws -> Catalog {
        try configuration.verifyArchive(archive, size: baseline.size, sha256: baseline.sha256, signature: baseline.signature, verify: verify, what: "sources", plural: true)
        let catalog = baselineCatalog(try unpack(archive, revision: nil, into: LoomBaselineSources.baselineFiles.folder))
        try keep(archive, signature: baseline.signature, revision: nil, LoomBaselineSources.baselineFiles)
        configuration.removeOtherBuilds(in: directory)
        return catalog
    }

    func installRevision(archive: Data, sources: LoomUpdateIndex.Sources) throws -> Revision {
        try configuration.verifyArchive(archive, size: sources.size, sha256: sources.sha256, signature: sources.signature, verify: verify, what: "revision sources", plural: true)
        let revision = revisionCatalog(try unpack(archive, revision: sources.revision, into: LoomBaselineSources.revisionFiles.folder))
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
        return baselineCatalog(try unpack(archive.data, revision: nil, into: LoomBaselineSources.baselineFiles.folder))
    }

    private func loadRevision() throws -> Revision {
        let archive = try keptArchive(LoomBaselineSources.revisionFiles)
        return revisionCatalog(try unpack(archive.data, revision: archive.revision, into: LoomBaselineSources.revisionFiles.folder))
    }

    private func keep(_ archive: Data, signature: Data, revision: Int64?, _ files: Kept) throws {
        var input = [UInt8]()
        input.append(path: buildDirectory)
        for text in [files.archive, files.record, configuration.abi, signature.base64EncodedString()] {
            input.append(counted: text.utf8)
        }
        input.append(revision == nil ? 0 : 1)
        input.append(littleEndian: revision ?? 0)
        input.append(contentsOf: archive)
        _ = try TelegramRustReader(update: telegram_screen_updates_sources(1, input, input.count).bytes)
    }

    private func record(_ files: Kept) throws -> (signature: Data, revision: Int64?) {
        var input = [UInt8]()
        input.append(path: buildDirectory.appendingPathComponent(files.record))
        input.append(counted: configuration.abi.utf8)
        guard let raw = telegram_screen_updates_sources(2, input, input.count).bytes else { throw LoomUpdateError("the kept sources are for another build") }
        var reader = try TelegramRustReader(update: raw)
        guard let text = reader.string(), let isWhole = reader.u8(), let revision = reader.word(Int64.self) else { throw invalidUpdateReply }
        guard let signature = Data(base64Encoded: text), signature.count == 64 else { throw LoomUpdateError("the kept sources are for another build") }
        return (signature, isWhole != 0 ? revision : nil)
    }

    private func keptSignature(_ files: Kept) -> Data? {
        try? record(files).signature
    }

    private func keptArchive(_ files: Kept) throws -> (data: Data, revision: Int64) {
        let record = try record(files)
        let archive = try configuration.loadSignedArchive(at: buildDirectory.appendingPathComponent(files.archive), signature: record.signature, verify: verify, what: "kept sources'")
        guard let revision = record.revision else { throw LoomUpdateError("revision is not a whole number") }
        return (archive, revision)
    }

    private func unpack(_ archive: Data, revision: Int64?, into name: String) throws -> Unpacked {
        let bundled = LoomUpdateStore.bundledScreens(in: configuration.bundles).sorted(by: { $0.key < $1.key })
        var input = [UInt8]()
        input.append(revision == nil ? 0 : 1)
        input.append(littleEndian: revision ?? 0)
        input.append(path: buildDirectory)
        for text in [name, configuration.flavour, configuration.appBuild, configuration.abi] {
            input.append(counted: text.utf8)
        }
        input.append(littleEndian: UInt32(bundled.count))
        for (id, binary) in bundled {
            input.append(counted: id.utf8)
            input.append(path: binary)
        }
        input.append(contentsOf: archive)
        var reader = try TelegramRustReader(update: telegram_screen_updates_sources(0, input, input.count).bytes)
        guard let commit = reader.string(), let found = reader.word(Int64.self), let digestCount = reader.items(of: 8) else { throw invalidUpdateReply }
        let target = buildDirectory.appendingPathComponent(name, isDirectory: true)
        let prefix = target.standardizedFileURL.path + "/"
        let resolvedPrefix = buildDirectory.resolvingSymlinksInPath().appendingPathComponent(name, isDirectory: true).standardizedFileURL.path + "/"
        var digests: [String: String] = [:]
        for _ in 0 ..< digestCount {
            guard let path = reader.string(), let digest = reader.string() else { throw invalidUpdateReply }
            digests[prefix + path] = digest
            digests[resolvedPrefix + path] = digest
        }
        guard let screenCount = reader.items(of: 13) else { throw invalidUpdateReply }
        let binaries = Dictionary(uniqueKeysWithValues: bundled.map { ($0.key, $0.value) })
        let screens = try (0 ..< screenCount).map { _ in
            guard let id = reader.string(), let path = reader.string(), let sha256 = reader.string(), let matches = reader.u8(), let binary = binaries[id] else { throw invalidUpdateReply }
            return (id: id, source: target.appendingPathComponent(path), binary: binary, sha256: sha256, matches: matches != 0)
        }
        return Unpacked(commit: commit, revision: found, digests: digests, screens: screens)
    }

    private func baselineCatalog(_ unpacked: Unpacked) -> Catalog {
        let screens = unpacked.screens.map { Screen(id: $0.id, source: $0.source, binary: $0.binary, matchesBuild: $0.matches) }
        return Catalog(commit: unpacked.commit, screens: screens, digests: unpacked.digests)
    }

    private func revisionCatalog(_ unpacked: Unpacked) -> Revision {
        let screens = unpacked.screens.map { UpdatedScreen(id: $0.id, source: $0.source, sha256: $0.sha256) }
        return Revision(revision: unpacked.revision, commit: unpacked.commit, screens: screens, digests: unpacked.digests)
    }
}
