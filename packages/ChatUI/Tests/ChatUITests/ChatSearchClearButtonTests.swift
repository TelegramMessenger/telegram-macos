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
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testClosingGroupSearchRemovesTheResultsPopup() throws {
        UITestBootstrap.install()
        installChatHeaderPanelsHooksIfNeeded()
        let context = try makeLoomContext(), bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let container = LoomHostView(frame: bounds), window = UITestBootstrap.keyWindow(size: bounds.size); defer { window.close() }
        context.playbackWindow = window; window.show(container)
        let viewport = bounds, screen = try XCTUnwrap(ChatScreenLoomHost(context: context, frame: bounds, chatTheme: theme, page: nil))
        let root = screen.view, slots = screen.slots
        container.addSubview(root)
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(19))
        let group = makeChatTestGroup(id: peerId, title: "Group", participantCount: 2)
        let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), name: "Sender")
        let query = "meeting"
        let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                          flags: [.Incoming], author: author, text: "Team meeting tomorrow", peers: EngineSimpleDictionary([peerId: group, author.id: author]))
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
        var jumps: [(id: EngineMessage.Id, usesSearchScroll: Bool)] = []
        let secretId = EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(21))
        let nothing = context.engine.messages.searchMessages(location: .peer(peerId: secretId, fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "harbour", state: nil)
            |> map { result -> ([EngineRawMessage], SearchMessagesState?, Int32) in (result.0.messages, result.1, result.0.totalCount) }
        let interactions = ChatSearchInteractions(
            jump: { jumps.append(($0.id, $1 == nil)) },
            cancel: { [weak header] in if let header { setSearch(header, .init(main: .none), animated: true) } },
            searchRequest: { req, _, _, _ in req == query ? .single(([message], nil, 1)) : req == "harbour" ? nothing : .single(([], nil, 0)) }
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
        window.makeFirstResponder(try openSearch().field.textInput)
        window.set(.Tab, nil, with: window, priority: .low) { _ in XCTFail("Tab left the search field"); return .invoked }
        window.sendEvent(UITestBootstrap.key(48, [], characters: "\t", in: window))
        setSearch(header, .init(main: .none), animated: true)

        _ = context.account.postbox.transaction { $0.updatePeersInternal([group, author, self.user(context.peerId, name: "Me")], update: { $1 }); $0.updatePeerCachedData(peerIds: [peerId]) { _, _ in CachedGroupData().withUpdatedParticipants(.init(participants: [.member(id: author.id, invitedBy: author.id, invitedAt: 0, rank: nil)], version: 0)) } }.start()
        let sender = try openSearch(), shown = Set(root.subviews.map(ObjectIdentifier.init)); sender.initToken()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in root.subviews.contains { !shown.contains(ObjectIdentifier($0)) && ($0 as? LoomView)?.element(id: "suggestions-scroll") != nil } }, object: nil)], timeout: 5)
        setSearch(header, .init(main: .none), animated: true)

        let reopened = try openSearch(), reopenedResults = try waitForPopup(in: reopened)
        try reopened.presentationView.pressForScreenReader()
        XCTAssertTrue(reopened.query == "" && searchResult.messages.isEmpty)
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reopenedResults.superview == nil }, object: nil)], timeout: 3)
        XCTAssertNotNil(header.searchController)
        guard reopenedResults.superview == nil else { return }

        reopened.setString("harbour")
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in header.searchController.flatMap { document.view.element(id: $0.documentRowKey + "|count") } != nil }, object: nil)], timeout: 5)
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
