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
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import FoundationUtils; import Colors
import XCTest
@testable import ChatHeaderPanels
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func makeLoomContext() throws -> LoomMediaTestContext {
        let account = try sharedCardAccount()
        return LoomMediaTestContext(account: account.account, accountManager: account.accountManager)
    }

    func testChatCoordinatorMountsTheStockScreenAndUnreadIndicators() throws {
        UITestBootstrap.install()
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
        XCTAssertNil(chat.view.accessibilityParent())  // the hook of LoomAppKit's hosts; the portable host's parent is its superview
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
            XCTAssertTrue(ChatScreenLoomHost.containsNavigationHit(in: nav, at: CGPoint(x: r.midX, y: r.midY)) && button.style.accessibilityRole == "button")
        }
        XCTAssertFalse(ChatScreenLoomHost.containsNavigationHit(in: nav, at: CGPoint(x: 10, y: 150)))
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
                XCTAssertTrue(ChatScreenLoomHost.isRecordingNavigationHit(in: window, at: nav.convert(NSPoint(x: r.midX, y: r.midY), to: nil)))
            }
        }
        XCTAssertEqual(hits, ["mention tap", "mention hold", "reaction tap", "reaction hold", "poll tap", "reaction hold"])
        chat.show(unread: .init(messages: 5, mentions: 2, reactions: 4, pollVotes: 6))
        nav.updateNow()
        for (id, button) in zip(ids, buttons) { XCTAssertTrue(nav.element(id: id) === button) }
        chat.show(unread: .init())
        nav.updateNow()
        for id in ids { XCTAssertNil(nav.element(id: id)) }
    }

    func testForumSidebarAndMenuButtonsReachTheChat() throws {
        UITestBootstrap.install()
        let context = try makeLoomContext(), frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = UITestBootstrap.window(size: frame.size); defer { window.close() }
        context.playbackWindow = window
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let chat = ChatControllerView(frame: frame, chatInteraction: interaction)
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
        XCTAssertNil(chat.view.element(id: "cluster|forum"))
        XCTAssertFalse(update(sidebar: true))
        XCTAssertTrue(chat.bubblesView.showsForumSidebarButton && !chat.forumSidebarOpen)
        try tap("cluster|forum"); XCTAssertTrue(chat.forumSidebarOpen)
        try tap("cluster|forum"); XCTAssertFalse(chat.forumSidebarOpen)
        XCTAssertTrue(update(sidebar: true, inherited: true) && chat.forumSidebarOpen)
        XCTAssertFalse(update(sidebar: false))
        XCTAssertTrue(!chat.forumSidebarOpen && !chat.bubblesView.showsForumSidebarButton && chat.view.element(id: "cluster|forum") == nil)
        XCTAssertEqual(opened, [true, false, true, false])
        try tap("cluster|menu"); XCTAssertEqual(menus, 1)
    }

    func testCancelMemberTokenAndHeaderStackKeyStability() throws {
        UITestBootstrap.install()
        let search = ChatSearchView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        var requests: [String] = []
        search.searchInteractions = SearchInteractions({ _, _ in }, { requests.append($0.request) })
        search.initToken(); search.setString("Al"); requests.removeAll()
        search.cancelSearch()
        XCTAssertTrue(search.tokenState == .from(query: "", complete: false) && requests == ["", ""])
        XCTAssertTrue(search.field.onEditCommand?(.deleteBackward) == true)
        XCTAssertTrue(search.tokenState == .none && requests == ["", "", ""])
        search.completeToken("Alice")
        XCTAssertGreaterThan(search.placeholderTextInset, search.startTextInset)
        search.setString("report"); requests.removeAll()
        search.cancelSearch(); XCTAssertTrue(search.tokenState == .from(query: "Alice", complete: true) && requests == [""])
        search.cancelSearch(); XCTAssertEqual(search.tokenState, .from(query: "", complete: false))
        search.cancelSearch(); XCTAssertTrue(search.tokenState == .none && search.placeholderTextInset == search.startTextInset && requests == ["", "", ""])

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
    }

    func testPaidMessagesPanelFollowsTheOpenDirectMessagesTopic() throws {
        UITestBootstrap.install()
        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let window = UITestBootstrap.window(size: bounds.size)
        context.playbackWindow = window
        defer { context.playbackWindow = nil; window.close() }
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(30))
        let channel = makeChatTestChannel(id: channelId, title: "Direct", info: .group(.init(flags: [])), flags: [.isMonoforum])
        let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        let chat = ChatControllerView(frame: bounds, chatInteraction: interaction)
        func open(_ id: Int64, _ name: String, stars: Int64) throws -> LoomRecord {
            let payer = EnginePeer(user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), name: name))
            interaction.update { $0.updatingHeader {
                $0.peer = channel
                $0.mainPeer = channel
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
            XCTAssertEqual(panel["targetId"]?.asString, String(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)).toInt64()))
            XCTAssertEqual(panel["scopeId"]?.asString, String(channelId.toInt64()))
            XCTAssertEqual(panel["peerTitle"]?.asString, name)
            XCTAssertEqual(panel["amount"]?.asFiniteDouble, Double(stars))
        }
    }

    func testClosingGroupSearchRemovesTheResultsPopup() throws {
        UITestBootstrap.install()
        installChatHeaderPanelsHooksIfNeeded()
        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let container = LoomHostView(frame: bounds), window = UITestBootstrap.window(size: bounds.size); defer { window.close() }
        context.playbackWindow = window; window.show(container)
        let viewport = bounds, screen = try XCTUnwrap(ChatScreenLoomHost(context: context, frame: bounds, chatTheme: theme, page: nil))
        let root = screen.view, slots = screen.slots
        container.addSubview(root)
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(19))
        let group = makeChatTestGroup(id: peerId, title: "Group", participantCount: 2)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), name: "Sender")
        let query = "meeting"
        let message = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                          flags: [.Incoming], author: author, text: "Team meeting tomorrow", peers: SimpleDictionary([peerId: group, author.id: author]))
        let location = ChatLocation.peer(peerId), interaction = ChatInteraction(chatLocation: location, context: context, mode: .history)
        interaction.update { $0.updatingHeader { $0.peer = group } }
        var searchResult = SearchMessagesResultState("", [])
        interaction.updateSearchRequest = { searchResult = $0 }
        let header = ChatHeaderController(interaction)
        let bar = ChatHeaderBubblesView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: ChatHeaderBubblesView.totalHeight), chatInteraction: interaction, scene: screen.header)
        header.glassStack = bar
        let document = bar.headerDocument, layout = try XCTUnwrap(ChatScreenLoomLayout(view: root))
        func place() {
            let facts = ChatScreenFacts(w: bounds.width, h: bounds.height, windowHeight: bounds.height, shadowX: 0, shadowWidth: bounds.width, overflow: 0, barHeight: bar.frame.height, inset: 0, border: 1, panels: header.facts.panels, animated: header.facts.animated, inputHeight: 50, hasHistory: true, selecting: false, assistant: false, recording: false, blur: false, serviceBlur: false)
            guard let plan = layout.request("place", [facts.loomValue, .record(bar.barFacts(for: bounds.width)), .null]) else { return XCTFail("the header has no place") }
            bar.updateLayout(frame: bar.frame, plan: plan.record("head"))
            header.updateLayout(plan["widths"]?.asList ?? [], animated: false)
            root.updateNow()
        }
        place()

        func setSearch(_ header: ChatHeaderController, _ state: ChatHeaderState, animated: Bool) {
            header.updateState(state, animated: animated, width: bounds.width - 24)
            place()
        }
        var jumps: [(id: MessageId, usesSearchScroll: Bool)] = []
        let interactions = ChatSearchInteractions(
            jump: { jumps.append(($0.id, $1 == nil)) }, calendarAction: { _ in },
            cancel: { [weak header] in if let header { setSearch(header, .init(main: .none), animated: true) } },
            searchRequest: { req, _, _, _ in req == query ? .single(([message], nil, 1)) : .single(([], nil, 0)) }
        )
        func openSearch() throws -> ChatSearchView {
            setSearch(header, .init(main: .search(interactions, nil, nil, nil, nil, location)), animated: false)
            let c = try XCTUnwrap(header.searchController)
            let el = try XCTUnwrap(document.view.element(id: c.documentRowKey + "|field"))
            XCTAssertTrue(document.view.nativeView(for: el) === c.searchView.presentationView)
            #if canImport(AppKit)
            XCTAssertTrue(c.searchView.field.textInput.isDescendant(of: c.searchView.presentationView) && c.searchView.field.textInput.delegate === c.searchView.field)
            #else
            let input = try XCTUnwrap(c.searchView.field.textInput)
            XCTAssertEqual((input as? LoomHostView ?? (input as? LoomViewInput)?.view)?.isDescendant(of: c.searchView.presentationView), true)
            #endif
            return c.searchView
        }
        func waitForPopup(in field: ChatSearchView, file: StaticString = #filePath, line: UInt = #line) throws -> LoomPlatformView {
            let prev = Set(root.subviews.map(ObjectIdentifier.init))
            let popup = { root.subviews.first { !prev.contains(ObjectIdentifier($0)) && ($0 as? LoomView)?.element(id: "suggestions-scroll") != nil } }
            field.setString(query)
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in searchResult.messages.first?.id == message.id }, object: nil)], timeout: 5)
            field.searchInteractions?.responderModified(.init(state: .Focus, request: query, responder: false))
            field.searchInteractions?.responderModified(.init(state: .Focus, request: query, responder: true))
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in popup() != nil }, object: nil)], timeout: 5)
            return try XCTUnwrap(popup(), file: file, line: line)
        }
        defer { header.updateState(.init(main: .none), animated: false, width: bounds.width - 24) }
        let results = try waitForPopup(in: try openSearch())
        let list = try XCTUnwrap(results as? LoomView), surface = try XCTUnwrap(list.element(id: "suggestions-surface"))
        XCTAssertTrue(results.superview === root && results.nextResponder === root && results.frame == viewport.insetBy(dx: 12, dy: 0))
        let anchor = try XCTUnwrap(document.view.element(id: "glass.panels"))
        XCTAssertEqual(list.convert(list.rect(of: surface), to: root).minY, document.view.convert(document.view.rect(of: anchor), to: root).maxY + 10)
        XCTAssertTrue(slots.contains(ObjectIdentifier(results)))
        setSearch(header, .init(main: .none), animated: true)
        XCTAssertTrue(header.searchController == nil && document.view.element(id: "glass.panels") == nil && searchResult.messages.isEmpty && results.superview == nil)

        let reopened = try openSearch(), reopenedResults = try waitForPopup(in: reopened)
        try reopened.presentationView.pressForScreenReader()
        XCTAssertTrue(reopened.query == "" && searchResult.messages.isEmpty)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reopenedResults.superview == nil }, object: nil)], timeout: 3)
        XCTAssertNotNil(header.searchController)
        guard reopenedResults.superview == nil else { return }

        let beforeCancel = try waitForPopup(in: reopened), popup = try XCTUnwrap(beforeCancel as? LoomView)
        jumps.removeAll()
        let row = try XCTUnwrap(popup.element(id: String(message.id.string.hashValue)))
        popup.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        header.searchController?.nextAction()
        XCTAssertTrue(jumps.map(\.id) == [message.id, message.id] && jumps.map(\.usesSearchScroll) == [false, true], "\(jumps)")
        let cancel = try XCTUnwrap(document.view.element(id: try XCTUnwrap(header.searchController?.documentRowKey) + "|cancel"))
        document.view.runtime.perform(action: try XCTUnwrap(cancel.style.onTap), on: cancel)
        XCTAssertTrue(header.searchController == nil && beforeCancel.superview == nil)
    }
}
