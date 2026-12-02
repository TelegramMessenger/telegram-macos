import XCTest
@testable import PremiumUI

final class StickersCarouselGeometryTests: XCTestCase {
    private let size = CGSize(width: 380, height: 356)

    func testIndexRoundsThePositionToTheNearestStickerAndWraps() {
        XCTAssertEqual(StickersCarouselGeometry.index(position: 0, count: 15), 0)
        XCTAssertEqual(StickersCarouselGeometry.index(position: 1.0 / 15.0 * 0.49, count: 15), 0)
        XCTAssertEqual(StickersCarouselGeometry.index(position: 1.0 / 15.0 * 0.51, count: 15), 1)
        XCTAssertEqual(StickersCarouselGeometry.index(position: 14.6 / 15.0, count: 15), 0)
        XCTAssertEqual(StickersCarouselGeometry.index(position: 0.5, count: 0), 0)
    }

    func testTheSelectedStickerIsFullSizeAndOpaque() {
        let item = StickersCarouselGeometry.item(at: 0, count: 15, position: 0, size: size)
        XCTAssertEqual(item.scale, 1, accuracy: 1e-9)
        XCTAssertEqual(item.opacity, 1, accuracy: 1e-6)
        XCTAssertEqual(item.frame.size, CGSize(width: 220, height: 220))
        XCTAssertEqual(item.frame.midX, -size.width - 110 - 30 + floor(size.width * 4) * 0.5, accuracy: 1e-6)
        XCTAssertEqual(item.frame.midY, size.height * 0.5, accuracy: 1e-6)
    }

    func testNeighboursShrinkAndFadeWithTheirAngularDistance() {
        let delta = CGFloat(1.0 / 15.0)
        let next = StickersCarouselGeometry.item(at: 1, count: 15, position: 0, size: size)
        let distance = delta * 2 * CGFloat.pi
        XCTAssertEqual(next.scale, 1 - distance * 0.75, accuracy: 1e-9)
        XCTAssertEqual(next.opacity, Float(1 - distance * 0.6), accuracy: 1e-6)
        let previous = StickersCarouselGeometry.item(at: 14, count: 15, position: 0, size: size)
        XCTAssertEqual(previous.scale, next.scale, accuracy: 1e-9)
        let opposite = StickersCarouselGeometry.item(at: 7, count: 14, position: 0, size: size)
        XCTAssertEqual(opposite.scale, 1 - CGFloat.pi * 0.75, accuracy: 1e-9)
    }

    func testScrollingByOneStickerStepMovesTheNextStickerToTheCentre() {
        let delta = CGFloat(1.0 / 15.0)
        let moved = StickersCarouselGeometry.item(at: 1, count: 15, position: delta, size: size)
        let centred = StickersCarouselGeometry.item(at: 0, count: 15, position: 0, size: size)
        XCTAssertEqual(moved.frame.midX, centred.frame.midX, accuracy: 1e-6)
        XCTAssertEqual(moved.frame.midY, centred.frame.midY, accuracy: 1e-6)
        XCTAssertEqual(moved.scale, 1, accuracy: 1e-9)
    }
}
