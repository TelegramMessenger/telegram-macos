import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramMediaResources

final class FetchManagerTests: XCTestCase {
    private func key(_ id: Int32, elevated: Bool = false, index: Int32? = nil, ref: FetchManagerPriority? = .userInitiated) -> FetchManagerPriorityKey {
        FetchManagerPriorityKey(locationKey: .messageId(MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: id)), hasElevatedPriority: elevated, userInitiatedPriority: index, topReference: ref)
    }

    func testPriorityKeyOrderingTopEntryAndUserMapping() {
        XCTAssertTrue(key(9, index: 1) < key(1, index: 2))
        XCTAssertTrue(key(9, index: 1) < key(1, elevated: true))
        XCTAssertTrue(key(9, elevated: true) < key(1))
        XCTAssertTrue(key(9) < key(1, ref: nil))
        XCTAssertTrue(key(1) < key(2)); XCTAssertFalse(key(2) < key(2))
        XCTAssertEqual([FetchManagerPriority.userInitiated, .userInitiated].max(), .userInitiated)
        XCTAssertFalse(FetchManagerPriority.userInitiated < .userInitiated)

        let cases: [(String, Int?, Bool, (String, Int)?, String?, Int?)] = [
            ("paused", 1, true, nil, nil, nil), ("paused", 1, true, ("running", 5), "running", 5),
            ("running", 5, true, ("running", 5), nil, nil), ("new", 3, false, nil, "new", 3),
            ("urgent", 1, false, ("running", 5), "urgent", 1), ("running", 9, false, ("running", 5), nil, nil),
            ("later", 9, false, ("running", 5), "running", 5), ("running", nil, false, ("running", 5), nil, nil),
            ("other", nil, false, ("running", 5), "running", 5),
        ]
        for (id, prio, paused, current, expId, expPrio) in cases {
            let top = fetchTopEntry(afterUpdating: id, priority: prio, isPaused: paused, currentTop: current)
            XCTAssertEqual(top?.0, expId); XCTAssertEqual(top?.1, expPrio)
        }

        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))
        XCTAssertEqual(fetchUserLocation(.chat(peerId)), .peer(peerId))
        for (cat, type) in [(.image, .image), (.video, .video), (.file, .file), (.audio, .audio), (.generic, .other), (.call, .other), (.stickers, .other), (.voiceMessages, .other)] as [(MediaResourceStatsCategory, MediaResourceUserContentType)] {
            XCTAssertEqual(fetchUserContentType(cat), type)
        }
    }

    func testFailedDownloadLeavesTheQueueAndTheNextOneStarts() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && first.status == .Fetching(isActive: true, progress: 0) && second.status == .Fetching(isActive: false, progress: 0) })

            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) })
            XCTAssertTrue(waitUntil { downloads.queued == [2] })

            downloads.finish(1)
            XCTAssertTrue(waitUntil { second.status == .Local && downloads.queued.isEmpty })
            XCTAssertEqual(first.status, .Remote(progress: 0))
            XCTAssertEqual(downloads.requested, [1, 2])

            let again = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { again.status == .Local && first.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testFailedAutomaticDownloadIsNotRepeated() throws {
        try withDownloads { downloads in
            let automatic = downloads.start(file: 1, message: 1, userInitiated: false)
            let next = downloads.start(file: 2, message: 2, userInitiated: false)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.fail(1)
            XCTAssertTrue(waitUntil { automatic.status == .Remote(progress: 0) && next.status == .Remote(progress: 0) })
            automatic.fetch.dispose()
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 2 })
        }
    }

    func testFailedFullDownloadAfterUpgradingActivePartialDownload() throws {
        try withDownloads { downloads in
            let partial = downloads.start(file: 1, message: 1, userInitiated: false, ranges: IndexSet(integersIn: 0 ..< 1024))
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            let top = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            let full = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.fail(2)
            XCTAssertTrue(waitUntil { downloads.queued == [2] && partial.status == .Remote(progress: 0) && full.status == .Remote(progress: 0) })
            XCTAssertEqual(top.status, .Fetching(isActive: true, progress: 0))
        }
    }

    func testFinishedAndCancelledDownloadsLetTheNextOneStart() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            let third = downloads.start(file: 3, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.finish(0)
            XCTAssertTrue(waitUntil { first.status == .Local && downloads.requested == [1, 2] })

            downloads.cancel(file: 2, message: 2)
            XCTAssertTrue(waitUntil { second.status == .Remote(progress: 0) && downloads.requested == [1, 2, 3] && downloads.queued == [3] })
            downloads.fail(1)
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.queued != [3] || downloads.requested.count != 3 })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { third.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testPausedDownloadStaysQueuedAndCanFailAfterResume() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.pause(file: 1, true)
            XCTAssertTrue(waitUntil { first.status == .Paused(progress: 0) && downloads.requested == [1, 2] && downloads.queued == [1, 2] })
            downloads.fail(0)
            XCTAssertFalse(waitUntil(timeout: 0.5) { first.status != .Paused(progress: 0) || downloads.queued != [1, 2] })

            downloads.finish(1)
            XCTAssertTrue(waitUntil { second.status == .Local && downloads.queued == [1] })
            XCTAssertEqual(first.status, .Paused(progress: 0))
            downloads.pause(file: 1, false)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.fail(2)
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && downloads.queued.isEmpty })
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 3 })
        }
    }

    func testFileQueuedFromTwoMessagesIsTriedOncePerMessage() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 1, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2] })
            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 1] && downloads.queued == [2] })
            downloads.fail(1)
            XCTAssertTrue(waitUntil { downloads.queued.isEmpty })
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && second.status == .Remote(progress: 0) })
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 2 })
        }
    }

    func testCancellingAFileQueuedFromTwoMessagesStopsBothAndFreesTheQueue() throws {
        let cancels: [(Downloads) -> Void] = [
            { $0.cancel(file: 1, message: 1) },
            { $0.cancel(file: 1, message: 2) },
            { $0.cancel(file: 1) }
        ]
        for cancel in cancels {
            try withDownloads { downloads in
                let first = downloads.start(file: 1, message: 1)
                let second = downloads.start(file: 1, message: 2)
                let next = downloads.start(file: 2, message: 3)
                XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2, 3] })
                cancel(downloads)
                XCTAssertTrue(waitUntil { downloads.requested == [1, 2] && downloads.queued == [3] })
                XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && second.status == .Remote(progress: 0) })
                downloads.finish(1)
                XCTAssertTrue(waitUntil { next.status == .Local && downloads.queued.isEmpty })

                let again = downloads.start(file: 1, message: 2)
                XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
                downloads.finish(2)
                XCTAssertTrue(waitUntil { again.status == .Local && downloads.queued.isEmpty })
            }
        }
    }

    func testPausingAFileQueuedFromTwoMessagesPausesBothUntilResume() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 1, message: 2)
            let next = downloads.start(file: 2, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2, 3] })
            downloads.pause(file: 1, true)
            XCTAssertTrue(waitUntil { first.status == .Paused(progress: 0) && second.status == .Paused(progress: 0) })
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.finish(1)
            XCTAssertTrue(waitUntil { next.status == .Local && downloads.queued == [1, 2] })

            downloads.pause(file: 1, false)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { first.status == .Local && second.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testAFileRemovedFromTheCacheCanBeDownloadedAgainFromTheSameRows() throws {
        try withDownloads { downloads in
            let rows = [downloads.start(file: 1, message: 1), downloads.start(file: 1, message: 2)], other = downloads.start(file: 2, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.finish(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.finish(1)
            XCTAssertTrue(waitUntil { (rows + [other]).allSatisfy { $0.status == .Local } && downloads.queued.isEmpty })

            downloads.remove(file: 1)
            XCTAssertTrue(waitUntil { rows.allSatisfy { $0.status == .Remote(progress: 0) } })
            XCTAssertEqual(other.status, .Local)
            XCTAssertEqual(downloads.requested, [1, 2])

            let again = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { (rows + [again]).allSatisfy { $0.status == .Local } })
        }
    }

    private static var openPostboxes: [Postbox] = []

    private func withDownloads(_ body: (Downloads) throws -> Void) throws {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        var storage: Postbox?
        let opening = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true) |> deliverOnMainQueue).start(next: {
            if case let .postbox(postbox) = $0 { storage = postbox }
        })
        defer { opening.dispose() }
        XCTAssertTrue(waitUntil(timeout: 15) { storage != nil })
        let postbox = try XCTUnwrap(storage)
        Self.openPostboxes.append(postbox)
        var indexed = false
        let indexes = (combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize()) |> take(1) |> deliverOnMainQueue).start(completed: { indexed = true })
        defer { indexes.dispose() }
        XCTAssertTrue(waitUntil(timeout: 15) { indexed })
        try body(Downloads(postbox: postbox))
    }
}

