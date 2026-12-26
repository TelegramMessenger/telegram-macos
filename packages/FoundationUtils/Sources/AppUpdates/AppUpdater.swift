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
    private let queue = DispatchQueue(label: "org.telegram.app-updates", qos: .utility)
    private var download: UpdateDownload?
    private var isBusy = false
    private var ready: UpdateItem?
    private var lastProgress = Date.distantPast

    public init(_ source: Source, installation: UpdateInstallation, network: PlatformNetwork = Platform.current.network, changed: @escaping (State) -> Void) {
        (self.source, self.installation, self.network, self.changed) = (source, installation, network, changed)
    }

    private func report(_ state: State) { DispatchQueue.main.async { [changed] in changed(state) } }

    private func end(_ state: State) {
        (isBusy, download) = (false, nil)
        report(state)
    }

    private func fail(_ error: Error) { end(ready.map(State.ready) ?? .failed(error.localizedDescription)) }

    public func check() {
        queue.async { [self] in
            guard !isBusy else { return }
            guard installation.claim() else { return report(.failed(UpdateFailure.stillRunning.localizedDescription)) }
            isBusy = true
            if ready == nil { report(.checking) }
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
        do {
            guard let signed = UpdateFeed.signedContent(try feed.get()), let signature = Data(base64Encoded: signed.signature),
                  UpdateFeed.isValid(signature, for: signed.content, publicKey: source.publicKey) else { throw UpdateFailure.unsigned }
            guard let items = UpdateFeedReader(signed.content)?.items else { throw UpdateFailure.unreadableFeed }
            guard let item = UpdateItem.newest(in: items, system: source.system, installed: ready?.build ?? source.build, refused: installation.refused) else {
                return end(ready.map(State.ready) ?? .upToDate)
            }
            guard installation.isWritable else { throw UpdateFailure.notWritable }
            try fetch(item)
        } catch { fail(error) }
    }

    private func fetch(_ item: UpdateItem) throws {
        guard item.length <= Self.maximumArchive else { throw UpdateDownload.Failure.tooLarge(Self.maximumArchive) }
        let manager = FileManager.default, archive = installation.archive
        if let file = UpdateArchive.openIntact(archive, item: item, publicKey: source.publicKey) { return try unpack(item, file) }
        guard manager.createFile(atPath: archive.path, contents: nil) else { throw UpdateFailure.notWritable }
        let file = try FileHandle(forWritingTo: archive)
        var received: Int64 = 0, failure: Error?
        report(.downloading(item, received: 0))
        download = UpdateDownload(URLRequest(url: item.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60), limit: item.length, network: network, receive: { [weak self] data in
            self?.queue.async {
                do { try file.write(contentsOf: data) } catch { failure = failure ?? error }
                received += Int64(data.count)
                self?.reportProgress(item, received)
            }
        }) { [weak self] error in
            self?.queue.async {
                try? file.close()
                guard let self else { return }
                do {
                    if let error = error ?? failure { throw error }
                    self.report(.preparing(item))
                    guard let file = UpdateArchive.openIntact(archive, item: item, publicKey: self.source.publicKey) else {
                        try? manager.removeItem(at: archive)
                        throw UpdateFailure.damagedArchive
                    }
                    try self.unpack(item, file)
                } catch { self.fail(error) }
            }
        }
    }

    private func reportProgress(_ item: UpdateItem, _ received: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastProgress) > 0.1 else { return }
        lastProgress = now
        report(.downloading(item, received: received))
    }

    private func unpack(_ item: UpdateItem, _ file: FileHandle) throws {
        ready = nil
        installation.discard()
        do {
            try FileManager.default.createDirectory(at: installation.unpacked, withIntermediateDirectories: true)
            let contents = try UpdateArchive.unpack(file, named: installation.archive.lastPathComponent, into: installation.unpacked, program: installation.program)
            try installation.prepare(build: item.build, root: contents.root, files: contents.files)
        } catch {
            installation.discard()
            throw error
        }
        ready = item
        end(.ready(item))
    }
}
