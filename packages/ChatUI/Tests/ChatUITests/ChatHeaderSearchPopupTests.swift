import AppKit
import ChatHistoryModel
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatHeaderPanels
@testable import ChatUI

final class LoomMediaTestContext: MediaModeTestContext, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
}

extension ChatHistoryMediaModeTests {
    private func makeLoomContext() throws -> LoomMediaTestContext {
        let account = try sharedCardAccount()
        return LoomMediaTestContext(account: account.account, accountManager: account.accountManager)
    }

    func testChatCoordinatorMountsTheStockScreenAndUnreadIndicators() throws {
        UITestBootstrap.install()
        let context = try makeLoomContext()
        let frame = NSRect(x: 16, y: 20, width: 600, height: 420)
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: .borderless, backing: .buffered, defer: true)
        context.playbackWindow = window
        let parent = View(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        window.contentView = parent
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        var hits: [String] = []
        interaction.mentionPressed = { hits.append("mention tap") }; interaction.clearMentions = { hits.append("mention hold") }
        interaction.reactionPressed = { hits.append("reaction tap") }; interaction.pollVotePressed = { hits.append("poll tap") }
        interaction.clearReactions = { hits.append("reaction hold") }
        let chat = ChatControllerView(frame: frame, chatInteraction: interaction)
        parent.addSubview(chat.view)
        chat.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chat.view === chat.screenHost.view && chat.window === window && chat.view.frame == frame)
        XCTAssertTrue(chat.history.view.superview === chat.view && chat.history.view.nextResponder === chat.view && chat.view.hostAccessibilityChildren != nil && chat.responder === chat.inputView.responder)
        let nativeAX = Platform.accessibilityTreeEnabled
        defer { Platform.accessibilityTreeEnabled = nativeAX }
        Platform.accessibilityTreeEnabled = false; XCTAssertNil(chat.view.accessibilityParent()); Platform.accessibilityTreeEnabled = nativeAX

        let size = NSSize(width: 610, height: 430)
        chat.view.setFrameSize(size); chat.view.needsLayout = true; chat.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(chat.view.frame == NSRect(origin: frame.origin, size: size) && chat.screenHost.slots.viewportFrame == NSRect(origin: .zero, size: size) && chat.history.view.superview === chat.view)