private func waitUntil(timeout: Double = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return condition()
}

private func makeTestFile(id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 1024, attributes: [], alternativeRepresentations: [])
}

private final class Downloads {
    final class Row {
        var status: MediaResourceStatus?
        let fetch: Disposable
        let observation = MetaDisposable()

        init(fetch: Disposable) { self.fetch = fetch }

        deinit {
            fetch.dispose()
            observation.dispose()
        }
    }

    private typealias Request = (file: Int64, subscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>)

    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let requests = Atomic<[Request]>(value: [])
    private let manager: FetchManagerImpl, mediaBox: MediaBox
    private let summary = MetaDisposable()
    private(set) var queued: [Int32] = []

    var requested: [Int64] { requests.with { $0.map(\.file) } }

    init(postbox: Postbox) {
        (manager, mediaBox) = (FetchManagerImpl(postbox: postbox, storeManager: nil), postbox.mediaBox)
        postbox.mediaBox.fetchResource = { [requests] resource, _, _ in
            Signal { subscriber in
                _ = requests.modify { $0 + [((resource as! LocalFileMediaResource).fileId, subscriber)] }
                return EmptyDisposable
            }
        }
        summary.set(manager.entriesSummary.start(next: { [weak self] entries in
            self?.queued = entries.compactMap { if case let .messageId(id) = $0.id.locationKey { return id.id }; return nil }
        }))
    }

