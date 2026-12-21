import XCTest
import FeatureNavigation

final class LottieFramePixelsTests: XCTestCase {
    private final class RecordingRenderer: LottieFrameRenderer {
        var calls: [(index: Int32, timeout: TimeInterval?)] = []

        func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
            guard LottieFramePixels.fit(pixels, width: width, height: height, bytesPerRow: bytesPerRow) else {
                return false
            }
            calls.append((index, nil))
            for row in 0 ..< Int(height) {
                for column in 0 ..< Int(width) * 4 {
                    pixels[row * Int(bytesPerRow) + column] = UInt8(truncatingIfNeeded: Int(index) + row + column)
                }
            }
            return true
        }

        func endFrame() -> Int32 {
            return 60
        }
    }

    func testFitAcceptsBuffersThatCoverEveryRow() {
        XCTAssertTrue(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: 4, height: 4, bytesPerRow: 16))
        XCTAssertTrue(LottieFramePixels.fit([UInt8](repeating: 0, count: 96), width: 4, height: 4, bytesPerRow: 24))
        XCTAssertTrue(LottieFramePixels.fit([UInt8](repeating: 0, count: 100), width: 4, height: 4, bytesPerRow: 16))
    }

    func testFitRejectsShortBuffersAndBadGeometry() {
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 63), width: 4, height: 4, bytesPerRow: 16))
        XCTAssertFalse(LottieFramePixels.fit([], width: 1, height: 1, bytesPerRow: 4))
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: 4, height: 4, bytesPerRow: 15))
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: 0, height: 4, bytesPerRow: 16))
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: 4, height: 0, bytesPerRow: 16))
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: -4, height: -4, bytesPerRow: -16))
        XCTAssertFalse(LottieFramePixels.fit([UInt8](repeating: 0, count: 64), width: .max, height: .max, bytesPerRow: .max))
    }

    func testWaitingFallsBackToTheCheckedRender() {
        let renderer = RecordingRenderer()
        var pixels = [UInt8](repeating: 0, count: 2 * 12)
        XCTAssertTrue(renderer.renderFrameWaiting(with: 3, pixels: &pixels, width: 2, height: 2, bytesPerRow: 12, timeout: 1))
        XCTAssertEqual(renderer.calls.count, 1)
        XCTAssertEqual(Array(pixels[0 ..< 8]), [3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertEqual(Array(pixels[8 ..< 12]), [0, 0, 0, 0])
        XCTAssertEqual(Array(pixels[12 ..< 20]), [4, 5, 6, 7, 8, 9, 10, 11])

        var short = [UInt8](repeating: 0, count: 23)
        XCTAssertFalse(renderer.renderFrameWaiting(with: 3, pixels: &short, width: 2, height: 2, bytesPerRow: 12, timeout: 1))
        XCTAssertEqual(renderer.calls.count, 1)
        XCTAssertEqual(short, [UInt8](repeating: 0, count: 23))
    }
}
