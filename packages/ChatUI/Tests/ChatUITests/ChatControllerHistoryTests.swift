import AppAnalytics
@testable import ChatHistoryModel
@testable import ChatInputPanel
import ChatModeTypes
import ColorPalette
import HostedRows
import InAppSettings
@testable import InputDataUI
import InputView
import LoomCompiler
import LoomCore
import LoomSignalBridge
import PlatformServices
import LoomTelegram
import LoomTelegramAPI
@_spi(LoomBench) import LoomUI
import NetworkPrimitives
import SwiftSignalKit
import TelegramApi
import TelegramContext
@_spi(Testing) @testable import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

private let cloud = Namespaces.Message.Cloud
private let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
private let forwarded = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 5)
private let boris = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), firstName: "Boris")

private let effect = AvailableMessageEffects.MessageEffect(id: 7, isPremium: false, emoticon: "", staticIcon: nil, effectSticker: .init(localTestFile(9, mime: "image/webp", attributes: [])), effectAnimation: nil)
private let offer = ChatInterfaceState.ChannelSuggestPost(amount: .init(amount: .init(value: 10, nanos: 0), currency: .stars), date: 1_900_000_000, mode: .new)

private func channel(_ id: Int64, _ info: TelegramChannelInfo, flags: TelegramChannelFlags = [], rights: TelegramChatAdminRightsFlags? = nil, linked: Int64? = nil, username: String? = nil, banned: TelegramChatBannedRightsFlags? = nil) -> TelegramChannel {
    func peerId(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)) }
    return makeChatTestChannel(id: peerId(id), accessHash: .personal(5), title: "Channel \(id)", username: username, info: info, flags: flags, adminRights: rights.map(TelegramChatAdminRights.init(rights:)), defaultBannedRights: banned.map { .init(flags: $0, untilDate: .max) }, linkedMonoforumId: linked.map(peerId))
}

private func message(_ id: Int32, in peer: EngineRawPeer, from author: EngineRawPeer? = nil, thread: Int64? = nil, namespace: Int32 = cloud, flags: EngineTestStoreMessageFlags = .Incoming, tags: EngineMessage.Tags = [], text: String? = nil, attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = []) -> EngineTestStoreMessage {
    EngineTestStoreMessage(id: EngineMessage.Id(peerId: peer.id, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 1_790_000_000 + id * 60, flags: flags, tags: tags,
                 globalTags: [], localTags: [], forwardInfo: nil, authorId: (author ?? peer).id, text: text ?? "\(id)" + String(repeating: " words that wrap", count: id % 11 == 0 ? 20 : Int(id % 5)), attributes: attributes, media: media)
}

private let cats: (ChatContextResultCollection, ChatContextResult) = {
    let result = ChatContextResult.externalReference(.init(queryId: 1, id: "cat", type: "article", title: "Cat", description: nil, url: nil, content: nil, thumbnail: nil,
                                                           message: .text(text: "a cat", entities: nil, richText: nil, disableUrlPreview: true, previewParameters: nil, replyMarkup: nil)))
    return (ChatContextResultCollection(botId: boris.id, peerId: anna.id, query: "cat", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list, switchPeer: nil, webView: nil, results: [result], cacheTimeout: 0), result)
}()

final class OpenChat {
    let context: LoomMediaTestContext
    let window = UITestBootstrap.keyWindow(size: CGSize(width: 600, height: 800))
    let navigation: LoomNavigationHost
    private var page: LoomScreenController?
    private var sections: LoomSections?

    init(_ base: MediaModeTestContext, isMain: Bool = false) {
        context = LoomMediaTestContext(account: base.account, accountManager: base.accountManager)
        let root = LoomScreenHost()
        navigation = LoomNavigationHost(root, window, isPrimary: isMain ? { _ in true } : nil)
        navigation.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 600, height: 800))
        context.playbackWindow = window
        context.navigation = navigation
        window.mount(navigation.view)
        navigation.viewDidAppear(false)
        root.readyOnce()
    }

    @discardableResult func write<T>(_ body: @escaping (EngineTestTransaction) -> T) -> T {
        var result: T?, done = false
        let disposable = (context.engine.messages.debugApplySampleUpdates { result = body($0) } |> deliverOnMainQueue).start(completed: { done = true })
        reach(within: 60) { done }
        disposable.dispose()
        return result!
    }

    func first<T>(_ source: Signal<T, NoError>) -> T {
        var result: T?
        let disposable = (source |> take(1) |> deliverOnMainQueue).start(next: { result = $0 })
        reach(within: 60) { result != nil }
        disposable.dispose()
        return result!
    }

    func add(_ messages: [EngineTestStoreMessage], _ location: EngineTestAddMessagesLocation = .InOrder) { write { _ = $0.addMessages(messages, location: location) } }

    func everyMessage(in peer: EngineRawPeer, _ namespace: Int32) -> [EngineRawMessage] {
        write { transaction in
            var messages: [EngineRawMessage] = []
            transaction.withAllMessages(peerId: peer.id, namespace: namespace) { messages.append($0); return true }
            return messages
        }
    }

    func delete(_ peer: EngineRawPeer, _ ids: [Int32], namespace: Int32 = cloud) {
        write { $0.deleteMessages(ids.map { EngineMessage.Id(peerId: peer.id, namespace: namespace, id: $0) }, forEachMedia: nil) }
    }

    func setTopic(_ id: Int64, _ title: String, in forum: EngineRawPeer, closed: Bool = false) {
        let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: boris.id, info: .init(title: title, icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 60,
                                            maxKnownMessageId: 60, maxOutgoingReadId: 60, isClosed: closed, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
        write { $0.setMessageHistoryThreadInfo(peerId: forum.id, threadId: id, info: EngineStoredMessageHistoryThreadInfo(data)!) }
    }

    func update(_ peers: [EngineRawPeer]) { write { $0.updatePeersInternal(peers, update: { $1 }) } }

    func seed(_ peers: [EngineRawPeer], _ messages: [EngineTestStoreMessage], unread: Int32 = 0, hole: ClosedRange<Int32>? = nil) {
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

    func open(_ peer: EngineRawPeer, topic: Int64? = nil, mode: ChatMode = .history, hiddenFloor: Int32? = nil) {
        push(peer, topic: topic, mode: mode)
        chat.chatInteraction.hiddenChatsFloor = hiddenFloor
        assertReachesAndSettles { page?.didSetReady == true && !history.isEmpty }
    }

    func push(_ peer: EngineRawPeer, topic: Int64? = nil, mode: ChatMode = .history, animated: Bool = false, opening: ChatHistoryViewSignal? = nil, focus: ChatFocusTarget? = nil, profile: String? = nil, embedded: Bool = false, prepare: () -> Void = {}) {
        let location = topic.map { makeChatTestTopic(peer.id, $0) } ?? .peer(peer.id)
        var native: [String: Any?] = ["location": location, "mode": mode, "focus": focus]
        if let profile {
            native = ["peerId": peer.id, "interaction": ChatInteraction(chatLocation: location, context: context),
                      "analytics": Analytics.shared.unresolvedContext(), "embedded": embedded]
            if profile == "polls" { write { $0.closeHistoryRange(peerId: peer.id, threadId: nil, namespace: cloud, space: .tag(.polls), range: 1 ... (Int32.max - 1)) } }
        }
        let page = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: profile.map { ["profileTab": .string($0)] } ?? [:], native: native.compactMapValues { $0 }) as! LoomScreenController
        self.page = page
        chat.openingView = opening
        prepare()
        if embedded {
            let frame = navigation.view.bounds
            page.isEmbeddedPage = true
            page.loadViewIfNeeded(frame)
            let sections = LoomSections(frame: frame, pages: [page.view])
            self.sections = sections
            page.viewWillAppear(false)
            navigation.view.addSubview(sections.view)
            page.viewDidAppear(false)
        } else {
            navigation.push(page, animated)
        }
    }

    func close() {
        if let sections, let page {
            page.viewWillDisappear(false)
            sections.view.removeFromSuperview()
            page.viewDidDisappear(false)
            self.sections = nil
        } else {
            navigation.back(animated: false, checkHandler: false)
        }
        page = nil
    }

    var chat: ChatController<LoomMediaTestContext> { ChatController<LoomMediaTestContext>.binding(page)! }
    var presented: ChatController<LoomMediaTestContext>? { ChatController<LoomMediaTestContext>.binding(navigation.controller) }
    var history: ChatLoomHistoryModel { chat.chatHistory }
    func isWaiting(for task: ChatTask) -> Bool { (Mirror(reflecting: chat.tasks).descendant("disposables") as? [ChatTask: Disposable])?[task] != nil }
    var state: ChatPresentationInterfaceState { chat.chatInteraction.presentation }

    @discardableResult func reach(within seconds: TimeInterval = 10, _ done: () -> Bool) -> Bool {
        let limit = ProcessInfo.processInfo.systemUptime + seconds
        while !done() {
            guard ProcessInfo.processInfo.systemUptime < limit else { return false }
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001)) }
            window.showChanges()
        }
        return true
    }

    var list: any LoomPageView { history.surface!.surfaceView }
    var scroll: any LoomScrollMetrics { list.scrollView("history.rows")! }
    var distanceToNewest: CGFloat { scroll.maxScrollOffset - scroll.scrollOffset.y }
    var isPinned: Bool { history.positionBridge.isPinned }

    func assertRestsAtTheNewest(_ label: String = "") {
        settle()
        XCTAssertEqual(distanceToNewest, 0, accuracy: 0.5, label)
        XCTAssertTrue(isPinned, label)
    }

    func assertReachesAndSettles(_ message: @autoclosure () -> String = "", within seconds: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) {
        XCTAssertTrue(reach(within: seconds, done), message(), file: file, line: line)
        settle()
    }

    func settle() {
        var last = (ids, shown, history.documentOffset.y, scroll.scrollOffset.y), since = ProcessInfo.processInfo.systemUptime
        reach {
            let now = (ids, shown, history.documentOffset.y, scroll.scrollOffset.y)
            if now != last || history.isAnimateScrolling { (last, since) = (now, ProcessInfo.processInfo.systemUptime) }
            return ProcessInfo.processInfo.systemUptime - since > 0.25
        }
    }

    private func messages(_ rows: Range<Int>) -> [Int32] { rows.reversed().flatMap { ((history.item(at: $0) as? ChatHistoryMessageRow)?.messages ?? []).map(\.id.id) } }
    var ids: [Int32] { messages(0 ..< history.count) }
    var shown: [Int32] { Range(history.visibleRows()).map { messages($0.clamped(to: 0 ..< history.count)) } ?? [] }

    func top(_ id: Int32) -> CGFloat { (0 ..< history.count).first { messages($0 ..< $0 + 1).contains(id) }.map { history.viewportRect(ofRow: $0).minY } ?? -.infinity }
    func scroll(by delta: CGFloat) {
        history.setClipOrigin(NSPoint(x: 0, y: history.constrain(history.documentOffset.y + delta)), cancel: true)
        history.surfaceDidScroll()
    }

    func scrollAndSettle(by delta: CGFloat) { scroll(by: delta); settle() }
    func resize(width: CGFloat, height: CGFloat) {
        window.resize(to: CGSize(width: width, height: height))
        navigation.view.setFrameSize(NSSize(width: width, height: height))
        reach(within: 0.6) { false }
    }

    func jump(to id: Int32, in peer: EngineRawPeer) {
        chat.chatInteraction.focusMessageId(nil, ChatFocusTarget(messageId: EngineMessage.Id(peerId: peer.id, namespace: cloud, id: id))!, .center(id: 0, innerId: nil, animated: true, focus: .init(focus: true), inset: 0))
    }

    func type(_ text: String, forwarding forwards: [EngineMessage.Id] = [], replyingTo reply: EngineMessage.Id? = nil, in peer: EngineRawPeer) {
        chat.chatInteraction.update {
            $0.updatedInterfaceState {
                $0.withUpdatedInputState(ChatTextInputState(inputText: text)).withUpdatedForwardMessageIds(forwards)
                    .withUpdatedReplyMessageId(reply.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) })
            }
        }
        chat.chatInteraction.saveState()
        XCTAssertTrue(reach { self.savedText(in: peer) == text })
    }

    func shownMessage(_ id: Int32) throws -> EngineRawMessage {
        try XCTUnwrap(history.list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.message }.first { $0.id.id == id })
    }

    func savedText(in peer: EngineRawPeer) -> String {
        write { transaction in
            transaction.getPeerChatInterfaceState(peer.id)?.data.flatMap { try? EngineAdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: $0) }?.synchronizeableInputState?.text ?? ""
        }
    }

    var text: String { state.interfaceState.inputState.inputText }
    var forwards: [EngineMessage.Id] { state.interfaceState.forwardMessageIds }
    var sent: [EngineRawMessage] { history.list.compactMap { ($0 as? ChatHistoryMessageRow)?.message }.filter { $0.id.namespace == Namespaces.Message.Local } }
}

extension ChatHistoryMediaModeTests {
    #if !os(macOS)
    func testAnAddressIsCopiedAndLookedUpWithoutAWallet() throws {
        let chat = try openAnna(1), input = ChatPreviewParagraphActionTests.PointerHost(), board = MemoryPasteboard()
        let address = "EQ" + String(repeating: "a/", count: 23)
        let platform = Platform.current, open = LinkHooks.openExternalLink, wallet = ChatHistoryUIHooks.wallet
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        defer {
            menu = nil
            ChatHistoryUIHooks.wallet = wallet
            LinkHooks.openExternalLink = open
            Platform.install(platform)
        }
        var context = chat.context.loomUI.context
        context.libraries = LoomLibraries([LoomTelegramLibraries.ui])
        context.libraries.implementAction("ui.menu") { args, call in
            menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
        }
        chat.context.loomUI = LoomUIEnvironment { context }
        chat.window.mouseLocationOutsideOfEventStream = chat.window.root.bounds.origin
        input.currentEvent = chat.window.mouseEvent(.mouseUp, at: chat.window.pointerLocation) as? DesktopInputEvent
        Platform.install(Platform.headless(pasteboard: board, input: DesktopInput(host: input)))
        var links: [String] = [], sent = 0, hooks = ChatHistoryWalletHooks()
        LinkHooks.openExternalLink = { link, _ in links.append(link) }
        func pick(_ row: Int, delivered: () -> Bool) throws {
            menu = nil
            chat.chat.chatInteraction.openTonAddressContextMenu(address)
            let shown = try XCTUnwrap(menu)
            shown.pick(try XCTUnwrap(shown.items.dropFirst(row).first).reply)
            XCTAssertTrue(chat.reach(delivered))
        }
        ChatHistoryUIHooks.wallet = nil
        chat.context.appConfiguration.data = .dictionary(["wallet_available": .bool(true)])
        try pick(0) { board.string(forType: .string) == address }
        try pick(1) { links.count == 1 }
        hooks.resolveTonAddress = { _, _ in .single((nil, { sent += 1 })) }
        ChatHistoryUIHooks.wallet = hooks
        try pick(0) { sent == 1 }
        chat.context.appConfiguration.data = .dictionary(["ton_blockchain_explorer_url": .string("https://tonviewer.com/")])
        try pick(1) { links.count == 2 }
        XCTAssertEqual(links, ["https://tonscan.org/", "https://tonviewer.com/"].map { $0 + address.replacingOccurrences(of: "/", with: "%2F") })
        XCTAssertEqual(sent, 1)
        menu = nil
        chat.chat.chatInteraction.openPhoneNumberContextMenu("+1 555 0100")
        let phone = try XCTUnwrap(menu)
        phone.pick(try XCTUnwrap(phone.items.first).reply)
        XCTAssertTrue(chat.reach { board.string(forType: .string) == "+1 555 0100" })
    }
    #endif

