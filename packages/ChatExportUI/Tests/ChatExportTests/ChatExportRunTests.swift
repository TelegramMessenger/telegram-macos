import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatExport

final class ChatExportRunTests: XCTestCase {
    private let own = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), ada = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
    private var folder = URL(fileURLWithPath: "/")
    private var storage: Postbox?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        storage = try read(openPostbox(basePath: folder.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                                       isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { if case let .postbox(postbox) = $0 { return .single(postbox) } else { return .complete() } })
        let people = [user(own, "Alex", "Sample"), user(ada, "Ada", "Park")]
        _ = try read(postbox.transaction { $0.updatePeersInternal(people) { $1 } })
    }

    override func tearDown() {
        if let box = storage?.mediaBox { for storage in [box.storageBox, box.cacheStorageBox] { _ = try? read(storage.totalSize()) } }
        storage = nil
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    private var postbox: Postbox { storage! }
    private var saved: URL { folder.appendingPathComponent("saved") }
    private var staging: URL { folder.appendingPathComponent("staging") }

    private func user(_ id: PeerId, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                     backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        let ready = expectation(description: "value")
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0; ready.fulfill() })
        defer { request.dispose() }
        wait(for: [ready], timeout: 20)
        return try XCTUnwrap(value)
    }

    private func add(_ id: Int32, _ text: String, from author: PeerId? = nil, at time: Int32? = nil, flags: StoreMessageFlags = [], _ attributes: [MessageAttribute] = [], _ media: [Media] = []) throws {
        let message = StoreMessage(id: MessageId(peerId: ada, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: time ?? 1_000_000 + id * 60,
                                   flags: flags.union(author == own ? [] : .Incoming), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author ?? ada, text: text, attributes: attributes, media: media)
        _ = try read(postbox.transaction { transaction in
            _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: self.ada, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        })
    }

    private func context(keepsCancelled: Bool = false, history: ((PeerId, MessageHistoryAnchorIndex, Int) -> Signal<MessageHistoryView, NoError>)? = nil) -> ChatExportContext {
        let postbox = postbox
        return ChatExportContext(peerId: own, postbox: postbox, stagingRoot: staging, keepsCancelled: keepsCancelled,
                                 colors: { ExportThemeColors(background: "#fff", text: "#000", secondaryText: "#888", accent: "#00f", link: "#00f", surface: "#eee", border: "#ddd") },
                                 title: { ($0 as? TelegramUser).map { [$0.firstName, $0.lastName].compactMap { $0 }.joined(separator: " ") } ?? "" }, fileExtension: { $0 == "image/jpeg" ? "jpg" : nil }, serviceText: { _ in ("Service", []) },
                                 refresh: { _ in .single(true) }, find: { peer, time in postbox.transaction { $0.findClosestMessageIdByTimestamp(peerId: peer, timestamp: time) } }, history: history ?? { peer, anchor, count in
            let start: HistoryViewInputAnchor
            switch anchor {
            case .lowerBound: start = .lowerBound
            case .upperBound: start = .upperBound
            case let .message(index): start = .index(index)
            }
            return postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), anchor: start, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: count, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [],
                                                               tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: []) |> map { $0.0 }
        }, status: { _, file in postbox.mediaBox.resourceStatus(file.resource) }, saved: { _ in })
    }

    private func settings(_ media: ChatExportMediaTypes = .all, from: Int32? = nil, until: Int32? = nil, encrypted: Bool = false) -> ChatExportSettings {
        ChatExportSettings(mediaTypes: media, sizeLimit: .max, path: saved.path, fromTimestamp: from, untilTimestamp: until, encrypted: encrypted)
    }

    private func export(_ context: ChatExportContext, _ settings: ChatExportSettings, password: String? = nil) throws -> ExportUpdate {
        try read(exportChatToHtml(context: context, peerId: ada, peerTitle: "Ada Park", settings: settings, password: password) |> filter { update in
            switch update {
            case .completed, .failed: return true
            case .progress, .encrypting: return false
            }
        })
    }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: saved.path)) ?? []).sorted() }
    private func page(_ name: String = "ChatExport_Ada Park") throws -> String { try String(contentsOf: saved.appendingPathComponent(name).appendingPathComponent("messages.html"), encoding: .utf8) }

    func testAPageHoldsTheTextsTheirFormatAndTheFiles() throws {
        let photo = LocalFileMediaResource(fileId: 5), picture = Data(repeating: 3, count: 2_000)
        postbox.mediaBox.storeResourceData(photo.id, data: picture, synchronous: true)
        try add(1, "Morning <b> & co")
        try add(2, "read the docs", from: own, [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 9 ..< 13, type: .TextUrl(url: "https://example.com/a?b=1&c=2"))])])
        try add(3, "a view", [], [TelegramMediaImage(imageId: MediaId(namespace: 0, id: 5), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 30), resource: photo, progressiveSizes: [], immediateThumbnailData: nil)],
                                                     immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])])
        XCTAssertEqual(try export(context(), settings()), .completed(saved.appendingPathComponent("ChatExport_Ada Park", isDirectory: true).appendingPathComponent("messages.html"), encrypted: false))
        let page = try page()
        XCTAssertTrue(page.contains("Morning &lt;b&gt; &amp; co"))
        XCTAssertTrue(page.contains("href=\"https://example.com/a?b=1&amp;c=2\""))
        XCTAssertLessThan(try XCTUnwrap(page.range(of: "Morning")).lowerBound, try XCTUnwrap(page.range(of: "a view")).lowerBound)
        XCTAssertFalse(page.contains("{{"))
        let photos = try FileManager.default.subpathsOfDirectory(atPath: saved.path).filter { $0.contains("/photos/") }
        XCTAssertTrue(try photos.contains { try Data(contentsOf: saved.appendingPathComponent($0)) == picture }, "\(photos)")
    }

    func testAProtectedMessageIsLeftOut() throws {
        try add(1, "open")
        try add(2, "secret plan", flags: .CopyProtected)
        _ = try export(context(), settings())
        XCTAssertTrue(try page().contains("open"))
        XCTAssertFalse(try page().contains("secret plan"))
    }

    func testOnlyTheChosenDaysAreSavedAcrossPages() throws {
        for id in 1 ... 230 { try add(Int32(id), "note \(id).", at: 1_000_000 + Int32(id) * 100) }
        _ = try export(context(), settings(from: 1_000_000 + 50 * 100, until: 1_000_000 + 220 * 100))
        let page = try page()
        for (id, isSaved) in [(49, false), (50, true), (151, true), (219, true), (220, false)] { XCTAssertEqual(page.contains("note \(id)."), isSaved, "\(id)") }
    }

    func testASecondExportTakesAnotherNameAndACancelledOneRemovesOnlyItself() throws {
        try add(1, "hello")
        _ = try export(context(), settings())
        _ = try export(context(), settings())
        XCTAssertEqual(names, ["ChatExport_Ada Park", "ChatExport_Ada Park_2"])
        for (keeps, left) in [(false, ["ChatExport_Ada Park", "ChatExport_Ada Park_2"]), (true, ["ChatExport_Ada Park", "ChatExport_Ada Park_2", "ChatExport_Ada Park_3"])] {
            let started = expectation(description: "history asked"), done = expectation(description: "stopped"), page = ValuePromise<Bool>()
            started.assertForOverFulfill = false
            let whole = context(keepsCancelled: keeps), slow = context(keepsCancelled: keeps) { peer, anchor, count in
                started.fulfill()
                return page.get() |> take(1) |> mapToSignal { _ in whole.history(peer, anchor, count) }
            }
            let run = exportChatToHtml(context: slow, peerId: ada, peerTitle: "Ada Park", settings: settings()).start(completed: { done.fulfill() })
            wait(for: [started], timeout: 20)
            run.dispose()
            page.set(true)
            let settled = Date(timeIntervalSinceNow: 20)
            while names != left, Date() < settled { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            XCTAssertEqual(names, left)
            done.fulfill()
            wait(for: [done], timeout: 1)
        }
    }

    func testAnEncryptedExportHoldsNeitherTheTextNorThePassword() throws {
        try add(1, "the harbour at noon")
        guard case let .completed(url, _, true) = try export(context(), settings(encrypted: true), password: "correct horse battery") else { return XCTFail("not encrypted") }
        let root = url.path.hasPrefix(saved.path) ? saved : url, files = try FileManager.default.subpathsOfDirectory(atPath: root.path).map { root.appendingPathComponent($0) }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        XCTAssertGreaterThan(files.count, 1)
        for file in files {
            let data = try Data(contentsOf: file)
            for text in ["harbour", "Ada Park", "correct horse"] { XCTAssertNil(data.range(of: Data(text.utf8)), "\(text) in \(file.lastPathComponent)") }
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: staging.path))?.filter { !$0.hasPrefix(".") } ?? [], [])
    }

    func testTheReasonOfAFailureIsReported() throws {
        try add(1, "hello")
        XCTAssertEqual(try export(context(history: { _, _, _ in .complete() }), settings()), .failed(ExportFailure(.history)))
        XCTAssertEqual(try export(context(), settings(encrypted: true)), .failed(ExportFailure(.password)))
    }
}
