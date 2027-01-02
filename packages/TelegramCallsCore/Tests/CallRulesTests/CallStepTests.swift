import Foundation
import TelegramCore
@testable import CallRules
import XCTest

final class CallStepTests: XCTestCase {
    func testRustAnswersCarryTheCallsPayloads() {
        let id = CallId(id: 1, accessHash: 2), key = Data([1, 2, 3])
        let connection = CallSessionConnection.reflector(.init(id: 1, ip: "192.0.2.1", ipv6: "", isTcp: false, port: 443, peerTag: Data()))
        let active = CallSessionState.active(id: id, key: Data(count: 256), keyVisualHash: key, connections: .init(primary: connection, alternatives: []), maxLayer: 92, version: "13.0.0", customParameters: nil, allowsP2P: true, supportsConferenceCalls: false)
        let lost = CallSessionState.terminated(id: id, reason: .error(.disconnected), options: .reportRating)
        let started = CallStep(from: .accepting, to: active, engine: .connected, reception: 3, startedAt: 7, hangUpRequested: false)
        XCTAssertEqual(started.state, .active(7, 3, key))
        XCTAssertEqual(started.engine, .start)
        let ended = CallStep(from: active, to: lost, engine: .failed, reception: nil, startedAt: 7, hangUpRequested: false)
        XCTAssertEqual(ended.state, .terminated(id, .error(.disconnected), true))
        XCTAssertEqual(ended.engine, .stop)
        XCTAssertTrue(ended.isOver)
        XCTAssertFalse(ended.becomesRemovable || ended.losesConnection)
        XCTAssertEqual(callTone(for: .terminated(id, .error(.disconnected), true), isReconnecting: false, previous: active, hasCallContext: true, isOutgoing: true), .failed)
        XCTAssertEqual(callTerminationOutcome(lost), CallTerminationOutcome(error: .disconnected, ratingCallId: id))
        XCTAssertTrue(hangUpMakesCallRemovable(lost, isOutgoing: false, hasCallContext: true))
    }
}
