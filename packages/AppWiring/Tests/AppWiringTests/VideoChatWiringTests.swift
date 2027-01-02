@testable import AppWiring
import CallsUI
import ChatCore
import ChatUI
import Foundation
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import XCTest

final class VideoChatWiringTests: WiringTestCase {
    private let call = CachedChannelData.ActiveCall(id: 5, accessHash: 6, title: "Old", scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false)
    private let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    private let groupCallContext = CallsUIHooks.groupCallContext
    private let currentCall = CallsUIHooks.currentCall
    private let confirmation = CallsUIHooks.makeNewVoiceChatConfirmation
    private var questions: [EnginePeer.Id?] = []

    override func setUp() {
        super.setUp()
        AppHooks.installChat()
        CallsUIHooks.makeNewVoiceChatConfirmation = { [unowned self] in
            questions.append($1)
            return .complete()
        }
    }

    override func tearDown() {
        CallsUIHooks.groupCallContext = groupCallContext
        CallsUIHooks.currentCall = currentCall
        CallsUIHooks.makeNewVoiceChatConfirmation = confirmation
        connectGroupCalls()
        super.tearDown()
    }

    private func openGroup() throws -> WiredAccount {
        let context = try account(), shared = context.sharedContext
        let opened = { [account = context.account] (_: AccountEntry) -> Signal<AccountResult, NoError> in .single(.authorized(account)) }
        shared.openAccounts(with: OpenAccounts.Host(open: opened, openSignIn: opened, setup: { _ in }, cleanup: { .complete() }, signsInToTest: true))
        shared.openAccounts.start()
        var stored = false
        _ = (context.account.postbox.transaction { [group, call] in
            $0.updatePeersInternal([group], update: { _, updated in updated })
            $0.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedActiveCall(call) }
        } |> deliverOnMainQueue).start(completed: { stored = true })
        waitUntil("The group is stored") { stored }
        return context
    }

    func testAChatFollowsTheVideoChatOfItsGroup() throws {
        let running = ValuePromise(0), context = try openGroup()
        var asked: [Int] = []
        CallsUIHooks.groupCallContext = { _ in running.get() |> map { asked.append($0); return nil } }
        let bar = ChatUIHooks.getGroupCallPanelData(context, group.id).start()
        defer { bar.dispose() }
        waitUntil("The chat looks for the running call") { asked == [0] }
        running.set(1)
        waitUntil("The chat follows it") { asked == [0, 1] }
    }

    func testAJoinDuringAnotherCallAsksFirst() throws {
        let context = try openGroup()
        CallsUIHooks.currentCall = { _ in CallSessionInternalId() }
        let join = ChatUIHooks.requestOrJoinGroupCall(context, group.id, context.peerId, call, nil, nil, nil).start()
        defer { join.dispose() }
        waitUntil("The question for the video chat") { questions == [group.id] }

        let info = GroupCallInfo(id: 5, accessHash: 6, participantCount: 1, streamDcId: nil, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil, sortAscending: false,
                                 defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: nil)
        let conference = ChatNavigationHooks.requestConferenceCall(context, info, .id(id: 5, accessHash: 6)).start()
        defer { conference.dispose() }
        waitUntil("The question for the conference") { questions == [group.id, nil] }
    }

    func testANewVideoChatAsksWhoJoins() throws {
        let context = try openGroup()
        var asked: [EnginePeer.Id] = []
        CallsUIHooks.makeNewVoiceChatConfirmation = { _, _ in .single(true) }
        CallsUIHooks.selectGroupCallJoiner = { _, peer, _, scheduled in if scheduled { asked.append(peer) } }
        ChatUIHooks.createVoiceChat(context, group.id, true)
        waitUntil("The choice of the name to join with") { asked == [group.id] }
    }

    func testALinkToACallOpensItsPageAndJoins() throws {
        let context = try openGroup()
        installCalls()
        let info = GroupCallInfo(id: 42, accessHash: 99, participantCount: 3, streamDcId: nil, title: "Team", scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil, sortAscending: false,
                                 defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: true, unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: nil)
        let summary = GroupCallSummary(info: info, topParticipants: [])
        XCTAssertNotNil(conferencePreview(context: context, summary: summary, slug: "team"))
        var panel: GroupCallPanelData?
        let bar = AppActions.perform(.chatInterfaceMakeGroupCallPanelData, context, (group.id, false, summary))?.start(next: { panel = $0 })
        defer { bar?.dispose() }
        XCTAssertEqual(panel?.info, info)
        XCTAssertEqual(panel?.isJoined, false)
        XCTAssertTrue(AppActions.isRegistered(.callsCorePresentUpgradedConferenceCall))

        CallsUIHooks.currentCall = { _ in CallSessionInternalId() }
        _ = context.sharedContext.callHost.joinConference(context, info, .link(slug: "team")).startStandalone()
        waitUntil("The question for the call of the link") { questions == [nil] }
    }

    func testTheDevicesContextIsDroppedWhenTheLastCallIsGone() throws {
        let shared = try XCTUnwrap(account().sharedContext as? WiredShared)
        let first = shared.devicesContext
        shared.dropCrossCall()
        XCTAssertTrue(shared.devicesContext !== first)
    }
}
