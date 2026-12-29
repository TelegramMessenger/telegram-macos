import Foundation
import QrStudioModel
import XCTest

final class QrStudioCodePillTests: XCTestCase {
    private func freeExpiring(at time: Double) -> QrStudioCodeState {
        var state = QrStudioCodeState()
        state.perform(.expire, at: time)
        return state
    }

    func testPaidStateHasNoWhiteGlass() {
        let state = QrStudioCodeState()
        XCTAssertFalse(state.removeFee)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 10), 0)
    }

    func testPourFillsThenBurnsDown() {
        let state = self.freeExpiring(at: 100)
        XCTAssertTrue(state.removeFee)
        XCTAssertTrue(state.expires)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 100), 0, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 100 + QrStudioBurn.refill), 210 * (1 - QrStudioBurn.refill / 60), accuracy: 0.1)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 130), 105, accuracy: 0.5)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 160), 0, accuracy: 0.001)
        var previous = CGFloat.greatestFiniteMagnitude
        for i in 1 ... 59 {
            let front = QrStudioBurn.front(state, width: 200, at: 100 + Double(i))
            XCTAssertLessThanOrEqual(front, previous)
            previous = front
        }
    }

    func testPermanentHasNoWhiteGlass() {
        var state = self.freeExpiring(at: 0)
        state.perform(.permanent, at: 20)
        XCTAssertTrue(state.removeFee)
        XCTAssertFalse(state.expires)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 25), 0, accuracy: 0.001)
    }

    func testRenewWhileExpiringPoursFromCurrentLevel() {
        var state = self.freeExpiring(at: 0)
        state.perform(.renew, at: 30)
        XCTAssertEqual(state.pourFrom, 0.5, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.front(state, width: 200, at: 30), 105, accuracy: 0.5)
    }

    func testRestoreReturnsToPaid() {
        var state = self.freeExpiring(at: 0)
        state.perform(.restore, at: 10)
        XCTAssertFalse(state.removeFee)
        XCTAssertFalse(state.expires)
    }

    func testNextCodeIsDueShortlyBeforeTheCurrentOneExpires() {
        let state = self.freeExpiring(at: 0)
        XCTAssertFalse(state.needsNextCode(at: 39.5))
        XCTAssertTrue(state.needsNextCode(at: 40.5))
        var permanent = state
        permanent.perform(.permanent, at: 1)
        XCTAssertFalse(permanent.needsNextCode(at: 100))
    }

    func testANewCodeRefillsWithItsOwnLifetime() {
        var state = self.freeExpiring(at: 0)
        state.adopt(deadline: 61.0 + 35.0, at: 61.0)
        XCTAssertEqual(state.issuedAt, 61.0)
        XCTAssertEqual(state.lifetime, 35.0, accuracy: 0.001)
        XCTAssertEqual(state.pourFrom, 0.0)
        XCTAssertEqual(state.remaining(at: 61.0), 35.0, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.level(state, at: 61.0 + QrStudioBurn.refill), 1.0, accuracy: 0.02)
    }

    func testACodeArrivingWhileThePourRunsKeepsIt() {
        var state = QrStudioCodeState()
        state.perform(.expire, at: 10.0)
        state.adopt(deadline: 10.1 + 45.0, at: 10.1)
        XCTAssertEqual(state.issuedAt, 10.0)
        XCTAssertEqual(state.remaining(at: 10.1), 45.0, accuracy: 0.001)
    }

    func testShatterOnlyWhenWhiteIsLeft() {
        let expiring = self.freeExpiring(at: 0)
        XCTAssertTrue(QrStudioBurn.shatters(expiring, action: .permanent))
        XCTAssertTrue(QrStudioBurn.shatters(expiring, action: .restore))
        XCTAssertFalse(QrStudioBurn.shatters(expiring, action: .renew))
        var permanent = expiring
        permanent.perform(.permanent, at: 1)
        XCTAssertFalse(QrStudioBurn.shatters(permanent, action: .restore))
        XCTAssertFalse(QrStudioBurn.shatters(permanent, action: .expire))
        XCTAssertFalse(QrStudioBurn.shatters(QrStudioCodeState(), action: .restore))
    }

    func testFlashPeaksAtTheEndOfThePour() {
        let state = self.freeExpiring(at: 0)
        XCTAssertEqual(QrStudioBurn.flash(state, at: 0.0), 0)
        XCTAssertEqual(QrStudioBurn.flash(state, at: QrStudioBurn.refill), 1, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.flash(state, at: 2.0), 0)
    }

}
