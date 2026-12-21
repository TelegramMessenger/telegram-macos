import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoManagedEditingTests: XCTestCase {
    func testGroupAndChannelEditsPublishTheSameStateAndAnalytics() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        let group = testGroupArgs(peerId: peer)
        let channel = testChannelArgs(peerId: peer)
        func snapshot(_ arguments: PeerInfoArguments<EntryTestContext>) -> (String?, String?, Bool) {
            let state = arguments.state as? PeerInfoManagedState
            return (state?.editingState?.editingName, state?.editingState?.editingDescriptionText, state?.savingData ?? false)
        }
        checkEditing(arguments: group, changeName: group.updateEditingName, changeDescription: group.updateEditingDescriptionText, current: { snapshot(group) }, seed: {
            group.updateState { $0.editingState = .init(editingName: "Original", editingDescriptionText: "About") }
        })
        checkEditing(arguments: channel, changeName: channel.updateEditingName, changeDescription: channel.updateEditingDescriptionText, current: { snapshot(channel) }, seed: {
            channel.updateState { $0.editingState = .init(editingName: "Original", editingDescriptionText: "About") }
        })
    }

    private func checkEditing(arguments: PeerInfoArguments<EntryTestContext>, changeName: (String, Bool) -> Void, changeDescription: (String, Bool) -> Void, current: () -> (String?, String?, Bool), seed: () -> Void) {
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
        changeName("Ignored", true)
        XCTAssertNil(current().0)
        seed()
        let beforeQuiet = states
        changeName("New title", false)
        XCTAssertEqual(current().0, "New title"); XCTAssertEqual(current().1, "About"); XCTAssertEqual(states, beforeQuiet)
        changeDescription("", true)
        XCTAssertEqual(current().0, "New title"); XCTAssertEqual(current().1, ""); XCTAssertEqual(states, beforeQuiet + 1)
        arguments.beginLoomEditSession()
        arguments.ownedLoomEditSession?.hasPendingLoomSubmission = true
        changeName("Blocked", true)
        changeDescription("Blocked", true)
        XCTAssertEqual(current().0, "New title"); XCTAssertEqual(current().1, "")
        XCTAssertEqual(recorded, ["title", "title", "description"])
        arguments.clearSubmittedLoomDraft(session: arguments.loomEditSession)
        XCTAssertNil(current().0); XCTAssertNil(current().1); XCTAssertFalse(current().2)
    }
}
