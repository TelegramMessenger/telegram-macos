import CryptoKit
import Foundation
import Network
import Postbox
import SwiftSignalKit
import TelegramCore

public struct DictatorAssetFile: Equatable {
    public let path: String
    public let bytes: Int64
    public let sha256: String

    public init(path: String, bytes: Int64, sha256: String) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }

    init?(_ value: Any?) {
        guard let object = value as? [String: Any], let path = object["path"] as? String, DictatorAssets.isSafe(path),
              let bytes = (object["bytes"] as? NSNumber)?.int64Value, bytes >= 0,
              let sha256 = object["sha256"] as? String, DictatorAssets.isDigest(sha256) else {
            return nil
        }
        self.init(path: path, bytes: bytes, sha256: sha256)
    }
}

public struct DictatorAssetManifest: Equatable {
    public let name: String
    public let fingerprint: String
    public let dictatorBuild: Int
    public let files: [DictatorAssetFile]
    public let archive: DictatorAssetFile

    public init(name: String, fingerprint: String, dictatorBuild: Int, files: [DictatorAssetFile], archive: DictatorAssetFile) {
        self.name = name
        self.fingerprint = fingerprint
        self.dictatorBuild = dictatorBuild
        self.files = files
        self.archive = archive
    }

    public init?(signed data: Data, publicKey: Data) {
        guard let content = DictatorAssetSignature.content(data, publicKey: publicKey) else {
            return nil
        }
        self.init(content: content)
    }

    init?(content: Data) {
        guard content.count <= DictatorAssets.manifestLimit, let object = (try? JSONSerialization.jsonObject(with: content)) as? [String: Any],
              let name = object["name"] as? String, DictatorAssets.isName(name),
              let fingerprint = object["fingerprint"] as? String, DictatorAssets.isFingerprint(fingerprint),
              let build = (object["dictatorBuild"] as? NSNumber)?.intValue, build > 0,
              let list = object["files"] as? [Any], !list.isEmpty, list.count <= 64,
              let archive = object["archive"] as? [String: Any], let archiveName = archive["name"] as? String,
              archiveName == DictatorAssets.archiveName(name: name, fingerprint: fingerprint),
              let archiveFile = DictatorAssetFile(["path": archiveName, "bytes": archive["bytes"] ?? NSNull(), "sha256": archive["sha256"] ?? NSNull()]),
              archiveFile.bytes > 0, archiveFile.bytes <= DictatorAssets.archiveLimit else {
            return nil
        }
        let files = list.compactMap(DictatorAssetFile.init)
        guard files.count == list.count, Set(files.map(\.path)).count == files.count, DictatorAssets.fingerprint(files).map({ $0 == fingerprint }) != false else {
            return nil
        }
        self.init(name: name, fingerprint: fingerprint, dictatorBuild: build, files: files, archive: archiveFile)
    }
}

public enum DictatorAssetSignature {
    static let prefix = Data("<!-- telegram-dictator-asset-signature:\n".utf8)
    static let productionPublicKey = "1kFPVqhl5OcffO9FgaRP375S+5Lqr6T0mIcXla57QGA="

    public static var publicKey: Data? {
        let text = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? productionPublicKey
        guard let key = Data(base64Encoded: text), key.count == 32 else {
            return nil
        }
        return key
    }

    public static func content(_ data: Data, publicKey: Data) -> Data? {
        guard data.count <= DictatorAssets.manifestLimit + 512, publicKey.count == 32,
              let marker = data.range(of: prefix, options: .backwards),
              let trailer = String(data: data[marker.upperBound...], encoding: .utf8) else {
            return nil
        }
        let lines = trailer.components(separatedBy: "\n")
        guard lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty,
              let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))), signature.count == 64,
              let length = Int(lines[1].dropFirst("length: ".count)), length == marker.lowerBound - data.startIndex else {
            return nil
        }
        let content = data.subdata(in: data.startIndex ..< marker.lowerBound)
        return verify(content, signature: signature, publicKey: publicKey) ? content : nil
    }

    static func verify(_ content: Data, signature: Data, publicKey: Data) -> Bool {
        guard #available(macOS 10.15, *), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
            return false
        }
        return key.isValidSignature(signature, for: content)
    }
}

