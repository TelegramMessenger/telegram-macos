import Foundation
import TelegramCore
@testable import TelegramCallsCore
import XCTest

final class CallStepTests: XCTestCase {
    private let id = CallId(id: 1, accessHash: 2)
    private let key = Data([1, 2, 3])

    private var active: CallSessionState {
        let connection = CallSessionConnection.reflector(.init(id: 1, ip: "192.0.2.1", ipv6: "", isTcp: false, port: 443, peerTag: Data()))
        return .active(id: id, key: Data(count: 256), keyVisualHash: key, connections: .init(primary: connection, alternatives: []), maxLayer: 92, version: "13.0.0", customParameters: nil, allowsP2P: true, supportsConferenceCalls: false)
    }

    private struct Shown: Equatable {
        var state: CallState.State?
        var engine = CallStep.Engine.keep
        var losesConnection = false, isOver = false, becomesRemovable = false
    }

    private func run(_ states: [(CallSessionState, OngoingCallContextState.State?)], hangUpRequested: Bool = false) -> [Shown] {
        var previous: CallSessionState?
        return states.map { next, engine in
            let step = CallStep(from: previous, to: next, engine: engine, reception: 3, startedAt: 7, hangUpRequested: hangUpRequested)
            previous = next
            return Shown(state: step.state, engine: step.engine, losesConnection: step.losesConnection, isOver: step.isOver, becomesRemovable: step.becomesRemovable)
        }
    }

    func testAnAcceptedCallStartsItsEngineOnceAndStopsItOnce() {
        let hungUp = CallSessionTerminationReason.ended(.hungUp)
        XCTAssertEqual(run([(.ringing, nil), (.accepting, nil), (active, nil), (active, .initializing), (active, .connected), (.dropping(reason: hungUp), .connected), (.terminated(id: id, reason: hungUp, options: .reportRating), .connected)]), [
            Shown(state: .ringing),
            Shown(state: .connecting(nil)),
            Shown(state: .connecting(key), engine: .start),
            Shown(state: .connecting(key)),
            Shown(state: .active(7, 3, key)),
            Shown(state: .terminating(hungUp), engine: .stop, isOver: true),
            Shown(state: .terminated(id, hungUp, true), isOver: true, becomesRemovable: true),
        ])
    }

    func testAPlacedCallShowsWhenTheOtherSideRings() {
        XCTAssertEqual(run([(.requesting(ringing: false), nil), (.requesting(ringing: true), nil), (active, nil)]).map(\.state), [.requesting(false), .requesting(true), .connecting(key)])
    }

    func testADeclinedCallNeverStartsAnEngineAndCloses() {
        let reason = CallSessionTerminationReason.ended(.hungUp)
        XCTAssertEqual(run([(.ringing, nil), (.terminated(id: id, reason: reason, options: []), nil)], hangUpRequested: true).last,
                       Shown(state: .terminated(id, reason, false), isOver: true, becomesRemovable: true))
    }

    func testABusyCallStaysForCallingAgainUnlessTheUserHungUp() {
        let states: [(CallSessionState, OngoingCallContextState.State?)] = [(.requesting(ringing: true), nil), (.terminated(id: id, reason: .ended(.busy), options: []), nil)]
        XCTAssertEqual(run(states).last?.becomesRemovable, false)
        XCTAssertEqual(run(states, hangUpRequested: true).last?.becomesRemovable, true)
    }

    func testNetworkLossReconnectsAndThenDropsTheCall() {
        let lost = CallSessionTerminationReason.error(.disconnected)
        XCTAssertEqual(run([(active, .connected), (active, .reconnecting), (active, .connected), (active, .failed), (.terminated(id: id, reason: lost, options: []), .failed)]), [
            Shown(state: .active(7, 3, key), engine: .start),
            Shown(state: .reconnecting(7, 3, key)),
            Shown(state: .active(7, 3, key)),
            Shown(losesConnection: true),
            Shown(state: .terminated(id, lost, false), engine: .stop, isOver: true),
        ])
    }

    func testHangingUpWhileConnectingStopsTheEngineAndCloses() {
        let hungUp = CallSessionTerminationReason.ended(.hungUp)
        XCTAssertEqual(run([(.accepting, nil), (active, .initializing), (.terminated(id: id, reason: hungUp, options: []), .initializing), (.terminated(id: id, reason: hungUp, options: []), nil)], hangUpRequested: true), [
            Shown(state: .connecting(nil)),
            Shown(state: .connecting(key), engine: .start),
            Shown(state: .terminated(id, hungUp, false), engine: .stop, isOver: true, becomesRemovable: true),
            Shown(state: .terminated(id, hungUp, false), isOver: true),
        ])
    }

    func testAConferenceTakesTheCallOverSilently() {
        XCTAssertEqual(run([(active, .connected), (.switchedToConference(slug: "x"), .connected)]).last, Shown(engine: .stop))
    }
}
