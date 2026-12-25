import AppWiring
import CallsUI
import ChatCore
import ChatUI
import Foundation
import GroupCallScreenUI
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import XCTest

final class CallWiringTests: WiringTestCase {
    private let groupPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(77))

    private func sampleGroupCallInfo() -> GroupCallInfo {
        GroupCallInfo(
            id: 42,
            accessHash: 99,
            participantCount: 3,
            streamDcId: nil,
            title: "Team",
            scheduleTimestamp: nil,
            subscribedToScheduled: false,
            recordingStartTimestamp: nil,
            sortAscending: false,
            defaultParticipantsAreMuted: .init(isMuted: true, canChange: true),
            messagesAreEnabled: nil,
            isVideoEnabled: true,
            unmutedVideoLimit: 0,
            isStream: false,
            isCreator: false,
            defaultSendAs: nil
        )
    }

    override func tearDown() {
        AppActions.unregister(.callsRequestOrJoinConferenceCall)
        AppActions.unregister(.callsCorePresentUpgradedConferenceCall)
        AppActions.unregister(.chatInterfaceMakeGroupCallPanelData)
        super.tearDown()
    }

    func testInstallCallsRegistersConferenceAndGroupCallActions() throws {
        let context = try account()
        installCalls(shared: { context.sharedContext }, accountContext: { $0 == context.account.id ? context : nil }, activeWindow: { self.window })

        XCTAssertTrue(AppActions.isRegistered(.callsRequestOrJoinConferenceCall))
        XCTAssertTrue(AppActions.isRegistered(.callsCorePresentUpgradedConferenceCall))
        XCTAssertTrue(AppActions.isRegistered(.chatInterfaceMakeGroupCallPanelData))
    }

    func testAccountHooksJoinConferenceRoutesThroughConferenceAction() throws {
        let context = try account()
        installCalls(shared: { context.sharedContext }, accountContext: { $0 == context.account.id ? context : nil }, activeWindow: { self.window })
        var received: (Int64, InternalGroupCallReference)?
        AppActions.register(.callsRequestOrJoinConferenceCall) { _, input in
            received = (input.0.id, input.1)
            return .single(.fail)
        }
        let info = sampleGroupCallInfo()
        context.hooks.joinConference(info, .link(slug: "demo-slug"))
        XCTAssertEqual(received?.0, info.id)
        XCTAssertEqual(received?.1, .link(slug: "demo-slug"))
    }

    func testChatAndNavigationHooksWireGroupCallJoining() throws {
        let context = try account()
        let group = TelegramGroup(id: groupPeerId, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        var stored = false
        _ = (context.account.postbox.transaction { $0.updatePeersInternal([group], update: { _, updated in updated }) } |> deliverOnMainQueue).start(completed: { stored = true })
        waitUntil("The group is stored") { stored }

        let chat = AppHooks.chat
        var results: [ChatGroupCallJoinResult] = []
        var completed = false
        _ = (chat.requestOrJoinGroupCall(context, nil, context.peerId, nil, nil, nil, nil) |> deliverOnMainQueue).start(next: { results.append($0) }, completed: { completed = true })
        waitUntil("Joining without a peer completes cleanly") { completed }
        XCTAssertTrue(results.isEmpty)

        let navigation = AppHooks.navigation
        var selected: (PeerId, Date?, Bool)?
        navigation.selectGroupCallJoiner(context, groupPeerId) { peerId, date, rtmp in
            selected = (peerId, date, rtmp)
        }
        waitUntil("The joiner picker selects the account peer") { selected != nil }
        XCTAssertEqual(selected?.0, context.peerId)
        XCTAssertNil(selected?.1)
        XCTAssertEqual(selected?.2, false)
    }
}