public enum DictatorAssetError: Error, Equatable {
    case unavailable
    case noPost
    case manifest
    case unsigned
    case mismatch
    case download
    case damaged
    case disk
    case placed

    public var text: String {
        switch self {
        case .unavailable: return "Telegram can't fetch Dictator's files on this Mac"
        case .noPost: return "the updates channel has no post with these files"
        case .manifest: return "the files' manifest in the updates channel is unreadable"
        case .unsigned: return "the files' manifest in the updates channel isn't signed with Telegram's update key"
        case .mismatch: return "the newest files in the updates channel don't match this Dictator"
        case .download: return "the files couldn't be downloaded from the updates channel"
        case .damaged: return "the downloaded files didn't match their checksum"
        case .disk: return "this Mac doesn't have enough free space for the files"
        case .placed: return "the files couldn't be saved where Dictator reads them"
        }
    }
}

public enum DictatorAssetEvent: Equatable {
    case progress(Int64, Int64)
    case ready(URL, String)
}

public enum DictatorAssets {
    public static let memoryModels = "memory-models"
    public static let fetchEvent = "assets.fetch"
    static let manifestLimit = 256 * 1024
    static let archiveLimit: Int64 = 4 << 30
    static let spareBytes: Int64 = 1 << 30

    static func isName(_ value: String) -> Bool {
        return !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }

    static func isFingerprint(_ value: String) -> Bool {
        return value.utf8.count == 16 && isHex(value)
    }