    func makeChat(isMain: Bool = false, in environment: LoomUIEnvironment? = nil) throws -> OpenChat {
        installPreviewHooks()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let chat = OpenChat(try openAccount(at: root.path), isMain: isMain)
        if let environment { chat.context.loomUI = environment }
        addTeardownBlock {
            chat.close()
            chat.window.close()
            try? FileManager.default.removeItem(at: root)
        }
        return chat
    }

    func openAnna(_ count: Int32 = 400, unread: Int32 = 0, isMain: Bool = false, in environment: LoomUIEnvironment? = nil) throws -> OpenChat {
        try openAnna((1 ... count).map { message($0, in: anna, flags: $0 % 3 == 0 ? [] : .Incoming) }, unread: unread, isMain: isMain, in: environment)
    }

    private func openAnna(_ messages: [EngineTestStoreMessage], unread: Int32 = 0, hole: ClosedRange<Int32>? = nil, isMain: Bool = false, in environment: LoomUIEnvironment? = nil) throws -> OpenChat {
        let chat = try makeChat(isMain: isMain, in: environment)
        chat.seed([anna], messages, unread: unread, hole: hole)
        chat.open(anna)
        return chat
    }

    func testOpeningHistoryRemainderDrainsOnceWhenNavigationUnlocks() throws {
        let chat = try openAnna([message(1, in: anna)])
        let lock = try XCTUnwrap(chat.chat.page?.hostedTransitionLock)
        lock(true)
        let cancel = chat.chat.afterHistoryFrame { XCTFail() }
        cancel()
        var count = 0
        _ = chat.chat.afterHistoryFrame { count += 1 }
        XCTAssertEqual(count, 0)
        lock(false)
        lock(false)
        XCTAssertEqual(count, 1)
    }

