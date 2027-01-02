import XCTest
@testable import CallVideoCore

final class CallVideoConversionTests: XCTestCase {
    func testLopsidedChromaIsRefused() throws {
        let pixels = CallVideoFrame.Pixels(y: [UInt8](repeating: 0, count: 9 * 5), strideY: 9, u: [UInt8](repeating: 0, count: 9 * 5), strideU: 9, v: [UInt8](repeating: 0, count: 9 * 5), strideV: 9)
        let lopsided = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 9, height: 5), uv: .init(width: 9, height: 5))))
        XCTAssertNil(lopsided.bitmap(pixels))
    }

    func testSizesFollowTheRuleOfTheMacConverter() {
        func old(_ frame: CGSize, _ size: CGSize) -> CallVideoPictureSize {
            let scale = min(1, max(size.width / frame.width, size.height / frame.height))
            return CallVideoPictureSize(width: max(1, Int((frame.width * scale).rounded(.up))), height: max(1, Int((frame.height * scale).rounded(.up))))
        }
        let frames = [(1, 1), (2, 1), (640, 360), (641, 481), (1280, 720), (1920, 1080), (1080, 1920), (3, 4096), (4096, 4096)].map { CGSize(width: $0.0, height: $0.1) }
        let wanted: [CGSize] = [.zero, CGSize(width: 1, height: 1), CGSize(width: 0.4, height: 0.4), CGSize(width: 300, height: 200), CGSize(width: 320, height: 180), CGSize(width: 321, height: 181), CGSize(width: 640, height: 360),
                                CGSize(width: 1000, height: 10), CGSize(width: 10, height: 1000), CGSize(width: 5000, height: 5000), CGSize(width: -5, height: 80), CGSize(width: 1e12, height: 3), CGSize(width: 777.7, height: 444.4), CGSize(width: CGFloat.nan, height: 50), CGSize(width: 50, height: CGFloat.nan)]
        for frame in frames {
            for size in wanted {
                let fitted = CallVideoPictureSizes.fitted(frame, covering: size)
                XCTAssertEqual(fitted, old(frame, size), "\(frame) \(size)")
                XCTAssertLessThanOrEqual(fitted.width, Int(frame.width))
                XCTAssertLessThanOrEqual(fitted.height, Int(frame.height))
            }
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(CGSize(width: 640, height: 360), covering: CGSize(width: 320, height: 180)), CallVideoPictureSize(width: 320, height: 180))
        XCTAssertEqual(CallVideoPictureSizes.fitted(CGSize(width: 800, height: 400), covering: CGSize(width: 100, height: 100)), CallVideoPictureSize(width: 200, height: 100))
    }

    func testSizesNeverTrapOnFramesOrSlotsThatAreNotNumbers() {
        let one = CallVideoPictureSize(width: 1, height: 1)
        let frame = CGSize(width: 640, height: 360)
        for bad in [CGSize.zero, CGSize(width: -1, height: 5), CGSize(width: CGFloat.nan, height: 5), CGSize(width: CGFloat.infinity, height: 5), CGSize(width: -CGFloat.infinity, height: CGFloat.nan)] {
            let fitted = CallVideoPictureSizes.fitted(bad, covering: CGSize(width: 10, height: 10))
            XCTAssertTrue(fitted.width >= 1 && fitted.height >= 1)
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(.zero, covering: CGSize(width: 10, height: 10)), one)
        for bad in [CGSize(width: CGFloat.nan, height: CGFloat.nan), CGSize(width: -CGFloat.infinity, height: 3), CGSize(width: 0, height: -2), CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity), CGSize(width: CGFloat.infinity, height: 1)] {
            let fitted = CallVideoPictureSizes.fitted(frame, covering: bad)
            XCTAssertTrue((1 ... 640).contains(fitted.width) && (1 ... 360).contains(fitted.height), "\(bad)")
        }
        XCTAssertEqual(CallVideoPictureSizes.fitted(frame, covering: CGSize(width: -CGFloat.infinity, height: -CGFloat.infinity)), one)
        XCTAssertEqual(CallVideoPictureSizes.fitted(frame, covering: CGSize(width: CGFloat.infinity, height: 1)), CallVideoPictureSize(width: 640, height: 360))
        let plan = CallVideoPictureSizes.plan(for: frame, wanted: [1: CGSize(width: 320, height: 180), 2: CGSize(width: 320, height: 100), 3: CGSize(width: 9999, height: 9999)])
        XCTAssertEqual(plan, [1: .init(width: 320, height: 180), 2: .init(width: 320, height: 180), 3: .init(width: 640, height: 360)])
    }
}
