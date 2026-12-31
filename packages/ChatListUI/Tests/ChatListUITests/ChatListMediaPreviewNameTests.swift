import AccountTestSupport; import Foundation; import InputDataUI; import LoomCore; import LoomTelegram; import LoomTelegramAPI; import SwiftSignalKit; @_spi(Testing) import TelegramCore; import TelegramEngineBackend; import TelegramMedia; import TelegramMediaResources; import UITestSupport
import ChatModeTypes; import LoomUI; import TelegramContext; import TelegramUtils; import XCTest
import InAppSettings
@testable import ChatListUI

final class DownloadsContext: TestAccountContext, FetchManagerContextProviding, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    let chats = try! PrivateChats()
    private(set) lazy var fetchManager: FetchManager = FetchManagerImpl(engine: engine, storeManager: nil)
    init() { super.init(window: TestWindow.make(CGSize(width: 520, height: 640))) }
    deinit { chats.close() }
    override var account: Account { chats.engine.account }
    override var engine: TelegramEngine { chats.engine }
    override var accountManager: AccountManager<TelegramAccountManagerTypes> { chats.manager }
    override var bindings: AccountContextBindings { AccountContextBindings(rootNavigation: { [self] in LoomNavigationHost(LoomScreenHost(frame: .zero), window) }) }
}

final class ChatListMediaPreviewNameTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func makePhoto(id: Int64, resource: Int64? = nil) -> TelegramMediaImage {
        let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 400, height: 300), resource: LocalFileMediaResource(fileId: resource ?? id), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: EngineMedia.Id(namespace: 1, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func makeVideo(id: Int64, round: Bool = false, metadata: TelegramMediaVideoDisplayMetadata? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: 2, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 5, size: PixelDimensions(width: round ? 360 : 640, height: 360), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: metadata)], alternativeRepresentations: [])
    }

    private func makeMessage(id: Int32, stableVersion: UInt32 = 7, media: [EngineRawMedia], attributes: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        EngineRawMessage(stableId: UInt32(id), stableVersion: stableVersion, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes, media: media, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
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
        for rows: [EngineRawMessage]? in [nil, [msg1], [msg1, stale]] { XCTAssertNil(ChatListLoomRows.matchingPreviewMedia(for: validName, context: context) { _ in rows }) }
    }

    func testChangingMessageVersionKeepsOnlyMatchingPreviewLoads() throws {
        let context = DownloadsContext(), photo = makePhoto(id: 9919)
        defer { context.chats.close() }
        let images = ChatListLoomRows.RowImages(account: context.account, fallback: nil)
        var starts = 0, current: EngineRawMedia? = photo, visible = true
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

    private func film(_ id: Int64, _ qualities: [TelegramMediaFile] = []) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: 2, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: 4), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4, attributes: [], alternativeRepresentations: qualities)
    }
    private func storeDownload(_ engine: TelegramEngine, _ id: EngineMessage.Id, _ file: TelegramMediaFile) {
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.resource.id.stringRepresentation), data: Data(count: 4), synchronous: true)
        _ = engine.resources.addRecentDownloadItem(RecentDownloadItem(messageId: id, resourceId: file.resource.id.stringRepresentation, timestamp: id.id, isSeen: false)).start()
    }
    private func wait(for done: () -> Bool) { for _ in 0..<500 { if done() { return } else { RunLoop.main.run(until: Date() + 0.01) } } }
    private func downloads(_ context: DownloadsContext, screen: LoomScreenController? = nil, _ update: @escaping ([Value]) -> Void) throws -> (DownloadResources, LoomCall, LoomAppDataAccountBackend, (() -> Void)?) {
        let page = try XCTUnwrap(DownloadResources(LoomScreenArguments(account: context, native: ["search": Signal<String, NoError>.single("")]))), call = LoomCall(trust: .app) { _, _ in }, backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        screen.map(page.attach)
        return (page, call, backend, page.observe(try XCTUnwrap(LoomReadRequest(.downloadItems, [])), call, backend) { if case let .record(f) = $0.value, let list = f["recent"]?.asList { update(list.compactMap { if case let .record(r) = $0 { r["id"] } else { nil } }) } })
    }

    func testDeletingADownloadRemovesTheFileOfItsRow() throws {
        let context = DownloadsContext(), quality = film(21), films = [film(20, [quality]), quality], id = EngineMessage.Id(peerId: context.chats.open.id.peerId, namespace: Namespaces.Message.Cloud, id: 2)
        let postbox = context.account.postbox
        _ = try context.chats.value(postbox.transaction { $0.addMessages([EngineTestStoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 2, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "", attributes: [], media: [films[0]])], location: .UpperHistoryBlock) })
        for film in films { storeDownload(context.engine, id, film) }
        var rows: [Value] = []
        let (page, call, backend, stop) = try downloads(context) { rows = $0 }
        defer { stop?() }
        wait { rows.count == 2 }
        XCTAssertTrue(page.perform(try XCTUnwrap(LoomActionRequest(.deleteDownload, [try XCTUnwrap(rows.first)])), call, backend))
        func kept() -> [Bool] { films.map { context.engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id($0.resource.id.stringRepresentation)) != nil } }
        wait { !kept()[1] }
        XCTAssertEqual(kept(), [true, false])
    }

    func testReadTakesTheMentionOfAChatAndOfATopic() throws {
        let context = DownloadsContext(), message = context.chats.open, friend = message.peers[message.id.peerId]!
        let forum = try XCTUnwrap(ChatListLoomBench.sampleItems([friend], base: 1, mix: "topics")[0].renderedPeer.peer)._asPeer()
        for (peer, thread) in [(friend, nil), (forum, 1)] as [(EngineRawPeer, Int64?)] {
            let key = EngineMessageCounterKey(peerId: peer.id, threadId: thread, kind: .mention)
            _ = try context.chats.value(context.account.postbox.transaction { $0.updatePeersInternal([peer]) { $1 }; $0.resetMessageCounter(key, holeUpperBound: 1, count: 1, confirmed: true, answerMessageIds: []) })
            if let thread { ChatListRowItem.markTopicAsRead(context: context, peerId: peer.id, threadId: thread) } else {
                ChatListRowItem(CGSize(width: 320, height: 70), context: context, stableId: .empty, mode: .chat, messages: [EngineMessage(message)], renderedPeer: .init(peer: .init(peer)), hasUnreadMentions: true).toggleUnread()
            }
            RunLoop.main.run(until: Date() + 0.5)
            XCTAssertTrue(try context.chats.value(context.account.postbox.transaction { $0.getMessageCounterStats(key)?.count == 0 && $0.getCombinedPeerReadState(peer.id)?.isUnread != true }), thread == nil ? "chat" : "topic")
        }
    }

    func testThePersonInTheDirectMessagesOfAChannelIsReadOrMarkedAlone() throws {
        let context = DownloadsContext(), people = [context.chats.open, context.chats.locked].compactMap { $0.peers[$0.id.peerId] }, direct = ChatListLoomBench.sampleMonoforum(people[0], index: 0).0
        _ = try context.chats.value(context.account.postbox.transaction { tx in
            tx.updatePeersInternal([direct]) { $1 }
            for (number, person) in people.enumerated() {
                _ = tx.addMessages([EngineTestStoreMessage(id: EngineMessage.Id(peerId: direct.id, namespace: Namespaces.Message.Cloud, id: Int32(number + 2)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: person.id.toInt64(), timestamp: 2, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: person.id, text: "Question", attributes: [], media: [])], location: .UpperHistoryBlock)
                let data = EngineMessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: person.id, info: EngineMessageHistoryThread.Info(title: "", icon: nil, iconColor: 0), incomingUnreadCount: 5, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 3, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                tx.setMessageHistoryThreadInfo(peerId: direct.id, threadId: person.id.toInt64(), info: EngineStoredMessageHistoryThreadInfo(data: EngineCodableEntry(data)!, summary: .init(totalUnreadCount: 5, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            }
            tx.setPeerThreadCombinedState(peerId: direct.id, state: EngineTestStoredPeerThreadCombinedState(data: EngineCodableEntry(data: Data()), validIndexBoundary: .init(timestamp: 0, threadId: 0, messageId: 1)))
        })
        let sidebar = ForumSidebarRows(context: context, onSelect: { _, _ in }), list = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: direct.id), location: .Initial(50, nil), filter: nil, account: context.account)
        for (action, offered, state) in [("read", true, "0 false"), ("unread", false, "0 true"), ("read", true, "0 false")] {
            sidebar.update(items: try context.chats.value(list).list.items, selectedThreadId: nil, kind: .channelMessages, parentPeer: EngineRenderedPeer(peer: EnginePeer(direct)))
            let menu = try XCTUnwrap(context.chats.value(sidebar.menu(for: "t.\(people[0].id.toInt64())")))
            guard case let .record(fields) = menu.record else { return XCTFail(action) }
            XCTAssertEqual([fields["direct"], fields["unread"]], [.bool(true), .bool(offered)], action)
            menu.perform(.list([.string(action)]))
            RunLoop.main.run(until: Date() + 0.5)
            let shown = try context.chats.value(list).list.items.map { "\($0.renderedPeer.peerId.id._internalGetInt64Value()): \($0.readCounters?.count ?? -1) \($0.readCounters?.markedUnread == true)" }
            XCTAssertEqual(Set(shown), ["2: \(state)", "3: 5 false"], action)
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

    func testShowMessageFromDownloadsOpensTheRightChatOrTopic() throws {
        enum Nav: Equatable { case focus(EnginePeer.Id, ChatMode, Int64?, Int32?), open(EnginePeer.Id, ChatMode, Int64?, Int32?) }
        let context = DownloadsContext(), postbox = context.account.postbox, friend = context.chats.open.id.peerId, other = context.chats.locked.id.peerId, peer = try XCTUnwrap(context.chats.open.peers[friend]), topicItem = ChatListLoomBench.sampleItems([peer], base: 1, mix: "topics")[0]
        let forum = try XCTUnwrap(topicItem.renderedPeer.peer)._asPeer(), mono = ChatListLoomBench.sampleMonoforum(peer, index: 0).0, topicId: Int64 = 42, monoThread = friend.toInt64(), items: [(EnginePeer.Id, Int32, Int64?, TelegramMediaFile)] = [(friend, 10, nil, film(71)), (forum.id, 20, topicId, film(72)), (mono.id, 30, monoThread, film(73))], topic: (Int32) -> ChatMode = { .thread(mode: .topic(origin: EngineMessage.Id(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: $0))) }
        _ = try context.chats.value(postbox.transaction { tx in
            tx.updatePeersInternal([forum, mono]) { $1 }
            if let data = topicItem.threadData, let entry = EngineCodableEntry(data) { tx.setMessageHistoryThreadInfo(peerId: forum.id, threadId: topicId, info: EngineStoredMessageHistoryThreadInfo(data: entry, summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))) }
            _ = tx.addMessages(items.map { EngineTestStoreMessage(id: EngineMessage.Id(peerId: $0, namespace: Namespaces.Message.Cloud, id: $1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: $2, timestamp: $1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: $0, text: "", attributes: [], media: [$3]) }, location: .UpperHistoryBlock)
        })
        for (peerId, msgId, _, file) in items { storeDownload(context.engine, EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: msgId), file) }
        var rows: [String] = [], openView: (peerId: EnginePeer.Id, mode: ChatMode, threadId: Int64?) = (other, .history, nil), result: Nav?
        let screen = try LoomScreenController(.bundled(id: "chatlist.downloads", bundle: .module), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }), (page, _, _, stop) = try downloads(context, screen: screen) { rows = $0.compactMap(\.asString) }
        defer { _ = (page, stop?()) }
        wait { rows.count == 3 }
        AppActions.register(.chatFocusMessage) { _, i in (openView.peerId == i.0 && (!i.2 || openView.mode == .history) ? Nav.focus(i.0, openView.mode, openView.threadId, i.1.messageId.id) : nil).map { result = $0 } != nil }
        AppActions.register(.chatFocusOrInvokeTopic) { _, i in (openView.peerId == i.0 && openView.threadId == i.1 && (!i.2 || openView.mode == .history || openView.mode.threadMode != nil) ? Nav.focus(i.0, openView.mode, i.1, i.3?.id) : nil).map { result = $0 } != nil }
        AppActions.register(.chatOpen) { _, c in result = .open(c.location.peerId, c.mode, c.location.threadId, c.focus?.messageId.id) }
        for (label, from, suffix, expected) in [
            ("pinned->chat", (friend, .pinned, nil), "_71", .open(friend, .history, nil, 10)),
            ("same-history->chat", (friend, .history, nil), "_71", .focus(friend, .history, nil, 10)),
            ("other->chat", (other, .history, nil), "_71", .open(friend, .history, nil, 10)),
            ("topicA->topicB", (forum.id, topic(1), 1), "_72", .open(forum.id, topic(42), topicId, 20)),
            ("pinned->topicB", (forum.id, .pinned, topicId), "_72", .open(forum.id, topic(42), topicId, 20)),
            ("other->topicB", (other, .history, nil), "_72", .open(forum.id, topic(42), topicId, 20)),
            ("topicB->topicB", (forum.id, topic(42), topicId), "_72", .focus(forum.id, topic(42), topicId, 20)),
            ("other->monoforum", (other, .history, nil), "_73", .open(mono.id, .history, monoThread, 30)),
        ] as [(String, (EnginePeer.Id, ChatMode, Int64?), String, Nav)] {
            (openView, result) = (from, nil)
            screen.onPublish?(.list([.string("goto"), .string(try XCTUnwrap(rows.first { $0.hasSuffix(suffix) }))]))
            wait { result != nil }
            XCTAssertEqual(result, expected, label)
        }
    }

    func testASearchResultWithNoSettingsOfItsOwnFollowsTheAccount() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let ids = [chats.open.id.peerId, chats.locked.id.peerId]
        for muted in [false, true] {
            var global = GlobalNotificationSettingsSet.defaultSettings
            global.privateChats.enabled = !muted
            _ = try chats.value(chats.engine.account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: EnginePreferencesEntry(GlobalNotificationSettings(toBeSynchronized: nil, remote: global)))
                transaction.updateCurrentPeerNotificationSettings([ids[1]: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.unmuted)])
                transaction.resetIncomingReadStates(Dictionary(uniqueKeysWithValues: ids.map {
                    ($0, [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 4, count: 4, markedUnread: false)])
                }))
            })
            let badges = try chats.value(chats.engine.searchUnreadBadges(ids.map { ($0, nil) }, requiresMembership: false))
            XCTAssertEqual(badges, [ids[0]: muted ? .muted(4) : .unmuted(4), ids[1]: .unmuted(4)], "muted by default: \(muted)")
            _ = try chats.value(PeerMuteRules.toggle(chats.engine, peerId: ids[0], threadId: nil, shownMuted: true))
            let after = try chats.value(chats.engine.account.postbox.transaction { ($0.getPeerNotificationSettings(id: ids[0]) as? TelegramPeerNotificationSettings)?.muteState })
            XCTAssertEqual(after, muted ? .unmuted : nil, "Unmute, muted by default: \(muted)")
        }
    }

    func testPinningAPinnedChatLeavesItPinnedAndTheLimitStillAnswers() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let id = chats.open.id.peerId, pin = ChatListRowItem.togglePinned(chats.engine, location: .group(.root), peerId: chats.open.id.peerId, shownPinned: false)
        for _ in 1 ... 2 { _ = try chats.value(pin) }
        XCTAssertEqual(try chats.value(chats.engine.peers.getPinnedItemIds(location: .group(.root))), [.peer(id)])
        let others = (10 ... 14).map { EngineChatList.PinnedItem.Id.peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0))) }
        _ = try chats.value(chats.engine.account.postbox.transaction { $0.setPinnedItemIds(groupId: .root, itemIds: others) })
        guard case .limitExceeded = try chats.value(pin) else { return XCTFail("the limit still answers") }
    }
}
