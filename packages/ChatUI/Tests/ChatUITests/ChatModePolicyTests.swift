import Foundation; import TelegramCore; import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors; import Localization; import XCTest; import InputDataUI; import ChatModeTypes
import TelegramContext
@testable import ChatInputPanel
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testEscapeOffersTheDockedPickerItsSearchBeforeClosingTheSidebar() throws {
        final class Picker: LoomController, WindowPanes {
            let offersEmoji = true
            var showsEmoji = true { didSet { moved?(showsEmoji) } }
            var searching = true
            var moved: ((Bool) -> Void)?
            func focusEmoji(_ visible: Bool, animated: Bool) { showsEmoji = visible }
            func setTopics(owner: LoomScreenHost, page: LoomScreenHost?, open: Bool) {}
            override func escapeKeyAction() -> KeyHandlerResult {
                guard searching else { return .rejected }
                searching = false
                return .invoked
            }
        }
        let opened = try openAnna(1), picker = Picker()
        let context = opened.context, chat = opened.chat
        context.bindings = AccountContextBindings(rootNavigation: context.bindings.rootNavigation, entertainment: { picker })
        context.bindings.panes = picker
        chat.chatInteraction.update { $0.withToggledSidebarShown(true) }
        picker.moved = { [weak chat] shown in chat?.chatInteraction.update { $0.withToggledSidebarShown(shown) } }
        func smile() throws -> Value? { try LoomRecordFields(chat.genericView.inputView.document.planningRuntime.value(of: "fieldSlots"))["selectEntertainment"] }
        XCTAssertEqual(chat.chatEscapeKeyAction(), .invoked)
        XCTAssertFalse(picker.searching)
        XCTAssertTrue(picker.showsEmoji)
        XCTAssertEqual(chat.chatEscapeKeyAction(), .invoked)
        XCTAssertFalse(picker.showsEmoji)
        XCTAssertEqual(try smile(), .bool(false))
        chat.chatInteraction.toggleSidebar()
        XCTAssertEqual(try smile(), .bool(true))
    }

    func testScheduledAndSwitchInlineChatsLeaveTheStackAndOnlySwitchInlineBacksOutWithCancel() throws {
        let context = try sharedCardAccount(), peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), fallbackId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))
        let plain = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
        XCTAssertFalse(plain.showsNavigationBack); XCTAssertFalse(plain.removeAfterDisapper); XCTAssertNotEqual(plain.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        let scheduled = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["mode": ChatMode.scheduled]) as! LoomScreenController
        XCTAssertTrue(scheduled.removeAfterDisapper); XCTAssertNotEqual(scheduled.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        let switchInline = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
        ChatController<MediaModeTestContext>.binding(switchInline)?.switchInlineReturn = ChatSwitchInlineReturn(peerId: fallbackId, mode: .history)
        XCTAssertTrue(switchInline.removeAfterDisapper); XCTAssertEqual(switchInline.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        ChatController<MediaModeTestContext>.binding(switchInline)?.switchInlineReturn = nil; XCTAssertFalse(switchInline.removeAfterDisapper)
    }
    func testChatListReplacesRootInstantlyWhileInChatLinkPushesAndPopsWithTransition() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window(size: CGSize(width: 800, height: 600), deferred: false)
        let first = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10)).toInt64()))]) as! LoomScreenController, second = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11)).toInt64()))]) as! LoomScreenController, linked = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(12)).toInt64())), "additional": .bool(true)]) as! LoomScreenController
        let h1 = LoomScreenHost(), h2 = LoomScreenHost(), hLink = LoomScreenHost()
        var styles: [ViewControllerStyle] = []
        [h2, hLink].forEach { $0.hostedTransition = { _, style, out in if !out { styles.append(style) } } }
        let primary = [ObjectIdentifier(h1): ChatController<MediaModeTestContext>.binding(first)?.isPrimaryChat == true, ObjectIdentifier(h2): ChatController<MediaModeTestContext>.binding(second)?.isPrimaryChat == true, ObjectIdentifier(hLink): ChatController<MediaModeTestContext>.binding(linked)?.isPrimaryChat == true]
        XCTAssertTrue(primary[ObjectIdentifier(h1)] == true && primary[ObjectIdentifier(h2)] == true && primary[ObjectIdentifier(hLink)] == false)
        let nav = LoomNavigationHost(LoomScreenHost(), window) { primary[ObjectIdentifier($0)] == true }
        nav.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 800, height: 600)); window.mount(nav.view); nav.viewDidAppear(false); [h1, h2, hLink].forEach { $0.readyOnce() }
        defer { nav.viewWillDisappear(false); window.orderOut(nil) }
        nav.push(h1, false); nav.push(h2, true); XCTAssertTrue(nav.hasPageMotion && nav.stack.count == 2 && nav.controller === h2 && styles == [.none])
        nav.push(hLink, true); XCTAssertTrue(nav.stack.count == 3 && nav.controller === hLink && styles == [.none, .push])
        let deadline = Date().addingTimeInterval(1); while nav.isLocked && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)); window.showChanges() }
        nav.back(animated: true); XCTAssertTrue(nav.stack.count == 2 && nav.controller === h2 && styles == [.none, .push, .pop], "\(nav.stack.count) \(styles) \(nav.isLocked)")
    }
    func testTheModePolicyDocumentAnswersTheSwiftHost() throws {
        let returns = ChatModePolicy.output(["kind": .string("switchInline"), "fallback": .string(ChatModePolicy.modeName(.pinned)), "buttons": .list([.record(["username": .string("gif"), "query": .string("cats")])])])
        guard case let .list(entries)? = returns, entries.count == 1, case let .record(entry) = entries[0] else { return XCTFail("one return expected, got \(String(describing: returns))") }
        XCTAssertEqual(entry["text"]?.asString, "@gif cats"); XCTAssertEqual(entry["mode"]?.asString, "history")
        XCTAssertEqual(ChatModePolicy.output(["kind": .string("scheduledButton")])?.asString, ChatUI.L.chat.scheduledInlineButtonError)
    }
    func testChatModePairsAndThreadFlags() {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)); func mid(_ id: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: id) }; func thread(_ mode: ReplyThreadMode) -> ChatMode { .thread(mode: mode) }
        let saved = thread(.saved(origin: mid(1))), savedMessages = thread(.savedMessages(origin: mid(1))), topic = thread(.topic(origin: mid(1))), replies = thread(.replies(origin: mid(1))), comments = thread(.comments(origin: mid(2))), linkA = ChatCustomLinkContent(link: "https://a", name: "A", text: .init(inputText: "a")), linkB = ChatCustomLinkContent(link: "https://b", name: "B", text: .init(inputText: "b"))
        let modes: [ChatMode] = [.history, .scheduled, .pinned, .preview, .customLink(contents: linkA), saved, savedMessages, topic, replies, comments]
        for (i, left) in modes.enumerated() { for (j, right) in modes.enumerated() { XCTAssertEqual(left.isValueEqual(to: right), i == j) } }; XCTAssertTrue(ChatMode.customLink(contents: linkA).isValueEqual(to: .customLink(contents: linkB)) && ChatMode.customLink(contents: linkB).isValueEqual(to: .customLink(contents: linkA)))
        XCTAssertFalse(thread(.saved(origin: mid(1))).isValueEqual(to: thread(.saved(origin: mid(2)))) || thread(.savedMessages(origin: mid(1))).isValueEqual(to: thread(.savedMessages(origin: mid(2)))) || topic.isValueEqual(to: replies) || ChatMode.history.isThreadMode || ChatMode.preview.isSavedMode || ChatMode.scheduled.isTopicMode || ChatMode.pinned.isSavedMessagesThread); XCTAssertTrue(saved.isSavedMode && saved.isThreadMode && !saved.isSavedMessagesThread && !saved.isTopicMode && savedMessages.isSavedMessagesThread && !savedMessages.isSavedMode && !savedMessages.isThreadMode && topic.isTopicMode && !topic.isThreadMode && replies.isThreadMode && comments.isThreadMode)
        let contentsA = AssistantContents(.aiAssistant(title: "A", status: "a")), contentsB = AssistantContents(.searchHashtag(hashtag: "b", onlyMy: true)), customA = ChatMode.customChatContents(contents: contentsA), customB = ChatMode.customChatContents(contents: contentsB); XCTAssertTrue(customA.isValueEqual(to: customB) && customB.isValueEqual(to: customA)); for mode in modes { XCTAssertFalse(customA.isValueEqual(to: mode) || mode.isValueEqual(to: customA)) }
    }
}
