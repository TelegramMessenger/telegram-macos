import XCTest
import TelegramCore
@testable import TelegramCallsCore

final class CallRemovalTests: XCTestCase {
    private let callId = CallId(id: 1, accessHash: 2)

    func testHangingUpADisconnectedCallMakesItRemovable() {
        let state: CallSessionState = .terminated(id: callId, reason: .error(.disconnected), options: [])
        XCTAssertTrue(hangUpMakesCallRemovable(state, isOutgoing: false, hasCallContext: true))
        XCTAssertTrue(hangUpMakesCallRemovable(state, isOutgoing: true, hasCallContext: true))
    }

    func testHangingUpABusyCallMakesItRemovable() {
        let state: CallSessionState = .terminated(id: callId, reason: .ended(.busy), options: [])
        XCTAssertTrue(hangUpMakesCallRemovable(state, isOutgoing: true, hasCallContext: false))
    }

    func testHangingUpAnOutgoingCallBeforeItConnectsMakesItRemovable() {
        XCTAssertTrue(hangUpMakesCallRemovable(.requesting(ringing: true), isOutgoing: true, hasCallContext: false))
    }

    func testHangingUpALiveCallWaitsForTermination() {
        XCTAssertFalse(hangUpMakesCallRemovable(.ringing, isOutgoing: false, hasCallContext: false))
        XCTAssertFalse(hangUpMakesCallRemovable(.requesting(ringing: true), isOutgoing: true, hasCallContext: true))
        XCTAssertFalse(hangUpMakesCallRemovable(nil, isOutgoing: true, hasCallContext: false))
    }

    func testRecallScreenStaysOnlyWhenTheUserDidNotHangUp() {
        XCTAssertTrue(terminationKeepsCallForRecall(.error(.disconnected), hangUpRequested: false))
        XCTAssertTrue(terminationKeepsCallForRecall(.ended(.busy), hangUpRequested: false))
        XCTAssertFalse(terminationKeepsCallForRecall(.error(.disconnected), hangUpRequested: true))
        XCTAssertFalse(terminationKeepsCallForRecall(.ended(.busy), hangUpRequested: true))
        XCTAssertFalse(terminationKeepsCallForRecall(.ended(.hungUp), hangUpRequested: false))
    }

    func testRemovingACallClearsOnlyItsOwnSlot() {
        final class Session {}
        let current = Session(), stale = Session()
        XCTAssertNil(callSlot(current, removing: current))
        XCTAssertTrue(callSlot(current, removing: stale) === current)
        XCTAssertNil(callSlot(nil, removing: stale))
    }

    func testGroupCallClosingLateKeepsTheNextGroupCallsSlot() {
        final class GroupCall {}
        let leaving = GroupCall(), joined = GroupCall()
        XCTAssertTrue(callSlot(joined, removing: leaving) === joined)
        XCTAssertNil(callSlot(leaving, removing: leaving))
    }
}
