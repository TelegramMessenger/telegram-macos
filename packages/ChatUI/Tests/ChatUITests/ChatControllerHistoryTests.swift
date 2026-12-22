import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import HostedRows
import InputDataUI
import InputView
import LoomAppKit
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

private let cloud = Namespaces.Message.Cloud
private let anna = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), firstName: "Anna")
private let boris = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), firstName: "Boris")

private func channel(_ id: Int64, _ info: TelegramChannelInfo, flags: TelegramChannelFlags = [], rights: TelegramChatAdminRightsFlags? = nil, linked: Int64? = nil, username: String? = nil) -> TelegramChannel {
    func peerId(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)) }
    return makeChatTestChannel(id: peerId(id), accessHash: .personal(5), title: "Channel \(id)", username: username, info: info, flags: flags, adminRights: rights.map(TelegramChatAdminRights.init(rights:)), linkedMonoforumId: linked.map(peerId))
}

private func message(_ id: Int32, in peer: Peer, from author: Peer? = nil, thread: Int64? = nil, namespace: Int32 = cloud, flags: StoreMessageFlags = .Incoming, tags: MessageTags = [], text: String? = nil, attributes: [MessageAttribute] = []) -> StoreMessage {
    StoreMessage(id: MessageId(peerId: peer.id, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 1_790_000_000 + id * 60, flags: flags, tags: tags,
                 globalTags: [], localTags: [], forwardInfo: nil, authorId: (author ?? peer).id, text: text ?? "\(id)" + String(repeating: " words that wrap", count: id % 11 == 0 ? 20 : Int(id % 5)), attributes: attributes, media: [])
}

private final class KeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

private final class OpenChat {
    let context: LoomMediaTestContext
    let window = KeyWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
    private let navigation: LoomNavigationHost
    private var page: LoomScreenController?

    init(_ base: MediaModeTestContext) {
        context = LoomMediaTestContext(account: base.account, accountManager: base.accountManager)
        let root = LoomScreenHost()
        navigation = LoomNavigationHost(root, window)
        navigation.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 600, height: 800))
        window.isReleasedWhenClosed = false
        context.playbackWindow = window
        context.navigation = navigation
        window.contentView?.addSubview(navigation.view)
        navigation.viewDidAppear(false)
        root.readyOnce()
    }

    @discardableResult func write<T>(_ body: @escaping (Transaction) -> T) -> T {
        var result: T?
        let disposable = (context.account.postbox.transaction(body) |> deliverOnMainQueue).start(next: { result = $0 })
        reach(within: 60) { result != nil }
        disposable.dispose()
        return result!
    }

    func add(_ messages: [StoreMessage], _ location: AddMessagesLocation = .InOrder) { write { _ = $0.addMessages(messages, location: location) } }

    func delete(_ peer: Peer, _ ids: [Int32], namespace: Int32 = cloud) {
        write { $0.deleteMessages(ids.map { MessageId(peerId: peer.id, namespace: namespace, id: $0) }, forEachMedia: nil) }
    }

    func update(_ peers: [Peer]) { write { $0.updatePeersInternal(peers, update: { $1 }) } }

    func seed(_ peers: [Peer], _ messages: [StoreMessage], unread: Int32 = 0, hole: ClosedRange<Int32>? = nil) {
        update(peers + [makeChatTestUser(id: context.peerId, firstName: "Me")])
        add(messages, .Random)
        write { transaction in
            for (peerId, messages) in Dictionary(grouping: messages.filter { $0.id.namespace == cloud }, by: { $0.id.peerId }) {
                let last = messages.map { message -> Int32 in if case let .Id(id) = message.id { return id.id }; return 0 }.max() ?? 0
                transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                for thread in Set(messages.map(\.threadId)).union([nil]) {
                    transaction.closeHistoryRange(peerId: peerId, threadId: thread, namespace: cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                }
                transaction.resetIncomingReadStates([peerId: [cloud: .idBased(maxIncomingReadId: last - unread, maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
                if let hole { transaction.addHole(peerId: peerId, threadId: nil, namespace: cloud, space: .everywhere, range: hole) }
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: cloud, anchor: .id(hole.map { $0.lowerBound - 1 } ?? last))
            }
        }
    }

    func open(_ peer: Peer, topic: Int64? = nil, mode: ChatMode = .history) {
        let location = topic.map { id in
            ChatLocation.thread(ChatReplyThreadMessage(peerId: peer.id, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil,
                                                       maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: .init(), initialAnchor: .automatic, isNotAvailable: false))
        } ?? .peer(peer.id)
        let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, native: ["location": location, "mode": mode]) as! LoomScreenController
        self.page = page
        navigation.push(page, false)
        XCTAssertTrue(reach { page.didSetReady && !self.history.isEmpty })
        settle()
    }

    func close() {
        navigation.back(animated: false, checkHandler: false)
        page = nil
    }

    var chat: ChatController<LoomMediaTestContext> { ChatController<LoomMediaTestContext>.binding(page)! }
    var history: ChatLoomHistoryModel { chat.chatHistory }
    var state: ChatPresentationInterfaceState { chat.chatInteraction.presentation }

    @discardableResult func reach(within seconds: TimeInterval = 10, _ done: () -> Bool) -> Bool {
        let limit = ProcessInfo.processInfo.systemUptime + seconds
        while !done() {
            guard ProcessInfo.processInfo.systemUptime < limit else { return false }
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001)) }
            window.displayIfNeeded()
        }
        return true
    }

    func settle() {
        var last = (ids, shown, history.documentOffset.y), since = ProcessInfo.processInfo.systemUptime
        reach {
            let now = (ids, shown, history.documentOffset.y)
            if now != last { (last, since) = (now, ProcessInfo.processInfo.systemUptime) }
            return ProcessInfo.processInfo.systemUptime - since > 0.25
        }
    }

    private func messages(_ rows: Range<Int>) -> [Int32] {
        rows.reversed().flatMap { ((history.item(at: $0) as? ChatHistoryMessageRow)?.messages ?? []).map(\.id.id) }
    }
    var ids: [Int32] { messages(0 ..< history.count) }
    var shown: [Int32] { Range(history.visibleRows()).map { messages($0.clamped(to: 0 ..< history.count)) } ?? [] }

    func top(_ id: Int32) -> CGFloat {
        (0 ..< history.count).first { messages($0 ..< $0 + 1).contains(id) }.map { history.viewportRect(ofRow: $0).minY } ?? -.infinity
    }

    func scroll(by delta: CGFloat) {
        history.setClipOrigin(NSPoint(x: 0, y: history.constrain(history.documentOffset.y + delta)), cancel: true)
        history.surfaceDidScroll()
    }

    func resize(width: CGFloat, height: CGFloat) {
        window.setContentSize(NSSize(width: width, height: height))
        navigation.view.setFrameSize(NSSize(width: width, height: height))
        reach(within: 0.6) { false }
    }

    func jump(to id: Int32, in peer: Peer) {
        chat.chatInteraction.focusMessageId(nil, ChatFocusTarget(messageId: MessageId(peerId: peer.id, namespace: cloud, id: id))!, .center(id: 0, innerId: nil, animated: true, focus: .init(focus: true), inset: 0))
    }
}

