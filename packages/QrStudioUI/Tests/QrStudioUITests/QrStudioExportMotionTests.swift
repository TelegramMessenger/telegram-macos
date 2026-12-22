import CoreGraphics
import XCTest
@testable import QrStudioUI

final class QrStudioExportMotionTests: XCTestCase {
    private func sticker(count: Int, period: Double) throws -> QrStudioExportSticker {
        QrStudioExportSticker(frames: try (0 ..< count).map { try XCTUnwrap(qrStudioBitmapImage(width: $0 + 1, height: 1) { _ in }) }, period: period)
    }

    func testExportFramesFollowTheMotionDocumentClock() throws {
        let sticker = try sticker(count: 12, period: 3.0)
        for (group, time, frame) in [(0, 0.0, 0), (1, 0.0, 2), (3, 0.0, 6), (5, 0.0, 10), (0, 1.5, 6), (3, 1.5, 0), (0, 3.0, 0), (1, 3.125, 2)] {
            XCTAssertEqual(sticker.image(group: group, at: time, motion: qrStudioMotion)?.width, frame + 1, "group \(group) at \(time)")
        }
    }

    func testFrameStepKeepsThirtyFramesPerSecond() {
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 60.0), 2)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 30.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 24.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 120.0), 4)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 0.0), 1)
    }

    func testSingleFrameAndMissingStickers() throws {
        XCTAssertEqual(try sticker(count: 1, period: 0.0).image(group: 3, at: 3.0, motion: qrStudioMotion)?.width, 1)
        XCTAssertNil(try sticker(count: 0, period: 0.0).image(group: 3, at: 3.0, motion: qrStudioMotion))
    }
}
