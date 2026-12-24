import XCTest
import TelegramCore
@testable import TelegramCallsCore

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

    func testOnlyConferenceInvitationsRingWithALocalTimeout() {
        XCTAssertEqual(incomingRingingTimeout(isIncomingConference: true), 90)
        XCTAssertNil(incomingRingingTimeout(isIncomingConference: false))
    }

    func testConferenceInviteReadsTheFirstActionAndPrioritizesEndMarkers() {
        func invite(_ flags: TelegramMediaActionType.ConferenceCall.Flags = [], duration: Int32? = nil) -> TelegramMediaAction {
            .init(action: .conferenceCall(.init(callId: 1, duration: duration, flags: flags, otherParticipants: [])))
        }
        XCTAssertEqual(ConferenceInvitationStatus(media: []), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite()]), .ringing)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isVideo)]), .ringing)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isActive)]), .accepted)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite([.isActive, .isMissed])]), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isActive, duration: 0)]), .ended)
        XCTAssertEqual(ConferenceInvitationStatus(media: [invite(.isMissed), invite()]), .ended)
    }
}