    static func isHex(_ value: String) -> Bool {
        return value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public static func fingerprint(_ files: [DictatorAssetFile]) -> String? {
        guard #available(macOS 10.15, *) else {
            return nil
        }
        let lines = files.map { "\($0.path)\t\($0.bytes)\t\($0.sha256)" }.sorted().joined(separator: "\n")
        return SHA256.hash(data: Data(lines.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func isDigest(_ value: String) -> Bool {
        return value.utf8.count == 64 && isHex(value)
    }

    static func isSafe(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty && path.utf8.count <= 200 && !path.hasPrefix("/") && parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.utf8.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 46 }
        }
    }

    public static func prefix(_ name: String) -> String {
        return "dictator-\(name)-"
    }

    public static func archiveName(name: String, fingerprint: String) -> String {
        return "\(prefix(name))\(fingerprint).tar"
    }

    public static func manifestName(name: String, fingerprint: String) -> String {
        return "\(prefix(name))\(fingerprint).json"
    }

    public static func fingerprint(of document: String, name: String, suffix: String) -> String? {
        let start = prefix(name)
        guard document.hasPrefix(start), document.hasSuffix(suffix) else {
            return nil
        }
        let value = String(document.dropFirst(start.count).dropLast(suffix.count))
        return isFingerprint(value) ? value : nil
    }

    public static func manifests(_ documents: [DictatorAssetDocument], name: String, fingerprint: String?) -> [DictatorAssetDocument] {
        return documents.filter { document in
            guard document.size > 0, document.size <= Int64(manifestLimit + 512), let found = DictatorAssets.fingerprint(of: document.name, name: name, suffix: ".json") else {
                return false
            }
            return fingerprint.map { $0 == found } ?? true
        }.sorted { $0.message > $1.message }
    }

    public static func folder() -> URL? {
        if let home = LocalAgentClient.harnessHomeOverride {
            return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("telegram-assets", isDirectory: true)
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LocalAgentClient.appGroup)?
            .appendingPathComponent("AgentHarness", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
    }

    public static func sha256(of url: URL) -> String? {
        guard #available(macOS 10.15.4, *), let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var more = true
        while more {
            autoreleasepool {
                if let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    more = false
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func regularSize(_ url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else {
            return nil
        }
        return size.int64Value
    }

    static func matches(_ url: URL, _ file: DictatorAssetFile) -> Bool {
        return regularSize(url) == file.bytes && sha256(of: url) == file.sha256
    }

    public static func location(name: String, fingerprint: String, in folder: URL) -> URL {
        return folder.appendingPathComponent(name, isDirectory: true).appendingPathComponent(fingerprint, isDirectory: true)
    }

    public static func present(name: String, fingerprint: String, in folder: URL) -> URL? {
        let target = location(name: name, fingerprint: fingerprint, in: folder)
        guard let size = regularSize(target.appendingPathComponent(archiveName(name: name, fingerprint: fingerprint))), size > 0,
              regularSize(target.appendingPathComponent(manifestName(name: name, fingerprint: fingerprint))) != nil else {
            return nil
        }
        return target
    }

    public static func verifiedPresent(name: String, fingerprint: String, in folder: URL, publicKey: Data) -> URL? {
        guard let target = present(name: name, fingerprint: fingerprint, in: folder) else {
            return nil
        }
        let manifestURL = target.appendingPathComponent(manifestName(name: name, fingerprint: fingerprint))
        if let size = regularSize(manifestURL), size <= Int64(manifestLimit + 512), let data = try? Data(contentsOf: manifestURL),
           let manifest = DictatorAssetManifest(signed: data, publicKey: publicKey), manifest.name == name, manifest.fingerprint == fingerprint,
           matches(target.appendingPathComponent(manifest.archive.path), manifest.archive) {
            return target
        }
        try? FileManager.default.removeItem(at: target)
        return nil
    }

    public static func hasRoom(for bytes: Int64, in folder: URL) -> Bool {
        var probe = folder
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let available = values.volumeAvailableCapacityForImportantUsage else {
            return true
        }
        return available >= bytes * 2 + spareBytes
    }

    public static func place(archive: URL, manifestData: Data, manifest: DictatorAssetManifest, into folder: URL) -> Result<URL, DictatorAssetError> {
        return place(manifestData: manifestData, manifest: manifest, into: folder) { copy in
            (try? FileManager.default.copyItem(at: archive, to: copy)) != nil
        }
    }

    static func place(manifestData: Data, manifest: DictatorAssetManifest, into folder: URL, write: (URL) -> Bool) -> Result<URL, DictatorAssetError> {
        let manager = FileManager.default
        let parent = folder.appendingPathComponent(manifest.name, isDirectory: true)
        let staging = parent.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        let copy = staging.appendingPathComponent(manifest.archive.path)
        guard (try? manager.createDirectory(at: staging, withIntermediateDirectories: true)) != nil, write(copy) else {
            return .failure(.placed)
        }
        guard matches(copy, manifest.archive) else {
            return .failure(.damaged)
        }
        do {
            try manifestData.write(to: staging.appendingPathComponent(manifestName(name: manifest.name, fingerprint: manifest.fingerprint)))
        } catch {
            return .failure(.placed)
        }
        let target = location(name: manifest.name, fingerprint: manifest.fingerprint, in: folder)
        if present(name: manifest.name, fingerprint: manifest.fingerprint, in: folder) == nil {
            try? manager.removeItem(at: target)
            guard (try? manager.moveItem(at: staging, to: target)) != nil else {
                return .failure(.placed)
            }
        }
        for old in (try? manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != manifest.fingerprint && old.lastPathComponent != staging.lastPathComponent {
            try? manager.removeItem(at: old)
        }
        return .success(target)
    }
}

public struct DictatorAssetDocument: Equatable {
    public let message: Int32
    public let name: String
    public let size: Int64

    public init(message: Int32, name: String, size: Int64) {
        self.message = message
        self.name = name
        self.size = size
    }
}

public final class DictatorAssetFetcher {
    public static let shared = DictatorAssetFetcher()
    public static let setupAssets = ["golden-base", "memory-pack", "toolbox-pack", "opencode-pack"]
    static let stallTimeout: Double = 120
    static let pendingKey = "dictatorPendingAssetsBuild"

    typealias Fetch = (_ name: String, _ fingerprint: String?, _ build: Int?) -> Signal<DictatorAssetEvent, DictatorAssetError>

    struct Reporter {
        let fingerprint: String?
        let report: ([String: Any]) -> Void
    }

    private final class Job {
        let name: String
        let fingerprint: String?
        let build: Int?
        let fetch: Fetch
        var quiet: Bool
        let disposable = MetaDisposable()
        var bytes: Int64 = 0
        var total: Int64 = 0
        var reporters: [Reporter] = []
        var reported: Int64 = -1
        var stall: SwiftSignalKit.Timer?
        var restarts = 0
        var waitsForNetwork = false

        init(name: String, fingerprint: String?, build: Int?, fetch: @escaping Fetch, quiet: Bool) {
            self.name = name
            self.fingerprint = fingerprint
            self.build = build
            self.fetch = fetch
            self.quiet = quiet
        }
    }

    private var jobs: [String: Job] = [:]
    private var waiting: [(name: String, build: Int, fetch: Fetch)] = []
    private let reportQueue = Queue(name: "DictatorAssetReports")
    private let network = DictatorNetwork()
    var publicKey: Data? = DictatorAssetSignature.publicKey
    var available: () -> Bool = { DictatorInstaller.runsOnThisMac && DictatorAssets.folder() != nil }
    var metered: () -> Bool = { false }

    init() {
        let network = self.network
        metered = { network.isMetered }
        network.onChange = { [weak self] in
            Queue.mainQueue().async {
                self?.networkChanged()
            }
        }
    }

    func source(_ account: Account) -> Fetch {
        return { [weak self] name, fingerprint, build in
            guard let self else {
                return .fail(.unavailable)
            }
            return self.fetch(account: account, name: name, fingerprint: fingerprint, build: build)
        }
    }

    private func log(_ text: String) {
        Logger.shared.log("Dictator assets", text)
    }

    public func prefetchSetupAssets(account: Account, build: Int) {
        prefetch(build: build, fetch: source(account))
    }

    func prefetch(build: Int, fetch: @escaping Fetch) {
        Queue.mainQueue().async {
            guard self.available() else {
                return
            }
            UserDefaults.standard.set(build, forKey: DictatorAssetFetcher.pendingKey)
            for name in DictatorAssetFetcher.setupAssets where self.jobs[name] == nil && !self.waiting.contains(where: { $0.name == name }) {
                self.waiting.append((name, build, fetch))
            }
            self.startNextQuiet()
        }
    }

    private func startNextQuiet() {
        guard !jobs.values.contains(where: { $0.quiet }), !waiting.isEmpty else {
            return
        }
        let next = waiting.removeFirst()
        start(name: next.name, fingerprint: nil, build: next.build, fetch: next.fetch, quiet: true, reporter: nil)
    }

    public func resumePending(account: Account) {
        let build = UserDefaults.standard.integer(forKey: DictatorAssetFetcher.pendingKey)
        guard build > 0 else {
            return
        }
        log("resuming the setup downloads for Dictator \(build)")
        prefetchSetupAssets(account: account, build: build)
    }

    public func serve(_ params: [String: Any], account: Account, client: LocalAgentClient) -> Bool {
        return serve(params, fetch: source(account)) { [reportQueue] object in
            reportQueue.async {
                _ = client.reportAsset(object)
            }
        }
    }

    func serve(_ params: [String: Any], fetch: @escaping Fetch, send: @escaping ([String: Any]) -> Void) -> Bool {
        guard let name = params["name"] as? String, DictatorAssets.isName(name), available(), publicKey != nil else {
            return false
        }
        let fingerprint = (params["fingerprint"] as? String).flatMap { DictatorAssets.isFingerprint($0) ? $0 : nil }
        let build = (params["build"] as? NSNumber)?.intValue
        let report: ([String: Any]) -> Void = { object in
            var object = object
            object["name"] = name
            if let fingerprint {
                object["fingerprint"] = fingerprint
            }
            send(object)
        }
        Queue.mainQueue().async {
            self.start(name: name, fingerprint: fingerprint, build: build.flatMap { $0 > 1 ? $0 : nil }, fetch: fetch, quiet: false, reporter: Reporter(fingerprint: fingerprint, report: report))
        }
        return true
    }

    private func start(name: String, fingerprint: String?, build: Int?, fetch: @escaping Fetch, quiet: Bool, reporter: Reporter?) {
        waiting.removeAll { $0.name == name && reporter != nil }
        if let job = jobs[name], fingerprint == nil || job.fingerprint == nil || job.fingerprint == fingerprint {
            if let reporter {
                job.quiet = false
                job.reporters.append(reporter)
                reporter.report(["state": "downloading", "bytes": job.bytes, "total": job.total])
                if job.waitsForNetwork {
                    job.waitsForNetwork = false
                    run(job)
                }
            }
            return
        }
        if let old = jobs[name] {
            old.stall?.invalidate()
            old.disposable.dispose()
            old.reporters.forEach { $0.report(["state": "failed", "error": DictatorAssetError.download.text]) }
        }
        let job = Job(name: name, fingerprint: fingerprint, build: build, fetch: fetch, quiet: quiet && reporter == nil)
        if let reporter {
            job.reporters.append(reporter)
        }
        jobs[name] = job
        if reporter == nil && metered() {
            job.waitsForNetwork = true
            return
        }
        run(job)
    }

    private func networkChanged() {
        guard !metered() else {
            return
        }
        for job in jobs.values where job.waitsForNetwork {
            job.waitsForNetwork = false
            run(job)
        }
    }

    private func run(_ job: Job) {
        if !job.quiet {
            log("\(job.name): looking in the updates channel")
        }
        armStall(job)
        job.disposable.set((job.fetch(job.name, job.fingerprint, job.build) |> deliverOnMainQueue).start(next: { [weak self, weak job] event in
            guard let self, let job else {
                return
            }
            switch event {
            case let .progress(current, total):
                self.armStall(job)
                job.bytes = current
                job.total = total
                guard current - job.reported >= 1_000_000 || current == total else {
                    return
                }
                job.reported = current
                job.reporters.forEach { $0.report(["state": "downloading", "bytes": current, "total": total]) }
            case let .ready(folder, fingerprint):
                self.log("\(job.name): \(fingerprint) ready in \(folder.path)")
                let others = job.reporters.filter { $0.fingerprint != nil && $0.fingerprint != fingerprint }
                job.reporters.filter { $0.fingerprint == nil || $0.fingerprint == fingerprint }.forEach { $0.report(["state": "ready", "bytes": job.total, "total": job.total]) }
                self.finish(job)
                for reporter in others {
                    self.start(name: job.name, fingerprint: reporter.fingerprint, build: job.build, fetch: job.fetch, quiet: false, reporter: reporter)
                }
            }
        }, error: { [weak self, weak job] error in
            guard let self, let job else {
                return
            }
            if !(job.quiet && error == .noPost) {
                self.log("\(job.name): \(error.text)")
            }
            job.reporters.forEach { $0.report(["state": "failed", "error": error.text]) }
            self.finish(job)
        }))
    }

    private func armStall(_ job: Job) {
        job.stall?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: DictatorAssetFetcher.stallTimeout, repeat: false, completion: { [weak self, weak job] in
            guard let self, let job, self.jobs[job.name] === job else {
                return
            }
            guard job.restarts < 3 else {
                self.log("\(job.name): the download made no progress, giving up")
                job.reporters.forEach { $0.report(["state": "failed", "error": DictatorAssetError.download.text]) }
                self.finish(job)
                return
            }
            job.restarts += 1
            self.log("\(job.name): the download made no progress, starting it again where it stopped")
            self.run(job)
        }, queue: .mainQueue())
        job.stall = timer
        timer.start()
    }

    private func finish(_ job: Job) {
        job.stall?.invalidate()
        job.stall = nil
        job.disposable.dispose()
        if jobs[job.name] === job {
            jobs[job.name] = nil
        }
        if jobs.isEmpty && waiting.isEmpty {
            UserDefaults.standard.removeObject(forKey: DictatorAssetFetcher.pendingKey)
        }
        startNextQuiet()
    }

    static func onDisk<T>(_ work: @escaping () -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            subscriber.putNext(work())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
    }

    func fetch(account: Account, name: String, fingerprint: String?, build: Int?) -> Signal<DictatorAssetEvent, DictatorAssetError> {
        guard DictatorInstaller.runsOnThisMac, let folder = DictatorAssets.folder(), let publicKey else {
            return .fail(.unavailable)
        }
        let mediaBox = account.postbox.mediaBox
        let lookup: Signal<DictatorAssetEvent, DictatorAssetError> = DictatorChannel.documents(account: account, source: DictatorInstaller.updatesSource, query: DictatorAssets.prefix(name) + (fingerprint ?? "")) { document in
            DictatorAssets.fingerprint(of: document, name: name, suffix: ".json") != nil
        }
            |> castError(DictatorAssetError.self)
            |> mapToSignal { found -> Signal<DictatorAssetEvent, DictatorAssetError> in
                guard let newest = DictatorAssets.manifests(found.map(\.document), name: name, fingerprint: fingerprint).first, let post = found.first(where: { $0.document == newest }) else {
                    return .fail(.noPost)
                }
                return DictatorAssetFetcher.download(mediaBox: mediaBox, message: post.message, file: post.file)
                    |> mapToSignal { step -> Signal<DictatorAssetEvent, DictatorAssetError> in
                        guard case let .done(resource) = step else {
                            return .complete()
                        }
                        guard let data = resource.read(), data.count <= DictatorAssets.manifestLimit + 512 else {
                            return .fail(.manifest)
                        }
                        guard let manifest = DictatorAssetManifest(signed: data, publicKey: publicKey) else {
                            return .fail(.unsigned)
                        }
                        guard manifest.name == name, newest.name == DictatorAssets.manifestName(name: name, fingerprint: manifest.fingerprint) else {
                            return .fail(.manifest)
                        }
                        if fingerprint.map({ $0 != manifest.fingerprint }) == true || build.map({ manifest.dictatorBuild > $0 }) == true {
                            return .fail(.mismatch)
                        }
                        return DictatorAssetFetcher.onDisk { DictatorAssets.verifiedPresent(name: name, fingerprint: manifest.fingerprint, in: folder, publicKey: publicKey) }
                            |> castError(DictatorAssetError.self)
                            |> mapToSignal { ready -> Signal<DictatorAssetEvent, DictatorAssetError> in
                                if let ready {
                                    return .single(.ready(ready, manifest.fingerprint))
                                }
                                guard let archive = found.filter({ $0.document.name == manifest.archive.path && $0.document.size == manifest.archive.bytes }).max(by: { $0.document.message < $1.document.message }) else {
                                    return .fail(.noPost)
                                }
                                guard DictatorAssets.hasRoom(for: manifest.archive.bytes, in: folder) else {
                                    return .fail(.disk)
                                }
                                return DictatorAssetFetcher.download(mediaBox: mediaBox, message: archive.message, file: archive.file)
                                    |> mapToSignal { step -> Signal<DictatorAssetEvent, DictatorAssetError> in
                                        switch step {
                                        case let .progress(current, total):
                                            return .single(.progress(current, total))
                                        case let .done(resource):
                                            return DictatorAssetFetcher.onDisk { DictatorAssets.place(manifestData: data, manifest: manifest, into: folder) { copy in resource.export(to: copy.path) } }
                                                |> castError(DictatorAssetError.self)
                                                |> mapToSignal { result -> Signal<DictatorAssetEvent, DictatorAssetError> in
                                                    switch result {
                                                    case let .success(target):
                                                        _ = mediaBox.removeCachedResources([archive.file.resource.id]).start()
                                                        return .single(.ready(target, manifest.fingerprint))
                                                    case let .failure(error):
                                                        if error == .damaged {
                                                            _ = mediaBox.removeCachedResources([archive.file.resource.id]).start()
                                                        }
                                                        return .fail(error)
                                                    }
                                                }
                                        }
                                    }
                            }
                    }
            }
        guard let fingerprint else {
            return lookup
        }
        return DictatorAssetFetcher.onDisk { DictatorAssets.verifiedPresent(name: name, fingerprint: fingerprint, in: folder, publicKey: publicKey) }
            |> castError(DictatorAssetError.self)
            |> mapToSignal { ready -> Signal<DictatorAssetEvent, DictatorAssetError> in
                if let ready {
                    return .single(.ready(ready, fingerprint))
                }
                return lookup
            }
    }

    enum DownloadStep {
        case progress(Int64, Int64)
        case done(MediaResourceData)
    }

    static func download(mediaBox: MediaBox, message: Message, file: TelegramMediaFile) -> Signal<DownloadStep, DictatorAssetError> {
        return Signal { subscriber in
            let size = file.size ?? 0
            let reference = MediaResourceReference.media(media: .message(message: MessageReference(message), media: file), resource: file.resource)
            let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: reference).start(error: { _ in
                subscriber.putError(.download)
            })
            let status = mediaBox.resourceStatus(file.resource).start(next: { status in
                if case let .Fetching(_, progress) = status, size > 0 {
                    subscriber.putNext(.progress(Int64(Double(size) * Double(progress)), size))
                }
            })
            let data = mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: false)).start(next: { data in
                if data.complete {
                    subscriber.putNext(.done(data))
                    subscriber.putCompletion()
                }
            })
            return ActionDisposable {
                fetch.dispose()
                status.dispose()
                data.dispose()
            }
        }
    }

}

public enum DictatorChannel {
    public typealias Post = (document: DictatorAssetDocument, message: Message, file: TelegramMediaFile)
    static let searchLimit: Int32 = 100
    static let searchTimeout: Double = 30
    public static let appcastSuffix = "_updates.xml"
    static let appcastLimit: Int64 = 1_000_000

    public static func isAppcast(_ document: DictatorAssetDocument) -> Bool {
        return document.name.hasSuffix(appcastSuffix) && document.size > 0 && document.size <= appcastLimit
    }

    public static func newestAppcast(_ documents: [DictatorAssetDocument]) -> DictatorAssetDocument? {
        return documents.filter(isAppcast).max { $0.message < $1.message }
    }

    static func posts(_ messages: [Message], channel: PeerId) -> [Post] {
        return messages.compactMap { message in
            guard message.id.peerId == channel, let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile,
                  let name = file.fileName, let size = file.size, size > 0 else {
                return nil
            }
            return (DictatorAssetDocument(message: message.id.id, name: name, size: size), message, file)
        }
    }

    public static func documents(account: Account, source: String, query: String, wanted: @escaping (String) -> Bool) -> Signal<[Post], NoError> {
        let engine = TelegramEngine(account: account)
        let search: (EnginePeer, String) -> Signal<[Post], NoError> = { peer, text in
            let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
            return engine.messages.searchMessages(location: location, query: text, state: nil, limit: searchLimit)
                |> take(1)
                |> map { found in posts(found.0.messages, channel: peer.id) }
        }
        return engine.peers.resolvePeerByName(name: source, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                if case let .result(peer) = result {
                    return .single(peer)
                }
                return .complete()
            }
            |> take(1)
            |> mapToSignal { peer -> Signal<[Post], NoError> in
                guard let peer, case .channel = peer else {
                    return .single([])
                }
                return search(peer, query)
                    |> mapToSignal { found -> Signal<[Post], NoError> in
                        if found.contains(where: { wanted($0.document.name) }) {
                            return .single(found)
                        }
                        return search(peer, "")
                    }
            }
            |> timeout(searchTimeout, queue: .concurrentDefaultQueue(), alternate: .single([]))
    }

    public static func appcast(account: Account, source: String) -> Signal<Data, InternalUpdaterError> {
        let mediaBox = account.postbox.mediaBox
        return documents(account: account, source: source, query: appcastSuffix) { $0.hasSuffix(appcastSuffix) }
            |> castError(InternalUpdaterError.self)
            |> mapToSignal { found -> Signal<Data, InternalUpdaterError> in
                guard let newest = newestAppcast(found.map(\.document)), let post = found.first(where: { $0.document == newest }) else {
                    return requestUpdatesXml(account: account, source: source)
                }
                return DictatorAssetFetcher.download(mediaBox: mediaBox, message: post.message, file: post.file)
                    |> mapError { _ -> InternalUpdaterError in .xmlLoad }
                    |> mapToSignal { step -> Signal<Data, InternalUpdaterError> in
                        guard case let .done(resource) = step else {
                            return .complete()
                        }
                        guard let data = resource.read() else {
                            return .fail(.xmlLoad)
                        }
                        return .single(data)
                    }
            }
    }
}

final class DictatorNetwork {
    var onChange: (() -> Void)?
    private var metered = false
    private let lock = NSLock()
    private var monitor: AnyObject?

    init() {
        if #available(macOS 10.15, *) {
            let monitor = nw_path_monitor_create()
            nw_path_monitor_set_update_handler(monitor) { [weak self] path in
                guard let self else {
                    return
                }
                let metered = nw_path_is_expensive(path) || nw_path_is_constrained(path)
                self.lock.lock()
                let changed = self.metered != metered
                self.metered = metered
                self.lock.unlock()
                if changed {
                    self.onChange?()
                }
            }
            nw_path_monitor_set_queue(monitor, DispatchQueue(label: "DictatorNetwork"))
            nw_path_monitor_start(monitor)
            self.monitor = monitor
        }
    }

    var isMetered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return metered
    }
}