        chat.show(unread: .init(messages: 4, mentions: 1, reactions: 2, pollVotes: 3))
        let nav = try XCTUnwrap(chat.screenNavigationChrome?.view)
        XCTAssertTrue(nav.superview === chat.view)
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
            XCTAssertTrue(ChatScreenChromeHost.containsNavigationHit(in: nav, at: CGPoint(x: r.midX, y: r.midY)) && button.style.accessibilityRole == "button")
        }
        XCTAssertFalse(ChatScreenChromeHost.containsNavigationHit(in: nav, at: CGPoint(x: 10, y: 150)))
        for size in [NSSize(width: 420, height: 380), NSSize(width: 560, height: 460), size] {
            interaction.update { size.width == 420 ? $0.withSelectionState() : $0.withoutSelectionState() }
            chat.view.setFrameSize(size); chat.view.needsLayout = true; chat.view.layoutSubtreeIfNeeded(); nav.updateNow()
            XCTAssertEqual(buttons.map { nav.rect(of: $0).origin }, planned())
            XCTAssertEqual(chat.history.contentInsets.top, chat.screenPlan()?.number("content"))
            for r in buttons.map({ nav.rect(of: $0) }) {
                XCTAssertTrue(ChatScreenChromeHost.isRecordingNavigationHit(in: window, at: nav.convert(NSPoint(x: r.midX, y: r.midY), to: nil)))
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

    func testCancelMemberTokenAndHeaderStackKeyStability() throws {
        UITestBootstrap.install()
        let search = ChatSearchView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        var requests: [String] = []
        search.searchInteractions = SearchInteractions({ _, _ in }, { requests.append($0.request) })
        search.initToken(); search.setString("Al"); requests.removeAll()
        search.cancelSearch()
        XCTAssertTrue(search.tokenState == .from(query: "", complete: false) && requests == ["", ""])
        XCTAssertTrue(search.field.onCommand?(#selector(NSResponder.deleteBackward(_:))) == true)
        XCTAssertTrue(search.tokenState == .none && requests == ["", "", ""])
        search.completeToken("Alice")
        XCTAssertGreaterThan(search.placeholderTextInset, search.startTextInset)
        search.setString("report"); requests.removeAll()
        search.cancelSearch(); XCTAssertTrue(search.tokenState == .from(query: "Alice", complete: true) && requests == [""])
        search.cancelSearch(); XCTAssertEqual(search.tokenState, .from(query: "", complete: false))
        search.cancelSearch(); XCTAssertTrue(search.tokenState == .none && search.placeholderTextInset == search.startTextInset && requests == ["", "", ""])

        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let container = View(frame: bounds)
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let bar = ChatHeaderBubblesView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: ChatHeaderBubblesView.totalHeight), chatInteraction: interaction)
        container.addSubview(bar.view)
        let header = ChatHeaderController(interaction); header.glassStack = bar
        let document = try XCTUnwrap(bar.headerDocument)
        func update(_ state: ChatHeaderState, animated: Bool) {
            header.updateState(state, animated: animated, width: bounds.width - 24)
            let frame = NSRect(x: 12, y: bar.frame.maxY, width: bounds.width - 24, height: state.height)
            header.measure(frame.width); header.updateLayout(size: frame.size, containerFrame: frame, transition: .immediate)
        }
        var state = ChatHeaderState(main: .addContact(block: false, autoArchived: false))
        state.translate = .init(canTranslate: true, translate: false, from: "en", to: "fr", paywall: false, result: [:])
        update(state, animated: false)
        let first = document.stackKeys()
        XCTAssertTrue(first.count == 2 && header.hasDocumentContent)
        state.main = .addContact(block: true, autoArchived: true); update(state, animated: true)
        XCTAssertEqual(document.stackKeys(), first)
        state.main = .report(autoArchived: true, status: nil); update(state, animated: true)
        let report = document.stackKeys()
        XCTAssertTrue(report.count == 2 && report.first != first.first && report.last == first.last)
        state.translate = nil; update(state, animated: true)
        XCTAssertEqual(document.stackKeys(), Array(report.prefix(1)))
        update(.init(main: .none), animated: true)
        XCTAssertTrue(document.stackKeys().isEmpty && !header.hasDocumentContent)
    }

    func testClosingGroupSearchRemovesTheResultsPopup() throws {
        UITestBootstrap.install()
        installChatHeaderPanelsHooksIfNeeded()
        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let container = View(frame: bounds), window = Window(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: true)
        context.playbackWindow = window; window.contentView = container
        let viewport = NSRect(x: 32, y: 29, width: bounds.width, height: bounds.height), slots = ChatScreenSlots(chrome: nil)
        let root = try chatScreenSlotRoot(NSRect(x: -viewport.minX, y: -viewport.minY, width: bounds.width + 80, height: bounds.height + 60), slots: slots, base: "Spacer()")
        container.addSubview(root); slots.ensure(in: root, rect: viewport)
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
        let bar = ChatHeaderBubblesView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: ChatHeaderBubblesView.totalHeight), chatInteraction: interaction)
        header.glassStack = bar
        bar.popupPlacement = ChatHeaderPopupPlacement(viewport: { slots.viewportFrame }, mount: { slots.mountHeader($0, frame: $0.view.frame) })
        let projectedBar = slots.frameInRoot(bar.frame)
        slots.mountHeader(.init(bar.view), frame: projectedBar); bar.updateLayout(frame: projectedBar, transition: .immediate)
        let document = try XCTUnwrap(bar.headerDocument)
        let panel = NSRect(x: viewport.minX + 12, y: bar.frame.maxY, width: viewport.width - 24, height: 40)

        func setSearch(_ header: ChatHeaderController, _ state: ChatHeaderState, height: CGFloat, animated: Bool) {
            header.updateState(state, animated: animated, width: bounds.width - 24)
            bar.extendedContentHeight = height; bar.updateLayout(frame: bar.frame, transition: .immediate)
            header.updateLayout(size: panel.size, containerFrame: panel, transition: .immediate)
        }
        var jumps: [(id: MessageId, usesSearchScroll: Bool)] = []
        let interactions = ChatSearchInteractions(
            jump: { jumps.append(($0.id, $1 == nil)) }, calendarAction: { _ in },
            cancel: { [weak header] in if let header { setSearch(header, .init(main: .none), height: 0, animated: true) } },
            searchRequest: { req, _, _, _ in req == query ? .single(([message], nil, 1)) : .single(([], nil, 0)) }
        )
        func openSearch() throws -> ChatSearchView {
            setSearch(header, .init(main: .search(interactions, nil, nil, nil, nil, location)), height: panel.height, animated: false)
            let c = try XCTUnwrap(header.searchController)
            let el = try XCTUnwrap(document.view.element(id: c.documentRowKey + "|field"))
            XCTAssertTrue(document.view.nativeView(for: el) === c.searchView.presentationView && c.searchView.field.textInput.isDescendant(of: c.searchView.presentationView) && c.searchView.field.textInput.delegate === c.searchView.field)
            return c.searchView
        }
        func waitForPopup(in field: ChatSearchView, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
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
        XCTAssertTrue(results.superview === root && results.nextResponder === root && results.frame.minX == viewport.minX + 12 && results.frame.width == viewport.width - 24)
        let anchor = try XCTUnwrap(document.anchor(for: "glass.panels", slot: "search"))
        XCTAssertEqual(results.frame.minY, anchor.convert(anchor.bounds, to: root).maxY + 10)
        XCTAssertTrue(slots.accessibleControls.map(\.view).contains { $0 === results })
        setSearch(header, .init(main: .none), height: 0, animated: true)
        XCTAssertTrue(header.searchController == nil && document.screen.view.element(id: "glass.panels") == nil && searchResult.messages.isEmpty && results.superview == nil)

        let reopened = try openSearch(), reopenedResults = try waitForPopup(in: reopened)
        let clear = try XCTUnwrap(reopened.presentationView.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .button })
        XCTAssertTrue(clear.accessibilityPerformPress() && reopened.query == "" && searchResult.messages.isEmpty)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reopenedResults.superview == nil }, object: nil)], timeout: 3)
        XCTAssertNotNil(header.searchController)
        guard reopenedResults.superview == nil else { return }

        let beforeCancel = try waitForPopup(in: reopened), popup = try XCTUnwrap(beforeCancel as? LoomView)
        jumps.removeAll()
        let row = try XCTUnwrap(popup.element(id: String(message.id.string.hashValue)))
        popup.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        header.searchController?.nextAction()
        XCTAssertTrue(jumps.map(\.id) == [message.id, message.id] && jumps.map(\.usesSearchScroll) == [false, true], "\(jumps)")
        let cancel = try XCTUnwrap(document.screen.view.element(id: try XCTUnwrap(header.searchController?.documentRowKey) + "|cancel"))
        document.screen.view.runtime.perform(action: try XCTUnwrap(cancel.style.onTap), on: cancel)
        XCTAssertTrue(header.searchController == nil && beforeCancel.superview == nil)
    }
}
