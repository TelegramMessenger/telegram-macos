import AccountTestSupport; import Foundation; import InputDataUI; import LoomCore; import LoomTelegram; import LoomTelegramAPI; import Postbox; import SwiftSignalKit; import TelegramCore; import TelegramEngineBackend; import TelegramMedia; import TelegramMediaResources; import UITestSupport
import XCTest; import LoomUI
@testable import ChatListUI

private final class DownloadsContext: TestAccountContext, FetchManagerContextProviding {
    let chats = try! PrivateChats()
    private(set) lazy var fetchManager: FetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: nil)
    override var account: Account { chats.engine.account }
    override var engine: TelegramEngine { chats.engine }
}

final class ChatListMediaPreviewNameTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func makePhoto(id: Int64, resource: Int64? = nil) -> TelegramMediaImage {
        let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 400, height: 300), resource: LocalFileMediaResource(fileId: resource ?? id), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: 1, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func makeVideo(id: Int64, round: Bool = false, metadata: TelegramMediaVideoDisplayMetadata? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 2, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 5, size: PixelDimensions(width: round ? 360 : 640, height: 360), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: metadata)], alternativeRepresentations: [])
    }

    private func makeMessage(id: Int32, stableVersion: UInt32 = 7, media: [Media], attributes: [MessageAttribute] = []) -> Message {
        Message(stableId: UInt32(id), stableVersion: stableVersion, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testEncodeParseFilterAndMatchPreviewMediaNames() throws {
        let context = SearchCaptionTestContext(peerId: peerId)
        let file = makeVideo(id: 8, round: true, metadata: .init(events: [
            .init(pts: 0, isInstant: true, data: .trackMap(primary: .init(x: 300, y: 300, w: 3000, h: 3000), secondary: nil)),
            .init(pts: 0, isInstant: true, data: .shape(.heart)), .init(pts: 1500, isInstant: false, data: .shape(.hexagon))
        ]))
        XCTAssertEqual(file.videoMessageLayout?.shape, .heart)
        XCTAssertEqual(chatListPreviewMedia([makeMessage(id: 300, media: [file])], context: context, size: ChatListLoomRows.previewMediaSize).first?.media.id, file.id)
        let photo = makePhoto(id: 99), visible = makeMessage(id: 10, stableVersion: 3, media: [photo])
        XCTAssertEqual(ChatListLoomRows.previewMediaName(row: "chat:42", index: 0, message: visible, media: photo, context: context), "chatlist-preview:chat:42#0#\(peerId.toInt64()).0.10.3.1.99.visible")
        let spoilered = makeMessage(id: 11, stableVersion: 4, media: [photo], attributes: [MediaSpoilerMessageAttribute()])
        XCTAssertEqual(ChatListLoomRows.previewMediaName(row: "chat:42", index: 2, message: spoilered, media: photo, context: context), "chatlist-preview:chat:42#2#\(peerId.toInt64()).0.11.4.1.99.concealed")
        let map = TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil)
        XCTAssertEqual(ChatListLoomRows.previewMediaName(row: "r", index: 1, message: visible, media: map, context: context), "chatlist-preview:r#1#\(peerId.toInt64()).0.10.3..visible")

        let p1 = makePhoto(id: 1), v1 = makeVideo(id: 2), round = makeVideo(id: 3, round: true), p2 = makePhoto(id: 4)
        let paid = makeMessage(id: 200, media: [TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: p1), .full(media: v1)])]), normal = makeMessage(id: 300, media: [round, p2])
        let all = chatListPreviewMedia([spoilered, paid, normal], context: context, size: ChatListLoomRows.previewMediaSize, limit: ChatListLoomRows.previewMediaLimit)
        XCTAssertTrue(all.map(\.message.id.id) == [200, 201, 300] && all.map(\.media.id) == [p1.id, v1.id, p2.id])
        XCTAssertEqual(chatListPreviewMedia([paid, normal], context: context, size: ChatListLoomRows.previewMediaSize, limit: 2).count, 2)

        XCTAssertEqual(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:chat:42#0#tail"), .init(row: "chat:42", index: 0))
        XCTAssertEqual(ChatListLoomRows.parsePreviewMediaName("chatlist-preview:topic:9#2#a#b"), .init(row: "topic:9", index: 2))
        for invalid in ["other:chat:42#0#tail", "chatlist-preview:chat:42#-1#tail", "chatlist-preview:chat:42#3#tail", "chatlist-preview:chat:42#abc#tail", "chatlist-preview:chat:42#0", "chatlist-preview:#0#tail"] {
            XCTAssertNil(ChatListLoomRows.parsePreviewMediaName(invalid))
        }

        let rule = RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "copyright", text: "Not available in your country.")])
        let blocked = makeMessage(id: 12, media: [photo], attributes: [rule])
        XCTAssertEqual(chatListPreviewMedia([blocked, visible], context: context, size: ChatListLoomRows.previewMediaSize).map(\.message.id.id), [10])
        let adult = makeMessage(id: 13, stableVersion: 3, media: [photo], attributes: [RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "sensitive", text: "18+")])])
        let paidAdult = makeMessage(id: 14, media: [TelegramMediaPaidContent(amount: 10, extendedMedia: [.full(media: photo)])], attributes: adult.attributes)
        func shown() -> [Int32] { chatListPreviewMedia([adult, visible], context: context, size: ChatListLoomRows.previewMediaSize).map(\.message.id.id) }
        func hidden() -> Bool { ChatListLoomRows.previewMediaName(row: "r", index: 0, message: paidAdult, media: photo, context: context).hasSuffix("concealed") }
        XCTAssertTrue(shown() == [10] && hidden())
        context.contentConfig.sensitiveContentEnabled = true
        XCTAssertTrue(shown() == [13, 10] && !hidden())
        context.contentSettings = .init(ignoreContentRestrictionReasons: ["copyright"], addContentRestrictionReasons: [])
        XCTAssertEqual(chatListPreviewMedia([blocked, visible], context: context, size: ChatListLoomRows.previewMediaSize).map(\.message.id.id), [12, 10])

        let msg1 = makeMessage(id: 1, stableVersion: 5, media: [makePhoto(id: 11)]), m2 = makePhoto(id: 22), msg2 = makeMessage(id: 2, stableVersion: 6, media: [m2])
        let validName = ChatListLoomRows.previewMediaName(row: "row-a", index: 1, message: msg2, media: m2, context: context)
        let match = try XCTUnwrap(ChatListLoomRows.matchingPreviewMedia(for: validName, context: context) { XCTAssertEqual($0, "row-a"); return [msg1, msg2] })
        XCTAssertEqual(match.message.id, msg2.id); XCTAssertEqual(match.media.id, m2.id)
        let stale = makeMessage(id: 2, stableVersion: 99, media: [m2])
        for rows: [Message]? in [nil, [msg1], [msg1, stale]] { XCTAssertNil(ChatListLoomRows.matchingPreviewMedia(for: validName, context: context) { _ in rows }) }
    }

    func testChangingMessageVersionKeepsOnlyMatchingPreviewLoads() throws {
        let context = DownloadsContext(), photo = makePhoto(id: 9919)
        defer { context.chats.close() }
        let images = ChatListLoomRows.RowImages(account: context.account, fallback: nil)
        var starts = 0, current: Media? = photo, visible = true
        let id = makeMessage(id: 10, media: [photo]).id
        images.previewItem = { _ in
            current.map { media in (id, .init(media: media, dimensions: nil, usesSharedCache: visible, signal: { _ in starts += 1; return .never() })) }
        }
        @discardableResult func bind(_ version: UInt32, _ scale: CGFloat = 2) -> LoomImageRequest? {
            let message = makeMessage(id: 10, stableVersion: version, media: [photo])
            let name = ChatListLoomRows.previewMediaName(row: "row", index: 0, message: message, media: photo, context: context)
            return images.loadOwn(name, size: ChatListLoomRows.previewMediaSize, scale: scale, options: .init()) { _, _ in }
        }
        let first = bind(1); bind(2); first?.cancel()
        bind(2); XCTAssertEqual(starts, 1)
        bind(3, 1); XCTAssertEqual(starts, 2)
        current = makePhoto(id: 9919, resource: 9920); bind(4, 1); XCTAssertEqual(starts, 3)
        visible = false; bind(5, 1); XCTAssertEqual(starts, 4)
        visible = true; bind(6, 1); XCTAssertEqual(starts, 5)
        current = nil; bind(7, 1); XCTAssertEqual(starts, 5)
    }

    func testDeletingADownloadRemovesTheFileOfItsRow() throws {
        func film(_ id: Int64, _ qualities: [TelegramMediaFile] = []) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: 2, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: 4), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4, attributes: [], alternativeRepresentations: qualities)
        }
        let context = DownloadsContext(), quality = film(21), films = [film(20, [quality]), quality], id = MessageId(peerId: context.chats.open.id.peerId, namespace: Namespaces.Message.Cloud, id: 2)
        defer { context.chats.close() }
        let postbox = context.account.postbox
        _ = try context.chats.value(postbox.transaction { $0.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 2, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "", attributes: [], media: [films[0]])], location: .UpperHistoryBlock) })
        for film in films {
            postbox.mediaBox.storeResourceData(film.resource.id, data: Data(count: 4), synchronous: true)
            _ = addRecentDownloadItem(postbox: postbox, item: RecentDownloadItem(messageId: id, resourceId: film.resource.id.stringRepresentation, timestamp: 1, isSeen: false)).start()
        }
        func wait(for done: () -> Bool) {
            let end = Date() + 5
            while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.01) }
        }
        let page = try XCTUnwrap(DownloadResources(LoomScreenArguments(account: context, native: ["search": Signal<String, NoError>.single("")])))
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        let call = LoomCall(trust: .app) { _, _ in }
        var rows: [Value] = []
        let stop = page.observe(try XCTUnwrap(LoomReadRequest(.downloadItems, [])), call, backend) {
            guard case let .record(fields) = $0.value, let recent = fields["recent"]?.asList else { return }
            rows = recent.compactMap { if case let .record(row) = $0 { row["id"] } else { nil } }
        }
        defer { stop?() }
        wait { rows.count == 2 }
        XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.deleteDownload, [try XCTUnwrap(rows.first)])), call, backend))
        func kept() -> [Bool] { films.map { postbox.mediaBox.completedResourcePath($0.resource) != nil } }
        wait { !kept()[1] }
        XCTAssertEqual(kept(), [true, false])
    }

    func testReadTakesTheMentionOfAChatAndOfATopic() throws {
        let context = DownloadsContext(), message = context.chats.open, friend = message.peers[message.id.peerId]!
        defer { context.chats.close() }
        let forum = try XCTUnwrap(ChatListLoomBench.sampleItems([friend], base: 1, mix: "topics")[0].renderedPeer.peer)._asPeer()
        for (peer, thread) in [(friend, nil), (forum, 1)] as [(Peer, Int64?)] {
            let key = MessageCounterKey(peerId: peer.id, threadId: thread, kind: .mention)
            _ = try context.chats.value(context.account.postbox.transaction { $0.updatePeersInternal([peer]) { $1 }; $0.resetMessageCounter(key, holeUpperBound: 1, count: 1, confirmed: true, answerMessageIds: []) })
            if let thread { ChatListRowItem.markTopicAsRead(context: context, peerId: peer.id, threadId: thread) } else {
                ChatListRowItem(CGSize(width: 320, height: 70), context: context, stableId: .empty, mode: .chat, messages: [EngineMessage(message)], renderedPeer: .init(peer: .init(peer)), hasUnreadMentions: true).toggleUnread()
            }
            RunLoop.main.run(until: Date() + 0.5)
            XCTAssertTrue(try context.chats.value(context.account.postbox.transaction { $0.getMessageCounterStats(key)?.count == 0 && $0.getCombinedPeerReadState(peer.id)?.isUnread != true }), thread == nil ? "chat" : "topic")
        }
    }

    func testThePreviewOfAProtectedPrivateChatIsProtected() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let items = [chats.open, chats.locked].map { message in
            let item = ChatListLoomBench.sampleItems([message.peers[message.id.peerId]!], base: 1)[0]
            return item.withUpdatedCommunitySummary(messages: [EngineMessage(message)], readCounters: item.readCounters)
        }
        let list = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false)
        let shown = try chats.value(chats.engine.protectingPreviews(of: list)).items
        XCTAssertEqual(shown.map(\.readCounters), items.map(\.readCounters))
        XCTAssertEqual(shown.map { $0.messages[0]._asMessage().isCopyProtected() }, [false, true])
    }
}
