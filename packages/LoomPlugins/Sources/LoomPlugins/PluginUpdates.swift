import Foundation
import LoomCompilerXPC
import LoomCore
import LoomUI

public struct LoomPluginUpdateSource: Codable, Equatable {
    public let repository: String
    public let path: String?

    public init(repository: String, path: String? = nil) {
        self.repository = repository
        self.path = path
    }

    static let repositoryPrefix = "https://github.com/"
    static let hosts: Set<String> = ["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"]

    var owner: String? { parts?.owner }

    private var parts: (owner: String, name: String)? {
        guard repository.utf8.count <= 160, repository.hasPrefix(Self.repositoryPrefix) else { return nil }
        let names = repository.dropFirst(Self.repositoryPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard names.count == 2, Self.owner(names[0]), Self.repositoryName(names[1]) else { return nil }
        return (String(names[0]), String(names[1]))
    }

    public var isValid: Bool {
        guard parts != nil else { return false }
        return path.map(Self.folder) ?? true
    }

    public var displayName: String {
        guard let parts else { return "" }
        return "github.com/\(parts.owner)/\(parts.name)" + (path.map { "/" + $0 } ?? "")
    }

    var feedURL: URL? {
        guard isValid, let parts else { return nil }
        let folder = path.map { $0 + "/" } ?? ""
        return URL(string: "https://raw.githubusercontent.com/\(parts.owner)/\(parts.name)/HEAD/\(folder)index.json")
    }

    func releaseAsset(_ text: String) -> URL? {
        guard let parts else { return nil }
        return Self.releaseAsset(text, owner: parts.owner, name: parts.name)
    }

    static func releaseAsset(_ text: String, owner: String?, name: String?) -> URL? {
        guard text.utf8.count <= 512, text.hasPrefix(repositoryPrefix) else { return nil }
        let items = text.dropFirst(repositoryPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard items.count == 6, Self.owner(items[0]), repositoryName(items[1]),
              owner.map({ $0.lowercased() == items[0].lowercased() }) ?? true,
              name.map({ $0.lowercased() == items[1].lowercased() }) ?? true,
              items[2] == "releases", items[3] == "download",
              segment(items[4], limit: 128), segment(items[5], limit: 128), items[5].hasSuffix(".loomplugin"),
              let url = URL(string: text), allowedHost(url) else { return nil }
        return url
    }

    static func allowedHost(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              let host = parts.host, hosts.contains(host), parts.percentEncodedHost == host,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443, parts.fragment == nil else { return false }
        return true
    }

    private static func letterOrDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func owner(_ value: Substring) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...39).contains(bytes.count), bytes.first != 45, bytes.last != 45 else { return false }
        return bytes.allSatisfy { letterOrDigit($0) || $0 == 45 }
    }

    private static func repositoryName(_ value: Substring) -> Bool {
        segment(value, limit: 100) && !value.lowercased().hasSuffix(".git")
    }

    private static func segment(_ value: Substring, limit: Int) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...limit).contains(bytes.count), value != ".", value != ".." else { return false }
        return bytes.allSatisfy { letterOrDigit($0) || $0 == 45 || $0 == 46 || $0 == 95 }
    }

    private static func folder(_ value: String) -> Bool {
        let names = value.split(separator: "/", omittingEmptySubsequences: false)
        return value.utf8.count <= 200 && (1...8).contains(names.count) && names.allSatisfy { segment($0, limit: 100) }
    }
}

public struct LoomPluginAvailableUpdate: Codable, Equatable {
    public let version: LoomPluginVersion
    public let minimumEngineVersion: LoomPluginVersion?

    public init(version: LoomPluginVersion, minimumEngineVersion: LoomPluginVersion? = nil) {
        self.version = version
        self.minimumEngineVersion = minimumEngineVersion
    }

    public var needsNewerApp: Bool { minimumEngineVersion.map { $0 > .current } ?? false }
}

struct LoomPluginUpdatePreferences: Codable, Equatable {
    var off: Bool?
    var lastCheck: Date?
}

struct LoomPluginUpdateIndex: Codable {
    struct Entry: Codable, Equatable {
        let id: String
        let version: LoomPluginVersion
        let minimumEngineVersion: LoomPluginVersion
        let url: String
        let sha256: String
        let size: Int
    }

    let format: Int
    let plugins: [Entry]

    static let byteLimit = 256 * 1024
    static let entryLimit = 256

