import Foundation
import InputDataUI
import LoomCore
import XCTest
@testable import LockdownDialogs

final class LockdownConfirmationSessionTests: XCTestCase {
    func testFinishTrueConfirmsOnceAndIgnoresSubsequentCloseAndFinish() {
        var results: [Bool] = []
        do {
            let session = LockdownConfirmationSession { results.append($0) }
            session.finish(.bool(true))
            session.finish(.bool(false))
            session.close()
        }
        XCTAssertEqual(results, [true])
    }

    func testFinishFalseAndNonBooleanFailClosedOnce() {
        var falseResults: [Bool] = []
        do {
            let session = LockdownConfirmationSession { falseResults.append($0) }
            session.finish(.bool(false))
            session.finish(.bool(true))
        }
        XCTAssertEqual(falseResults, [false])

        var nullResults: [Bool] = []
        do {
            let session = LockdownConfirmationSession { nullResults.append($0) }
            session.finish(.null)
            session.finish(.bool(true))
        }
        XCTAssertEqual(nullResults, [false])
    }

    func testCloseAndDeinitFailClosedOnce() {
        var closeResults: [Bool] = []
        do {
            let session = LockdownConfirmationSession { closeResults.append($0) }
            session.close()
            session.close()
        }
        XCTAssertEqual(closeResults, [false])

        var deinitResults: [Bool] = []
        do {
            _ = LockdownConfirmationSession { deinitResults.append($0) }
        }
        XCTAssertEqual(deinitResults, [false])
    }

    func testDissolveWithoutAttachedModalCompletesImmediately() {
        var finished = 0
        let session = LockdownConfirmationSession { _ in }
        session.dissolve { finished += 1 }
        XCTAssertEqual(finished, 1)
    }

    func testBindSetsWarningFlagAndSliderLayerFactory() {
        let session = LockdownConfirmationSession { _ in }
        var config = LoomScreenConfiguration()
        session.bind(&config)
        XCTAssertEqual(config.state["hasWarning"], .bool(LockdownConfirmationSession.warningData != nil))
        XCTAssertNotNil(config.layers)
        XCTAssertNotNil(config.media)
    }
}