    func testChatMotionStartsWithTheHeaderBeforeHistory() throws {
        for delay in [0, 50, 150, 500] {
            let chat = try makeChat(), gate = DispatchSemaphore(value: 0)
            chat.seed([anna], (1 ... 6).map { message($0, in: anna) })
            let view = chat.first(chat.context.engine.peers.peerView(id: anna.id))
            chat.context.engine.messages.debugApplySampleUpdates { _ in XCTAssertEqual(gate.wait(timeout: .now() + 5), .success) }.startStandalone()
            chat.push(anna, animated: true) { chat.chat.mutateState { $0.header.peer = view } }
            XCTAssertTrue(chat.presented === chat.chat && chat.navigation.isLocked)
            XCTAssertEqual(chat.state.mainPeer?.id, anna.id)
            func frames() -> [CGRect] { [chat.chat.genericView.inputView.frame, chat.history.view.frame] }
            let initial = frames()
            XCTAssertFalse(initial.contains(where: \.isEmpty))
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                XCTAssertFalse(chat.chat.appliedInitialHistory)
                XCTAssertEqual(frames(), initial)
                gate.signal()
            }
            chat.assertReachesAndSettles { chat.chat.page?.didSetReady == true && chat.shown.contains(6) }
            XCTAssertEqual(chat.navigation.stack.count, 2)
            XCTAssertEqual(frames(), initial)
            chat.assertRestsAtTheNewest()
        }
    }

    func testTheFirstShownFrameOfAClickedChatHasItsRows() throws {
        ChatLoomScreens.register()
        let news: EngineRawPeer = channel(30, .broadcast(TelegramChannelBroadcastInfo(flags: [])))
        for pushes in [false, true] {
            let chat = try makeChat(), peers = [anna, news, boris, anna]
            chat.seed([anna, boris, news], peers.dropLast().flatMap { peer in (1 ... 60).map { message($0, in: peer) } })
            func frame() throws -> [String] {
                let shown = try XCTUnwrap(chat.presented), history = shown.chatHistory, view = shown.genericView
                let rows = history.visibleItems().map { "\($0.0.stableId) \($0.1) \($0.0.height) \(history.surface?.surfaceIsRealized($0.0) == true)" }
                return rows + [view.inputView.frame, history.view.frame, view.bubblesView.frame].map { "\($0)" }
            }
            for peer in peers {
                pushes ? chat.context.pushChat(peer.id) : chat.context.openChat(.peer(peer.id))
                XCTAssertTrue(chat.reach { chat.presented?.chatInteraction.peerId == peer.id })
                let first = try frame(), ready = chat.presented?.appliedInitialHistory
                XCTAssertTrue(chat.reach { chat.presented?.page?.didSetReady == true && !chat.navigation.isLocked })
                chat.reach(within: 0.3) { false }
                XCTAssertEqual(ready, true, "\(peer.id) \(pushes)")
                XCTAssertEqual(first, try frame(), "\(peer.id) \(pushes)")
            }
        }
    }

    func testEveryRunKeepsItsAvatarWhenTheRestOfTheHistoryArrives() throws {
        ChatLoomScreens.register()
        showTheme(dayClassicPalette, bubbled: true)
        let chat = try makeChat(), groups: [EngineRawPeer] = [31, 32].map { channel($0, .group(TelegramChannelGroupInfo(flags: []))) }
        chat.seed([anna, boris] + groups, groups.flatMap { group in (1 ... 120).map { message($0, in: group, from: $0 / 4 % 2 == 0 ? anna : boris) } })
        for round in 0 ..< 12 {
            let id = groups[round % 2].id
            chat.context.openChat(.peer(id), focus: ChatFocusTarget(messageId: EngineMessage.Id(peerId: id, namespace: cloud, id: 60)))
            XCTAssertTrue(chat.reach { chat.presented?.chatInteraction.peerId == id && chat.presented?.chatHistory.count ?? 0 > 60 })
            chat.reach(within: 0.1) { false }
            let view = try XCTUnwrap(chat.presented?.genericView.loomHistoryList.pins.view), photos = try XCTUnwrap(view.value(of: "senderPhotos")?.asList)
#if canImport(AppKit)
            func pins(in layer: CALayer) -> Int { (layer.sublayers ?? []).reduce("\(type(of: layer))" == "LoomPinnedLayer" ? 1 : 0) { $0 + pins(in: $1) } }
            XCTAssertGreaterThanOrEqual(pins(in: try XCTUnwrap(view.layer)), photos.count, "\(round)")
#endif
            XCTAssertGreaterThan(photos.count, 9)
        }
    }

    func testABoxStillSendsToItsChatAfterTheChatWasLeft() throws {
        let chat = try openAnna([message(1, in: anna)]), show = ChatUIHooks.showPreviewSender
        defer { ChatUIHooks.showPreviewSender = show }
        var current: (() -> Bool)?
        ChatUIHooks.showPreviewSender = { _, _, _, _, _, _, validate, _ in current = validate }
        weak var left = chat.chat
        let interaction = chat.chat.chatInteraction, file = try smallFile()
        interaction.presentPreviewSenderWithJourney?([file], true, nil, interaction.captureAnalyticsContext(), nil)
        for _ in 1 ... 2 {
            let box = try LoomScreenController(.binary(Document().encoded()), environment: chat.context.chatEnvironment)
            XCTAssertTrue(LoomScreens.present(LoomScreenModal(box), for: chat.window, style: .overlay.animated(false), replacesSameClass: false))
        }

        chat.close()
        _ = chat.reach(within: 1) { false }
        XCTAssertNotNil(left)
        XCTAssertEqual(current?(), true)
        interaction.sendMedias([TelegramMediaDice(emoji: "\u{1F3B2}")], ChatTextInputState(), false, nil, false, nil, false, nil, false)
        XCTAssertTrue(chat.reach { chat.write { $0.getTopPeerMessageIndex(peerId: anna.id, namespace: Namespaces.Message.Local) } != nil })

        chat.add([message(2, in: anna)])
        _ = chat.reach(within: 1) { false }
        XCTAssertEqual(chat.write { $0.getPeerReadStates(anna.id)?.first?.1.count }, 1)

        current = nil
        LoomModals.sheets.last?.close()
        _ = chat.reach(within: 1) { false }
        XCTAssertNotNil(left)
        LoomModals.sheets.last?.close()
        XCTAssertTrue(chat.reach { left == nil })
    }

    private func holdKeys(_ type: @escaping (String) -> Void) { for (key, isReturn) in [("x", false), ("enter", true)] { XCTAssertTrue(LoomTypingHold.keeps(isReturn: isReturn) { type(key) }) } }
    private func keysHeld(until end: (LoomTypingHold) -> Void) -> [String] {
        let hold = LoomTypingHold()
        var typed: [String] = []
        holdKeys { typed.append($0) }
        end(hold)
        return typed
    }

    func testKeysTypedForOneChatNeverReachTheChatClickedNext() throws {
        ChatLoomScreens.register()
        for pushes in [false, true] {
            let chat = try makeChat()
            var typed: [String] = []
            func click(_ peer: EngineRawPeer) { pushes ? chat.context.pushChat(peer.id) : chat.context.openChat(.peer(peer.id)) }
            chat.seed([anna, boris], [message(1, in: anna), message(1, in: boris)])
            click(anna)
            holdKeys { typed.append($0) }
            click(boris)
            XCTAssertEqual(typed, ["x"])
            XCTAssertTrue(chat.reach { chat.presented?.chatInteraction.peerId == boris.id && chat.presented?.page?.didSetReady == true && chat.presented?.typingHold == nil })
            XCTAssertEqual(typed, ["x"])
        }
    }

    func testAChatOpenedWithAnActionTakesTheHeldLettersButNoReturn() throws {
        let chat = try openAnna([message(1, in: anna)])
        for (acts, keys) in [(false, ["x", "enter"]), (true, ["x"])] {
            XCTAssertEqual(keysHeld { chat.chat.endOpening($0, acts: acts) }, keys)
            XCTAssertEqual(keysHeld {
                (chat.chat.typingHold, chat.chat.opensWithAction) = ($0, acts)
                chat.chat.page?.onEvent?("prepare", [])
                XCTAssertTrue(chat.reach { chat.chat.typingHold == nil })
            }, keys)
        }
    }

    func testAnOpenChatUnderABoxTakesNoFocusAndNoHeldReturn() throws {
        let chat = try openAnna([message(1, in: anna)]), box = try LoomScreenController(.binary(Document().encoded()), environment: chat.context.chatEnvironment)
        XCTAssertTrue(LoomScreens.present(LoomScreenModal(box), for: chat.window, style: .overlay.animated(false)))
        let focus = chat.window.focusTarget
        XCTAssertEqual(keysHeld { chat.chat.endOpening($0, acts: false) }, ["x"])
        XCTAssertTrue(chat.window.focusTarget === focus)
        chat.seed([boris], [message(1, in: boris)])
        chat.context.openChat(.peer(boris.id))
        XCTAssertTrue(chat.reach { chat.presented?.chatInteraction.peerId == boris.id && chat.presented?.page?.didSetReady == true && chat.presented?.typingHold == nil })
        XCTAssertFalse(chat.reach(within: 1) { chat.window.focusTarget === chat.presented?.genericView.inputView.textView.responder })
        LoomModals.sheets.forEach { $0.close() }
        XCTAssertTrue(chat.reach { chat.window.focusTarget === chat.presented?.genericView.inputView.textView.responder })
    }

    func testSearchAskedForAgainTakesTheKeysFromTheMessageField() throws {
        let chat = try openAnna([message(1, in: anna)])
        let composer = chat.chat.genericView.inputView.textView.responder
        func search() { chat.chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) } }
        search()
        XCTAssertTrue(chat.reach { chat.window.focusTarget !== composer })
        _ = chat.window.makeFirstResponder(composer)
        search()
        chat.chat.chatInteraction.focusSearch()
        chat.chat.endOpening(nil, acts: false)
        XCTAssertNotNil(chat.window.focusTarget)
        XCTAssertTrue(chat.window.focusTarget !== composer)
    }

    func testARecordingGoesToItsChatAndTakesOnlyItsOwnReply() throws {
        let replied = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 6), other = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 7)
        for (leaves, next) in [(true, nil), (true, other), (false, nil), (false, other)] as [(Bool, EngineMessage.Id?)] {
            let chat = try openAnna(30), media = Promise<[MediaSenderContainer]>(), file = try smallFile()
            weak var left = chat.chat
            chat.type("abc", replyingTo: replied, in: anna)
            chat.chat.chatInteraction.submitRecording(media.get(), analyticsContext: chat.chat.chatInteraction.captureAnalyticsContext(), request: nil)
            if let next { chat.type("abc", replyingTo: next, in: anna) }
            if leaves { chat.close() }
            XCTAssertTrue(chat.reach { !leaves || left == nil })
            media.set(.single([MediaSenderContainer(path: file.path, isFile: true)]))
            XCTAssertTrue(chat.reach { chat.write { $0.getTopPeerMessageIndex(peerId: anna.id, namespace: Namespaces.Message.Local) } != nil })
            if leaves { chat.open(anna) } else { chat.assertReachesAndSettles { chat.sent.count == 1 && chat.chat.nextTransaction.with { $0 == nil } } }
            XCTAssertEqual(chat.sent.map { $0.attributes.lazy.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first }, [replied])
            XCTAssertEqual(chat.text, "abc")
            XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, next)
        }
    }

    func testARecordingThatIsNotSentKeepsTheReply() throws {
        let replied = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 6), chat = try openAnna(30), interaction = chat.chat.chatInteraction
        chat.type("", replyingTo: replied, in: anna)
        for nothing in [.single([]), .complete()] as [Signal<[MediaSenderContainer], NoError>] {
            interaction.submitRecording(nothing, analyticsContext: interaction.captureAnalyticsContext(), request: nil)
            chat.settle()
            XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, replied)
        }
        chat.close()
        chat.open(anna)
        XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, replied)
    }

    func testAHiddenChatEndsAtOnceWhenItIsLeftWithABoxOpen() throws {
        let chat = try openAnna([message(1, in: anna)])
        weak var left = chat.chat
        chat.chat.chatInteraction.hiddenChatsFloor = 1
        let box = try LoomScreenController(.binary(Document().encoded()), environment: chat.context.chatEnvironment)
        XCTAssertTrue(LoomScreens.present(LoomScreenModal(box), for: chat.window, style: .overlay.animated(false)))
        chat.close()
        XCTAssertTrue(chat.reach { left == nil })
        LoomModals.sheets.forEach { $0.close() }
    }

    func testTheFieldForALongTextFollowsTheWindow() throws {
        let chat = try openAnna(3)
        chat.type((1 ... 60).map(String.init).joined(separator: "\n"), in: anna)
        let heights = [800, 1400, 800].map { height in
            chat.resize(width: 600, height: height)
            return chat.chat.genericView.inputView.textFieldContainer.frame.height
        }
        XCTAssertEqual(heights[2], heights[0])
        XCTAssertGreaterThan(heights[1], heights[0] + 200)
    }

    func testAChatTakesADropAndRecordsDuringANoticeButNotBesideADialog() throws {
        final class Microphone: PlatformCapturePermissions {
            var requests: [String] = []
            func status(of device: PlatformCaptureDevice) -> PlatformPermissionStatus { .undetermined }
            func request(_ device: PlatformCaptureDevice, completion: @escaping (Bool) -> Void) { requests.append("\(device)") }
        }
        let chat = try openAnna(3, isMain: true)
        let mainWindow = InputDataUIHooks.mainWindow
        InputDataUIHooks.install(mainWindow: mainWindow, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } })
        defer { InputDataUIHooks.install(mainWindow: mainWindow) }
        func taken() -> [String] {
            let platform = Platform.current, microphone = Microphone()
            Platform.install(Platform.headless(capturePermissions: microphone)); defer { Platform.install(platform) }
            _ = chat.chat.startRecordingShortcut()
            return chat.chat.chatDropActions(files: [], image: true).keys.sorted() + microphone.requests
        }
        let closeNotice = try XCTUnwrap(LoomAppUI.toast("Copied", for: chat.window))
        XCTAssertTrue(LoomModals.has(in: chat.window))
        XCTAssertEqual(taken(), ["file", "media", "audio"])
        closeNotice()
        for isRecorder in [false, true] {
            let dialog = LoomScreenModal(UITestBootstrap.page())
            dialog.handleAllEvents = !isRecorder
            LoomScreens.present(dialog, for: chat.window)
            XCTAssertEqual(taken(), [])
            dialog.close()
        }
    }

    func testEscapeInAPreviewLeavesAReplyAndAChangedMessageAlone() throws {
        let chat = try openAnna(3), main = chat.chat.chatInteraction, message = try XCTUnwrap(chat.history.list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.message }.first)
        chat.type("abc", replyingTo: message.id, in: anna)
        for changes in [false, true] {
            if changes { main.update { $0.updatedInterfaceState { $0.withEditMessage(message).updatedEditState { $0?.withUpdated(state: ChatTextInputState(inputText: "changed")) } } } }
            main.saveState()
            chat.open(anna, mode: .preview)
            let waiting = chat.state.interfaceState
            XCTAssertEqual([waiting.replyMessageId?.messageId, waiting.editState?.message.id], [message.id, changes ? message.id : nil])
            XCTAssertEqual(waiting.editState?.hasUnsavedChanges == true, changes)
            XCTAssertEqual(chat.chat.chatEscapeKeyAction(), .rejected)
            XCTAssertTrue(chat.state.interfaceState.isValueEqual(to: waiting))
        }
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

    func testAClickOnAHiddenWordShowsItInTextsQuotesAndCaptions() throws {
        let file = localTestFile(9, mime: "application/pdf", attributes: [.FileName(fileName: "a.pdf")])
        let hidden = MessageTextEntity(range: 0 ..< 6, type: .Spoiler), quote = MessageTextEntity(range: 0 ..< 11, type: .BlockQuote(isCollapsed: false))
        let chat = try openAnna([(1, [hidden], []), (2, [quote, hidden], []), (3, [hidden], [file])].map { id, entities, media in
            message(id, in: anna, text: "secret word", attributes: [TextEntitiesMessageAttribute(entities: entities)], media: media)
        })
        let list = try XCTUnwrap(chat.history.surface as? ChatLoomHistoryListHost).list
        func row(_ id: Int32) -> ChatHistoryMessageRow? { chat.history.list.lazy.compactMap { $0 as? ChatHistoryMessageRow }.first { $0.message?.id.id == id } }
        func spoiler(_ id: Int32) -> ChatLoomDrawnTextRun? {
            row(id).flatMap { list.drawnRows.registration(for: list.key(for: $0)) }?.textRuns.first { $0.kind == .spoiler }
        }
        for id in [Int32(1), 2, 3] {
            XCTAssertTrue(chat.reach { spoiler(id) != nil }, "\(id)")
            XCTAssertTrue(try XCTUnwrap(spoiler(id)).perform(item: try XCTUnwrap(row(id)), window: nil))
            XCTAssertTrue(chat.reach { spoiler(id) == nil }, "\(id)")
            XCTAssertEqual([1, 2, 3].filter { spoiler($0) != nil }, Array([1, 2, 3].dropFirst(Int(id))))
        }
        XCTAssertEqual(chat.ids, [1, 2, 3])
        let player = APSingleResourceController(context: chat.context, wrapper: APSingleWrapper(resource: LocalFileMediaResource(fileId: 1), name: nil, performer: nil, duration: nil, id: 1), streamable: false), page = try XCTUnwrap(InstantVideoPIP(player, context: chat.context).loadPage()), film = page.view, content = try XCTUnwrap(chat.window.contentHost)
        film.frame = content.bounds; content.attachSlot(film, below: nil); page.handle("show", [.bool(false)]); page.platformView?.updateNow()
        XCTAssertEqual([CGPoint(x: 480, y: 230), CGPoint(x: 100, y: 500)].map { chat.window.host(at: film.convert($0, to: nil))?.isWithin(film) }, [true, false])
    }

    func testChatJumpsAcrossUnloadedHistoryAndIgnoresADeletedTarget() throws {
        let chat = try openAnna(900)
        for target in [Int32(100), 500, 480, 899, 100] {
            chat.jump(to: target, in: anna)
            chat.assertReachesAndSettles("\(target)") { chat.shown.contains(target) }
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
            chat.assertReachesAndSettles(within: 2) { chat.shown.contains(5) }
            chat.scroll(by: -100_000)
            XCTAssertFalse(chat.shown.contains(5))
        }
        for _ in 0 ..< 3 {
            chat.scroll(by: 100_000)
            XCTAssertFalse(chat.shown.contains(45))
            chat.chat.scrollup()
            chat.assertReachesAndSettles(within: 2) { chat.shown.last == 45 }
        }
    }

    func testChatCentersEveryJumpAboveTheComposer() throws {
        let chat = try openAnna()
        chat.add([message(401, in: anna, namespace: Namespaces.Message.Local, flags: .Failed)])
        chat.settle()
        chat.window.sendEvent(UITestBootstrap.key(126, .command, characters: "", in: chat.window))
        chat.settle()
        XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId.id, 400)
        XCTAssertGreaterThan(chat.top(401), chat.chat.genericView.inputView.frame.height)
        let tops = [380, 200 as Int32].map { id in
            chat.jump(to: id, in: anna)
            chat.settle()
            return chat.top(id)
        }
        XCTAssertEqual(tops[0], tops[1], accuracy: 0.5)
    }

    func testChatKeepsTheOldestRowsInPlaceWhenMessagesArrive() throws {
        let chat = try openAnna(50)
        chat.scrollAndSettle(by: 100_000)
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
        for _ in 0 ..< 3 { chat.scrollAndSettle(by: 100_000) }
        chat.chat.scrollup()
        XCTAssertTrue(chat.reach { !chat.history.isAnimateScrolling && chat.shown.last == 120 }, "\(chat.shown) \(chat.history.isAnimateScrolling)")
        chat.jump(to: 21, in: anna)
        chat.settle()
        XCTAssertTrue(chat.shown.contains(21), "\(chat.shown)")
    }

    func testSavedSearchScrollCursorAndPendingVote() throws {
        let chat = try makeChat(), polls = OpenChat(chat.context), other = OpenChat(chat.context)
        let channelId = channel(42, .broadcast(.init(flags: []))).id
        let preferences = chatHistoryAdditionalData(.peer(anna.id), mode: .history, profile: true)
        XCTAssertEqual(preferences.count, 2)
        XCTAssertEqual(chatHistoryAdditionalData(.peer(channelId), mode: .history, profile: true), preferences + [.cacheEntry(cachedChannelAdminRanksEntryId(peerId: channelId))])
        let me = makeChatTestUser(id: chat.context.peerId, accessHash: .personal(11), firstName: "Me")
        let pollId = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 240)
        let poll = makeChatTestPoll(kind: .poll(multipleAnswers: true), selected: [0], optionCount: 3, countries: ["DE", "XX1"])
        let unvoted = makeChatTestPoll(kind: .poll(multipleAnswers: true), optionCount: 3, pollId: 2)
        chat.seed([anna], (101 ... 340).map { message($0, in: me, thread: anna.id.toInt64(), media: $0 >= 339 ? [poll] : []) }
            + (1 ... pollId.id).map { message($0, in: anna, tags: .polls, media: [$0 == pollId.id ? unvoted : poll]) })
        chat.update([me])
        applyMacEnglishStrings()
        for tab in [chat, polls, other] {
            tab.push(anna, profile: tab === chat ? "saved" : "polls", embedded: tab !== other) {
                if tab === chat { tab.chat.prefersPlainLayout = true }
            }
            tab.assertReachesAndSettles { tab.chat.page?.didSetReady == true && tab.shown.first == (tab === chat ? 340 : pollId.id) }
            XCTAssertEqual(tab.history.positionBridge.composerInset?.with { $0 }, 0)
            XCTAssertEqual(tab.history.positionBridge.sectionGap, 20)
        }
        let controller = chat.chat, page = try XCTUnwrap(controller.page)
        let active = Atomic<[NetworkEngineRequest]>(value: []), toastProvider = LoomToast.presentProvider, askProvider = LoomAsk.presentProvider
        var toast = "", alert: String?
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in
            if case let .record(record) = spec { alert = record["text"]?.asString }
        }
        LoomToast.presentProvider = { request, _ in toast = request.text; return nil }
        OfflineRequests.received = { request in _ = active.modify { $0 + [request] } }
        OfflineRequests.cancelled = { request in _ = active.modify { $0.filter { $0 !== request } } }
        defer {
            (OfflineRequests.received, OfflineRequests.cancelled, LoomToast.presentProvider, LoomAsk.presentProvider) = (nil, nil, toastProvider, askProvider)
            [polls, other].forEach { $0.window.close() }
        }
        func pending(_ data: Data) -> NetworkEngineRequest? { active.with { $0.first { $0.payload == data } } }
        let peer = Api.InputPeer.inputPeerUser(.init(userId: 20, accessHash: 5)), info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
        let success = TelegramApi.Buffer()
        Api.Updates.updates(.init(updates: [], users: [], chats: [], date: 1, seq: 0)).serialize(success, true)
        func finish(_ bytes: Data, reply: Data? = nil) throws {
            let request = try XCTUnwrap(chat.reach { pending(bytes) != nil } ? pending(bytes) : nil, "Missing offline request")
            OfflineRequests.cancelled?(request)
            request.completed(.success(.init(result: try XCTUnwrap(request.parse(reply ?? success.makeData())), info: info)))
        }
        func reply(_ query: String, _ range: ClosedRange<Int32>? = nil, offset: Int32 = 0, more: Bool = false, total: Int = 59, selected: UInt8? = nil) throws {
            let payload = Api.functions.messages.search(flags: 4, peer: .inputPeerUser(.init(userId: 1, accessHash: 11)), q: query,
                fromId: nil, savedPeerId: peer, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterEmpty, minDate: 0, maxDate: Int32.max - 1,
                offsetId: offset, addOffset: 0, limit: 100, maxId: Int32.max - 1, minId: 0, hash: 0).1.makeData()
            let data = TelegramApi.Buffer(), found = range.map { $0.reversed().map { savedMessage($0, selected: selected) } } ?? []
            Api.messages.Messages.messagesSlice(.init(flags: 0, count: Int32(found.count) + (more ? 1 : 0), nextRate: nil, offsetIdOffset: nil,
                searchFlood: nil, messages: found, topics: [], chats: [], users: [.userEmpty(.init(id: 1)), .userEmpty(.init(id: 20))])).serialize(data, true)
            try finish(payload, reply: data.makeData())
            chat.assertReachesAndSettles { chat.ids.count == total && !chat.chat.profileResetScroll }
        }
        let interaction = polls.chat.chatInteraction
        let remove = Api.functions.messages.deletePollAnswer(peer: peer, msgId: pollId.id, option: .init(data: Data([2]))).1.makeData()
        let link = try XCTUnwrap(interaction.messageWait(Signal<Never, NoError>.never(), on: pollId)).start()
        let picked = [Data([0]), Data([2])]
        interaction.vote(pollId, picked, false)
        interaction.vote(pollId, [], false)
        XCTAssertNil(polls.chat.uiState.pollAnswers[pollId])
        interaction.vote(pollId, picked, false)
        XCTAssertEqual(polls.chat.uiState.pollAnswers[pollId]?.identifiers, picked)
        link.dispose()
        interaction.deletePollOption(pollId, Data([2]))
        XCTAssertTrue(polls.reach { pending(remove) != nil })
        interaction.vote(pollId, [Data([0])], true)
        interaction.closePoll(pollId)
        var added: Bool?
        interaction.addPollOption(pollId, poll.options[0]) { added = $0 }
        XCTAssertEqual(added, false)
        XCTAssertEqual(polls.chat.uiState.pollAnswers[pollId]?.identifiers, picked)
        XCTAssertEqual(polls.chat.profilePollRequests.count, 1)
        let remaining = makeChatTestPoll(kind: .poll(multipleAnswers: true), countries: ["DE", "XX1"], pollId: 2)
        chat.add([message(pollId.id, in: anna, tags: .polls, media: [remaining])], .Random)
        try finish(remove)
        polls.assertReachesAndSettles { (polls.chat.messageInCurrentHistoryView(pollId)?.anyMedia as? TelegramMediaPoll)?.options.count == 2 }
        XCTAssertEqual(polls.chat.uiState.pollAnswers[pollId]?.identifiers, [Data([0])])
        let retry = Api.functions.messages.sendVote(peer: peer, msgId: pollId.id, options: [.init(data: Data([0]))]).1.makeData()
        interaction.vote(pollId, [Data([0])], true)
        try finish(retry)
        XCTAssertTrue(polls.reach { polls.chat.profilePollRequests.isEmpty })

        let savedPeer = Api.InputPeer.inputPeerUser(.init(userId: 1, accessHash: 11))
        for (tab, top, owner, inputPeer) in [(polls, pollId.id - 1, anna.id, peer), (chat, 340, me.id, savedPeer)] {
            let ids = [top, top - 1].map { EngineMessage.Id(peerId: owner, namespace: cloud, id: $0) }
            let list = tab.chat.genericView.loomHistoryList.list
            let keys = try ids.map { id in try XCTUnwrap(list.order.first { list.drawnRowItem(for: $0)?.message?.id == id }) }
            func spinning(_ index: Int) -> Bool {
                guard case let .record(pending)? = list.root.value(of: "pend") else { return false }
                return pending[String(keys[index])] != nil
            }
            let retractions = ids.map { Api.functions.messages.sendVote(peer: inputPeer, msgId: $0.id, options: []).1.makeData() }
            ids.forEach { tab.chat.chatInteraction.vote($0, [], true) }
            XCTAssertTrue(tab.reach { spinning(0) && spinning(1) })
            try finish(retractions[0])
            tab.assertReachesAndSettles { !spinning(0) && spinning(1) }
            try finish(retractions[1])
            XCTAssertTrue(tab.reach { !spinning(1) && tab.chat.profilePollRequests.isEmpty })
            XCTAssertFalse(tab.isWaiting(for: .poll(ids[0])))
        }

        let votes = [UInt8(0), 1].map { Api.functions.messages.sendVote(peer: peer, msgId: pollId.id, options: [.init(data: Data([$0]))]).1.makeData() }
        interaction.vote(pollId, [Data([0])], true)
        other.chat.chatInteraction.vote(pollId, [Data([1])], true)
        XCTAssertTrue(chat.reach { votes.allSatisfy { pending($0) != nil } })

        let original = other.ids
        for tab in [chat, polls] {
            func wheel(_ dy: CGFloat) { (tab.history.surface?.surfaceView as? LoomView)?.scrollByUser(tab.scroll as! Element, by: dy) }
            for _ in 0 ..< 2 {
                wheel(100_000)
                XCTAssertTrue(tab.reach { tab.shown.last == tab.ids.last })
                let restored = try XCTUnwrap(tab.shown.first), restoredTop = tab.top(restored)
                tab.assertReachesAndSettles { tab.shown.last != tab.ids.last }
                XCTAssertEqual(tab.top(restored), restoredTop, accuracy: 0.5)
            }
            guard let older = tab.chat.loader?.machine.request, case .Navigation(_, _, .upper) = older.content else { return XCTFail("Restoration paged toward newer rows") }
            let anchor = try XCTUnwrap(tab.ids.first), target: CGFloat = 32
            let expectedTop = tab.top(anchor) + target - tab.scroll.scrollOffset.y
            wheel(target - tab.scroll.scrollOffset.y)
            tab.assertReachesAndSettles {
                guard let request = tab.chat.loader?.machine.request, case .Navigation(_, _, .lower) = request.content else { return false }
                return request.id != older.id
            }
            XCTAssertEqual(tab.shown.first, anchor)
            XCTAssertEqual(tab.top(anchor), expectedTop, accuracy: 0.5)
            wheel(-8)
            tab.settle()
            XCTAssertEqual(tab.shown.first, anchor)
            XCTAssertEqual(tab.top(anchor), expectedTop - 8, accuracy: 0.5)
        }
        XCTAssertEqual(other.ids, original)
        page.handle("savedEditSearch", [.bool(true), .string("A"), .bool(false)])
        polls.close()
        XCTAssertTrue(chat.reach { pending(votes[0]) == nil })
        func reject(_ bytes: Data) throws {
            try XCTUnwrap(pending(bytes)).completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "POLL_MEMBER_RESTRICTED"), info: info)))
        }
        try reject(votes[1])
        other.assertReachesAndSettles { alert == ChatUI.L.unscoped.unknownError && other.chat.profilePollRequests.isEmpty }
        XCTAssertTrue(toast.isEmpty && other.chat.uiState.pollAnswers.isEmpty)
        chat.write { $0.updatePeerCachedData(peerIds: [anna.id], update: { _, _ in CachedUserData().withUpdatedWallpaper(.color(0x336699)) }) }
        other.push(anna, profile: "saved")
        XCTAssertTrue(other.reach { other.presented === other.chat && other.shown.first == 340 && other.chat.page?.presentationOverride?.wallpaper.wallpaper == .color(0x336699) })
        XCTAssertNil(page.presentationOverride)
        let savedId = EngineMessage.Id(peerId: me.id, namespace: cloud, id: 340)
        let savedVote = Api.functions.messages.sendVote(peer: savedPeer, msgId: savedId.id, options: [.init(data: Data([1]))]).1.makeData()
        other.chat.chatInteraction.vote(savedId, [Data([1])], true)
        XCTAssertTrue(other.reach { pending(savedVote) != nil })
        try reject(savedVote)
        let region = try XCTUnwrap(appAppearance.locale.localizedString(forRegionCode: "DE"))
        other.assertReachesAndSettles { toast.contains(region) && toast.contains("XX1") && other.chat.profilePollRequests.isEmpty }
        XCTAssertTrue(other.chat.uiState.pollAnswers.isEmpty)
        try reply("A", 2 ... 60, selected: 1)
        let entries = try XCTUnwrap(controller.historyView).filteredEntries.map(\.entry)
        guard case .Full? = entries.first(where: { $0.message?.id.id == 60 })?.itemType,
              case .Short? = entries.first(where: { $0.message?.id.id == 59 })?.itemType else {
            return XCTFail("Saved search keeps the author header on the newest message")
        }
        let list = controller.genericView.loomHistoryList.list, view = try XCTUnwrap(list.drawnRoot)
        func textMidpoint(_ id: Int32, _ prefix: String) throws -> CGPoint {
            let key = try XCTUnwrap(list.order.first { list.drawnRowItem(for: $0)?.message?.id.id == id })
            let target = try XCTUnwrap(list.drawnTarget(key: key))
            let text = try XCTUnwrap(target.selectables.first { $0.layout.value.string.hasPrefix(prefix) })
            let rect = target.rootRect(text.frame)
            return view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        }
        let upper = try textMidpoint(59, "UpperHead"), lower = try textMidpoint(58, "LowerHead")
        let middle = CGPoint(x: (upper.x + lower.x) / 2, y: (upper.y + lower.y) / 2)
        for (start, end) in [(upper, lower), (lower, upper)] {
            for (event, point) in [(PlatformEventKind.mouseDown, start), (.mouseDragged, middle), (.mouseDragged, end), (.mouseUp, end)] {
                chat.window.mouse(event, at: point)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            let text = selectManager.selectedText
            XCTAssertTrue(text.contains("UpperTail") && text.contains("LowerHead"), text)
            XCTAssertFalse(text.contains("UpperHead") || text.contains("LowerTail"), text)
            selectManager.removeAll()
        }
        let first = try XCTUnwrap(controller.profileResults.messages.first), id = first.id
        let initial = try XCTUnwrap(first.media.first as? TelegramMediaPoll)
        XCTAssertEqual(ChatPollVoteFeedback.selected(in: initial), [Data([1])])
        chat.add([message(id.id, in: me, thread: anna.id.toInt64(), media: [initial])], .Random)
        controller.chatInteraction.deletePollOption(id, Data([3]))
        XCTAssertTrue(controller.profilePollRequests.isEmpty)
        controller.chatInteraction.vote(id, [Data([1]), Data([3])], true)
        XCTAssertTrue(controller.uiState.pollAnswers.isEmpty && controller.profilePollRequests.isEmpty)
        let barrier = Api.functions.help.test().1.makeData()
        func startRefresh(_ id: Int32) throws -> Data {
            let response = TelegramApi.Buffer()
            Api.Bool.boolTrue.serialize(response, true)
            try finish(barrier, reply: response.makeData())
            return Api.functions.messages.getMessages(id: [.inputMessageID(.init(id: id))]).1.makeData()
        }
        func refresh(_ id: Int32, optionCount: Int = 3) throws {
            let fetch = try startRefresh(id), response = TelegramApi.Buffer()
            Api.messages.Messages.messagesSlice(.init(flags: 0, count: 1, nextRate: nil, offsetIdOffset: nil, searchFlood: nil,
                messages: [savedMessage(id, optionCount: optionCount)], topics: [], chats: [], users: [])).serialize(response, true)
            try finish(fetch, reply: response.makeData())
        }
        let retract = Api.functions.messages.sendVote(peer: savedPeer, msgId: id.id, options: []).1.makeData()
        controller.chatInteraction.vote(id, [], true)
        try finish(retract)
        try refresh(id.id)
        func shownSelection() -> Set<Data>? {
            (controller.messageInCurrentHistoryView(id)?.anyMedia as? TelegramMediaPoll).map(ChatPollVoteFeedback.selected(in:))
        }
        chat.assertReachesAndSettles { shownSelection() == [] && controller.profilePollRequests.isEmpty }
        let options = [Data([2])]
        let vote = Api.functions.messages.sendVote(peer: savedPeer, msgId: id.id, options: options.map { .init(data: $0) }).1.makeData()
        controller.chatInteraction.vote(id, options, true)
        guard case let .message(result) = savedMessage(id.id, selected: 2), case let .messageMediaPoll(ballot)? = result.media else { return XCTFail("Missing vote fixture") }
        let update = TelegramApi.Buffer()
        Api.Updates.updates(.init(updates: [.updateMessagePoll(.init(flags: 1, peer: nil, msgId: nil, topMsgId: nil, pollId: Int64(id.id), poll: ballot.poll, results: ballot.results))],
            users: [], chats: [], date: 1, seq: 0)).serialize(update, true)
        try finish(vote, reply: update.makeData())
        chat.assertReachesAndSettles { pending(barrier) == nil && controller.profilePollRequests.isEmpty && shownSelection() == Set(options) }
        (chat.history.surface?.surfaceView as? LoomView)?.scrollByUser(chat.scroll as! Element, by: 400)
        chat.assertReachesAndSettles { chat.scroll.scrollOffset.y > 0 }
        page.handle("savedEditSearch", [.bool(true), .string("B"), .bool(false)])
        let confirmed = makeChatTestPoll(kind: .quiz(multipleAnswers: true), selected: [0, 2], optionCount: 3, solution: .init(text: "Explanation", entities: []))
        controller.confirmProfilePoll(confirmed, for: id)
        chat.assertReachesAndSettles { chat.ids.isEmpty && controller.profileResults.isLoading }
        controller.chatInteraction.vote(id, [], true)
        controller.chatInteraction.closePoll(id)
        XCTAssertTrue(controller.profilePollRequests.isEmpty)
        XCTAssertEqual(controller.profileVotes[id], Set([Data([0]), Data([2])]))
        try reply("B", 2 ... 60, more: true)
        XCTAssertEqual(chat.scroll.scrollOffset.y, 0, accuracy: 0.5)
        XCTAssertTrue(controller.uiState.solutionRevealed.contains(id))
        XCTAssertNil(controller.profileVotes[id])
        (chat.history.surface?.surfaceView as? LoomView)?.scrollByUser(chat.scroll as! Element, by: 100_000)
        try reply("B", 1 ... 1, offset: 2, total: 60)
        XCTAssertTrue((controller.profileResults.messages.first?.media.first as? TelegramMediaPoll) === confirmed)
        for rawId in [Int32(340), 339] {
            page.handle("savedEditSearch", [.bool(true), .string(""), .bool(false)])
            chat.assertReachesAndSettles { chat.shown.first == 340 && !controller.profileResetScroll }
            XCTAssertEqual(chat.scroll.scrollOffset.y, 0, accuracy: 0.5)
            let id = EngineMessage.Id(peerId: me.id, namespace: cloud, id: rawId), query = String(rawId)
            func search() throws {
                page.handle("savedEditSearch", [.bool(true), .string(query), .bool(false)])
                try reply(query, rawId ... rawId, total: 1)
                XCTAssertEqual((controller.messageInCurrentHistoryView(id)?.anyMedia as? TelegramMediaPoll)?.options.count, 3)
            }
            if rawId == 339 { try search() }
            let delete = Api.functions.messages.deletePollAnswer(peer: savedPeer, msgId: rawId, option: .init(data: Data([2]))).1.makeData()
            controller.chatInteraction.deletePollOption(id, Data([2]))
            XCTAssertTrue(chat.reach { pending(delete) != nil })
            if rawId == 340 { try search() }
            try finish(delete)
            try refresh(rawId, optionCount: 2)
            chat.assertReachesAndSettles {
                (controller.messageInCurrentHistoryView(id)?.anyMedia as? TelegramMediaPoll)?.options.count == 2 && controller.profilePollRequests.isEmpty
            }
        }
        let editedId = EngineMessage.Id(peerId: me.id, namespace: cloud, id: 339), option = initial.options[2]
        controller.chatInteraction.addPollOption(editedId, option) { added = $0 }
        let answer = Api.PollAnswer.inputPollAnswer(.init(flags: 0, text: .textWithEntities(.init(text: option.text, entities: [])), media: nil))
        try finish(Api.functions.messages.addPollAnswer(peer: savedPeer, msgId: editedId.id, answer: answer).1.makeData())
        chat.assertReachesAndSettles { added == true && controller.profilePollRequests.isEmpty && pending(barrier) != nil }
        let fetch = try startRefresh(editedId.id)
        XCTAssertTrue(chat.reach { pending(fetch) != nil })
        page.handle("savedEditSearch", [.bool(false), .string(""), .bool(false)])
        XCTAssertTrue(chat.reach { pending(fetch) == nil })
        chat.close()
        chat.delete(me, [60] + Array(101 ... 340))
        chat.write { $0.addHole(peerId: me.id, threadId: anna.id.toInt64(), namespace: cloud, space: .everywhere, range: 1 ... (Int32.max - 1)) }
        chat.push(anna, profile: "saved", embedded: true)
        let loadingPage = try XCTUnwrap(chat.chat.page), loadingView = try XCTUnwrap(loadingPage.platformView)
        loadingPage.handle("savedEditSearch", [.bool(true), .string("Missing"), .bool(false)])
        try reply("Missing", total: 0)
        chat.assertReachesAndSettles { loadingView.value(of: "profileLoading") == .bool(false) && chat.chat.loader?.machine.answer == nil }
        XCTAssertEqual(loadingView.value(of: "profileEmpty"), .bool(true))
        loadingPage.handle("savedEditSearch", [.bool(false), .string(""), .bool(false)])
        chat.assertReachesAndSettles { loadingView.value(of: "profileLoading") == .bool(true) && chat.chat.loader?.machine.answer == nil }
    }

    private func savedMessage(_ id: Int32, selected: UInt8? = nil, optionCount: Int = 3) -> Api.Message {
        let hasPoll = id == 60 || id >= 339
        let poll = Api.Poll.poll(.init(id: Int64(id), flags: 12, question: .textWithEntities(.init(text: "Q", entities: [])),
            answers: makeChatTestPoll(optionCount: optionCount).options.map(\.apiOption), closePeriod: nil, closeDate: nil, countriesIso2: nil, hash: 0))
        let voters = selected.map { [Api.PollAnswerVoters.pollAnswerVoters(.init(flags: 1, option: .init(data: Data([$0])), voters: nil, recentVoters: nil))] }
        let results = Api.PollResults.pollResults(.init(flags: voters == nil ? 0 : 2, results: voters, totalVoters: nil, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil))
        let media = Api.MessageMedia.messageMediaPoll(.init(flags: 0, poll: poll, results: results, attachedMedia: nil))
        let label = id == 59 ? "Upper" : "Lower"
        return .message(.init(flags: (1 << 28) | (hasPoll ? 512 : 0), flags2: 0, id: id, fromId: nil, fromBoostsApplied: nil, fromRank: nil,
            peerId: .peerUser(.init(userId: 1)), savedPeerId: .peerUser(.init(userId: 20)), fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil,
            replyTo: nil, date: 1_790_000_000 + id * 60, message: "\(label)Head ---------- \(label)Tail", transcriptionTimestamps: nil, media: hasPoll ? media : nil, replyMarkup: nil, entities: nil,
            views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil,
            quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil,
            summaryFromLanguage: nil, richMessage: nil))
    }

    func testOfflineSearchFindsStoredMessagesWithoutFinishingTheRequest() throws {
        let chat = try openAnna([message(1, in: anna, text: "Album"), message(2, in: anna, text: "other"), message(3, in: anna, text: "my album")])
        chat.context.account.network.mockConnectionStatus = .waitingForNetwork
        let search = ChatScreenHeaderLibrary.search(chat.chat.chatInteraction)
        var ids: [Int32] = []
        let read = (search.searchRequest("album", nil, nil, []) |> take(1) |> deliverOnMainQueue).start(next: { messages, cursor, total in
            ids = messages.map { $0.id.id }
            XCTAssertNil(cursor)
            XCTAssertEqual(total, 2)
        })
        defer { read.dispose() }
        XCTAssertTrue(chat.reach { ids == [3, 1] })
    }

    func testASearchOpenedDuringTheSlideKeepsTheCaret() throws {
        let chat = try openAnna(45), profile = LoomScreenHost()
        let beside = LoomPlatformView.openPage(document: try LoomCompiler.compile("state text = \"\"\nTextField(\"\", text: $text).id(\"field\")"), frame: CGRect(x: 0, y: 0, width: 200, height: 40), trust: .app)
        profile.readyOnce()
        chat.navigation.view.addSubview(beside)
        for (returning, searching, outside) in [(true, false, false), (true, true, false), (true, true, true), (false, false, false), (false, true, false), (false, true, true)] {
            if outside { chat.window.makeFirstResponder(nil) } else { XCTAssertTrue(beside.focusField(id: "field", selectAll: false)) }
            if returning {
                chat.navigation.push(profile, false)
                chat.navigation.back(animated: true)
            } else {
                chat.close()
                chat.push(anna, animated: true)
            }
            if outside { XCTAssertTrue(chat.reach { chat.navigation.isLocked } && beside.focusField(id: "field", selectAll: false)) } else { chat.chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: searching)) } }
            for sliding in [true, false] {
                XCTAssertTrue(chat.reach(within: 3) { chat.navigation.isLocked == sliding && chat.window.hasEditableTextResponder })
                chat.reach(within: 0.1) { false }
                XCTAssertEqual(chat.chat.isTextFocusOutsideInput, searching, "returning \(returning), outside \(outside), sliding \(sliding)")
            }
        }
    }

    func testThePreviewOfAChatHasTheCaretUntilItCloses() throws {
        let chat = try openAnna(3), field = chat.chat.genericView.inputView.textView.responder
        let page = LoomScreens.controller("chat.screen", environment: chat.context.chatEnvironment, account: chat.context, native: ["location": ChatLocation.peer(anna.id), "mode": ChatMode.preview])
        let preview = LoomNavigationHost(try XCTUnwrap(page as? LoomScreenController), chat.window)
        LoomScreens.present(preview, for: chat.window, style: .sheet.animated(false))
        XCTAssertTrue(chat.reach { preview.modal != nil && chat.window.focusTarget !== field })
        XCTAssertNil(chat.window.router.responderTargets(for: UITestBootstrap.key(116, [], characters: "", in: chat.window).loomEvent).first?(), "Page Up")
        preview.modal?.close()
        XCTAssertTrue(chat.reach { chat.window.focusTarget === field })
    }

    func testChatFillsATallWindow() throws {
        let chat = try openAnna((1 ... 200).map { message($0, in: anna, text: "\($0)") })
        chat.resize(width: 700, height: 2400)
        XCTAssertLessThan(NSMaxRange(chat.history.visibleRows()), chat.history.count)
        chat.close()
        chat.open(anna)
        XCTAssertLessThan(NSMaxRange(chat.history.visibleRows()), chat.history.count)
    }

    func testAMessageThatChangesWhileTheChatMovesToItIsShownWhole() throws {
        let chat = try openAnna(45)
        let texts = (1 ... 5).map { Array(repeating: "line", count: $0).joined(separator: "\n") }
        for (index, text) in (texts + [""]).enumerated() {
            let id = Int32(46 + index), media: [EngineRawMedia] = text.isEmpty ? [localTestPhoto(9_400_001)] : []
            chat.add([message(id, in: anna, flags: [], text: text, media: media)])
            XCTAssertTrue(chat.reach { chat.ids.last == id }, "\(index)")
            chat.write { $0.updateMessage(EngineMessage.Id(peerId: anna.id, namespace: cloud, id: id), update: { _ in .update(message(id, in: anna, flags: [.Failed], text: text, media: media)) }) }
            chat.assertRestsAtTheNewest("\(index)")
        }
    }

    func testTheLastOfSeveralMessagesIsShownWhole() throws {
        let chat = try openAnna(45)
        for id in 46 ... 50 as ClosedRange<Int32> {
            chat.add([message(id, in: anna)])
            XCTAssertTrue(chat.reach { chat.ids.last == id }, "\(id)")
        }
        chat.assertRestsAtTheNewest()
        for (index, count) in (1 ... 5).enumerated() {
            chat.type(Array(repeating: "line", count: count).joined(separator: "\n"), in: anna)
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.sent.count == index + 1 }, "\(count)")
            chat.assertRestsAtTheNewest("\(count)")
        }
    }

    func testAJumpArrivesAndLightsItsMessageUp() throws {
        let chat = try openAnna(45)
        for (index, target) in ([30, 20, 40, 15] as [Int32]).enumerated() {
            let lit = ChatHistoryPositionBridge.highlightStarts
            chat.jump(to: target, in: anna)
            if index == 3 { chat.add([message(46, in: anna)]) }
            chat.settle()
            XCTAssertTrue(chat.shown.contains(target), "\(target)")
            XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, lit + 1, "\(target)")
        }
    }

    func testAJumpToADateArrivesWhenAMessageComesOnTheWay() throws {
        let chat = try openAnna(45), date = ChatFocusTarget(messageId: EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 20), string: nil)
        let places = [false, true].map { arrives in
            chat.scrollAndSettle(by: -100_000)
            chat.chat.chatInteraction.focusMessageId(nil, date, .top(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: chat.history.contentInsets.top + 40))
            if arrives { chat.add([message(46, in: anna)]) }
            chat.settle()
            XCTAssertTrue(chat.shown.contains(20), "\(arrives)")
            return chat.top(20)
        }
        XCTAssertEqual(places[1], places[0], accuracy: 0.5)
    }

    func testTheButtonDownReachesTheNewestMessage() throws {
        let chat = try openAnna(45)
        for (index, distance) in ([300, 700, 1200] as [CGFloat]).enumerated() {
            let id = Int32(46 + index)
            chat.scrollAndSettle(by: distance)
            let anchor = try XCTUnwrap(chat.shown.first), top = chat.top(anchor)
            chat.add([message(id, in: anna)])
            chat.assertReachesAndSettles("\(index)") { chat.ids.last == id }
            XCTAssertEqual(chat.top(anchor), top, accuracy: 0.5, "\(index)")
            chat.chat.scrollup()
            XCTAssertTrue(chat.reach { chat.isPinned }, "\(index)")
            chat.assertRestsAtTheNewest("\(index)")
        }
    }

    #if !os(macOS)
    func testTheHomeKeyGoesToTheFirstMessageOnlyWhileTheFieldIsEmpty() throws {
        let chat = try openAnna()
        XCTAssertFalse(chat.shown.contains(1))
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "draft")) }
        chat.window.sendEvent(UITestBootstrap.key(115, [], characters: "", in: chat.window))
        chat.settle()
        XCTAssertTrue(chat.isPinned)
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState()) }
        chat.window.sendEvent(UITestBootstrap.key(115, [], characters: "", in: chat.window))
        chat.assertReachesAndSettles { chat.shown.contains(1) }
        XCTAssertEqual(chat.shown.min(), 1)
        XCTAssertEqual(chat.scroll.scrollOffset.y, 0, accuracy: 0.5)
    }

    func testTheEndKeyReturnsAPagedChatToTheNewestMessage() throws {
        let chat = try openAnna(45)
        chat.scrollAndSettle(by: 700)
        XCTAssertFalse(chat.isPinned)
        chat.window.sendEvent(UITestBootstrap.key(119, [], characters: "", in: chat.window))
        XCTAssertTrue(chat.reach { chat.isPinned })
        chat.assertRestsAtTheNewest()
    }
    #endif

    func testAPageMoveArrivesWhenARowChanges() throws {
        let chat = try openAnna(45)
        func page(changing: Bool) -> CGFloat {
            chat.scrollAndSettle(by: -100_000)
            chat.history.scrollPage(up: true)
            if changing {
                XCTAssertTrue(chat.reach { chat.distanceToNewest > 20 })
                chat.write { $0.updateMessage(EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 45), update: { _ in .update(message(45, in: anna, flags: [.Failed])) }) }
            }
            chat.settle()
            return chat.distanceToNewest
        }
        let whole = page(changing: false)
        XCTAssertGreaterThan(whole, 200)
        XCTAssertEqual(page(changing: true), whole, accuracy: 0.5)
        XCTAssertFalse(chat.isPinned)
    }

    func testTheReaderScrollsAwayFromAMovingChat() throws {
        let chat = try openAnna(45)
        let turns: [(OpenChat) -> Void] = [
            { chat in chat.list.scrollRows(in: "history.rows", to: chat.scroll.scrollOffset.y - 300, animated: false) },
            { $0.scroll(by: 300) },
            { $0.history.scrollPage(up: true) },
        ]
        for (index, turn) in turns.enumerated() {
            let id = Int32(46 + index * 2)
            chat.add([message(id, in: anna)])
            XCTAssertTrue(chat.reach { chat.ids.last == id }, "\(index)")
            turn(chat)
            chat.add([message(id + 1, in: anna)])
            chat.settle()
            XCTAssertGreaterThan(chat.distanceToNewest, 200, "\(index)")
            XCTAssertFalse(chat.isPinned, "\(index)")
            chat.scrollAndSettle(by: -100_000)
        }
    }

    func testDayNightSwitchRedrawsEachRowOnce() throws {
        let chat = try openAnna(45)
        var drawn: [AnyHashable: [HostedRowItem]] = [:]
        func note() {
            for row in chat.history.list where drawn[row.stableId]?.last !== row { drawn[row.stableId, default: []].append(row) }
        }
        note()
        showTheme(theme.colors.isDark ? dayClassicPalette : nightAccentPalette, bubbled: theme.bubbled)
        chat.reach(within: 1) { note(); return false }
        XCTAssertEqual(Set(drawn.values.map(\.count)), [2])
    }

    func testJumpToDateScrollsToTheFirstLoadedDay() throws {
        let chat = try openAnna(35)
        XCTAssertFalse(chat.shown.contains(1))
        chat.chat.chatInteraction.jumpToDate(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_060)))
        XCTAssertTrue(chat.reach { chat.shown.first == 1 })
    }

    func testJumpToDateLooksUpAPartiallyLoadedDay() throws {
        let chat = try openAnna()
        let view = try XCTUnwrap(chat.chat.historyView?.originalView)
        XCTAssertNotNil(view.earlierId)
        let first = try XCTUnwrap(view.entries.first?.message.timestamp)
        chat.chat.chatInteraction.jumpToDate(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(first))))
        XCTAssertTrue(chat.isWaiting(for: .date))
    }

    #if os(macOS)
    func testAWheelTurnTheListCannotUseIsHandedToItOnce() throws {
        showTheme(dayClassicPalette, bubbled: true)
        for count in [2, 60] as [Int32] {
            let chat = try makeChat(in: UITestBootstrap.environment()), group = channel(33, .group(.init(flags: [])))
            chat.seed([group, boris], (1 ... count).map { message($0, in: group, from: boris) })
            chat.open(group)
            let list = chat.list, page = try XCTUnwrap(chat.chat.genericView.loomHistoryList.pins.view), shouldScroll = list.shouldScroll
            guard case let .record(photo)? = page.value(of: "senderPhotos")?.asList?.last, let id = photo["id"]?.asString else { return XCTFail("\(count)") }
            let picture = try XCTUnwrap(page.pageRect(id: "photo:" + id))
            for (view, point) in [(list, CGPoint(x: list.bounds.midX, y: list.bounds.midY)), (page, CGPoint(x: picture.midX, y: picture.midY))] {
                var turns = 0
                list.shouldScroll = { turns += 1; return turns < 9 && shouldScroll?($0) != false }
                let place = view.convert(point, to: nil)
                XCTAssertTrue(chat.window.host(at: place) === view, "\(count)")
                view.scrollWheel(with: try WheelReplay.event(-40, at: place))
                XCTAssertTrue(1 ... 2 ~= turns, "\(count) messages: \(turns) turns")
            }
        }
    }
    #endif

    func testJumpToDateSearchesInsideATopic() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: .isForum, rights: .all)
        chat.seed([forum, boris], (1 ... 60).map { message($0, in: forum, from: boris, thread: 2) })
        chat.open(forum, topic: 2, mode: .thread(mode: .topic(origin: EngineMessage.Id(peerId: forum.id, namespace: cloud, id: 2))))
        XCTAssertFalse(chat.isWaiting(for: .date))
        chat.chat.chatInteraction.jumpToDate(Date(timeIntervalSince1970: 1_790_000_600))
        XCTAssertTrue(chat.isWaiting(for: .date))
    }

    func testUnreadHistoryOpensAtItsFinalPosition() throws {
        for (unread, pinned, tall) in [(1, true, true), (1, false, true), (1, true, false), (60, false, false), (60, true, false)] {
            let chat = try makeChat(), news = channel(64, .broadcast(.init(flags: [])))
            let text = String(repeating: "A long post\n", count: 80)
            chat.seed([news], (1 ... 120).map { message($0, in: news, tags: pinned && $0 == 110 ? .pinned : [], text: $0 == (tall ? 120 : 119) ? text : nil) }, unread: Int32(unread))
            chat.push(news)
            XCTAssertTrue(chat.reach { chat.chat.page?.didSetReady == true && !chat.history.isEmpty })
            func placement() throws -> [CGFloat] {
                let row = try XCTUnwrap(chat.history.list.firstIndex { $0 is ChatLoomUnreadRowItem })
                let scroll = chat.scroll, shown = try XCTUnwrap(chat.list.shownScroll(in: "history.rows")), offset = shown.offset
                XCTAssertFalse(shown.jumps)
                let top = scroll.contentLead + scroll.contentInsetTop + chat.history.listHeight - chat.history.rectOf(index: row).maxY - offset
                XCTAssertTrue(unread == 1 && !tall ? chat.isPinned && top > chat.history.frame.height / 2 : abs(top - scroll.contentInsetTop) <= 0.5, "\(top)")
                XCTAssertEqual(scroll.contentInsetTop, pinned ? 102 : 62)
                let message = try XCTUnwrap(chat.history.list.indices.last { $0 < row && chat.history.list[$0] is ChatHistoryMessageRow })
                let post = scroll.contentLead + scroll.contentInsetTop + chat.history.listHeight - chat.history.rectOf(index: message).maxY - offset
                XCTAssertEqual(post, top + chat.history.list[row].height, accuracy: 0.5)
                return [top, post, chat.history.contentInsets.top, chat.chat.chatInteraction.bottomInset.with { $0 }]
            }
            let first = try placement()
            chat.settle()
            XCTAssertEqual(try placement(), first)
        }
    }

    func testOpeningAtAMessageInAChannelOrTopicDoesNotScroll() throws {
        for (topic, restore) in [(nil, false), (Int64(2), false), (nil, true)] {
            let chat = try makeChat()
            let peer = topic == nil ? channel(65, .broadcast(.init(flags: []))) : channel(66, .group(.init(flags: [])), flags: .isForum, rights: .all)
            func id(_ value: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: peer.id, namespace: cloud, id: value) }
            chat.seed([peer, boris], (1 ... 120).map { message($0, in: peer, from: boris, thread: topic, tags: $0 == 110 ? .pinned : []) })
            if let topic { chat.setTopic(topic, "Topic", in: peer) }
            var target: Int32 = 48
            if restore {
                chat.open(peer)
                chat.scrollAndSettle(by: 1200)
                target = try XCTUnwrap(chat.chat.immediateScrollState()).messageIndex.id.id
                chat.close()
            }
            chat.push(peer, topic: topic, mode: topic == nil ? .history : .thread(mode: .topic(origin: id(2))), focus: restore ? nil : ChatFocusTarget(messageId: id(target)))
            XCTAssertTrue(chat.reach { chat.chat.page?.didSetReady == true && !chat.history.isEmpty })
            XCTAssertTrue(chat.shown.contains(target))
            let position = chat.top(target), inset = chat.history.contentInsets.top, lines = chat.history.positionBridge.engine.lines
            XCTAssertEqual(lines.bottomPx, lines.scale.px(Double(chat.history.frame.height - chat.chat.chatInteraction.bottomInset.with { $0 })))
            XCTAssertEqual(chat.list.shownScroll(in: "history.rows")?.jumps, false)
            chat.settle()
            XCTAssertEqual(chat.top(target), position, accuracy: 0.5)
            XCTAssertEqual(chat.history.contentInsets.top, inset)
        }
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
        chat.scrollAndSettle(by: 900)
        let anchor = chat.shown[chat.shown.count / 2], top = chat.top(anchor), above = chat.shown[0] - 1
        let changes: [(OpenChat) -> Void] = [
            { chat in chat.write { $0.updateMessage(EngineMessage.Id(peerId: anna.id, namespace: cloud, id: above), update: { _ in .update(message(above, in: anna, text: String(repeating: "Many more lines. ", count: 40))) }) } },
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
        chat.assertReachesAndSettles { chat.shown.last == 402 }
        chat.add([message(403, in: anna)])
        XCTAssertTrue(chat.reach { chat.shown.last == 403 })
    }

    func testChatFillsAHoleAroundTheVisibleRow() throws {
        let chat = try openAnna((Array(1 ... 340) + Array(361 ... 400)).map { message($0, in: anna) }, hole: 341 ... 360)
        XCTAssertEqual(chat.ids, Array(361 ... 400))
        chat.scrollAndSettle(by: 100_000)
        let anchor = try XCTUnwrap(chat.shown.last), top = chat.top(anchor)
        chat.write { transaction in
            _ = transaction.addMessages((341 ... 360).map { message($0, in: anna) }, location: .Random)
            transaction.closeHistoryRange(peerId: anna.id, threadId: nil, namespace: cloud, space: .everywhere, range: 341 ... 360)
        }
        chat.assertReachesAndSettles { chat.ids.contains(360) }
        XCTAssertTrue(chat.ids[0] < 361 && chat.ids == Array(chat.ids[0] ... chat.ids.last!), "\(chat.ids)")
        XCTAssertEqual(chat.top(anchor), top, accuracy: 0.5)
    }

    func testSearchLandsOnATopicMessageMissingFromTheStoredHistory() throws {
        let elsewhere = try makeChat(), chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: .isForum, rights: .all)
        func id(_ id: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: forum.id, namespace: cloud, id: id) }
        elsewhere.seed([forum, boris], [message(40, in: forum, from: boris, thread: 2)])
        chat.seed([forum, boris], (1 ... 300).filter { $0 != 40 }.map { message($0, in: forum, from: boris, thread: 2) })
        let missing = try XCTUnwrap(elsewhere.write { $0.getMessage(id(40)) }), deleted = try XCTUnwrap(chat.write { $0.getMessage(id(60)) })
        chat.open(forum, topic: 2, mode: .thread(mode: .topic(origin: id(2))))
        chat.chat.genericView.searchInteractions.jump(EngineMessage(missing), nil)
        chat.assertReachesAndSettles("\(chat.shown)", within: 5) { chat.shown.contains(40) }
        XCTAssertTrue(chat.shown.contains(40))
        var isDeleted = false
        let deletion = chat.context.engine.messages.deleteMessagesInteractively(messageIds: [deleted.id], type: .forLocalPeer).start(completed: { isDeleted = true })
        XCTAssertTrue(chat.reach { isDeleted })
        deletion.dispose()
        chat.chat.genericView.searchInteractions.jump(EngineMessage(deleted), nil)
        chat.reach(within: 0.6) { false }
        XCTAssertNil(chat.write { $0.getMessage(deleted.id) })
    }

    func testForumWithoutAPickedTopicWritesToGeneralUntilItCloses() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: [.isForum, .displayForumAsTabs])
        chat.seed([forum, boris], (1 ... 60).map { message($0, in: forum, from: boris, thread: Int64($0 % 2 + 1)) })
        chat.setTopic(1, "General", in: forum)
        chat.open(forum)
        XCTAssertEqual(chat.state.state, .normal)
        chat.setTopic(1, "General", in: forum, closed: true)
        XCTAssertTrue(chat.reach(within: 2) { chat.state.state != .normal })
        chat.setTopic(1, "General", in: forum)
        XCTAssertTrue(chat.reach(within: 2) { chat.state.state == .normal })
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "To General")) }
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.sent.first?.threadId == 1 })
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
            chat.assertReachesAndSettles("\(chat.ids)") { !chat.ids.isEmpty && chat.ids.allSatisfy { Int($0 % 2) == user } }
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
        chat.write { $0.setPeerThreadCombinedState(peerId: tabbed.id, state: EngineTestStoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: .init(timestamp: 0, threadId: 0, messageId: 1)))) }
        for topic in [Int64(1), 2] { chat.setTopic(topic, "Topic \(topic)", in: tabbed) }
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
        func answer(_ ids: [EnginePeer.Id]) {
            chat.write { transaction in
                let key = EngineDataBuffer(length: 8)
                key.setInt64(0, value: group([]).id.toInt64())
                let entry = EngineCodableEntry(CachedSendAsPeers(peerIds: ids, premiumRequiredPeerIds: [], timestamp: 1))!
                transaction.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSendAsPeers, key: key), entry: entry)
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
        let chat = try openAnna((1 ... 300).map { message($0, in: anna, tags: $0 % 15 == 0 ? .pinned : []) } + (1 ... 5).map { message($0, in: anna, namespace: Namespaces.Message.ScheduledCloud, flags: []) })
        XCTAssertTrue(chat.reach { chat.state.pinnedMessageId?.totalCount == 20 })
        chat.type("typed", in: anna)
        chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 300)) })
        chat.open(anna, mode: .pinned)
        XCTAssertEqual(chat.text, "")
        chat.chat.chatInteraction.requestMessageActionCallback(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 300), false, nil)
        XCTAssertTrue(chat.isWaiting(for: .buttonCallback))
        chat.close()
        XCTAssertEqual(chat.savedText(in: anna), "typed")
        XCTAssertNotNil(ChatUnfinishedEdits.state(in: .init(account: chat.context.peerId, peer: anna.id, thread: nil), of: chat.context.engine))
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
        let ads = (1 ... 3).map { id -> EngineRawMessage in
            let attribute = AdMessageAttribute(opaqueId: Data([UInt8(id)]), messageType: .sponsored, url: "https://t.me/telegram", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: true, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
            return makeChatTestMessage(stableId: 0, id: EngineMessage.Id(peerId: reader.id, namespace: Namespaces.Message.Local, id: 0), timestamp: .max - 1, flags: .Incoming, author: reader, text: "Ad \(id)", attributes: [attribute], peers: EngineSimpleDictionary([reader.id: reader as EngineRawPeer]))
        }
        let usual = ChatUIHooks.sponsoredHistory
        ChatUIHooks.sponsoredHistory = { _, _ in (.single((Int32(12), ads.map(EngineMessage.init))), LoomSponsoredActions(viewed: { _ in }, opened: { _, _ in }, removed: { _ in })) }
        defer { ChatUIHooks.sponsoredHistory = usual }
        chat.seed([reader], (1 ... 200).map { message($0, in: reader) })
        chat.open(reader)
        func inserted() -> [UInt8] { chat.history.list.compactMap { ($0 as? ChatHistoryMessageRow)?.message?.adAttribute?.opaqueId.first } }
        for _ in 0 ..< 12 where inserted().count < 2 { chat.scrollAndSettle(by: 700) }
        let before = inserted()
        XCTAssertGreaterThan(before.count, 1)
        chat.resize(width: 640, height: 700)
        XCTAssertEqual(inserted(), before)
    }

    private func smallFile() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0]).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    private func contactAndFileSends(_ schedule: ChatInteraction.Schedule? = nil) throws -> [(keepsReply: Bool, send: (ChatInteraction) -> Void)] {
        let file = try smallFile()
        return [(true, { $0.shareSelfContact(nil) }), (false, { $0.sendRecordingMediaObserved([MediaSenderContainer(path: file.path, isFile: true)], analyticsContext: $0.captureAnalyticsContext(), request: nil, schedule: schedule) })]
    }

    private func sendsWithoutTheText() throws -> [(ChatInteraction) -> Void] {
        let sticker = localTestFile(9, mime: "image/webp", attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)])
        let command = ChatInputCommand(peer: EnginePeer(anna), command: .init(text: "settings", description: ""))
        return try contactAndFileSends().map(\.send) + [{ $0.sendAppFile(sticker, false, nil, false, nil, nil, nil) }, { $0.sendCommand(command) }]
    }

    func testAnOfferStaysWithTheTextUntilTheTextIsSent() throws {
        let place = try XCTUnwrap(PlatformCoordinate(latitude: 1, longitude: 2))
        let location: (ChatInteraction) -> Void = { $0.sendLocation(place, nil) }
        for (index, send) in try (sendsWithoutTheText() + [location]).enumerated() {
            for text in ["abc", ""] {
                let chat = try openAnna(30), interaction = chat.chat.chatInteraction, carries = index == 4, label = "\(index) \(text)"
                chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
                chat.type(text, in: anna)
                interaction.update { $0.updatedInterfaceState { $0.withUpdatedSuggestPost(offer) } }
                let sent = { Set(chat.sent.map(\.id)).count }
                send(interaction)
                chat.assertReachesAndSettles(label) { sent() == 1 }
                XCTAssertEqual(chat.sent.first?.suggestPostAttribute?.amount, carries ? offer.amount : nil, label)
                XCTAssertEqual(chat.text, text, label)
                XCTAssertEqual(chat.state.interfaceState.suggestPost, (text == "abc" && !carries) || index == 0 ? offer : nil, label)
                guard text == "abc" else { continue }
                interaction.sendMessage(false, nil, nil)
                XCTAssertTrue(chat.reach { sent() == 2 && chat.text.isEmpty }, label)
                XCTAssertEqual(chat.sent.first { $0.text == "abc" }?.suggestPostAttribute?.amount, carries ? nil : offer.amount, label)
                XCTAssertNil(chat.state.interfaceState.suggestPost, label)
            }
        }
    }

    private func sendRemainingDraft(_ chat: OpenChat, text: String, forward: EngineMessage.Id) {
        XCTAssertEqual(chat.text, text)
        XCTAssertEqual(chat.savedText(in: anna), text)
        XCTAssertEqual(chat.forwards, [forward])
        XCTAssertEqual(chat.state.botMenu?.revealed, false)
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.sent.count == (text.isEmpty ? 2 : 3) && chat.forwards.isEmpty })
        XCTAssertEqual(chat.sent.filter { $0.text == "abc" }.count, text.isEmpty ? 0 : 1)
        XCTAssertEqual(chat.text, "")
    }

    func testContactsAndFilesLeaveTheTypedTextAndTheForward() throws {
        let replied = EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 6)
        let sends = try contactAndFileSends()
        for (keepsReply, send) in sends + [(keepsReply: true, send: sends[1].send)] {
            for text in ["abc", ""] {
                let chat = try openAnna(30), interaction = chat.chat.chatInteraction
                chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
                chat.type(text, forwarding: keepsReply ? [] : [forwarded], replyingTo: replied, in: anna)
                if keepsReply { interaction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds([forwarded]) } } }
                XCTAssertTrue(chat.reach { chat.state.interfaceState.forwardMessages.first?.id == forwarded })
                interaction.update { $0.updatingHeader { $0.botMenu = .init(commands: [], revealed: true, menuButton: .commands) } }
                send(interaction)
                chat.assertReachesAndSettles { chat.sent.count == 1 }
                XCTAssertEqual(chat.sent.first?.replyAttribute?.messageId, keepsReply ? nil : replied)
                if keepsReply { XCTAssertEqual(chat.chat.chatEscapeKeyAction(), .rejected) }
                XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, keepsReply ? replied : nil)
                XCTAssertEqual(chat.sent.count, 1)
                sendRemainingDraft(chat, text: text, forward: forwarded)
                XCTAssertEqual(chat.sent.compactMap { $0.replyAttribute?.messageId }, keepsReply ? [] : [replied])
                XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, keepsReply ? replied : nil)
            }
        }
    }

    func testAForwardAndAnArticleKeepEverythingThatWasChosenForThem() throws {
        let price = StarsAmount(value: 10, nanos: 0), daily = ChatInteraction.Schedule(date: Date(timeIntervalSinceNow: 3600), repeatPeriod: 86_400)
        let article = InstantPage(blocks: [.heading(text: .plain("News"), level: 1), .paragraph(.plain("an article"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        for (kind, count, stars, schedule) in [("paid forward", 2, price, nil), ("paid article", 1, price, nil), ("daily forward", 2, nil, daily), ("daily article", 1, nil, daily)] as [(String, Int, StarsAmount?, ChatInteraction.Schedule?)] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            DesktopSettingsBackend.open(interaction.context.engine)
            AccountPreferences(interaction.context.account.id.int64).toggleChannelMessagesMuted(anna.id)
            defer { DesktopSettingsBackend.close(interaction.context.account.id.int64) }
            chat.write { $0.updatePeerCachedData(peerIds: [anna.id], update: { _, _ -> EngineCachedPeerData? in stars == nil ? CachedChannelData().withUpdatedSendAsPeerId(boris.id) : CachedUserData().withUpdatedSendPaidMessageStars(stars) }) }
            XCTAssertTrue(chat.reach { chat.state.sendPaidMessageStars == stars }, kind)
            interaction.update { state in
                state.withUpdatedAlwaysPaidMessage(true).updatingHeader {
                    $0.starsState = .init(flags: [], balance: .init(value: 100, nanos: 0), subscriptions: [], canLoadMoreSubscriptions: false, transactions: [], canLoadMoreTransactions: false, isLoading: false)
                }
            }
            if count == 1 { interaction.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(.init(effect: effect, fromRect: nil)).withUpdatedSuggestPost(offer) } } }
            if count == 1 { interaction.setRichTextDraft(article, persist: false) } else { chat.type("abc", forwarding: [EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 5)], in: anna) }
            interaction.sendMessage(false, schedule, nil)
            let stored = { chat.everyMessage(in: anna, schedule == nil ? Namespaces.Message.Local : Namespaces.Message.ScheduledLocal) }
            XCTAssertTrue(chat.reach { stored().count == count }, kind)
            let sent = stored()
            XCTAssertEqual(sent.map(\.paidStarsAttribute?.stars), Array(repeating: stars, count: count), kind)
            XCTAssertEqual(sent.map(\.scheduleRepeatPeriod), Array(repeating: schedule?.repeatPeriod, count: count), kind)
            XCTAssertEqual(sent.map(\.muted), Array(repeating: true, count: count), kind)
            XCTAssertEqual(sent.map { $0.attributes.contains { ($0 as? SendAsMessageAttribute)?.peerId == boris.id } }, Array(repeating: stars == nil, count: count), kind)
            XCTAssertEqual(sent.contains { $0.suggestPostAttribute?.amount == offer.amount && $0.attributes.contains { $0 is EffectMessageAttribute } }, count == 1, kind)
            XCTAssertTrue(chat.state.messageEffect == nil && chat.state.interfaceState.suggestPost == nil, kind)
            guard schedule != nil else { continue }
            XCTAssertTrue(chat.reach { !chat.navigation.isLocked && chat.presented?.mode == .scheduled }, kind)
            chat.navigation.back(animated: false, checkHandler: false)
        }
        let chat = try openAnna(30)
        chat.type("", forwarding: [EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 999)], in: anna)
        chat.chat.chatInteraction.sendMessage(false, daily, nil)
        XCTAssertFalse(chat.reach(within: 2) { chat.presented?.mode == .scheduled })
    }

    func testABotCommandLeavesTheTypedTextAndTheForward() throws {
        for (typed, kept) in [("abc", "abc"), ("/st", ""), ("/st abc", "abc"), ("", "")] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.type(typed, forwarding: [forwarded], in: anna)
            if typed == "/st abc" { interaction.update { $0.withUpdatedEffectiveInputState($0.effectiveInput.withUpdatedRange(3 ..< 3)) } }
            interaction.update { $0.updatingHeader { $0.botMenu = .init(commands: [], revealed: true, menuButton: .commands) } }
            interaction.sendCommand(ChatInputCommand(peer: EnginePeer(anna), command: .init(text: "settings", description: "")))
            chat.assertReachesAndSettles { chat.sent.map(\.text) == ["/settings"] }
            sendRemainingDraft(chat, text: kept, forward: forwarded)
        }
    }

    func testTheLocationButtonOfABotSendsThePlaceToItsTopicAndThenClosesAOneTimeKeyboard() throws {
        LoomScreenIndex.added["location.picker"] = LoomScreenEntry(source: .binary(try LoomCompiler.compile("meta host = \"ChatUITests.OpenedGiftPage\"\nRect()").encoded()), header: LoomScreenHeader(id: "location.picker"))
        addTeardownBlock { (LoomScreenIndex.added["location.picker"], OpenedGiftPage.opened) = (nil, []) }
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), flags: .isForum, rights: .all), id = EngineMessage.Id(peerId: forum.id, namespace: cloud, id: 1)
        let button = ReplyMarkupButton(title: "Send location", titleWhenForwarded: nil, action: .requestMap, style: nil)
        chat.seed([forum, boris], [message(1, in: forum, from: boris, thread: 7, attributes: [ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.once], placeholder: nil)])])
        chat.setTopic(7, "Places", in: forum)
        chat.open(forum, topic: 7)
        var closed: EngineMessage.Id? { chat.state.interfaceState.messageActionsState.closedButtonKeyboardMessageId }
        chat.chat.chatInteraction.processBotKeyboard(with: try XCTUnwrap(chat.write { $0.getMessage(id) }))(button)
        XCTAssertNil(closed, "The keyboard stays until a place is sent")
        try XCTUnwrap(OpenedGiftPage.opened.last?.native("select", as: ((TelegramMediaMap) -> Void).self))(TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil))
        XCTAssertEqual(closed, id)
        var sent: [EngineRawMessage] { chat.everyMessage(in: forum, Namespaces.Message.Local) }
        XCTAssertTrue(chat.reach { sent.map(\.threadId) == [7] })
        XCTAssertEqual(sent.compactMap { $0.media.first as? TelegramMediaMap }.map(\.latitude), [25.2])
    }

    func testScheduledMessagesKeepTheRepeatAndThePreviewThatWereChosen() throws {
        applyMacEnglishStrings()
        LoomScreenIndex.added["app.date_picker"] = LoomScreenEntry(source: .binary(try LoomCompiler.compile("meta host = \"ChatUITests.OpenedGiftPage\"\nRect()").encoded()), header: LoomScreenHeader(id: "app.date_picker"))
        addTeardownBlock { (LoomScreenIndex.added["app.date_picker"], OpenedGiftPage.opened, OfflineRequests.received) = (nil, [], nil) }
        let chat = try openAnna(30), id = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.ScheduledCloud, id: 1), edits = Atomic<[Data]>(value: [])
        OfflineRequests.received = { request in if String(describing: request.metadata).contains("editMessage") { _ = edits.modify { $0 + [request.payload] } } }
        chat.add([message(1, in: anna, namespace: id.namespace, flags: [], attributes: [WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: true, isSafe: true)])])
        chat.open(anna, mode: .scheduled)
        let interaction = chat.chat.chatInteraction, scheduled = try XCTUnwrap(chat.write { $0.getMessage(id) }), local = Namespaces.Message.ScheduledLocal
        func pick() throws { try XCTUnwrap(OpenedGiftPage.opened.last?.native("selected", as: ((Date, Int32?) -> Void).self))(Date(timeIntervalSince1970: 1_900_000_000), 86_400) }
        var reschedule: ContextMenuItem?
        _ = chatMenuItems(for: scheduled, entry: nil, textLayout: nil, chatInteraction: interaction).start(next: { reschedule = $0.first { $0.title == "Re-schedule" } })
        XCTAssertTrue(chat.reach { reschedule != nil })
        reschedule?.handler?()
        try pick()
        XCTAssertTrue(chat.reach { edits.with { $0.map { $0[$0.startIndex + 6] & 1 } } == [1] })
        interaction.sendInlineResult(cats.0, cats.1)
        try pick()
        XCTAssertTrue(chat.reach { chat.everyMessage(in: anna, local).map(\.scheduleRepeatPeriod) == [86_400] })
    }

    func testAnInlineResultClearsItsQueryAndLeavesTheForwardUntilItsMessageIsGone() throws {
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        DesktopSettingsBackend.open(interaction.context.engine)
        AccountPreferences(interaction.context.account.id.int64).toggleChannelMessagesMuted(anna.id)
        defer { DesktopSettingsBackend.close(interaction.context.account.id.int64) }
        chat.type("@gif cat", forwarding: [forwarded], in: anna)
        interaction.sendInlineResult(cats.0, cats.1)
        XCTAssertTrue(chat.reach { chat.sent.map(\.text) == ["a cat"] })
        XCTAssertEqual(chat.sent.map(\.muted), [true])
        chat.settle()
        XCTAssertEqual(chat.text, "")
        XCTAssertEqual(chat.savedText(in: anna), "")
        XCTAssertEqual(chat.forwards, [forwarded])
        func id(_ id: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: id) }
        chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
        chat.type("abc", forwarding: [forwarded, id(6)], replyingTo: id(40), in: anna)
        chat.add([message(40, in: anna)])
        for (gone, left) in [(5, [40, 6]), (40, [nil, 6]), (6, [nil])] as [(Int32, [Int32?])] {
            chat.delete(anna, [gone])
            XCTAssertTrue(chat.reach { chat.text == "abc" && chat.state.interfaceState.composerMessageIds.map { $0?.id } == left && chat.state.interfaceState.replyMessage?.id.id == left[0] }, "\(gone)")
        }
        addTeardownBlock { OfflineRequests.received = nil }
        for (text, reply) in [("not answered", id(41)), ("not on the server", nil)] {
            chat.type(text, replyingTo: id(41), in: anna)
            XCTAssertEqual(chat.reach(within: 1) { chat.state.interfaceState.replyMessageId == nil }, reply == nil)
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.sent.first?.text == text && chat.sent.first?.replyAttribute?.messageId == reply }, text)
            OfflineRequests.received = { $0.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: ""), info: .init(timestamp: 0, networkType: 0, duration: 0)))) }
        }
    }

    func testASendLeavesAnEditAndTheTextUnderIt() throws {
        for (index, send) in try sendsWithoutTheText().enumerated() {
            let suggested = ChatInterfaceState.ChannelSuggestPost(amount: nil, date: nil, mode: .suggest(EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 30)))
            for (edit, post, stays) in [("new words", nil, true), ("/new", nil, true), ("/new words", nil, true), ("", nil, index == 0), ("new words", suggested, index == 0), ("new words", offer, true), ("", offer, index == 0)] as [(String, ChatInterfaceState.ChannelSuggestPost?, Bool)] {
                let chat = try openAnna(30), interaction = chat.chat.chatInteraction, label = "\(index) \(edit) \(String(describing: post?.mode))"
                chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
                chat.type("abc", forwarding: [forwarded], in: anna)
                var deleted: [EngineMessage.Id] = []
                interaction.deleteMessages = { ids, _ in deleted += ids }
                let edited = try chat.shownMessage(30)
                let input = ChatTextInputState(inputText: edit)
                interaction.update {
                    $0.updatedInterfaceState {
                        $0.withEditMessage(edited).withUpdatedInputState(edit == "/new words" ? input.withUpdatedRange(4 ..< 4) : input)
                            .withUpdatedSuggestPost(post)
                    }
                }
                send(interaction)
                chat.assertReachesAndSettles(label) { chat.sent.count == 1 }
                XCTAssertEqual(chat.state.interfaceState.editState?.message.id, stays ? edited.id : nil, label)
                XCTAssertEqual(chat.state.interfaceState.editState?.inputState.inputText, stays ? edit : nil, label)
                XCTAssertEqual(chat.forwards, [forwarded], label)
                XCTAssertEqual(deleted, [], label)
                XCTAssertEqual(chat.state.interfaceState.suggestPost, stays || post == offer ? post : nil, label)
                XCTAssertEqual(chat.text, "abc", label)
                XCTAssertEqual(chat.sent.count, 1, label)
            }
        }
    }

    func testATextFromOutsideBecomesTheDraftAndLeavesAnEdit() throws {
        let text = ChatTextInputState(inputText: "from outside")
        for (action, draft, forwards) in [
            (.forward(messageIds: [forwarded], text: nil, behavior: .automatic), "abc", [forwarded]),
            (.forward(messageIds: [forwarded], text: text, behavior: .automatic), "from outside", [forwarded]),
            (.inputText(text: text, behavior: .automatic), "from outside", [])
        ] as [(ChatInitialAction, String, [EngineMessage.Id])] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction, edited = try chat.shownMessage(30)
            chat.type("abc", in: anna)
            interaction.update { $0.updatedInterfaceState { $0.withEditMessage(edited).withUpdatedInputState(ChatTextInputState(inputText: "changed")) } }
            interaction.invokeInitialAction(action: action)
            XCTAssertEqual(chat.state.interfaceState.editState?.inputState.inputText, "changed")
            XCTAssertEqual(chat.text, draft)
            XCTAssertEqual(chat.forwards, forwards)
        }
    }

    func testAnythingSentRightAfterATextStillClearsTheText() throws {
        let place = try XCTUnwrap(PlatformCoordinate(latitude: 1, longitude: 2))
        let sends = try sendsWithoutTheText() + [{ $0.sendLocation(place, nil) }, { $0.sendInlineResult(cats.0, cats.1) }]
        for (index, send) in sends.enumerated() {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
            chat.type("abc", forwarding: [forwarded], in: anna)
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.sent.contains { $0.text == "abc" } || chat.chat.nextTransaction.with { $0 != nil } }, "\(index)")
            send(interaction)
            chat.assertReachesAndSettles("\(index)") { chat.sent.count == 3 }
            XCTAssertEqual(chat.text, "", "\(index)")
            XCTAssertEqual(chat.forwards, [], "\(index)")
            XCTAssertEqual(chat.sent.filter { $0.text == "abc" }.count, 1, "\(index)")
        }
    }

    func testAnInlineResultForAWelcomeMessageStaysOutOfTheGroup() throws {
        let chat = try openAnna(1), welcome = AssistantContents(.welcomeMessages)
        chat.push(anna, mode: .customChatContents(contents: welcome))
        chat.chat.chatInteraction.sendInlineResult(cats.0, cats.1)
        XCTAssertEqual([welcome.enqueued.count, chat.everyMessage(in: anna, Namespaces.Message.Local).count], [1, 0])
    }

    func testTextForASavedMessageGoesOnlyAfterAQuestion() throws {
        let chat = try openAnna(1), message = try chat.shownMessage(1), typed = ChatTextInputState(inputText: "abc"), present = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = present }
        var answers: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, answer in answers.append(answer) }
        let steps: [(ChatInterfaceState) -> ChatInterfaceState] = [{ $0 }, { $0.updatedEditState { _ in .init(message: message) } }, { $0.withUpdatedInputState(typed) }, { $0.updatedEditState { _ in .init(message: message, state: typed) } }]
        for kind in [.welcomeMessages, .greetingMessageInput, .awayMessageInput, .quickReplyMessageInput(shortcut: "a")] as [ChatCustomContentsKind] {
            for (index, step) in steps.enumerated() {
                chat.push(anna, mode: .customChatContents(contents: AssistantContents(kind)))
                let editor = chat.chat, isShown = { ChatController<LoomMediaTestContext>.binding(chat.navigation.controller) === editor }
                XCTAssertTrue(chat.reach(isShown))
                editor.chatInteraction.update { $0.updatedInterfaceState(step) }
                for button in index < 2 ? [] : ["cancel", "ok"] {
                    chat.navigation.back(animated: false)
                    XCTAssertTrue(isShown() && answers.count == 1 && editor.chatInteraction.presentation.effectiveInput == typed, "\(kind) \(index)")
                    answers.popLast()?(["button": .string(button)])
                    XCTAssertEqual(isShown(), button == "cancel", "\(kind) \(index)")
                }
                if index < 2 { chat.navigation.back(animated: false) }
                XCTAssertTrue(!isShown() && answers.isEmpty, "\(kind) \(index)")
            }
        }
    }

    func testAReplyWrittenAfterSomethingScheduledKeepsItsMessage() throws {
        let ids = [5, 6].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }, file = localTestFile(9, mime: "audio/ogg", attributes: []), schedule = ChatInteraction.Schedule(date: Date(timeIntervalSinceNow: 3600))
        for send in try [{ $0.sendMedias([file], ChatTextInputState(), false, nil, false, schedule, false, nil, false) }, contactAndFileSends(schedule)[1].send] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.type("", replyingTo: ids[0], in: anna)
            send(interaction)
            send(interaction)
            XCTAssertTrue(chat.reach { chat.state.interfaceState.replyMessageId == nil && chat.write { transaction in
                (1 ... 2).map { transaction.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.ScheduledLocal, id: $0))?.replyAttribute?.messageId }
            } == [ids[0], ids[0]] })
            if chat.navigation.controller !== chat.chat { chat.navigation.back(animated: false, checkHandler: false) }
            chat.type("abc", replyingTo: ids[1], in: anna)
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.sent.count == 1 })
            XCTAssertEqual(chat.sent.first?.replyAttribute?.messageId, ids[1])
        }
    }

    func testPartlyLoadedForwardsKeepTheReplyUnderneath() throws {
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        let ids = [5, 6].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }, reply = try chat.shownMessage(29)
        chat.type("abc", replyingTo: reply.id, in: anna)
        let first = try chat.shownMessage(5)
        interaction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds(ids).withUpdatedForwardMessages([first]) } }
        guard case let .record(facts) = ChatInputView.sendFacts(from: chat.state) else { return XCTFail() }
        XCTAssertEqual(facts["forwardCount"], .int(2))
        XCTAssertEqual(interaction.forSending.interfaceState.forwardMessageIds, ids)
        XCTAssertNil(interaction.forSending.interfaceState.replyMessageId)
        let slow = interaction.forSending.updatingHeader { $0.slowMode = SlowMode() }
        XCTAssertFalse(slow.updatedInterfaceState { $0.withUpdatedForwardMessages([]) }.abilityToSend)
        let pair = [first, try chat.shownMessage(6)]
        for album in [false, true] {
            let messages = album ? pair.map { $0.withUpdatedGroupingKey(7) } : pair
            let pending = slow.updatedInterfaceState { $0.withUpdatedInputState(.init()).withUpdatedForwardMessages([messages[0]]) }
            XCTAssertFalse(pending.abilityToSend)
            XCTAssertEqual(pending.updatedInterfaceState { $0.withUpdatedForwardMessages(messages) }.abilityToSend, album)
        }
        interaction.sendMessage(false, nil, nil)
        chat.assertReachesAndSettles { chat.sent.count == 3 && chat.forwards.isEmpty }
        XCTAssertEqual(chat.sent.map(\.text).sorted(), (["abc"] + ids.map { message($0.id, in: anna).text }).sorted())
        XCTAssertTrue(chat.sent.allSatisfy { $0.replyAttribute == nil })
        XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, reply.id)
    }

    func testWhatIsTypedRightAfterASendStaysInTheField() throws {
        let ids = [5, 6].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }
        let link = ("https://example.org/rig", TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Pending(0, "https://example.org/rig")))
        for (forwards, isReply, page) in [([], false, nil), (ids, true, nil), (ids, true, link), (ids, false, link)] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.type("abc", forwarding: forwards, in: anna)
            let reply = isReply ? try chat.shownMessage(29) : nil
            XCTAssertTrue(chat.reach { chat.state.interfaceState.forwardMessages.count == forwards.count })
            interaction.setupReplyMessage(reply, reply.map { .init(messageId: $0.id, quote: nil, innerSubject: nil) })
            interaction.update { $0.updatedUrlPreview(page) }
            guard case let .record(facts) = ChatInputView.sendFacts(from: chat.state) else { return XCTFail() }
            XCTAssertEqual(facts["forwardCount"], .int(isReply ? 0 : forwards.count))
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.chat.nextTransaction.with { $0 != nil } })
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: "abc next ")) } }
            chat.assertReachesAndSettles { chat.sent.count == (isReply ? 1 : forwards.count + 1) }
            XCTAssertEqual(chat.text, " next ")
            XCTAssertEqual(chat.sent.filter { $0.text == "abc" }.map { $0.replyAttribute?.messageId }, [reply?.id])
            XCTAssertEqual(chat.forwards, isReply ? forwards : [])
        }
    }

    func testTheAIEditorSendsWithSoundAndTheChosenEffect() throws {
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        interaction.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(.init(effect: effect, fromRect: nil)) } }
        chat.chat.alwaysUseAISettings = ChatAIEditorSettings(kind: .fix)
        interaction.applyAIEditorDraft(ChatTextInputState(inputText: "abc").excludingAnalytics.excludingAnalytics, send: true)
        XCTAssertTrue(chat.reach { chat.sent.map { message in !message.muted && message.attributes.contains { $0 is EffectMessageAttribute } } == [true] })
    }

    func testAMessageSentRightAfterAnotherOneGoesOutToo() throws {
        for isPressedTwice in [false, true] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.type("abc", replyingTo: EngineMessage.Id(peerId: anna.id, namespace: cloud, id: 5), in: anna)
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedMessageEffect(.init(effect: effect, fromRect: nil)) } }
            let send = { interaction.sendMessage(false, nil, chat.state.messageEffect) }
            send()
            if isPressedTwice { send() }
            let field = ChatTextInputState(inputText: chat.text + "next")
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(field) } }
            send()
            chat.assertReachesAndSettles { chat.sent.count == 2 }
            let sent = chat.sent.sorted { $0.id.id < $1.id.id }
            XCTAssertEqual(sent.map(\.text), ["abc", "next"])
            XCTAssertEqual(sent.map { $0.attributes.contains { $0 is ReplyMessageAttribute } }, [true, false])
            XCTAssertEqual(sent.map { $0.attributes.contains { $0 is EffectMessageAttribute } }, [true, false])
            XCTAssertEqual(chat.text, "")
        }
    }

    func testANewTextInTheClearedFieldAndItsReplyOutliveTheMessageBeforeThem() throws {
        for (next, goesOut) in [("next", false), ("next", true), ("ab", false), ("ab", true)] {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction, replies = [5, 6].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }
            chat.type("abc", replyingTo: replies[0], in: anna)
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.chat.nextTransaction.with { $0 != nil })
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: "")) } }
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: next)).withUpdatedReplyMessageId(.init(messageId: replies[1], quote: nil, innerSubject: nil)) } }
            if goesOut { interaction.sendMessage(false, nil, nil) }
            chat.assertReachesAndSettles { chat.sent.count == (goesOut ? 2 : 1) }
            let sent = chat.sent.sorted { $0.id.id < $1.id.id }
            XCTAssertEqual(sent.map(\.text), goesOut ? ["abc", next] : ["abc"])
            XCTAssertEqual(sent.map { $0.attributes.lazy.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first }, goesOut ? replies : [replies[0]])
            XCTAssertEqual(chat.text, goesOut ? "" : next)
            XCTAssertEqual(chat.state.interfaceState.replyMessageId?.messageId, goesOut ? nil : replies[1])
        }
    }

    func testATextRightAfterAContactOrAFileGoesOutToo() throws {
        for (_, send) in try contactAndFileSends() {
            let chat = try openAnna(30), interaction = chat.chat.chatInteraction
            chat.context.myPeer = makeChatTestUser(id: chat.context.peerId, firstName: "Me")
            send(interaction)
            XCTAssertTrue(chat.reach { chat.sent.count == 1 || chat.chat.nextTransaction.with { $0 != nil } })
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: "abc")) } }
            interaction.sendMessage(false, nil, nil)
            chat.assertReachesAndSettles { chat.sent.count == 2 }
            XCTAssertEqual(chat.sent.max { $0.id.id < $1.id.id }?.text, "abc")
            XCTAssertEqual(chat.text, "")
        }
    }

    func testASecondMessageWaitsInSlowMode() throws {
        let chat = try makeChat(), group = channel(62, .group(.init(flags: .slowModeEnabled)))
        chat.seed([group], (1 ... 30).map { message($0, in: group) })
        chat.write { $0.updatePeerCachedData(peerIds: [group.id], update: { _, _ in CachedChannelData().withUpdatedSlowModeTimeout(30) }) }
        chat.open(group)
        let interaction = chat.chat.chatInteraction
        XCTAssertNotNil(chat.state.slowMode)
        chat.type("abc", in: group)
        for text in ["abc", "abcnext"] {
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: text)) } }
            interaction.sendMessage(false, nil, nil)
        }
        chat.assertReachesAndSettles { chat.sent.count == 1 }
        XCTAssertEqual(chat.sent.map(\.text), ["abc"])
        XCTAssertEqual(chat.text, "next")
    }

    func testAnEditOpenedRightAfterATextIsClosedByIt() throws {
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        let edited = try chat.shownMessage(30)
        chat.type("abc", in: anna)
        interaction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.chat.nextTransaction.with { $0 != nil } })
        interaction.update { $0.updatedInterfaceState { $0.withEditMessage(edited) } }
        chat.assertReachesAndSettles { chat.sent.count == 1 }
        XCTAssertNil(chat.state.interfaceState.editState)
    }

    func testALinkIsSentAsTheFileItPointsTo() throws {
        let manager = FileManager.default, folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), account = try sharedCardAccount().account
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        for (name, isFile) in [("notes.txt", true), ("clip.mp4", false), ("cat.webp", false)] {
            let link = folder.appendingPathComponent(name)
            try Data("1234".utf8).write(to: folder.appendingPathComponent("real-" + name))
            try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "real-" + name)
            var sent: EngineRawMedia?
            Sender.generateMedia(for: MediaSenderContainer(path: link.path, isFile: isFile), account: account, isSecretRelated: false, runQueue: nil).start(next: { sent = $0.0 }).dispose()
            let file = try XCTUnwrap(sent as? TelegramMediaFile, name)
            let copied = file.resource as? LocalFileReferenceMediaResource, video = file.resource as? LocalFileVideoMediaResource
            XCTAssertEqual((copied?.localFilePath ?? video?.path).flatMap { engineFileSize($0) }, 4, name)
            XCTAssertEqual(copied?.size, video == nil ? 4 : nil, name)
            XCTAssertEqual(file.fileName, name)
        }
    }

    func testTheAutoDeleteTimerLeavesTheTypedText() throws {
        let chat = try makeChat()
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(70)), creationDate: 0, regularPeerId: anna.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: 60)
        func incoming(_ ids: ClosedRange<Int32>) -> [EngineTestStoreMessage] { ids.map { message($0, in: secret, from: anna, namespace: Namespaces.Message.SecretIncoming) } }
        chat.seed([secret, anna], incoming(1 ... 30))
        chat.write { $0.setPeerChatState(secret.id, state: SecretChatState(role: .creator, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: 60)) }
        chat.open(secret)
        let interaction = chat.chat.chatInteraction
        chat.type("abc", in: secret)
        interaction.setChatMessageAutoremoveTimeout(60)
        interaction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.sent.map(\.text) == ["abc"] && chat.text.isEmpty })
        chat.type("def", in: secret)
        interaction.setChatMessageAutoremoveTimeout(60)
        chat.add(incoming(31 ... 31))
        chat.assertReachesAndSettles { chat.ids.contains(31) }
        XCTAssertEqual(chat.text, "def")
        interaction.setChatMessageAutoremoveTimeout(3600)
        chat.assertReachesAndSettles { chat.sent.count == 2 }
        XCTAssertEqual(chat.text, "def")
        XCTAssertEqual(chat.savedText(in: secret), "def")
    }

    func testALetterInTheSameLineDoesNotLayOutTheChatAgain() throws {
        let chat = try openAnna(30), view = chat.chat.genericView
        var layouts = 0
        view.screenHost.onEvent = { name, _ in layouts += name == "anchor" ? 1 : 0 }
        for letter in "letters" {
            view.inputView.textView.inputView.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        XCTAssertEqual(chat.text, "letters")
        XCTAssertLessThan(layouts, 14)
    }

    func testAnUpdateOfTheScreenThatChangesNothingDoesNotLayOutTheChatAgain() throws {
        let chat = try openAnna(30), view = chat.chat.genericView
        chat.settle()
        var layouts = 0
        view.screenHost.onEvent = { name, _ in layouts += name == "anchor" ? 1 : 0 }
        view.view.needsLayout = true
        view.view.layoutSubtreeIfNeeded(); view.view.updateNow()
        XCTAssertEqual(layouts, 0)
        for turn in 0 ..< 16 {
            if turn >= 8 { view.bubblesView.connectionStatus = turn.isMultiple(of: 2) ? .online(proxyAddress: nil) : .waitingForNetwork }
            view.bubblesView.hasBackButton.toggle()
            view.bubblesView.hasBackButton.toggle()
            view.view.onHostLayout?()
            XCTAssertFalse(view.bubblesView.awaitsLayout)
        }
        XCTAssertEqual(layouts, 0)
        view.movePanels(animated: false)
        XCTAssertEqual(layouts, 1)
        view.view.setFrameSize(NSSize(width: view.frame.width - 40, height: view.frame.height))
        view.view.layoutSubtreeIfNeeded(); view.view.updateNow()
        XCTAssertGreaterThan(layouts, 1)
        view.layoutOnce {
            view.inputView.document.scheduleSync()
            view.inputView.updateInterface(with: chat.chat.chatInteraction)
            XCTAssertTrue(view.inputView.document.syncScheduled)
        }
        XCTAssertFalse(view.inputView.document.syncScheduled)
    }

    func testTheNewestMessageStaysAboveAFieldThatANarrowWindowMakesTaller() throws {
        let chat = try openAnna(30), view = chat.chat.genericView
        func inset(width: CGFloat) -> CGFloat {
            chat.resize(width: width, height: 700)
            chat.assertRestsAtTheNewest()
            return chat.chat.chatInteraction.bottomInset.with { $0 }
        }
        chat.type("We meet at the old boat house by the lake on Friday evening, bring the map with you", in: anna)
        let line = inset(width: 900), lines = inset(width: 420)
        XCTAssertGreaterThan(lines, line)
        view.inputView.inputDidUpdateLayout(animated: false)
        XCTAssertEqual(chat.chat.chatInteraction.bottomInset.with { $0 }, lines)
        XCTAssertEqual(inset(width: 900), line)
    }

    func testTheChatSendsTheNextTextAfterAForwardThatCouldNotGo() throws {
        let file = localTestFile(9, mime: "application/pdf", attributes: [.FileName(fileName: "a.pdf")]), files = [5, 6].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }
        for (text, gone, banned, sent) in [("", [5, 6], nil, []), ("abc", [5, 6], nil, ["abc"]), ("", [5], nil, ["6"]), ("", [], .banSendFiles, []), ("abc", [], .banSendFiles, [])] as [(String, [Int32], TelegramChatBannedRightsFlags?, [String])] {
            let chat = try makeChat(), interaction = { chat.chat.chatInteraction }, group = channel(71, .group(.init(flags: [])), banned: banned), label = "\(text) \(gone) \(banned != nil)"
            chat.seed([group, anna], (1 ... 30).map { message($0, in: group, from: anna) } + [5, 6].map { message($0, in: anna, text: "\($0)", media: [file]) })
            chat.open(group)
            chat.type(text, forwarding: files, in: group)
            chat.delete(anna, gone)
            interaction().sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { !interaction().isPreparingForwardSend && chat.sent.map(\.text) == sent }, label)
            if banned != nil { XCTAssertEqual([chat.text] + chat.forwards.map { "\($0.id)" }, [text, "5", "6"], label) }
            chat.type("note", in: group)
            interaction().sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.sent.map(\.text) == ["note"] + sent }, label)
        }
    }

    func testAMessageDeletedElsewhereLeavesTheSelection() throws {
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        let ids = [5, 6, 8].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }
        interaction.update { $0.withSelectionState().withSelectedMessages(ids) }
        chat.settle()
        chat.delete(anna, [6])
        XCTAssertTrue(chat.reach { chat.state.selectionState?.selectedIds == [ids[0], ids[2]] })
    }

    func testCheckedMessagesTakeThePlaceOfTheSelectedText() throws {
        let chat = try openAnna(30), board = MemoryPasteboard(), platform = Platform.current, list = chat.chat.genericView.loomHistoryList.list
        let row = try XCTUnwrap(chat.history.list.lazy.compactMap { $0 as? ChatCompactTextItem }.first), text = try XCTUnwrap(list.drawnTarget(for: row)?.selectables.first?.layout)
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(platform); selectManager.removeAll() }
        text.selectedRange.range = NSMakeRange(0, 1)
        selectManager.add(range: text.selectedRange.range, layout: text, stableId: row.stableId, index: 0)
        chat.chat.chatInteraction.update { $0.withSelectionState().withSelectedMessages([27, 28].map { EngineMessage.Id(peerId: anna.id, namespace: cloud, id: $0) }) }
        chat.settle()
        XCTAssertFalse(text.hasSelectText)
        selectManager.copy()
        XCTAssertTrue(chat.reach { board.string(forType: .string)?.contains("27") == true }, board.string(forType: .string) ?? "")
    }

    func testAStickerSendsTheTextAndTheForwardOnlyWhenItGoesNow() throws {
        let sticker = localTestFile(9, mime: "image/webp", attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)])
        let chat = try openAnna(30), interaction = chat.chat.chatInteraction
        chat.type("abc", forwarding: [forwarded], in: anna)
        interaction.sendAppFile(sticker, false, nil, false, nil, nil, .init(date: Date(timeIntervalSinceNow: 3600)))
        chat.assertReachesAndSettles { chat.write { $0.getTopPeerMessageId(peerId: anna.id, namespace: Namespaces.Message.ScheduledLocal) } != nil }
        XCTAssertEqual(chat.sent.count, 0)
        XCTAssertEqual(chat.text, "abc")
        XCTAssertEqual(chat.forwards, [forwarded])
        interaction.sendAppFileObserved(sticker, true, nil, false, nil, nil, nil, effect: effect, analyticsContext: interaction.captureAnalyticsContext())
        XCTAssertTrue(chat.reach { chat.sent.count == 3 && chat.forwards.isEmpty })
        XCTAssertEqual(chat.sent.filter(\.muted).map(\.text).sorted(), ["", message(5, in: anna).text, "abc"])
        XCTAssertEqual(chat.sent.filter { $0.attributes.contains { $0 is EffectMessageAttribute } }.map(\.text), [""])
        XCTAssertEqual(chat.text, "")
    }
}