    static func entries(_ data: Data, feed: LoomPluginUpdateFeed) throws -> [String: Entry] {
        guard data.count <= byteLimit else { throw LoomPluginError.budget("The update feed is over 256 KiB") }
        let index: LoomPluginUpdateIndex
        do {
            index = try LoomPluginMetadata.decode(LoomPluginUpdateIndex.self, from: data)
        } catch let error as LoomCompilation.Failure where error.transient {
            throw error
        } catch {
            throw LoomPluginError.invalid("The update feed isn't a valid index.json")
        }
        guard index.format == 1, index.plugins.count <= entryLimit,
              Set(index.plugins.map(\.id)).count == index.plugins.count,
              index.plugins.allSatisfy({ entry in
                  LoomPluginRepository.validID(entry.id) && LoomPluginManifest.sha256Hex(entry.sha256) &&
                  (1...LoomPluginBudget.engine(entry.minimumEngineVersion).packageBytes).contains(entry.size) && feed.packageURL(entry.url) != nil
              }) else {
            throw LoomPluginError.invalid("The update feed has an invalid entry")
        }
        return Dictionary(uniqueKeysWithValues: index.plugins.map { ($0.id, $0) })
    }
}

struct LoomPluginUpdateFeed: Equatable {
    let url: URL
    let source: LoomPluginUpdateSource?
    let overridden: Bool

    init?(source: LoomPluginUpdateSource?, override: URL?) {
        if let override {
            url = override
            overridden = true
        } else {
            guard let feed = source?.feedURL else { return nil }
            url = feed
            overridden = false
        }
        self.source = source
    }

    func packageURL(_ text: String) -> URL? {
        if overridden {
            if url.isFileURL, !text.contains(":"), !text.hasPrefix("/"), !text.split(separator: "/").contains("..") {
                return URL(string: text, relativeTo: url.deletingLastPathComponent())?.absoluteURL
            }
            return LoomPluginUpdateSource.releaseAsset(text, owner: nil, name: nil)
        }
        return source?.releaseAsset(text)
    }
}

struct LoomPluginUpdateCatalog {
    typealias Index = (_ complete: @escaping (Result<[LoomPluginRepository.Entry], Error>) -> Void) -> () -> Void
    typealias Archive = (_ entry: LoomPluginRepository.Entry, _ complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void
    typealias Build = (_ bytes: Data, _ entry: LoomPluginRepository.Entry) throws -> LoomPluginPackage

    let signer: String
    let name: String
    let index: Index
    let archive: Archive
    let build: Build

    init(signer: String, name: String, index: @escaping Index, archive: @escaping Archive, build: @escaping Build) {
        self.signer = signer
        self.name = name
        self.index = index
        self.archive = archive
        self.build = build
    }

    init?(repository: LoomPluginRepository, compile: @escaping LoomPluginPackage.Compile, importModel: LoomPluginPackage.ImportModel?) {
        guard let signer = repository.signer else { return nil }
        self.init(signer: signer, name: repository.displayName,
                  index: { complete in repository.index { result in DispatchQueue.main.async { complete(result) } } },
                  archive: { entry, complete in repository.archive(entry) { result in DispatchQueue.main.async { complete(result) } } },
                  build: { bytes, entry in try repository.package(bytes, entry: entry, compile: compile, importModel: importModel) })
    }
}

enum LoomPluginUpdateChannel: Equatable {
    case feed(LoomPluginUpdateFeed)
    case catalog
}

struct LoomPluginUpdateOffer {
    enum Origin {
        case feed(LoomPluginUpdateIndex.Entry, LoomPluginUpdateFeed)
        case catalog(LoomPluginRepository.Entry)
    }

    let version: LoomPluginVersion
    let minimumEngineVersion: LoomPluginVersion?
    let origin: Origin
}

public final class LoomPluginUpdater {
    public enum Outcome: Equatable {
        case upToDate
        case updated(LoomPluginVersion)
        case needsReview(LoomPluginVersion)
        case needsNewerApp(version: LoomPluginVersion, engine: LoomPluginVersion)
        case unavailable
        case failed(String)
    }

