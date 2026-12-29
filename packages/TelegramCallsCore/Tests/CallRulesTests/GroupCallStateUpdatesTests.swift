import TelegramCore
import XCTest
@testable import CallRules

final class GroupCallStateUpdatesTests: XCTestCase {
    typealias Participant = GroupCallParticipantsContext.Participant
    typealias State = GroupCallParticipantsContext.State

    private let me = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let admin = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
    private let chat = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))

    private func value(isMuted: Bool = true) -> PresentationGroupCallState {
        .initialValue(myPeerId: me, title: "Old", scheduledTimestamp: 50, subscribedToScheduled: true, isStream: false, isChannel: true, isConference: false, isMuted: isMuted, messagesEnabled: nil)
    }

    private func state(adminIds: Set<EnginePeer.Id> = [], isCreator: Bool = false, isMuted: Bool = true, canChange: Bool = true) -> State {
        State(participants: [], nextParticipantsFetchOffset: nil, adminIds: adminIds, isCreator: isCreator, defaultParticipantsAreMuted: .init(isMuted: isMuted, canChange: canChange),
              messagesAreEnabled: .init(isEnabled: true, canChange: false, sendPaidMessagesStars: 7), sortAscending: false, recordingStartTimestamp: 60, title: "New", scheduleTimestamp: 70, subscribedToScheduled: false,
              totalCount: 9, isVideoEnabled: true, unmutedVideoLimit: 30, isStream: true, sendPaidMessagesStars: 7, defaultSendAs: chat, version: 1)
    }

    private func info(defaultMute: State.DefaultParticipantsAreMuted? = nil) -> GroupCallInfo {
        GroupCallInfo(id: 5, accessHash: 6, participantCount: 1, streamDcId: 4, title: "Old", scheduleTimestamp: 50, subscribedToScheduled: true, recordingStartTimestamp: 40, sortAscending: false,
                      defaultParticipantsAreMuted: defaultMute, messagesAreEnabled: nil, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, isCreator: true, defaultSendAs: nil)
    }

    private func participant(_ id: EnginePeer.Id, joined: Int32) -> Participant {
        Participant(id: .peer(id), peer: nil, ssrc: 1, videoDescription: nil, presentationDescription: nil, joinTimestamp: joined, raiseHandRating: nil, hasRaiseHand: false,
                    activityTimestamp: nil, activityRank: nil, muteState: nil, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil)
    }

    func testACallStartsConnectingAndMayBeUnmuted() {
        let muted = value(), open = value(isMuted: false)
        XCTAssertEqual(muted.networkState, .connecting)
        XCTAssertEqual(muted.muteState, .init(canUnmute: true, mutedByYou: false))
        XCTAssertNil(open.muteState)
        XCTAssertFalse(muted.canManageCall)
        XCTAssertEqual(muted.scheduleTimestamp, 50)
    }

    func testOnlyACreatorOrAnAdminManagesTheCall() {
        let cases: [(state: State, admins: Set<EnginePeer.Id>?, manages: Bool)] = [
            (state(), nil, false),
            (state(isCreator: true), [], true),
            (state(adminIds: [me]), nil, true),
            (state(adminIds: [me]), [admin], false),
            (state(adminIds: [admin]), [me], true),
        ]
        for (index, item) in cases.enumerated() {
            var value = value()
            value.applyGroupCallState(item.state, adminIds: item.admins, accountPeerId: me)
            XCTAssertEqual(value.canManageCall, item.manages, "\(index)")
            XCTAssertEqual(value.adminIds, item.admins ?? [], "\(index)")
        }
    }

    func testOnlyAManagerSeesWhetherNewMembersAreMuted() {
        let cases: [(state: State, expected: PresentationGroupCallState.DefaultParticipantMuteState?)] = [
            (state(isCreator: true, isMuted: true), .muted),
            (state(isCreator: true, isMuted: false), .unmuted),
            (state(isCreator: true, canChange: false), nil),
            (state(isCreator: false), nil),
        ]
        for (index, item) in cases.enumerated() {
            var value = value()
            value.applyGroupCallState(item.state, adminIds: nil, accountPeerId: me)
            XCTAssertEqual(value.defaultParticipantMuteState, item.expected, "\(index)")
        }
    }

    func testTheServerStateReplacesTheCallData() {
        var value = value()
        value.applyGroupCallState(state(), adminIds: nil, accountPeerId: me, updateSubscribedToScheduled: false)
        XCTAssertEqual(value.title, "New")
        XCTAssertEqual(value.scheduleTimestamp, 70)
        XCTAssertEqual(value.recordingStartTimestamp, 60)
        XCTAssertEqual(value.sendPaidMessageStars, 7)
        XCTAssertEqual(value.defaultSendAs, chat)
        XCTAssertTrue(value.subscribedToScheduled)
        XCTAssertFalse(value.isStream)
        value.applyGroupCallState(state(), adminIds: nil, accountPeerId: me)
        XCTAssertFalse(value.subscribedToScheduled)
    }

    func testTheSummaryFollowsTheServerAndKeepsTheCall() {
        let summary = info().summaryInfo(from: state())
        XCTAssertEqual(summary, GroupCallInfo(id: 5, accessHash: 6, participantCount: 9, streamDcId: nil, title: "New", scheduleTimestamp: 70, subscribedToScheduled: false, recordingStartTimestamp: 60, sortAscending: false,
                                              defaultParticipantsAreMuted: .init(isMuted: true, canChange: true), messagesAreEnabled: .init(isEnabled: true, canChange: false, sendPaidMessagesStars: 7),
                                              isVideoEnabled: true, unmutedVideoLimit: 30, isStream: false, isCreator: true, defaultSendAs: nil))
    }

    func testAScheduledCallThatStartsLosesItsSchedule() {
        let started = info().startedInfo(from: state())
        XCTAssertNil(started.scheduleTimestamp)
        XCTAssertNil(started.recordingStartTimestamp)
        XCTAssertFalse(started.subscribedToScheduled)
        XCTAssertFalse(started.isCreator)
        XCTAssertTrue(started.sortAscending)
        XCTAssertEqual(started.participantCount, 9)
        XCTAssertEqual(started.streamDcId, 4)
        XCTAssertEqual(started.defaultParticipantsAreMuted, .init(isMuted: true, canChange: true))
        let known = State.DefaultParticipantsAreMuted(isMuted: false, canChange: false)
        XCTAssertEqual(info(defaultMute: known).startedInfo(from: state()).defaultParticipantsAreMuted, known)
    }

    func testAStreamTakesThePlaceOfItsChatAndComesLast() {
        let channel = TelegramUser(id: chat, accessHash: nil, firstName: "Stream", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                                   storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var participants = [participant(chat, joined: 1), participant(me, joined: 2), participant(admin, joined: 3)]
        participants.appendStream(of: channel, joinTimestamp: 0, sortAscending: false)
        XCTAssertEqual(participants.map(\.id), [.peer(admin), .peer(me), .peer(chat)])
        XCTAssertEqual(participants.last?.videoEndpointId, "unified")
        XCTAssertEqual(participants.last?.muteState?.canUnmute, false)
    }

    func testTheAdminsOfAGroupAreItsCreatorAndAdmins() {
        let members = CachedGroupParticipants(participants: [
            .creator(id: me, rank: nil), .member(id: chat, invitedBy: me, invitedAt: 1, rank: nil), .admin(id: admin, invitedBy: me, invitedAt: 1, rank: nil),
        ], version: 1)
        XCTAssertEqual(groupAdminIds(CachedGroupData().withUpdatedParticipants(members)), [me, admin])
        XCTAssertEqual(groupAdminIds(CachedGroupData()), [])
        XCTAssertEqual(groupAdminIds(nil), [])
    }
}