extension ChatHistoryMediaModeTests {
    private func makeChat() throws -> OpenChat {
        installPreviewHooks()
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        ChatInterfaceHooks.install(ChatInterfaceHooks(executeUrl: { _, _ in }, executeConfirmedUrl: { _, _ in }))
        ChatUIHooks.install(.placeholder)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let chat = OpenChat(try openAccount(at: root.path))
        addTeardownBlock {
            chat.close()
            chat.window.close()
            try FileManager.default.removeItem(at: root)
        }
        return chat
    }

    private func openAnna(_ count: Int32 = 400, unread: Int32 = 0) throws -> OpenChat {
        let chat = try makeChat()
        chat.seed([anna], (1 ... count).map { message($0, in: anna, flags: $0 % 3 == 0 ? [] : .Incoming) }, unread: unread)
        chat.open(anna)
        return chat
    }

    func testChatPagesToTheStartInPlaceAndReturnsToTheNewest() throws {
        let chat = try openAnna()
        XCTAssertEqual(chat.ids, Array(351 ... 400))
        XCTAssertEqual(chat.shown.last, 400)
        while let oldest = chat.ids.first, oldest > 1 {
            chat.scroll(by: 100_000)
            let anchor = try XCTUnwrap(chat.shown.last), top = chat.top(anchor)
            guard chat.reach({ chat.ids[0] < oldest }) else { return XCTFail("nothing older than \(oldest)") }
            chat.settle()
            XCTAssertEqual(chat.top(anchor), top, accuracy: 0.5)
            XCTAssertEqual(chat.ids, Array(chat.ids[0] ... chat.ids.last!))
        }
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { chat.shown.last == 400 })
    }

    func testChatJumpsAcrossUnloadedHistoryAndIgnoresADeletedTarget() throws {
        let chat = try openAnna(900)
        for target in [Int32(100), 500, 480, 899, 100] {
            chat.jump(to: target, in: anna)
            XCTAssertTrue(chat.reach { chat.shown.contains(target) }, "\(target)")
            chat.settle()
            XCTAssertTrue(chat.shown.contains(target), "\(target)")
            XCTAssertEqual(chat.ids, Array(chat.ids[0] ... chat.ids.last!))
        }
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { chat.shown.last == 900 })
        chat.delete(anna, [50])
        chat.settle()
        let ids = chat.ids
        chat.jump(to: 50, in: anna)
        chat.reach(within: 0.6) { false }
        XCTAssertEqual(chat.ids, ids)
        XCTAssertEqual(chat.shown.last, 900)
    }

    func testChatJumpsToTheSamePlaceAgain() throws {
        let chat = try openAnna(45)
        for _ in 0 ..< 3 {
            chat.jump(to: 5, in: anna)
            XCTAssertTrue(chat.reach(within: 2) { chat.shown.contains(5) })
            chat.settle()
            chat.scroll(by: -100_000)
            XCTAssertFalse(chat.shown.contains(5))
        }
        for _ in 0 ..< 3 {
            chat.scroll(by: 100_000)
            XCTAssertFalse(chat.shown.contains(45))
            chat.chat.scrollup()
            XCTAssertTrue(chat.reach(within: 2) { chat.shown.last == 45 })
            chat.settle()
        }
    }

    func testChatCentersEveryJumpAboveTheComposer() throws {
        let chat = try openAnna()
        let tops = [380, 200 as Int32].map { id in
            chat.jump(to: id, in: anna)
            chat.settle()
            return chat.top(id)
        }
        XCTAssertEqual(tops[0], tops[1], accuracy: 0.5)
    }

    func testChatKeepsTheOldestRowsInPlaceWhenMessagesArrive() throws {
        let chat = try openAnna(50)
        chat.scroll(by: 100_000)
        chat.settle()
        let shown = chat.shown, top = chat.top(1)
        for id in 51 ... 53 as ClosedRange<Int32> {
            chat.add([message(id, in: anna)])
            chat.settle()
        }
        XCTAssertEqual(chat.shown, shown)
        XCTAssertEqual(chat.top(1), top, accuracy: 0.5)
    }

    func testChatJumpsRightAfterReturningToTheNewest() throws {
        let chat = try openAnna(120)
        for _ in 0 ..< 3 {
            chat.scroll(by: 100_000)
            chat.settle()
        }
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { !chat.history.isAnimateScrolling && chat.shown.last == 120 })
        chat.jump(to: 21, in: anna)
        chat.settle()
        XCTAssertTrue(chat.shown.contains(21), "\(chat.shown)")
    }

    func testChatFillsATallWindow() throws {
        let chat = try makeChat()
        chat.seed([anna], (1 ... 200).map { message($0, in: anna, text: "\($0)") })
        chat.open(anna)
        chat.resize(width: 700, height: 2400)
        XCTAssertLessThan(NSMaxRange(chat.history.visibleRows()), chat.history.count)
        chat.close()
        chat.open(anna)
        XCTAssertLessThan(NSMaxRange(chat.history.visibleRows()), chat.history.count)
    }

    func testDayNightSwitchRedrawsEachRowOnce() throws {
        let chat = try openAnna(45), previous = theme
        defer { telegramUpdateTheme(previous, animated: false) }
        var drawn: [AnyHashable: [HostedRowItem]] = [:]
        func note() {
            for row in chat.history.list where drawn[row.stableId]?.last !== row { drawn[row.stableId, default: []].append(row) }
        }
        note()
        telegramUpdateTheme(generateTheme(palette: theme.colors.isDark ? dayClassicPalette : nightAccentPalette, cloudTheme: nil, bubbled: theme.bubbled, fontSize: 13, wallpaper: theme.wallpaper, liquidGlass: false), animated: false)
        chat.reach(within: 1) {
            note()
            return false
        }
        XCTAssertEqual(Set(drawn.values.map(\.count)), [2])
    }

    func testJumpToDateSearchesInsideATopic() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: .isForum, rights: .all)
        chat.seed([forum, boris], (1 ... 60).map { message($0, in: forum, from: boris, thread: 2) })
        chat.open(forum, topic: 2, mode: .thread(mode: .topic(origin: MessageId(peerId: forum.id, namespace: cloud, id: 2))))
        func isSearching() -> Bool { (Mirror(reflecting: chat.chat.tasks).descendant("disposables") as? [ChatTask: Disposable])?[.date] != nil }
        XCTAssertFalse(isSearching())
        chat.chat.chatInteraction.jumpToDate(Date(timeIntervalSince1970: 1_790_000_600))
        XCTAssertTrue(isSearching())
    }

    func testChatKeepsTheUnreadDividerWhileReading() throws {
        let chat = try openAnna(unread: 60)
        XCTAssertTrue(chat.shown.contains(341) && !chat.shown.contains(400), "\(chat.shown)")
        chat.write { $0.resetIncomingReadStates([anna.id: [cloud: .idBased(maxIncomingReadId: 400, maxOutgoingReadId: 400, maxKnownId: 400, count: 0, markedUnread: false)]]) }
        chat.add([message(401, in: anna)])
        chat.settle()
        XCTAssertTrue(chat.history.list.contains { $0 is ChatLoomUnreadRowItem })
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { chat.shown.last == 401 })
    }

    func testChatKeepsAScrolledPlaceThroughEditsDeletesAndArrivals() throws {
        let chat = try openAnna()
        chat.scroll(by: 900)
        chat.settle()
        let anchor = chat.shown[chat.shown.count / 2], top = chat.top(anchor), above = chat.shown[0] - 1
        let changes: [(OpenChat) -> Void] = [
            { chat in chat.write { $0.updateMessage(MessageId(peerId: anna.id, namespace: cloud, id: above), update: { _ in .update(message(above, in: anna, text: String(repeating: "Many more lines. ", count: 40))) }) } },
            { $0.delete(anna, [398, 399]) },
            { $0.add([message(401, in: anna), message(402, in: anna)]) }
        ]
        for change in changes {
            change(chat)
            chat.settle()
            XCTAssertEqual(chat.top(anchor), top, accuracy: 0.5)
        }
        XCTAssertEqual(Array(chat.ids.suffix(4)), [397, 400, 401, 402])
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { chat.shown.last == 402 })
        chat.settle()
        chat.add([message(403, in: anna)])
        XCTAssertTrue(chat.reach { chat.shown.last == 403 })
    }

    func testChatFillsAHoleAroundTheVisibleRow() throws {
        let chat = try makeChat()
        chat.seed([anna], (Array(1 ... 340) + Array(361 ... 400)).map { message($0, in: anna) }, hole: 341 ... 360)
        chat.open(anna)
        XCTAssertEqual(chat.ids, Array(361 ... 400))
        chat.scroll(by: 100_000)
        chat.settle()
        let anchor = try XCTUnwrap(chat.shown.last), top = chat.top(anchor)
        chat.write { transaction in
            _ = transaction.addMessages((341 ... 360).map { message($0, in: anna) }, location: .Random)
            transaction.closeHistoryRange(peerId: anna.id, threadId: nil, namespace: cloud, space: .everywhere, range: 341 ... 360)
        }
        XCTAssertTrue(chat.reach { chat.ids.contains(360) })
        chat.settle()
        XCTAssertTrue(chat.ids[0] < 361 && chat.ids == Array(chat.ids[0] ... chat.ids.last!), "\(chat.ids)")
        XCTAssertEqual(chat.top(anchor), top, accuracy: 0.5)
    }

    func testSearchLandsOnATopicMessageMissingFromTheStoredHistory() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: .isForum, rights: .all)
        func id(_ id: Int32) -> MessageId { MessageId(peerId: forum.id, namespace: cloud, id: id) }
        chat.seed([forum, boris], (1 ... 300).map { message($0, in: forum, from: boris, thread: 2) })
        let missing = try XCTUnwrap(chat.write { $0.getMessage(id(40)) }), deleted = try XCTUnwrap(chat.write { $0.getMessage(id(60)) })
        chat.delete(forum, [40])
        chat.open(forum, topic: 2, mode: .thread(mode: .topic(origin: id(2))))
        chat.chat.genericView.searchInteractions.jump(missing, nil)
        XCTAssertTrue(chat.reach(within: 5) { chat.shown.contains(40) }, "\(chat.shown)")
        chat.settle()
        XCTAssertTrue(chat.shown.contains(40))
        var isDeleted = false
        let deletion = chat.context.engine.messages.deleteMessagesInteractively(messageIds: [deleted.id], type: .forLocalPeer).start(completed: { isDeleted = true })
        XCTAssertTrue(chat.reach { isDeleted })
        deletion.dispose()
        chat.chat.genericView.searchInteractions.jump(deleted, nil)
        chat.reach(within: 0.6) { false }
        XCTAssertNil(chat.write { $0.getMessage(deleted.id) })
    }

    func testForumWithoutAPickedTopicWritesToGeneralUntilItCloses() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: [.isForum, .displayForumAsTabs])
        chat.seed([forum, boris], (1 ... 60).map { message($0, in: forum, from: boris, thread: Int64($0 % 2 + 1)) })
        func setGeneral(closed: Bool) {
            chat.write { transaction in
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: boris.id, info: .init(title: "General", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 60,
                                                    maxKnownMessageId: 60, maxOutgoingReadId: 60, isClosed: closed, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: 1, info: StoredMessageHistoryThreadInfo(data)!)
            }
        }
        setGeneral(closed: false)
        chat.open(forum)
        XCTAssertEqual(chat.state.state, .normal)
        setGeneral(closed: true)
        XCTAssertTrue(chat.reach(within: 2) { chat.state.state != .normal })
        setGeneral(closed: false)
        XCTAssertTrue(chat.reach(within: 2) { chat.state.state == .normal })
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "To General")) }
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        func outgoing() -> Message? { chat.history.list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.message }.first { $0.text == "To General" } }
        XCTAssertTrue(chat.reach { outgoing() != nil })
        XCTAssertEqual(outgoing()?.threadId, 1)
    }

    func testDirectMessageTopicsNeverMixOrReadEachOther() throws {
        let chat = try makeChat(), users = [anna, boris]
        let news = channel(40, .broadcast(.init(flags: [])), flags: .isCreator, rights: .all, linked: 41), direct = channel(41, .group(.init(flags: [])), flags: .isMonoforum, rights: .all, linked: 40)
        chat.seed(users + [news, direct], (1 ... 300).map { message($0, in: direct, from: users[Int($0 % 2)], thread: users[Int($0 % 2)].id.toInt64()) }, unread: 300)
        chat.open(direct)
        for step in 0 ..< 6 {
            let user = step % 2, last = chat.history.list.compactMap { ($0 as? ChatHistoryMessageRow)?.message?.index }.max()
            chat.chat.chatInteraction.updateChatLocationThread(users[user].id.toInt64())
            chat.chat.advanceReadMark(to: last)
            XCTAssertTrue(chat.reach { !chat.ids.isEmpty && chat.ids.allSatisfy { Int($0 % 2) == user } }, "\(chat.ids)")
            chat.settle()
            let oldest = chat.ids[0]
            chat.scroll(by: 100_000)
            XCTAssertTrue(oldest < 3 || chat.reach { chat.ids[0] < oldest })
            XCTAssertTrue(chat.ids.allSatisfy { Int($0 % 2) == user })
        }
        XCTAssertFalse(chat.context.reads.isEmpty)
        XCTAssertTrue(chat.context.reads.allSatisfy { read in read.location.threadId.map { $0 == users[Int(read.index.id.id % 2)].id.toInt64() } ?? true })
        chat.chat.chatInteraction.updateChatLocationThread(nil)
        XCTAssertTrue(chat.reach { Set(chat.ids.map { $0 % 2 }) == [0, 1] }, "\(chat.ids)")
    }

    func testForumTopicsLeaveWithTheirTabs() throws {
        let chat = try makeChat()
        func forum(_ flags: TelegramChannelFlags) -> TelegramChannel { channel(54, .group(.init(flags: [])), flags: flags.union(.isForum), rights: .all) }
        let tabbed = forum(.displayForumAsTabs)
        chat.seed([tabbed, boris], (1 ... 60).map { message($0, in: tabbed, from: boris, thread: Int64($0 % 2 + 1)) })
        chat.write { transaction in
            transaction.setPeerThreadCombinedState(peerId: tabbed.id, state: StoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: .init(timestamp: 0, threadId: 0, messageId: 1))))
            for topic in [Int64(1), 2] {
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: boris.id, info: .init(title: "Topic \(topic)", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 60,
                                                    maxKnownMessageId: 60, maxOutgoingReadId: 60, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: tabbed.id, threadId: topic, info: StoredMessageHistoryThreadInfo(data)!)
            }
        }
        chat.open(tabbed)
        XCTAssertTrue(chat.reach { chat.state.monoforumTopics.count == 2 })
        chat.update([forum([])])
        XCTAssertTrue(chat.reach(within: 2) { chat.state.monoforumTopics.isEmpty })
        chat.context.layout = .minimisize
        XCTAssertTrue(chat.reach(within: 2) { chat.state.monoforumTopics.count == 2 })
    }

    func testSendAsListFollowsTheRights() throws {
        let chat = try makeChat(), news = channel(64, .broadcast(.init(flags: [])))
        func group(_ rights: TelegramChatAdminRightsFlags) -> TelegramChannel { channel(63, .group(.init(flags: [])), flags: .isCreator, rights: rights, username: "builders") }
        func answer(_ ids: [PeerId]) {
            chat.write { transaction in
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: group([]).id.toInt64())
                let entry = CodableEntry(CachedSendAsPeers(peerIds: ids, premiumRequiredPeerIds: [], timestamp: 1))!
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSendAsPeers, key: key), entry: entry)
            }
        }
        chat.seed([group([]), news], (1 ... 30).map { message($0, in: group([])) })
        chat.write { $0.updatePeerCachedData(peerIds: [group([]).id], update: { _, _ in CachedChannelData() }) }
        answer([news.id])
        chat.open(group([]))
        XCTAssertTrue(chat.reach(within: 2) { chat.state.sendAsPeers?.map(\.peer.id) == [chat.context.peerId, news.id] })
        answer([group([]).id, news.id])
        chat.update([group(.canBeAnonymous)])
        XCTAssertTrue(chat.reach(within: 2) { chat.state.sendAsPeers?.map(\.peer.id) == [group([]).id, news.id] })
    }

    func testPinnedAndScheduledModesShowTheirOwnMessages() throws {
        let chat = try makeChat()
        chat.seed([anna], (1 ... 300).map { message($0, in: anna, tags: $0 % 15 == 0 ? .pinned : []) } + (1 ... 5).map { message($0, in: anna, namespace: Namespaces.Message.ScheduledCloud, flags: []) })
        chat.open(anna)
        XCTAssertTrue(chat.reach { chat.state.pinnedMessageId?.totalCount == 20 })
        for (mode, ids) in [(ChatMode.pinned, (1 ... 20).map { Int32($0) * 15 }), (.scheduled, Array(1 ... 5))] {
            chat.close()
            chat.open(anna, mode: mode)
            XCTAssertEqual(chat.ids, ids)
        }
    }

    func testSavedMessagesOpenBeforeUnknownTagImagesLoad() throws {
        let chat = try makeChat(), me = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
        let tag = ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: [MessageReaction(value: .custom(77), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
        chat.seed([me], (1 ... 30).map { message($0, in: me, flags: [], attributes: $0 == 7 ? [tag] : []) })
        chat.open(me)
        XCTAssertEqual(chat.ids, Array(1 ... 30))
        XCTAssertEqual(chat.state.savedMessageTags?.tags.map(\.reaction), [.custom(77)])
    }

    func testAccountSwitchFreesTheChatAndShowsOnlyTheNewAccount() throws {
        let first = try openAnna(), second = try makeChat()
        weak var closed = first.chat
        first.add([message(401, in: anna)])
        first.close()
        second.seed([anna], (1 ... 20).map { message($0, in: anna, text: "Second \($0)") })
        second.open(anna)
        XCTAssertEqual(second.ids, Array(1 ... 20))
        XCTAssertTrue(second.history.list.allSatisfy { ($0 as? ChatHistoryMessageRow)?.message?.text.hasPrefix("Second") ?? true })
        XCTAssertTrue(second.reach { closed == nil })
    }

    func testScheduledButtonFollowsTheRightToPost() throws {
        let chat = try makeChat(), reader = channel(61, .broadcast(.init(flags: [])))
        chat.seed([reader], (1 ... 30).map { message($0, in: reader) } + [message(1, in: reader, namespace: Namespaces.Message.ScheduledCloud, flags: [])])
        chat.open(reader)
        XCTAssertFalse(chat.state.hasScheduled)
        chat.update([channel(61, .broadcast(.init(flags: [])), rights: .canPostMessages)])
        XCTAssertTrue(chat.reach(within: 2) { chat.state.hasScheduled })
        chat.delete(reader, [1], namespace: Namespaces.Message.ScheduledCloud)
        XCTAssertTrue(chat.reach(within: 2) { !chat.state.hasScheduled })
    }

    func testSlowModeListsTheMessagesWaitingToBeSent() throws {
        let chat = try makeChat(), group = channel(62, .group(.init(flags: .slowModeEnabled)))
        chat.seed([group], (1 ... 30).map { message($0, in: group) } + [message(31, in: group, namespace: Namespaces.Message.Local, flags: .Unsent)])
        chat.write { $0.updatePeerCachedData(peerIds: [group.id], update: { _, _ in CachedChannelData().withUpdatedSlowModeTimeout(30).withUpdatedSlowModeValidUntilTimestamp(.max) }) }
        chat.open(group)
        XCTAssertEqual(chat.state.slowMode?.sendingIds.map(\.id), [31])
        chat.delete(group, [31], namespace: Namespaces.Message.Local)
        XCTAssertTrue(chat.reach(within: 2) { chat.state.slowMode?.sendingIds == [] && chat.state.slowMode?.timeout != nil })
    }

    func testInsertedAdsSurviveAResize() throws {
        let chat = try makeChat(), reader = channel(61, .broadcast(.init(flags: [])))
        let ads = (1 ... 3).map { id -> Message in
            let attribute = AdMessageAttribute(opaqueId: Data([UInt8(id)]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
            return makeChatTestMessage(stableId: 0, id: MessageId(peerId: reader.id, namespace: Namespaces.Message.Local, id: 0), timestamp: .max - 1, flags: .Incoming, author: reader, text: "Ad \(id)", attributes: [attribute], peers: SimpleDictionary([reader.id: reader as Peer]))
        }
        var hooks = ChatUIHooks.placeholder
        hooks.sponsoredHistory = { _, _ in (.single((Int32(12), ads)), LoomSponsoredActions(viewed: { _ in }, opened: { _, _ in }, removed: { _ in })) }
        ChatUIHooks.install(hooks)
        defer { ChatUIHooks.install(.placeholder) }
        chat.seed([reader], (1 ... 200).map { message($0, in: reader) })
        chat.open(reader)
        func inserted() -> [UInt8] { chat.history.list.compactMap { ($0 as? ChatHistoryMessageRow)?.message?.adAttribute?.opaqueId.first } }
        for _ in 0 ..< 12 where inserted().count < 2 {
            chat.scroll(by: 700)
            chat.settle()
        }
        let before = inserted()
        XCTAssertGreaterThan(before.count, 1)
        chat.resize(width: 640, height: 700)
        XCTAssertEqual(inserted(), before)
    }
}
