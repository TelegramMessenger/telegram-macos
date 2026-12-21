import AppKit; import Postbox; import TelegramCore; import LoomAppKit; import FoundationUtils; import Colors; import Localization; import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testScheduledAndSwitchInlineChatsLeaveTheStackAndOnlySwitchInlineBacksOutWithCancel() throws {
        let context = try sharedCardAccount(), peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), fallbackId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))
        let plain = ChatController.makePage(context: context, chatLocation: .peer(peerId))
        XCTAssertFalse(plain.showsNavigationBack); XCTAssertFalse(plain.removeAfterDisapper); XCTAssertNotEqual(plain.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        let scheduled = ChatController.makePage(context: context, chatLocation: .peer(peerId), mode: .scheduled)
        XCTAssertTrue(scheduled.removeAfterDisapper); XCTAssertNotEqual(scheduled.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        let switchInline = ChatController.makePage(context: context, chatLocation: .peer(peerId))
        ChatController<MediaModeTestContext>.binding(switchInline)?.switchInlineReturn = ChatSwitchInlineReturn(peerId: fallbackId, mode: .history)
        XCTAssertTrue(switchInline.removeAfterDisapper); XCTAssertEqual(switchInline.navigationBackTitle, translate(key: "Navigation.Cancel", []))
        ChatController<MediaModeTestContext>.binding(switchInline)?.switchInlineReturn = nil; XCTAssertFalse(switchInline.removeAfterDisapper)
    }

    func testChatListReplacesRootInstantlyWhileInChatLinkPushesAndPopsWithTransition() throws {
        let context = try sharedCardAccount(), window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        let first = ChatController.makePage(context: context, chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10)))), second = ChatController.makePage(context: context, chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11)))), linked = ChatController.makePage(context: context, chatLocation: .peer(PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(12))), additional: true)
        let h1 = LoomScreenHost(), h2 = LoomScreenHost(), hLink = LoomScreenHost()
        var styles: [ViewControllerStyle] = []
        [h2, hLink].forEach { $0.hostedTransition = { _, style, out in if !out { styles.append(style) } } }
        let primary = [ObjectIdentifier(h1): ChatController<MediaModeTestContext>.binding(first)?.isPrimaryChat == true, ObjectIdentifier(h2): ChatController<MediaModeTestContext>.binding(second)?.isPrimaryChat == true, ObjectIdentifier(hLink): ChatController<MediaModeTestContext>.binding(linked)?.isPrimaryChat == true]
        XCTAssertTrue(primary[ObjectIdentifier(h1)] == true && primary[ObjectIdentifier(h2)] == true && primary[ObjectIdentifier(hLink)] == false)
        let nav = LoomNavigationHost(LoomScreenHost(), window) { primary[ObjectIdentifier($0)] == true }
        nav.loadViewIfNeeded(window.contentLayoutRect); window.contentView?.addSubview(nav.view); nav.viewDidAppear(false); [h1, h2, hLink].forEach { $0.readyOnce() }
        defer { nav.viewWillDisappear(false); window.orderOut(nil) }
        nav.push(h1, false); nav.push(h2, true)
        XCTAssertTrue(nav.hasPageMotion && nav.stack.count == 2 && nav.controller === h2 && styles == [.none])
        nav.push(hLink, true)
        XCTAssertTrue(nav.stack.count == 3 && nav.controller === hLink && styles == [.none, .push])
        let deadline = Date().addingTimeInterval(1); while nav.isLocked && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        nav.back(animated: true)
        XCTAssertTrue(nav.stack.count == 2 && nav.controller === h2 && styles == [.none, .push, .pop])
    }

    func testTheModePolicyDocumentAnswersTheSwiftHost() throws {
        let returns = ChatModePolicy.output(["kind": .string("switchInline"), "fallback": .string(ChatModePolicy.modeName(.pinned)), "buttons": .list([.record(["username": .string("gif"), "query": .string("cats")])])])
        guard case let .list(entries)? = returns, entries.count == 1, case let .record(entry) = entries[0] else { return XCTFail("one return expected, got \(String(describing: returns))") }
        XCTAssertEqual(entry["text"]?.asString, "@gif cats"); XCTAssertEqual(entry["mode"]?.asString, "history")
        XCTAssertEqual(ChatModePolicy.output(["kind": .string("scheduledButton")])?.asString, ChatUI.L.chat.scheduledInlineButtonError)
    }
}
