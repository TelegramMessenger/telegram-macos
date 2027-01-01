#if canImport(AppKit)
import AppKit
#endif
import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import FoundationUtils; import Colors
import XCTest
@testable import ChatHeaderPanels
@testable import ChatInputPanel
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func makeLoomContext() throws -> LoomMediaTestContext {
        let account = try sharedCardAccount()
        return LoomMediaTestContext(account: account.account, accountManager: account.accountManager)
    }

    func testChatCoordinatorMountsTheStockScreenAndUnreadIndicators() throws {
        let context = try makeLoomContext()
        let frame = NSRect(x: 16, y: 20, width: 600, height: 420)
        let window = UITestBootstrap.window(size: CGSize(width: 640, height: 480)); defer { window.close() }
        context.playbackWindow = window
        let parent = LoomHostView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        window.show(parent)
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        var hits: [String] = []
        interaction.mentionPressed = { hits.append("mention tap") }; interaction.clearMentions = { hits.append("mention hold") }
        interaction.reactionPressed = { hits.append("reaction tap") }; interaction.pollVotePressed = { hits.append("poll tap") }
        interaction.clearReactions = { hits.append("reaction hold") }
        let chat = ChatControllerView(frame: frame, chatInteraction: interaction)
        parent.addSubview(chat.view)
        chat.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chat.view === chat.screenHost.view && chat.window === window && chat.view.frame == frame)
        XCTAssertTrue(chat.history.view.superview === chat.view && chat.history.view.nextResponder === chat.view && chat.responder === chat.inputView.responder)
        XCTAssertTrue(chat.view.backgroundToken == "clear" && !chat.view.acceptsFocus && chat.view.layer?.masksToBounds == false)
        if #available(macOS 14.0, *) { XCTAssertFalse(chat.view.clipsToBounds) }
        XCTAssertTrue(chat.view.subviews.allSatisfy { $0.autoresizingMask.isEmpty || $0.frame == chat.view.bounds })
        let nativeAX = Platform.accessibilityTreeEnabled
        defer { Platform.accessibilityTreeEnabled = nativeAX }
        Platform.accessibilityTreeEnabled = false
        #if canImport(AppKit)
        XCTAssertNil(chat.view.accessibilityParent())
        #endif
        Platform.accessibilityTreeEnabled = nativeAX

        let size = NSSize(width: 610, height: 430)
        chat.view.setFrameSize(size); chat.view.needsLayout = true; chat.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chat.view.frame == NSRect(origin: frame.origin, size: size) && chat.screenHost.slots.viewportFrame == NSRect(origin: .zero, size: size) && chat.history.view.superview === chat.view)

        XCTAssertEqual(chat.history.view.frame, size.bounds)
        XCTAssertTrue(chat.view.subviews.allSatisfy { $0.autoresizingMask.isEmpty || $0.frame == size.bounds })
        chat.view.setFrameSize(NSSize(width: 610, height: 400)); chat.updateLayout("panels")
        XCTAssertEqual(chat.history.view.frame, NSRect(x: 0, y: 0, width: 610, height: 400))
        #if canImport(AppKit)
        XCTAssertEqual(chat.history.view.layer?.animationKeys()?.isEmpty, false)
        #endif
        chat.view.setFrameSize(size); chat.updateLayout()
        XCTAssertEqual(chat.history.view.frame, size.bounds)

        chat.show(unread: .init(messages: 4, mentions: 1, reactions: 2, pollVotes: 3))
        let nav = chat.view
        nav.updateNow()
        let ids = ["nav.mentions", "nav.reactions", "nav.pollVotes"]
        let buttons = try ids.map { try XCTUnwrap(nav.element(id: $0)) }
        func planned() -> [CGPoint] {
            guard case let .record(chrome)? = chat.screenPlan()?["chrome"] else { return [] }
            return (chrome["nav"]?.asList ?? []).map { guard case let .record(button) = $0 else { return .zero }; return CGPoint(x: button.number("x"), y: button.number("y")) }
        }
        XCTAssertEqual(buttons.map { nav.rect(of: $0).origin }, planned())
        for button in buttons {
            nav.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, arguments: [])
            nav.runtime.perform(action: try XCTUnwrap(button.style.onLongPress), on: button, arguments: [])
            let r = nav.rect(of: button)
            XCTAssertTrue(ChatInputRecordingPanel.containsNavigationHit(in: nav, at: CGPoint(x: r.midX, y: r.midY)) && button.style.accessibilityRole == "button")
        }
        XCTAssertFalse(ChatInputRecordingPanel.containsNavigationHit(in: nav, at: CGPoint(x: 10, y: 150)))
        func heard(_ point: CGPoint, by view: LoomPlatformView) -> AnyObject? {
            view.accessibilityHitTest(window.convertPoint(toScreen: nav.convert(point, to: nil))) as AnyObject?
        }
        #if canImport(AppKit)
        for r in buttons.map({ nav.rect(of: $0) }) {
            XCTAssertEqual((heard(CGPoint(x: r.midX, y: r.midY), by: nav) as? NSAccessibilityProtocol)?.accessibilityRole(), .button)
        }
        #endif
        let row = CGPoint(x: 10, y: 150), typing = chat.inputView.textFieldContainer
        let field = typing.rect(typing.bounds, toHost: nav), middle = CGPoint(x: field.midX, y: field.midY)
        XCTAssertNotNil(heard(row, by: chat.history.view))
        XCTAssertTrue(heard(row, by: nav) === heard(row, by: chat.history.view))
        XCTAssertNotNil(heard(middle, by: typing))
        XCTAssertTrue(heard(middle, by: nav) === heard(middle, by: typing))
        for size in [NSSize(width: 420, height: 380), NSSize(width: 560, height: 460), size] {
            interaction.update { size.width == 420 ? $0.withSelectionState() : $0.withoutSelectionState() }
            chat.view.setFrameSize(size); chat.view.needsLayout = true; chat.view.layoutSubtreeIfNeeded(); nav.updateNow()
            XCTAssertEqual(buttons.map { nav.rect(of: $0).origin }, planned())
            XCTAssertEqual(chat.history.contentInsets.top, chat.screenPlan()?.number("content"))
            for r in buttons.map({ nav.rect(of: $0) }) {
                XCTAssertTrue(ChatInputRecordingPanel.isNavigationHit(in: window, at: nav.convert(NSPoint(x: r.midX, y: r.midY), to: nil)))
            }
        }
        XCTAssertEqual(hits, ["mention tap", "mention hold", "reaction tap", "reaction hold", "poll tap", "reaction hold"])
        chat.view.onHostLayout = nil
        chat.show(unread: .init(messages: 5, mentions: 2, reactions: 4, pollVotes: 6))
        nav.updateNow()
        XCTAssertTrue(chat.isPlaced, "new buttons over the chat are not a new layout of the chat")
        for (id, button) in zip(ids, buttons) { XCTAssertTrue(nav.element(id: id) === button) }
        chat.show(unread: .init())
        nav.updateNow()
        for id in ids { XCTAssertNil(nav.element(id: id)) }
    }

    func testForumSidebarAndMenuButtonsReachTheChat() throws {
        let page = UITestBootstrap.page(), context = try makeLoomContext(), frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = UITestBootstrap.window(size: frame.size); defer { window.close() }
        context.playbackWindow = window
        let chat = ChatControllerView(frame: frame, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history))
        window.show(chat.view)
        var opened: [Bool] = [], menus = 0
        chat.onForumSidebarToggle = { opened.append($0) }
        chat.bubblesView.menuContextMenu = { menus += 1; return nil }
        func update(sidebar: Bool, inherited: Bool = false) -> Bool {
            chat.updateMonoforumState(state: .vertical, items: [], threadId: nil, sidebarMode: sidebar, inherited: inherited, available: true, animated: false)
        }
        func tap(_ id: String) throws {
            let button = try XCTUnwrap(chat.view.element(id: id), id)
            chat.view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, arguments: [])
        }
        XCTAssertTrue(chat.view.element(id: "cluster|forum") == nil && !update(sidebar: true))
        XCTAssertTrue(chat.bubblesView.showsForumSidebarButton && !chat.forumSidebarOpen)
        try tap("cluster|forum"); XCTAssertTrue(chat.forumSidebarOpen)
        try tap("cluster|forum"); XCTAssertFalse(chat.forumSidebarOpen)
        XCTAssertTrue(update(sidebar: true, inherited: true) && chat.forumSidebarOpen)
        XCTAssertTrue(!update(sidebar: false) && !chat.forumSidebarOpen && !chat.bubblesView.showsForumSidebarButton && chat.view.element(id: "cluster|forum") == nil)
        XCTAssertEqual(opened, [true, false, true, false])
        try tap("cluster|menu"); XCTAssertEqual(menus, 1)
        page.pageSession = ForumSidebarSession(context: context, page: page, directory: true)
        page.onEvent?("listen", [])
        window.set(.All, nil, with: chat, priority: .modal) { _ in menus += 1; return .invoked }
        XCTAssertTrue(window.router.key(try XCTUnwrap(UITestBootstrap.key(36, [], in: window).loomEvent), isKeyWindow: { true }) == .invoked && menus == 2)
    }

    func testCancelMemberTokenAndHeaderStackKeyStability() throws {
        let search = ChatSearchView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        var requests: [String] = []
        search.onSearch = { if $0 == "searchText" { requests.append($1.request) } }
        search.initToken()
        func press(_ key: String) { XCTAssertTrue(search.presentationView.handleTaking("fieldKey", [.string(key)]), key) }
        func inset() -> Double? { search.presentationView.value(of: "tokensWidth")?.asFiniteDouble }
        press("delete")
        XCTAssertEqual(search.tokenState, .none)
        search.setString("lab report"); search.initToken(); search.setString("Ali"); requests.removeAll()
        search.completeToken("Alice")
        XCTAssertGreaterThan(try XCTUnwrap(inset()), 0)
        XCTAssertEqual(requests, ["lab report"])
        search.presentationView.updateNow()
        let clear = try XCTUnwrap(search.presentationView.element(id: "search-clear"))
        search.presentationView.runtime.perform(action: try XCTUnwrap(clear.style.onTap), on: clear, arguments: [])
        XCTAssertTrue(search.tokenState == .none && search.query == "lab report" && inset() == 0)
        search.initToken(); search.setString("Bo")
        press("escape")
        XCTAssertTrue(search.tokenState == .none && search.query == "lab report")

        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let window = UITestBootstrap.window(size: bounds.size, deferred: false)
        context.playbackWindow = window
        defer { context.playbackWindow = nil; window.close() }
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let chat = ChatControllerView(frame: bounds, chatInteraction: interaction), header = chat.header
        func update(_ state: ChatHeaderState, animated: Bool) {
            header.updateState(state, animated: animated, width: bounds.width - 24)
            chat.updateLayout()
        }
        func keys() -> [String] {
            guard case let .record(stack)? = chat.view.runtime.value(of: "stack") else { return [] }
            return (stack["slots"]?.asList ?? []).compactMap { guard case let .record(slot) = $0 else { return nil }; return slot["key"]?.asString }
        }
        var state = ChatHeaderState(main: .addContact(block: false, autoArchived: false))
        state.translate = .init(canTranslate: true, translate: false, from: "en", to: "fr", paywall: false, result: [:])
        update(state, animated: false)
        let first = keys()
        XCTAssertEqual(first.count, 2)
        XCTAssertTrue(chat.view.subviews.allSatisfy { $0.autoresizingMask.isEmpty || $0.frame == chat.view.bounds })
        state.main = .addContact(block: true, autoArchived: true); update(state, animated: true)
        XCTAssertEqual(keys(), first)
        state.main = .report(autoArchived: true, status: nil); update(state, animated: true)
        let report = keys()
        XCTAssertTrue(report.count == 2 && report.first != first.first && report.last == first.last)
        state.translate = nil; update(state, animated: true)
        XCTAssertEqual(keys(), Array(report.prefix(1)))
        update(.init(main: .none), animated: true)
        XCTAssertTrue(keys().isEmpty)

        let match = makeChatTestMessage(stableId: 1, id: .init(peerId: context.peerId, namespace: 0, id: 1), timestamp: 1, text: "team")
        for edit in ["team", "", "other", "dismiss"] {
            var jumps = 0, reply: DispatchWorkItem?
            let actions = ChatSearchInteractions(jump: { _, _ in jumps += 1 }, cancel: {}, searchRequest: { _, _, _, _ in
                Signal { subscriber in
                    reply = DispatchWorkItem { subscriber.putNext(([match], nil, 1)) }
                    return EmptyDisposable
                }
            })
            update(.init(main: .search(actions, nil, "team", nil, nil, .peer(context.peerId))), animated: false)
            let controller = try XCTUnwrap(header.searchController)
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reply != nil }, object: nil)], timeout: 5)
            let queued = try XCTUnwrap(reply)
            DispatchQueue.global().async(execute: queued)
            XCTAssertEqual(queued.wait(timeout: .now() + 2), .success)
            if edit == "dismiss" { update(.init(main: .none), animated: false) }
            else if edit != "team" { controller.searchView.setString(edit) }
            let drained = expectation(description: "queued reply")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 2)
            XCTAssertEqual(jumps, edit == "team" ? 1 : 0, "after editing to '\(edit)'")
            update(.init(main: .none), animated: false)
        }
    }

    func testPaidMessagesPanelFollowsTheOpenDirectMessagesTopic() throws {
        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let window = UITestBootstrap.window(size: bounds.size)
        context.playbackWindow = window; defer { context.playbackWindow = nil; window.close() }
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(30))
        let channel = makeChatTestChannel(id: channelId, title: "Direct", info: .group(.init(flags: [])), flags: [.isMonoforum])
        let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        let chat = ChatControllerView(frame: bounds, chatInteraction: interaction)
        func open(_ id: Int64, _ name: String, stars: Int64) throws -> LoomRecord {
            let payer = EnginePeer(user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), name: name))
            interaction.update { $0.updatingHeader {
                ($0.peer, $0.mainPeer) = (channel, channel)
                $0.monoforumState = .vertical
                $0.removePaidMessageFeeData = .init(peer: payer, amount: StarsAmount(value: stars, nanos: 0))
            } }
            chat.updateHeader(interaction.presentation, false)
            guard case let .record(parts)? = chat.view.runtime.value(of: "parts") else { return [:] }
            let panels = parts.values.compactMap { value -> LoomRecord? in
                guard case let .record(panel) = value, panel["targetId"] != nil else { return nil }
                return panel
            }
            XCTAssertEqual(panels.count, 1)
            return try XCTUnwrap(panels.first)
        }
        for (id, name, stars) in [(Int64(31), "Ada", Int64(10)), (32, "Grace", 10), (32, "Grace", 25)] {
            let panel = try open(id, name, stars: stars)
            XCTAssertEqual(panel["targetId"]?.asString, String(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)).toInt64()))
            XCTAssertEqual(panel["scopeId"]?.asString, String(channelId.toInt64()))
            XCTAssertEqual(panel["peerTitle"]?.asString, name)
            XCTAssertEqual(panel["amount"]?.asFiniteDouble, Double(stars))
        }
        window.contentView?.addSubview(chat.view); chat.updateLayout()
        let away = NSPoint(x: -999, y: -999)
        func placesAgain(_ change: () -> Void) -> Bool {
            change()
            chat.inputView.updateFrame(NSRect(origin: away, size: NSSize(width: 10, height: 10)), motion: .null)
            chat.updateHeader(interaction.presentation, false)
            return chat.inputView.frame.origin != away
        }
        XCTAssertFalse(placesAgain {}, "A header update that changes nothing placed the chat again")
        XCTAssertTrue(placesAgain { interaction.update { $0.updatingHeader { $0.removePaidMessageFeeData = nil } } }, "pinned panel")
        XCTAssertFalse(placesAgain { interaction.update { $0.updatedHistory(count: 1, keyboard: nil) } }, "history that arrives only refreshes the header")
        XCTAssertFalse(chat.bubblesView.awaitsLayout)
    }
}
