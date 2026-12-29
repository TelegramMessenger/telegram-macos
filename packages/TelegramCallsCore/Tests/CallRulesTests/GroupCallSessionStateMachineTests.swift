import XCTest
import SwiftSignalKit
import TelegramCore
@testable import CallRules

final class GroupCallSessionStateMachineTests: XCTestCase {
    func testJoinConnectionActionMatrix() {
        let cases: [(JoinGroupCallResult.ConnectionMode, Bool, GroupCallJoinConnectionAction)] = [
            (.rtc, false, .rtc),
            (.rtc, true, .remove),
            (.broadcast(isExternalStream: true), true, .streamPlayerBroadcast(isExternalStream: true)),
            (.broadcast(isExternalStream: false), true, .remove),
            (.broadcast(isExternalStream: true), false, .remove),
            (.broadcast(isExternalStream: false), false, .callContextBroadcast(isExternalStream: false)),
        ]
        for (mode, hasStreamPlayer, expected) in cases {
            XCTAssertEqual(GroupCallJoinConnectionAction.resolve(connectionMode: mode, hasStreamPlayer: hasStreamPlayer), expected)
        }
    }

    func testJoinErrorAlertRouting() {
        XCTAssertEqual(groupCallJoinErrorCode(.anonymousNotAllowed), "anonymousNotAllowed")
        XCTAssertEqual(groupCallJoinErrorCode(.tooManyParticipants), "tooManyParticipants")
        XCTAssertNil(groupCallJoinErrorCode(.generic))
    }

    func testLeavingWhileReconnectingStillNamesTheCall() {
        let known = EngineGroupCallDescription(id: 5, accessHash: 6, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false)
        XCTAssertEqual(groupCallToLeave(active: nil, known: known)?.id, 5)
        XCTAssertEqual(groupCallToLeave(active: nil, known: known)?.accessHash, 6)
        XCTAssertNil(groupCallToLeave(active: nil, known: nil))
    }

    func testAFailedRequestIsStillAnswered() {
        let answered = expectation(description: "answered")
        _ = answeredEvenIfItFails(Signal<Int, Bool>.fail(true), with: 7, after: 0.01).start(next: {
            XCTAssertEqual($0, 7)
            answered.fulfill()
        })
        wait(for: [answered], timeout: 2)
    }

    func testNetworkTransitionMatrix() {
        let cases: [(Bool, Bool?, PresentationGroupCallState.NetworkState, Bool, GroupCallNetworkTransition.CheckCallAction)] = [
            (true, nil, .connected, false, .stop),
            (true, true, .connected, false, .stop),
            (true, false, .connected, false, .none),
            (false, nil, .connecting, true, .start),
            (false, false, .connecting, true, .start),
            (false, true, .connecting, true, .none),
        ]
        for (isConnected, current, mapped, nextConnecting, action) in cases {
            let result = GroupCallNetworkTransition(isConnected: isConnected, isCurrentlyConnecting: current)
            XCTAssertEqual(result.mappedState, mapped)
            XCTAssertEqual(result.nextIsCurrentlyConnecting, nextConnecting)
            XCTAssertEqual(result.checkCallAction, action)
        }
    }

    func testSpeakingParticipantsThrottle() {
        let alice = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))
        let bob = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(3))
        var timestamps: [EnginePeer.Id: Double] = [:]

        XCTAssertEqual(collectSpeakingParticipantsToReport(speakingParticipants: [alice: 10], previousTimestamps: &timestamps, now: 5.0), [alice: 10])
        XCTAssertEqual(collectSpeakingParticipantsToReport(speakingParticipants: [alice: 10, bob: 20], previousTimestamps: &timestamps, now: 5.5), [bob: 20])
        XCTAssertEqual(collectSpeakingParticipantsToReport(speakingParticipants: [alice: 10], previousTimestamps: &timestamps, now: 6.0), [:])
        XCTAssertEqual(collectSpeakingParticipantsToReport(speakingParticipants: [alice: 10], previousTimestamps: &timestamps, now: 6.01), [alice: 10])
    }

    func testParticipantAudioVolume() {
        XCTAssertEqual(participantAudioVolume(volume: 10000, mutedByYou: false), 1.0)
        XCTAssertEqual(participantAudioVolume(volume: 5000, mutedByYou: true), 0.5)
        XCTAssertEqual(participantAudioVolume(volume: nil, mutedByYou: true), 0.0)
        XCTAssertNil(participantAudioVolume(volume: nil, mutedByYou: false))
        XCTAssertNil(participantAudioVolume(volume: nil, mutedByYou: nil))
    }

    func testFilteredSelfMuteState() {
        let unmuted: GroupCallParticipantsContext.Participant.MuteState? = nil
        let canUnmute = GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false)
        let forcedMuted = GroupCallParticipantsContext.Participant.MuteState(canUnmute: false, mutedByYou: false)

        XCTAssertEqual(filteredSelfMuteState(unmuted, isReconnectingAsSpeaker: false, isRtcConnection: true), unmuted)
        XCTAssertEqual(filteredSelfMuteState(canUnmute, isReconnectingAsSpeaker: false, isRtcConnection: true), canUnmute)
        XCTAssertEqual(filteredSelfMuteState(unmuted, isReconnectingAsSpeaker: true, isRtcConnection: true), forcedMuted)
        XCTAssertEqual(filteredSelfMuteState(canUnmute, isReconnectingAsSpeaker: false, isRtcConnection: false), forcedMuted)
        XCTAssertEqual(filteredSelfMuteState(unmuted, isReconnectingAsSpeaker: true, isRtcConnection: false), forcedMuted)
    }
}
