import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

private final class ScreenTestContext: EntryTestContext, LoomUIContextProviding { let loomUI = testLightEnvironment() }

final class PeerInfoManagedEditingTests: XCTestCase {
    func testLeavingTheHistoryPageShowsThePageItWasOpenedFrom() {
        let edit = LoomScreenHost(), navigation = LoomNavigationHost(LoomScreenHost(), nil)
        edit.readyOnce()
        navigation.push(edit, false)
        let group = testGroupArgs(context: ScreenTestContext(), peerId: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), navigation: navigation)
        for leave in [{ (navigation.controller as? LoomScreenController)?.finish(.null) ?? () }, { navigation.back() }] {
            group.preHistorySetup()
            weak var page = navigation.controller
            XCTAssertEqual(navigation.stack.count, 3)
            leave()
            XCTAssertTrue(page == nil && navigation.controller === edit)
        }
    }

    func testGroupAndChannelEditsPublishTheSameStateAndAnalytics() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        for arguments: PeerInfoManagedArguments<EntryTestContext> in [testGroupArgs(peerId: peer), testChannelArgs(peerId: peer)] { checkEditing(arguments) }
    }

    private func checkEditing(_ arguments: PeerInfoManagedArguments<EntryTestContext>) {
        var state: PeerInfoManagedState? { arguments.state as? PeerInfoManagedState }
        var recorded: [String] = []
        arguments.manageStep = { step in
            switch step {
            case .changeTitle: recorded.append("title")
            case .changeDescription: recorded.append("description")
            default: XCTFail("Unexpected edit event")
            }
        }
        defer { arguments.manageStep = nil }
        var states = 0
        let request = arguments.statePromise.start(next: { _ in states += 1 })
        defer { request.dispose() }
        arguments.updateEditingName("Ignored")
        XCTAssertNil(state?.editingState?.editingName)
        arguments.updateState { $0.editingState = .init(editingName: "Original", editingDescriptionText: "About") }
        let beforeQuiet = states
        arguments.updateEditingName("New title", refreshRows: false)
        XCTAssertEqual(state?.editingState?.editingName, "New title"); XCTAssertEqual(state?.editingState?.editingDescriptionText, "About"); XCTAssertEqual(states, beforeQuiet)
        arguments.updateEditingDescriptionText("")
        XCTAssertEqual(state?.editingState?.editingName, "New title"); XCTAssertEqual(state?.editingState?.editingDescriptionText, ""); XCTAssertEqual(states, beforeQuiet + 1)
        arguments.beginLoomEditSession()
        arguments.ownedLoomEditSession?.hasPendingLoomSubmission = true
        arguments.updateEditingName("Blocked")
        arguments.updateEditingDescriptionText("Blocked")
        XCTAssertEqual(state?.editingState?.editingName, "New title"); XCTAssertEqual(state?.editingState?.editingDescriptionText, "")
        XCTAssertEqual(recorded, ["title", "title", "description"])
        arguments.clearSubmittedLoomDraft(session: arguments.loomEditSession)
        XCTAssertNil(state?.editingState?.editingName); XCTAssertNil(state?.editingState?.editingDescriptionText); XCTAssertEqual(state?.savingData, false)
    }
}
