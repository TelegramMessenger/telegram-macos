import AppKit
import ChatHistoryModel
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit
import XCTest
@testable import ChatUI

private final class SearchPopupTestContext: MediaModeTestContext, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
}

extension ChatHistoryMediaModeTests {
    func testClosingGroupSearchRemovesTheResultsPopup() throws {
        ChatHistoryModelHooks.install(.placeholder)
        ChatUIHooks.install(.placeholder)
        let account = try sharedCardAccount()
        let context = SearchPopupTestContext(account: account.account, accountManager: account.accountManager)
        let bounds = NSRect(x: 0, y: 0, width: 600, height: 480)
        let container = View(frame: bounds)
        let window = Window(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: true)
        context.playbackWindow = window
        window.contentView = container
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(19))
        let group = TelegramGroup(id: peerId, title: "Group", photo: [], participantCount: 2, role: .member,
                                  membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), name: "Sender")
        let query = "meeting"
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: author, text: "Team meeting tomorrow", attributes: [], media: [],
                              peers: SimpleDictionary([peerId: group, author.id: author]), associatedMessages: .init(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let location = ChatLocation.peer(peerId)
        let interaction = ChatInteraction(chatLocation: location, context: context, mode: .history)
        interaction.update { $0.updatedPeer { _ in group } }
        var searchResult = SearchMessagesResultState("", [])
        interaction.updateSearchRequest = { searchResult = $0 }
        let header = ChatHeaderController(interaction)
        let bar = ChatHeaderBubblesView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: ChatHeaderBubblesView.totalHeight),
                                        chatInteraction: interaction)
        header.glassStack = bar
        container.addSubview(bar)
        let document = try XCTUnwrap(bar.headerDocument)
        let panel = NSRect(x: 12, y: bar.frame.maxY, width: bounds.width - 24, height: 40)

        func leaveSearch(_ header: ChatHeaderController) {
            header.updateState(.init(main: .none), animated: true, for: container, inset: 0, relativeView: bar)
            bar.extendedContentHeight = 0
            bar.updateLayout(size: bar.frame.size, transition: .immediate)
            header.updateLayout(size: panel.size, containerFrame: panel, transition: .immediate)
        }

        let interactions = ChatSearchInteractions(jump: { _ in }, results: { _ in }, calendarAction: { _ in }, cancel: { [weak header] in
            if let header { leaveSearch(header) }
        }, searchRequest: { request, _, _, _ in
            request == query ? .single(([message], nil, 1)) : .single(([], nil, 0))
        })

        func openSearch() throws -> ChatSearchView {
            header.updateState(.init(main: .search(interactions, nil, nil, nil, nil, location)), animated: false,
                               for: container, inset: 0, relativeView: bar)
            bar.extendedContentHeight = panel.height
            bar.updateLayout(size: bar.frame.size, transition: .immediate)
            header.updateLayout(size: panel.size, containerFrame: panel, transition: .immediate)
            return try XCTUnwrap(header.searchController?.searchView)
        }

        func waitForPopup(in field: ChatSearchView, file: StaticString = #filePath, line: UInt = #line) throws -> NSView {
            let previousViews = Set(container.subviews.map(ObjectIdentifier.init))
            func popup() -> NSView? {
                container.subviews.first { !previousViews.contains(ObjectIdentifier($0)) && $0.subviews.contains { $0 is InputContextView } }
            }
            field.setString(query)
            let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in searchResult.messages.first?.id == message.id }, object: nil)
            wait(for: [loaded], timeout: 5)
            field.searchInteractions?.responderModified(.init(state: .Focus, request: query, responder: false))
            field.searchInteractions?.responderModified(.init(state: .Focus, request: query, responder: true))
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in popup() != nil }, object: nil)
            wait(for: [shown], timeout: 5)
            return try XCTUnwrap(popup(), "Search must show the matching message in a popup", file: file, line: line)
        }

        defer { header.updateState(.init(main: .none), animated: false, for: container, inset: 0, relativeView: bar) }
        let field = try openSearch()
        let results = try waitForPopup(in: field)
        leaveSearch(header)
        XCTAssertNil(header.searchController)
        XCTAssertNil(document.screen.view.element(id: "glass.panels"))
        XCTAssertTrue(searchResult.messages.isEmpty)
        XCTAssertNil(results.superview, "Closing search must remove the popup from the header document's superview")

        let reopenedField = try openSearch()
        let reopenedResults = try waitForPopup(in: reopenedField)
        let clear = try XCTUnwrap(reopenedField.rightAccessory as? Control)
        clear.send(event: .Click)
        XCTAssertEqual(reopenedField.query, "")
        XCTAssertTrue(searchResult.messages.isEmpty)
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in reopenedResults.superview == nil }, object: nil)
        wait(for: [cleared], timeout: 3)
        XCTAssertNotNil(header.searchController)
        guard reopenedResults.superview == nil else { return }

        let resultsBeforeCancel = try waitForPopup(in: reopenedField)
        let searchKey = try XCTUnwrap(header.searchController?.documentRowKey)
        let cancel = try XCTUnwrap(document.screen.view.element(id: searchKey + "|cancel"))
        document.screen.view.runtime.perform(action: try XCTUnwrap(cancel.style.onTap), on: cancel)
        XCTAssertNil(header.searchController)
        XCTAssertNil(resultsBeforeCancel.superview)
    }
}
