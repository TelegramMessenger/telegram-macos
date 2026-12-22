import Foundation
import XCTest
@testable import ChatWalletTransferMotion

final class ChatWalletTransferMotionTests: XCTestCase {
    func testFlightProgressClampsAndScalesWithDuration() {
        XCTAssertEqual(ChatWalletTransferFlightMotion.progress(now: 1.0, start: 2.0), 0.0)
        XCTAssertEqual(ChatWalletTransferFlightMotion.progress(now: 2.0, start: 2.0), 0.0)
        XCTAssertEqual(
            ChatWalletTransferFlightMotion.progress(now: 2.0 + ChatWalletTransferFlightMotion.duration * 0.5, start: 2.0),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            ChatWalletTransferFlightMotion.progress(now: 2.0 + ChatWalletTransferFlightMotion.duration, start: 2.0),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(ChatWalletTransferFlightMotion.progress(now: 10.0, start: 2.0), 1.0)
    }

    func testFlightCenterHitsEndpointsAndRisesUpward() {
        let origin = CGPoint(x: 40, y: 120)
        let target = CGPoint(x: 240, y: 20)
        let start = ChatWalletTransferFlightMotion.center(origin: origin, target: target, t: 0.0)
        let mid = ChatWalletTransferFlightMotion.center(origin: origin, target: target, t: 0.5)
        let end = ChatWalletTransferFlightMotion.center(origin: origin, target: target, t: 1.0)

        XCTAssertEqual(start.x, origin.x, accuracy: 0.0001)
        XCTAssertEqual(start.y, origin.y, accuracy: 0.0001)
        XCTAssertEqual(end.x, target.x, accuracy: 0.0001)
        XCTAssertEqual(end.y, target.y, accuracy: 0.0001)
        XCTAssertEqual(mid.x, 140, accuracy: 0.0001)
        XCTAssertLessThan(mid.y, target.y)
    }

    func testFlightWidthAndRotationAndAppearanceThreshold() {
        XCTAssertEqual(ChatWalletTransferFlightMotion.width(sourceWidth: 34, targetWidth: 64, t: 0.0), 34, accuracy: 0.0001)
        XCTAssertEqual(ChatWalletTransferFlightMotion.width(sourceWidth: 34, targetWidth: 64, t: 0.75), 56.5, accuracy: 0.0001)
        XCTAssertEqual(ChatWalletTransferFlightMotion.width(sourceWidth: 34, targetWidth: 64, t: 1.0), 64, accuracy: 0.0001)
        XCTAssertGreaterThan(ChatWalletTransferFlightMotion.width(sourceWidth: 40, targetWidth: 40, t: 0.375), 50)

        let baseSpeed = Float(2.0 * .pi / 26.0)
        XCTAssertEqual(ChatWalletTransferFlightMotion.rotationSpeed(t: 0.0), baseSpeed, accuracy: 0.0001)
        XCTAssertEqual(ChatWalletTransferFlightMotion.rotationSpeed(t: 0.6), 5.0, accuracy: 0.0001)
        XCTAssertEqual(ChatWalletTransferFlightMotion.rotationSpeed(t: 1.0), 5.0, accuracy: 0.0001)

        XCTAssertFalse(ChatWalletTransferFlightMotion.usesCardAppearance(t: 0.0))
        XCTAssertFalse(ChatWalletTransferFlightMotion.usesCardAppearance(t: 0.5))
        XCTAssertTrue(ChatWalletTransferFlightMotion.usesCardAppearance(t: 0.51))
        XCTAssertTrue(ChatWalletTransferFlightMotion.usesCardAppearance(t: 1.0))
    }

    func testArrivalMotionSettledStates() {
        let riseStart = ChatWalletTransferArrivalMotion.card(time: 0.0, finish: 0.0, rise: true, height: 100)
        XCTAssertEqual(riseStart.scale, 0.86, accuracy: 0.0001)
        XCTAssertEqual(riseStart.offset, 77.0, accuracy: 0.0001)
        XCTAssertEqual(riseStart.opacity, 0.0, accuracy: 0.0001)

        let riseSettled = ChatWalletTransferArrivalMotion.card(time: 1.0, finish: 1.5, rise: true, height: 100)
        XCTAssertEqual(riseSettled.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(riseSettled.offset, 0.0, accuracy: 0.0001)
        XCTAssertEqual(riseSettled.opacity, 1.0, accuracy: 0.0001)

        let popSettled = ChatWalletTransferArrivalMotion.card(time: 1.5, finish: 1.5, rise: false, height: 100)
        XCTAssertEqual(popSettled.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(popSettled.offset, 0.0, accuracy: 0.0001)
        XCTAssertEqual(popSettled.opacity, 1.0, accuracy: 0.0001)
    }

    func testArrivalBounceAffectsActiveFinishWindow() {
        let beforeBounce = ChatWalletTransferArrivalMotion.card(time: 1.5, finish: 0.0, rise: false, height: 100)
        let duringBounce = ChatWalletTransferArrivalMotion.card(time: 1.5, finish: 0.125, rise: false, height: 100)
        let afterBounce = ChatWalletTransferArrivalMotion.card(time: 1.5, finish: 1.2, rise: false, height: 100)

        XCTAssertEqual(beforeBounce.scale, 1.0, accuracy: 0.0001)
        XCTAssertNotEqual(duringBounce.scale, 1.0)
        XCTAssertEqual(afterBounce.scale, 1.0, accuracy: 0.0001)
    }
}
