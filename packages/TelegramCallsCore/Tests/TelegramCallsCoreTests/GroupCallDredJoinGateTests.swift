import XCTest
@testable import TelegramCallsCore

final class GroupCallDredJoinGateTests: XCTestCase {
    private func request(wantsJoin: Bool = true, usesStreamPlayer: Bool = false, hasEngine: Bool = false, waitsForWeights: Bool = true) -> GroupCallDredJoinGate.Request {
        return GroupCallDredJoinGate.Request(wantsJoin: wantsJoin, usesStreamPlayer: usesStreamPlayer, hasEngine: hasEngine, waitsForWeights: waitsForWeights)
    }

    func testAHeldJoinResumesWhenTheWeightsSettle() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request()), .hold(startSettling: true))
        XCTAssertEqual(gate.decide(request(wantsJoin: false)), .none)
        XCTAssertEqual(gate.decide(request()), .hold(startSettling: false))
        XCTAssertTrue(gate.settle())
        XCTAssertEqual(gate.decide(request(wantsJoin: false)), .join)
        XCTAssertFalse(gate.isHolding)
        XCTAssertEqual(gate.decide(request(wantsJoin: false)), .none)
    }

    func testOnceSettledLaterJoinsGoAtOnce() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request()), .hold(startSettling: true))
        XCTAssertTrue(gate.settle())
        XCTAssertEqual(gate.decide(request()), .join)
        XCTAssertEqual(gate.decide(request()), .join)
    }

    func testNoJoinWantedHoldsNothingAndStartsNoTimer() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request(wantsJoin: false)), .none)
        XCTAssertFalse(gate.isSettling)
        XCTAssertFalse(gate.settle())
    }

    func testLeavingDuringTheWaitDropsTheJoin() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request()), .hold(startSettling: true))
        gate.cancel()
        XCTAssertFalse(gate.settle())
        XCTAssertEqual(gate.decide(request()), .none)
        XCTAssertEqual(gate.decide(request(wantsJoin: false)), .none)
    }

    func testAStreamCallIsNotHeld() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request(usesStreamPlayer: true)), .join)
        XCTAssertFalse(gate.isSettling)
    }

    func testARejoinWithAnExistingEngineIsNotHeld() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request(hasEngine: true)), .join)
        XCTAssertFalse(gate.isSettling)
    }

    func testWithoutDredOrWithWeightsInMemoryTheJoinIsNotHeld() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request(waitsForWeights: false)), .join)
        XCTAssertFalse(gate.isSettling)
    }

    func testABridgeWithoutDredNeverHoldsAJoin() {
        let settings = GroupCallDredSettings.resolve(lossValue: nil, receiveKillswitchValue: nil).available(bridgeSupportsDred: false)
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request(waitsForWeights: settings.needsWeights)), .join)
        XCTAssertFalse(gate.isSettling)
        let withDred = GroupCallDredSettings.resolve(lossValue: nil, receiveKillswitchValue: nil).available(bridgeSupportsDred: true)
        var heldGate = GroupCallDredJoinGate()
        XCTAssertEqual(heldGate.decide(request(waitsForWeights: withDred.needsWeights)), .hold(startSettling: true))
    }

    func testAHeldJoinThatBecomesAStreamGoesWithoutWaiting() {
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(request()), .hold(startSettling: true))
        XCTAssertEqual(gate.decide(request(usesStreamPlayer: true)), .join)
        XCTAssertFalse(gate.isHolding)
    }

    func testTheStreamPlayerIsUsedForANonConferenceStreamOnly() {
        XCTAssertTrue(GroupCallDredJoinGate.usesStreamPlayer(callIsStream: true, isConference: false))
        XCTAssertFalse(GroupCallDredJoinGate.usesStreamPlayer(callIsStream: true, isConference: true))
        XCTAssertFalse(GroupCallDredJoinGate.usesStreamPlayer(callIsStream: false, isConference: false))
        XCTAssertFalse(GroupCallDredJoinGate.usesStreamPlayer(callIsStream: false, isConference: true))
    }
}
