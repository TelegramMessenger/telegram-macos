import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import CallRules

final class IncomingRingingTests: XCTestCase {
    let ringing = UUID()

    func testNewIncomingCallIsPresented() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: false, activeCallId: nil, activeConferenceSourceId: nil, presentingId: nil), .present)
    }

    func testRingingAgainBeforeThePresentedCallRegistersIsIgnored() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: false, activeCallId: nil, activeConferenceSourceId: nil, presentingId: ringing), .ignore)
    }

    func testTheActiveCallsOwnRingingIsIgnored() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: true, activeCallId: ringing, activeConferenceSourceId: nil, presentingId: ringing), .ignore)
    }

    func testAcceptedConferenceInviteIsNotDeclinedDuringTheConference() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: true, activeCallId: nil, activeConferenceSourceId: ringing, presentingId: ringing), .ignore)
    }

    func testAnotherCallDuringACallIsDroppedAsMissed() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: true, activeCallId: UUID(), activeConferenceSourceId: UUID(), presentingId: nil), .dropAsMissed)
    }

    func testCompetingCallBeforeRegistrationIsDroppedAsMissed() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: false, activeCallId: nil, activeConferenceSourceId: nil, presentingId: UUID()), .dropAsMissed)
    }

    func testInvitationIsIgnoredWhenThisDeviceDoesNotAcceptCalls() {
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: false, activeCallId: nil, activeConferenceSourceId: nil, presentingId: nil, acceptedOnThisDevice: false), .ignore)
        XCTAssertEqual(incomingRingingAction(ringing, hasActiveCall: true, activeCallId: UUID(), activeConferenceSourceId: nil, presentingId: nil, acceptedOnThisDevice: false), .ignore)
    }

    func testCurrentSessionFlagsDecideWhetherThisDeviceAcceptsCalls() {
        XCTAssertTrue(sessionAcceptsIncomingCalls([.acceptsIncomingCalls, .acceptsSecretChats]))
        XCTAssertFalse(sessionAcceptsIncomingCalls([.acceptsSecretChats]))
        XCTAssertTrue(sessionAcceptsIncomingCalls(nil))
    }

    private func invite(_ flags: TelegramMediaActionType.ConferenceCall.Flags = [], duration: Int32? = nil) -> TelegramMediaAction {
        .init(action: .conferenceCall(.init(callId: 1, duration: duration, flags: flags, otherParticipants: [])))
    }

    private func name(_ state: CallSessionState) -> String {
        switch state {
        case .ringing: "ringing"
        case let .terminated(_, reason, _): "\(reason)"
        case .switchedToConference: "conference"
        default: "other"
        }
    }

    func testAnInvitationRingsUntilItIsTakenBack() {
        let media = Promise<[Media]>([invite()])
        var seen: [String] = [], isDone = false
        let watching = conferenceInvitationStates(media.get(), ringing: 60).start(next: { seen.append(self.name($0)) }, completed: { isDone = true })
        media.set(.single([invite(.isMissed)]))
        media.set(.single([invite()]))
        XCTAssertEqual(seen, ["ringing", "\(CallSessionTerminationReason.ended(.hungUp))"])
        XCTAssertTrue(isDone)
        watching.dispose()
    }

    func testAnUnansweredInvitationIsMissed() {
        let ended = expectation(description: "missed")
        var seen: [String] = []
        let watching = conferenceInvitationStates(.single([invite()]), ringing: 0.05).start(next: { seen.append(self.name($0)) }, completed: { ended.fulfill() })
        wait(for: [ended], timeout: 5)
        XCTAssertEqual(seen, ["ringing", "\(CallSessionTerminationReason.ended(.missed))"])
        watching.dispose()
    }

    func testAnAcceptedInvitationMovesToTheConferenceAndOnlyADeclinedOneIsDropped() {
        final class Sessions: CallSessions {
            var dropped = 0
            func callState(internalId: CallSessionInternalId) -> Signal<CallSession, NoError> { .never() }
            func accept(internalId: CallSessionInternalId) {}
            func drop(internalId: CallSessionInternalId, reason: DropCallReason, debugLog: Signal<String?, NoError>) { dropped += 1 }
        }
        let sessions = Sessions(), invitation = ConferenceInvitation(sessions, .single(.ringing))
        var seen: [String] = []
        let watching = invitation.callState(internalId: ringing).start(next: { seen.append(self.name($0.state)) })
        invitation.accept(internalId: ringing)
        XCTAssertEqual(seen, ["ringing", "conference"])
        XCTAssertEqual(sessions.dropped, 0)
        invitation.drop(internalId: ringing, reason: .hangUp, debugLog: .single(nil))
        XCTAssertEqual(sessions.dropped, 1)
        watching.dispose()
    }

    func testConferenceInviteReadsTheFirstActionAndPrioritizesEndMarkers() {
        XCTAssertEqual(ConferenceInvitationStatus(media: []), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite()]), .ringing)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isVideo)]), .ringing)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isActive)]), .accepted)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite([.isActive, .isMissed])]), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isActive, duration: 0)]), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isMissed), invite()]), .ended)
    }
}
