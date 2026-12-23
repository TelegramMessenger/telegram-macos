import Foundation
import XCTest
@testable import PeerInfoLayout

final class PeerInfoCoverGeometryTests: XCTestCase {
    func testCoverPatternOpensWithTheScrollAndStopsAtFull() {
        XCTAssertEqual(PeerInfoCoverGeometry.patternFraction(scrollOffset: -40, headerHeight: 200), 0.341, accuracy: 1e-9)
        XCTAssertEqual(PeerInfoCoverGeometry.patternFraction(scrollOffset: 50, headerHeight: 200), 0.591, accuracy: 1e-9)
        XCTAssertEqual(PeerInfoCoverGeometry.patternFraction(scrollOffset: 400, headerHeight: 200), 1)
        XCTAssertEqual(PeerInfoCoverGeometry.patternFraction(scrollOffset: 0, headerHeight: 0), 0.341)
        XCTAssertEqual(PeerInfoCoverGeometry.patternFraction(scrollOffset: 1, headerHeight: 0), 1)
    }

    func testOrbitPullKeepsItsDirectionAndSaturates() {
        XCTAssertEqual(ProfileGiftOrbitGeometry.liquidPull(CGSize(width: 0.005, height: 0), radius: 34, orbitRadius: 52), CGSize(width: 0, height: 0))
        let pull = ProfileGiftOrbitGeometry.liquidPull(CGSize(width: 20, height: -240), radius: 34, orbitRadius: 52)
        XCTAssertEqual(pull.width, 1.5529503225818908, accuracy: 1e-6)
        XCTAssertEqual(pull.height, -18.63540387098269, accuracy: 1e-6)
        let far = ProfileGiftOrbitGeometry.liquidPull(CGSize(width: 9000, height: 0), radius: 34, orbitRadius: 52)
        XCTAssertEqual(far.width, 34 * 0.55, accuracy: 1e-6)
    }

    func testOrbitLightsMoveOnlyTheirPositions() {
        let lights: [Float] = [1, 2, 3, 4, 5, 6, 7, 11, 12, 13, 14, 15, 16, 17]
        XCTAssertEqual(ProfileGiftOrbitGeometry.moved(lights, x: 10, y: -2), [11, 0, 3, 4, 5, 6, 7, 21, 10, 13, 14, 15, 16, 17])
        XCTAssertEqual(ProfileGiftOrbitGeometry.moved([1, 2, 3], x: 10, y: 10), [1, 2, 3])
        XCTAssertEqual(ProfileGiftOrbitGeometry.moved([], x: 1, y: 1), [])
    }

    func testOrbitPointsSnapToBackingPixels() {
        XCTAssertEqual(ProfileGiftOrbitGeometry.snapped(CGPoint(x: 10.3, y: 4.8), scale: 2), CGPoint(x: 10.5, y: 5))
        XCTAssertEqual(ProfileGiftOrbitGeometry.snapped(CGPoint(x: 10.3, y: 4.8), scale: 1), CGPoint(x: 10, y: 5))
    }

    func testTheLensAmountOnlyChangesOutsideItsMargin() {
        let amount = ProfileGiftOrbitGeometry.lensAmount(radius: 20, current: 0)
        XCTAssertEqual(amount, 38)
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensAmount(radius: 20, current: amount), amount)
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensAmount(radius: 22, current: amount), amount)
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensAmount(radius: 24, current: amount), 46)
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensAmount(radius: 10, current: amount), 20)
    }

    func testTheLensFrameGrowsInStepsAroundTheGift() {
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensFrame(center: CGPoint(x: 20, y: 20), radius: 20, amount: 38), CGRect(x: -44, y: -44, width: 128, height: 128))
        XCTAssertEqual(ProfileGiftOrbitGeometry.lensFrame(center: CGPoint(x: 1.4, y: 1.6), radius: 0, amount: 0), CGRect(x: -15, y: -14, width: 32, height: 32))
    }
}
