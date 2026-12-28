import ContentDigest
import Foundation
#if os(Linux) || os(Android) || os(Windows)
import FoundationNetworking
#endif
import FoundationUtils
import PlatformServices

public final class AppUpdater {
    public enum State: Equatable {
        case checking
        case upToDate
        case downloading(UpdateItem, received: Int64)
        case preparing(UpdateItem)
        case ready(UpdateItem)
        case failed(String)
    }

    public struct Source {
        public let feed: URL, publicKey: Data, build: String, system: String

        public init(feed: URL, publicKey: Data, build: String, system: String = UpdateItem.currentSystem) {
            (self.feed, self.publicKey, self.build, self.system) = (feed, publicKey, build, system)
        }
    }

    public static let maximumArchive: Int64 = 1 << 30
    private let source: Source, installation: UpdateInstallation, network: PlatformNetwork
    private let changed: (State) -> Void
    let queue = DispatchQueue(label: "org.telegram.app-updates", qos: .utility)
    private let lock = NSLock()
    private var download: UpdateDownload?
    private var isBusy = false, isInstalling = false
    private var ready: UpdateItem?
    private var lastProgress = Date.distantPast
    var extract = UpdateArchive.unpack

    public init(_ source: Source, installation: UpdateInstallation, network: PlatformNetwork = Platform.current.network, changed: @escaping (State) -> Void) {
        (self.source, self.installation, self.network, self.changed) = (source, installation, network, changed)
    }

    private var isStopped: Bool { lock.withLock { isInstalling } }
    private func report(_ state: State) { DispatchQueue.main.async { [weak self] in if let self, !self.isStopped { self.changed(state) } } }
    private func progress(_ state: State) { if ready == nil { report(state) } }

    private func end(_ state: State) {
        (isBusy, download) = (false, nil)
        report(state)
    }

    private func fail(_ error: Error) { end(ready.map(State.ready) ?? .failed(error.localizedDescription)) }

    public func beginInstall(_ build: String? = nil) -> Bool {
        lock.withLock {
            guard build == nil || ready?.build == build else { return false }
            isInstalling = true
            return true
        }
    }

    public func check() {
        queue.async { [self] in
            guard !isBusy, !isStopped else { return }
            guard installation.claim() else { return report(.failed(UpdateFailure.stillRunning.localizedDescription)) }
            isBusy = true
            progress(.checking)
            let read: (Result<Data, Error>) -> Void = { [weak self] result in
                self?.queue.async { self?.receive(result) }
            }
            guard !source.feed.isFileURL else { return read(Result { try UpdateFeed.read(source.feed) }) }
            var request = URLRequest(url: source.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.setValue("application/rss+xml,*/*;q=0.1", forHTTPHeaderField: "Accept")
            download = .feed(request, network: network, completion: read)
        }
    }

    private func receive(_ feed: Result<Data, Error>) {
        guard !isStopped else { return }
        do {
            guard let signed = UpdateFeed.signedContent(try feed.get()), let signature = Data(base64Encoded: signed.signature),
                  Ed25519.isValidSignature(signature, for: signed.content, publicKey: source.publicKey) else { throw UpdateFailure.unsigned }
            guard let items = UpdateItem.feed(signed.content) else { throw UpdateFailure.unreadableFeed }
            guard let item = UpdateItem.newest(in: items, system: source.system, installed: ready?.build ?? source.build, refused: installation.refused) else {
                installation.discardPart()
                return end(ready.map(State.ready) ?? .upToDate)
            }
            guard installation.isWritable else { throw UpdateFailure.notWritable }
            try fetch(item)
        } catch { fail(error) }
    }

    private func fetch(_ item: UpdateItem) throws {
        guard item.length <= Self.maximumArchive else { throw UpdateDownload.Failure.tooLarge(Self.maximumArchive) }
        let archive = installation.archive
        var received = installation.partLength(of: item), failure: Error?
        if received == 0 {
            if let file = UpdateArchive.openIntact(archive, item: item, publicKey: source.publicKey) { return try unpack(item, file) }
            try installation.beginPart(of: item)
        }
        let file = try FileHandle(forWritingTo: archive)
        try file.seek(toOffset: UInt64(received))
        var isContinued = received > 0
        progress(.downloading(item, received: received))
        download = UpdateDownload(URLRequest(url: item.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60), from: received, limit: item.length, network: network, restart: { [weak self] in
            self?.queue.async {
                do { try file.truncate(atOffset: 0) } catch { failure = failure ?? error }
                (received, isContinued) = (0, false)
            }
        }, receive: { [weak self] data in
            self?.queue.async {
                guard let self, !self.isStopped else { return }
                do { try file.write(contentsOf: data) } catch { failure = failure ?? error }
                received += Int64(data.count)
                self.reportProgress(item, received)
            }
        }) { [weak self] error in
            self?.queue.async {
                try? file.close()
                guard let self, !self.isStopped else { return }
                do {
                    if let error = failure ?? error {
                        if failure != nil || error is UpdateDownload.Failure { self.installation.discardPart() }
                        throw error
                    }
                    self.progress(.preparing(item))
                    guard let file = UpdateArchive.openIntact(archive, item: item, publicKey: self.source.publicKey) else {
                        self.installation.discardPart()
                        guard isContinued else { throw UpdateFailure.damagedArchive }
                        return try self.fetch(item)
                    }
                    self.installation.endPart()
                    try self.unpack(item, file)
                } catch { self.fail(error) }
            }
        }
    }

    private func reportProgress(_ item: UpdateItem, _ received: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastProgress) > 0.1 else { return }
        lastProgress = now
        progress(.downloading(item, received: received))
    }

    private func unpack(_ item: UpdateItem, _ file: FileHandle) throws {
        let folder = installation.unpacked.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var temporary: URL?
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let contents = try extract(file, installation.archive.lastPathComponent, folder, installation.program)
            let staged = try installation.stage(build: item.build, root: contents.root, files: contents.files)
            temporary = staged.temporary
            try lock.withLock {
                guard !isInstalling else { throw CancellationError() }
                try installation.commit(staged.temporary)
                ready = item
            }
            installation.cleanUnpacked(keeping: staged.stage)
            end(.ready(item))
        } catch {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            if ready == nil, !isStopped { installation.discard() } else { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
    }
}