    typealias Fetch = (_ url: URL, _ limit: Int, _ timeout: TimeInterval, _ complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void
    typealias After = (_ delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void

    static let launchDelay: TimeInterval = 30
    static let interval: TimeInterval = 60 * 60
    static let minimumGap: TimeInterval = 15 * 60
    static let retryDelay: TimeInterval = 10 * 60
    static let feedTimeout: TimeInterval = 15
    static let packageTimeout: TimeInterval = 90

    private weak var runtime: LoomPluginRuntime?
    private let verifier: LoomPluginPackage.VerifySignature
    private let compile: LoomPluginPackage.Compile
    private let importModel: LoomPluginPackage.ImportModel?
    private let catalog: LoomPluginUpdateCatalog?
    private let fetch: Fetch
    private let after: After
    private let now: () -> Date
    private let feedOverride: URL?
    private let queue = DispatchQueue(label: "LoomPlugins.updates", qos: .utility)
    private var timer: (() -> Void)?
    private var transfers: [UUID: () -> Void] = [:]
    public private(set) var checking: Set<String> = []
    var apply: ((LoomPluginInstall) throws -> Void)?
    var didChange: (() -> Void)?
    var automaticResults: (([String: Outcome]) -> Void)?

    init(runtime: LoomPluginRuntime, verifier: @escaping LoomPluginPackage.VerifySignature, compile: @escaping LoomPluginPackage.Compile,
         importModel: LoomPluginPackage.ImportModel?, catalog: LoomPluginUpdateCatalog? = nil, fetch: @escaping Fetch = LoomPluginUpdater.download,
         after: @escaping After = LoomPluginUpdater.wallClockAfter, now: @escaping () -> Date = Date.init,
         feedOverride: URL? = LoomPluginUpdater.environmentFeed(ProcessInfo.processInfo.environment)) {
        self.runtime = runtime
        self.verifier = verifier
        self.compile = compile
        self.importModel = importModel
        self.catalog = catalog
        self.fetch = fetch
        self.after = after
        self.now = now
        self.feedOverride = feedOverride
    }

    deinit {
        timer?()
        for cancel in transfers.values { cancel() }
    }

    static func environmentFeed(_ environment: [String: String]) -> URL? {
        #if DEBUG
        guard let value = environment["TG_PLUGIN_UPDATE_FEED"], !value.isEmpty else { return nil }
        if value.hasPrefix("https://") { return URL(string: value).flatMap { LoomPluginUpdateSource.allowedHost($0) ? $0 : nil } }
        if value.hasPrefix("file://") { return URL(string: value).flatMap { $0.isFileURL ? $0 : nil } }
        return URL(fileURLWithPath: value)
        #else
        return nil
        #endif
    }

    static func download(_ url: URL, limit: Int, timeout: TimeInterval, complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
        if url.isFileURL {
            #if DEBUG
            DispatchQueue.global(qos: .utility).async {
                let result = Result { try LoomPluginMetadata.read(url, upTo: limit) }
                DispatchQueue.main.async { complete(result) }
            }
            #else
            DispatchQueue.main.async { complete(.failure(LoomPluginError.denied("Updates come only from GitHub"))) }
            #endif
            return {}
        }
        guard LoomPluginUpdateSource.allowedHost(url) else {
            DispatchQueue.main.async { complete(.failure(LoomPluginError.denied("Updates come only from GitHub"))) }
            return {}
        }
        return LoomPluginNetwork.download(url, limit: limit, timeout: timeout, follows: LoomPluginUpdateSource.allowedHost, complete: complete)
    }

    static func wallClockAfter(_ delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    static func firstDelay(now: Date, lastCheck: Date?) -> TimeInterval {
        guard let lastCheck, lastCheck <= now else { return launchDelay }
        return max(launchDelay, lastCheck.addingTimeInterval(minimumGap).timeIntervalSince(now))
    }

    static func eligible(_ record: LoomPluginRecord) -> Bool {
        record.signer != nil && record.developmentFolder == nil && record.origin == nil && record.appTrust != true
    }

    static func needsReview(_ plan: LoomPluginInstall) -> Bool {
        guard plan.added.isEmpty, let previous = plan.previous, !plan.keepsEdits else { return true }
        let manifest = plan.package.manifest
        return manifest.bot != previous.manifest.bot && manifest.requestedGrants.contains(LoomPluginManifest.botPermission)
    }

    static func verifiedPackage(_ bytes: Data, entry: LoomPluginUpdateIndex.Entry, signer: String,
                                verifier: @escaping LoomPluginPackage.VerifySignature, compile: @escaping LoomPluginPackage.Compile,
                                importModel: LoomPluginPackage.ImportModel?) throws -> LoomPluginPackage {
        guard bytes.count == entry.size, LoomPluginPackage.sha256Hex(bytes) == entry.sha256 else {
            throw LoomPluginError.invalid("The downloaded update doesn't match the size and SHA-256 in index.json")
        }
        let files = try LoomPluginArchive.files(bytes)
        guard files["signature.json"] != nil else { throw LoomPluginError.denied("The update isn't signed") }
        let package = try LoomPluginPackage(files: files, verifier: verifier, compile: compile, importModel: importModel)
        guard package.signer == signer, package.trust == .user else {
            throw LoomPluginError.denied("The update isn't signed by the plugin's publisher")
        }
        guard package.manifest.id == entry.id, package.manifest.version == entry.version else {
            throw LoomPluginError.invalid("The update's id or version differs from index.json")
        }
        return package
    }

    static func catalogPackage(_ bytes: Data, entry: LoomPluginRepository.Entry, signer: String,
                               build: LoomPluginUpdateCatalog.Build) throws -> LoomPluginPackage {
        let package = try build(bytes, entry)
        guard package.signer == signer, package.trust == .user else {
            throw LoomPluginError.denied("The update isn't signed by the plugin's publisher")
        }
        guard package.manifest.id == entry.id, package.manifest.version == entry.version else {
            throw LoomPluginError.invalid("The update's id or version differs from the catalog")
        }
        return package
    }

    private var registry: LoomPluginRegistry? { runtime?.registry }

    private var canReachNetwork: Bool {
        guard let runtime else { return false }
        return runtime.available && runtime.allowsNetwork && LoomPlatform.supportsUntrustedContent
    }

    func channel(_ record: LoomPluginRecord) -> LoomPluginUpdateChannel? {
        guard Self.eligible(record), let registry else { return nil }
        if let feed = LoomPluginUpdateFeed(source: registry.updateSource(record.manifest.id), override: feedOverride) {
            return .feed(feed)
        }
        guard let catalog, record.signer == catalog.signer else { return nil }
        return .catalog
    }

    public func isUpdatable(_ record: LoomPluginRecord) -> Bool { channel(record) != nil }

    public func updatesFromCatalog(_ record: LoomPluginRecord) -> Bool { channel(record) == .catalog }

    public func sourceName(_ record: LoomPluginRecord) -> String {
        switch channel(record) {
        case let .feed(feed)?:
            return feed.overridden ? feed.url.absoluteString : feed.source?.displayName ?? ""
        case .catalog?:
            return catalog?.name ?? ""
        case nil:
            return ""
        }
    }

    public func start() {
        guard timer == nil, let registry else { return }
        schedule(Self.firstDelay(now: now(), lastCheck: registry.lastUpdateCheck))
    }

    public func stop() {
        timer?()
        timer = nil
    }

    func automaticUpdatesChanged() {
        guard timer != nil, registry?.automaticUpdates == true else { return }
        schedule(Self.launchDelay)
    }

    private func schedule(_ delay: TimeInterval) {
        timer?()
        timer = after(delay) { [weak self] in self?.tick() }
    }

    private func tick() {
        timer = nil
        guard let registry, registry.automaticUpdates else {
            schedule(Self.interval)
            return
        }
        guard canReachNetwork, checking.isEmpty else {
            schedule(Self.retryDelay)
            return
        }
        registry.noteUpdateCheck(now())
        schedule(Self.interval)
        check(nil, manual: false) { [weak self] outcomes in
            self?.automaticResults?(outcomes)
        }
    }

    public func check(_ only: String?, manual: Bool, completion: @escaping ([String: Outcome]) -> Void) {
        guard canReachNetwork, let registry else {
            completion(only.map { [$0: .unavailable] } ?? [:])
            return
        }
        let candidates = registry.records.filter { record in
            let id = record.manifest.id
            return (only == nil || only == id) && !checking.contains(id) && (manual || record.autoUpdate != false)
        }.compactMap { record in channel(record).map { (channel: $0, record: record) } }
        guard !candidates.isEmpty else {
            completion(only.map { [$0: .unavailable] } ?? [:])
            return
        }
        var groups: [(channel: LoomPluginUpdateChannel, records: [LoomPluginRecord])] = []
        for candidate in candidates {
            if let index = groups.firstIndex(where: { $0.channel == candidate.channel }) {
                groups[index].records.append(candidate.record)
            } else {
                groups.append((candidate.channel, [candidate.record]))
            }
        }
        let ids = Set(candidates.map(\.record.manifest.id))
        checking.formUnion(ids)
        didChange?()
        run(groups[...], outcomes: [:]) { [weak self] outcomes in
            self?.checking.subtract(ids)
            self?.didChange?()
            completion(outcomes)
        }
    }

    public func reviewPackage(_ id: String, completion: @escaping (Result<LoomPluginPackage, Error>) -> Void) {
        guard canReachNetwork, let registry, let record = registry.record(id), let channel = channel(record), let signer = record.signer else {
            completion(.failure(LoomPluginError.unavailable("Updates are unavailable for this plugin right now")))
            return
        }
        loadOffers(channel) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .failure(error):
                completion(.failure(error))
            case let .success(offers):
                guard let offer = offers[id], offer.version > record.manifest.version else {
                    try? self.registry?.setAvailableUpdate(nil, plugin: id, digest: record.digest)
                    completion(.failure(LoomPluginError.unavailable("No newer version is published")))
                    return
                }
                if let engine = offer.minimumEngineVersion, engine > .current {
                    try? self.registry?.setAvailableUpdate(LoomPluginAvailableUpdate(version: offer.version, minimumEngineVersion: engine),
                                                           plugin: id, digest: record.digest)
                    completion(.failure(LoomPluginEngineTooOld(required: engine, engine: .current,
                                                               plugin: record.manifest.name + " " + offer.version.description)))
                    return
                }
                self.download(offer, signer: signer, completion: completion)
            }
        }
    }

    private func run(_ groups: ArraySlice<(channel: LoomPluginUpdateChannel, records: [LoomPluginRecord])>, outcomes: [String: Outcome],
                     completion: @escaping ([String: Outcome]) -> Void) {
        guard let group = groups.first else {
            completion(outcomes)
            return
        }
        loadOffers(group.channel) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .failure(error):
                var next = outcomes
                for record in group.records { next[record.manifest.id] = .failed(error.localizedDescription) }
                self.run(groups.dropFirst(), outcomes: next, completion: completion)
            case let .success(offers):
                self.evaluate(group.records[...], offers: offers, outcomes: outcomes) { next in
                    self.run(groups.dropFirst(), outcomes: next, completion: completion)
                }
            }
        }
    }

