import ImageBoxBlur
import XCTest

final class BoxBlurTests: XCTestCase {
    func testBoxBlurPassAveragesWithEdgeExtension() throws {
        let row: [UInt8] = [0, 0, 0, 0, 30, 30, 30, 30, 90, 90, 90, 90]
        let blurred = try XCTUnwrap(boxBlurPass(row, width: 3, height: 1, rowBytes: 12, boxSize: 3))
        XCTAssertEqual(Array(blurred[0 ..< 4]), [10, 10, 10, 10])
        XCTAssertEqual(Array(blurred[4 ..< 8]), [40, 40, 40, 40])
        XCTAssertEqual(Array(blurred[8 ..< 12]), [70, 70, 70, 70])
    }

    func testRepeatedPassesMatchDirectConvolutionIncludingPadding() throws {
        for (width, height) in [(1, 1), (1, 4), (7, 2), (6, 9), (19, 17)] {
            let stride = width * 4 + 3
            for box in [1, 3, 5, 15] {
                var pixels = (0 ..< stride * height).map { UInt8(truncatingIfNeeded: $0 * 73 + $0 / 11) }
                for _ in 0 ..< 3 {
                    let actual = try XCTUnwrap(boxBlurPass(pixels, width: width, height: height, rowBytes: stride, boxSize: box))
                    var expected = pixels
                    let half = box / 2
                    for y in 0 ..< height {
                        for x in 0 ..< width {
                            for channel in 0 ..< 4 {
                                var sum = 0
                                for dy in -half ... half {
                                    let row = min(max(y + dy, 0), height - 1) * stride
                                    for dx in -half ... half {
                                        let column = min(max(x + dx, 0), width - 1) * 4
                                        sum += Int(pixels[row + column + channel])
                                    }
                                }
                                expected[y * stride + x * 4 + channel] = UInt8((sum + box * box / 2) / (box * box))
                            }
                        }
                    }
                    XCTAssertEqual(actual, expected)
                    pixels = actual
                }
            }
        }
    }

    func testInvalidBuffersAndKernels() {
        let pixels: [UInt8] = [0, 1, 2, 255]
        for (width, height, stride) in [(0, 1, 4), (1, 0, 4), (1, 2, 4), (2, 1, 4), (1, 1, 0), (Int.max, 1, 4)] {
            XCTAssertNil(boxBlurPass(pixels, width: width, height: height, rowBytes: stride, boxSize: 3))
        }
        for box in [-1, 0, 2, Int.max] {
            XCTAssertNil(boxBlurPass(pixels, width: 1, height: 1, rowBytes: 4, boxSize: box))
        }
        XCTAssertEqual(boxBlurPass(pixels, width: 1, height: 1, rowBytes: 4, boxSize: 1_000_001), pixels)
    }

    func testReciprocalBoundaryAndIdentityKernel() {
        let pixels: [UInt8] = (0 ..< 80).map { (i: Int) in UInt8((i * 53 + 17) & 0xFF) }
        XCTAssertEqual(boxBlurPass(pixels, width: 4, height: 4, rowBytes: 20, boxSize: 1), pixels)
        let divisor = UInt64(255 * 255)
        let round = divisor / 2
        let recip = ((UInt64(1) << 40) + divisor - 1) / divisor
        for sample in [UInt64(0), 1, 127, 128, 254, 255] {
            for offset in [UInt64(0), round, divisor - 1] where sample * divisor + offset <= 255 * divisor {
                let sum = sample * divisor + offset
                XCTAssertEqual(UInt8(((sum + round) * recip) >> 40), UInt8((sum + round) / divisor))
            }
        }
        XCTAssertNotNil(boxBlurPass(pixels, width: 4, height: 4, rowBytes: 20, boxSize: 255))
        XCTAssertNotNil(boxBlurPass(pixels, width: 4, height: 4, rowBytes: 20, boxSize: 257))
    }
}
