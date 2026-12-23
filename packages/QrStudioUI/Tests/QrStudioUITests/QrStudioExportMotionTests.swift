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

    func testSingleFrameAndMissingStickers() throws {
        XCTAssertEqual(try sticker(count: 1, period: 0.0).image(group: 3, at: 3.0, motion: qrStudioMotion)?.width, 1)
        XCTAssertNil(try sticker(count: 0, period: 0.0).image(group: 3, at: 3.0, motion: qrStudioMotion))
    }

    func testCanonicalEmojiPatternIsTheSameEveryTime() {
        let size = CGSize(width: 402.0, height: 874.0)
        let a = QrStudioEmojiPatternView.canonicalExportItems(size: size, fileCount: 3)
        let b = QrStudioEmojiPatternView.canonicalExportItems(size: size, fileCount: 3)
        XCTAssertFalse(a.isEmpty)
        XCTAssertEqual(a.map { $0.point }, b.map { $0.point })
        XCTAssertEqual(a.map { $0.content }, b.map { $0.content })
    }
}