    private func evaluate(_ records: ArraySlice<LoomPluginRecord>, offers: [String: LoomPluginUpdateOffer],
                          outcomes: [String: Outcome], completion: @escaping ([String: Outcome]) -> Void) {
        guard let record = records.first else {
            completion(outcomes)
            return
        }
        update(record, offer: offers[record.manifest.id]) { [weak self] outcome in
            var next = outcomes
            next[record.manifest.id] = outcome
            self?.evaluate(records.dropFirst(), offers: offers, outcomes: next, completion: completion)
        }
    }

    private func update(_ record: LoomPluginRecord, offer: LoomPluginUpdateOffer?, completion: @escaping (Outcome) -> Void) {
        let id = record.manifest.id
        guard let offer, offer.version > record.manifest.version else {
            try? registry?.setAvailableUpdate(nil, plugin: id, digest: record.digest)
            completion(.upToDate)
            return
        }
        if let engine = offer.minimumEngineVersion, engine > .current {
            try? registry?.setAvailableUpdate(LoomPluginAvailableUpdate(version: offer.version, minimumEngineVersion: engine),
                                              plugin: id, digest: record.digest)
            completion(.needsNewerApp(version: offer.version, engine: engine))
            return
        }
        if let waiting = record.availableUpdate, waiting.version == offer.version {
            if let engine = waiting.minimumEngineVersion, waiting.needsNewerApp {
                completion(.needsNewerApp(version: offer.version, engine: engine))
                return
            }
            if waiting.minimumEngineVersion == nil {
                completion(.needsReview(offer.version))
                return
            }
        }
        guard let signer = record.signer else {
            completion(.unavailable)
            return
        }
        download(offer, signer: signer) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .failure(tooOld as LoomPluginEngineTooOld):
                try? self.registry?.setAvailableUpdate(LoomPluginAvailableUpdate(version: offer.version, minimumEngineVersion: tooOld.required),
                                                       plugin: id, digest: record.digest)
                completion(.needsNewerApp(version: offer.version, engine: tooOld.required))
            case let .failure(error):
                completion(.failed(error.localizedDescription))
            case let .success(package):
                completion(self.conclude(package, snapshot: record))
            }
        }
    }

    private func conclude(_ package: LoomPluginPackage, snapshot: LoomPluginRecord) -> Outcome {
        let id = snapshot.manifest.id
        let version = package.manifest.version
        guard canReachNetwork, let registry, let current = registry.record(id), current.sameIdentity(as: snapshot) else {
            return .unavailable
        }
        do {
            let plan = try registry.prepare(package)
            if Self.needsReview(plan) {
                try registry.setAvailableUpdate(LoomPluginAvailableUpdate(version: version), plugin: id, digest: current.digest)
                return .needsReview(version)
            }
            if let apply { try apply(plan) } else { try registry.install(plan, consent: []) }
            return .updated(version)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func loadOffers(_ channel: LoomPluginUpdateChannel, completion: @escaping (Result<[String: LoomPluginUpdateOffer], Error>) -> Void) {
        switch channel {
        case let .feed(feed):
            loadIndex(feed) { result in
                completion(result.map { entries in
                    entries.mapValues { LoomPluginUpdateOffer(version: $0.version, minimumEngineVersion: $0.minimumEngineVersion, origin: .feed($0, feed)) }
                })
            }
        case .catalog:
            guard let catalog else {
                completion(.failure(LoomPluginError.unavailable("The plugin catalog is unavailable")))
                return
            }
            track(catalog.index) { result in
                completion(result.map { entries in
                    Dictionary(entries.map { ($0.id, LoomPluginUpdateOffer(version: $0.version, minimumEngineVersion: nil, origin: .catalog($0))) },
                               uniquingKeysWith: { first, _ in first })
                })
            }
        }
    }

    private func download(_ offer: LoomPluginUpdateOffer, signer: String, completion: @escaping (Result<LoomPluginPackage, Error>) -> Void) {
        switch offer.origin {
        case let .feed(entry, feed):
            download(entry, feed: feed, signer: signer, completion: completion)
        case let .catalog(entry):
            guard let catalog else {
                completion(.failure(LoomPluginError.unavailable("The plugin catalog is unavailable")))
                return
            }
            track({ catalog.archive(entry, $0) }) { [queue] result in
                queue.async {
                    let package = result.flatMap { bytes in
                        Result { try Self.catalogPackage(bytes, entry: entry, signer: signer, build: catalog.build) }
                    }
                    DispatchQueue.main.async { completion(package) }
                }
            }
        }
    }

    private func loadIndex(_ feed: LoomPluginUpdateFeed, completion: @escaping (Result<[String: LoomPluginUpdateIndex.Entry], Error>) -> Void) {
        transfer(feed.url, limit: LoomPluginUpdateIndex.byteLimit, timeout: Self.feedTimeout) { [queue] result in
            queue.async {
                let entries = result.flatMap { data in Result { try LoomPluginUpdateIndex.entries(data, feed: feed) } }
                DispatchQueue.main.async { completion(entries) }
            }
        }
    }

    private func download(_ entry: LoomPluginUpdateIndex.Entry, feed: LoomPluginUpdateFeed, signer: String,
                          completion: @escaping (Result<LoomPluginPackage, Error>) -> Void) {
        guard let url = feed.packageURL(entry.url) else {
            completion(.failure(LoomPluginError.invalid("The update's url isn't a release asset of the plugin's repository")))
            return
        }
        transfer(url, limit: entry.size, timeout: Self.packageTimeout) { [queue, verifier, compile, importModel] result in
            queue.async {
                let package = result.flatMap { bytes in
                    Result {
                        try Self.verifiedPackage(bytes, entry: entry, signer: signer, verifier: verifier, compile: compile, importModel: importModel)
                    }
                }
                DispatchQueue.main.async { completion(package) }
            }
        }
    }

    private func transfer(_ url: URL, limit: Int, timeout: TimeInterval, completion: @escaping (Result<Data, Error>) -> Void) {
        track({ [fetch] in fetch(url, limit, timeout, $0) }, completion: completion)
    }

    private func track<Value>(_ start: (@escaping (Result<Value, Error>) -> Void) -> () -> Void,
                              completion: @escaping (Result<Value, Error>) -> Void) {
        let ticket = UUID()
        var finished = false
        let cancel = start { [weak self] result in
            finished = true
            self?.transfers[ticket] = nil
            completion(result)
        }
        if !finished { transfers[ticket] = cancel }
    }
}