    deinit { summary.dispose() }

    private func id(_ message: Int32) -> MessageId { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: message) }

    func start(file: Int64, message: Int32, userInitiated: Bool = true, ranges: IndexSet = IndexSet(integersIn: 0 ..< Int(Int32.max))) -> Row {
        let media = makeTestFile(id: file)
        let user = TelegramUser(id: peerId, accessHash: nil, firstName: "Test", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let reference = AnyMediaReference.message(message: MessageReference(peer: user, author: nil, id: id(message), timestamp: 1, incoming: true, secret: false, threadId: nil), media: media)
        let row = Row(fetch: manager.interactivelyFetched(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), mediaReference: reference, resourceReference: reference.resourceReference(media.resource), ranges: ranges, statsCategory: .file, elevatedPriority: false, userInitiated: userInitiated).start())
        row.observation.set(manager.fetchStatus(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), resource: media.resource).start(next: { [weak row] in row?.status = $0 }))
        return row
    }

    func cancel(file: Int64, message: Int32) {
        manager.cancelInteractiveFetches(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), resource: makeTestFile(id: file).resource)
    }

    func cancel(file: Int64) {
        manager.cancelInteractiveFetches(resourceId: makeTestFile(id: file).resource.id.stringRepresentation)
    }

    func remove(file: Int64) { _ = mediaBox.removeCachedResources([makeTestFile(id: file).resource.id], force: true, notify: true).start() }

    func pause(file: Int64, _ isPaused: Bool) {
        manager.toggleInteractiveFetchPaused(resourceId: makeTestFile(id: file).resource.id.stringRepresentation, isPaused: isPaused)
    }

    private func subscriber(_ index: Int) -> Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>? {
        requests.with { $0.indices.contains(index) ? $0[index].subscriber : nil }
    }

    func fail(_ index: Int) { subscriber(index)?.putError(.generic) }

    func finish(_ index: Int) {
        let subscriber = subscriber(index)
        subscriber?.putNext(.dataPart(resourceOffset: 0, data: Data(repeating: 1, count: 1024), range: 0 ..< 1024, complete: true))
        subscriber?.putCompletion()
    }
}
