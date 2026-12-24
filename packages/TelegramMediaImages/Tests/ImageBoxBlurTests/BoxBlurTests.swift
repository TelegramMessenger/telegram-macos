@testable import ImageBoxBlur
import XCTest

final class BoxBlurTests: XCTestCase {
    private func referenceBoxBlurPass(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int, boxSize: Int) -> [UInt8] {
        let half = boxSize / 2
        let divisor = UInt64(boxSize) * UInt64(boxSize)
        func firstSum(_ count: Int, value: (Int) -> UInt64) -> UInt64 {
            let end = min(half + 1, count)
            var sum = value(0) * UInt64(half + 1)
            for index in 1 ..< end {
                sum += value(index)
            }
            return sum + value(count - 1) * UInt64(half + 1 - end)
        }
        var columns = (0 ..< width * 4).map { offset in
            firstSum(height) { UInt64(pixels[$0 * rowBytes + offset]) }
        }
        var output = pixels
        for y in 0 ..< height {
            let row = y * rowBytes
            for channel in 0 ..< 4 {
                var sum = firstSum(width) { columns[$0 * 4 + channel] }
                for x in 0 ..< width {
                    output[row + x * 4 + channel] = UInt8((sum + divisor / 2) / divisor)
                    let leaving = max(x - half, 0) * 4 + channel
                    let entering = min(x + half + 1, width - 1) * 4 + channel
                    sum = sum - columns[leaving] + columns[entering]
                }
            }
            if y + 1 < height {
                let leaving = max(y - half, 0) * rowBytes
                let entering = min(y + half + 1, height - 1) * rowBytes
                for offset in columns.indices {
                    columns[offset] = columns[offset] - UInt64(pixels[leaving + offset]) + UInt64(pixels[entering + offset])
                }
            }
        }
        return output
    }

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

    func testReciprocalMatchesExactDivisionForAllFastBoxSizes() {
        for boxSize in stride(from: 3, through: maxFastBoxSize, by: 2) {
            let divisor = UInt64(boxSize) * UInt64(boxSize)
            let half = divisor / 2
            let (recip, shift) = reciprocal32(boxSize: boxSize)
            let r = UInt64(recip)
            let s = UInt64(shift)
            for q in UInt64(0) ... 255 {
                let low = q * divisor
                let high = q < 255 ? low + divisor - 1 : 255 * divisor + half
                XCTAssertEqual((low &* r) &>> s, q, "low mismatch for boxSize=\(boxSize) q=\(q)")
                XCTAssertEqual((high &* r) &>> s, q, "high mismatch for boxSize=\(boxSize) q=\(q)")
            }
        }
    }

    func testFastAndWidePathsMatchReferenceAcrossLayoutsAndBoundaries() throws {
        let sizes = [(1, 1), (1, 13), (13, 1), (2, 2), (17, 19), (70, 9), (9, 70)]
        let paddings = [0, 3, 4, 8]
        let boxes = [1, 3, 5, 63, 65, 255, 257, 1023, 1025]
        for (width, height) in sizes {
            for padding in paddings {
                let rowBytes = width * 4 + padding
                let trailing = padding == 3 ? 5 : 0
                let original = (0 ..< rowBytes * height + trailing).map {
                    UInt8(truncatingIfNeeded: $0 &* 97 &+ ($0 >> 3) ^ 0x5A)
                }
                for box in boxes {
                    let actual = try XCTUnwrap(boxBlurPass(original, width: width, height: height, rowBytes: rowBytes, boxSize: box))
                    let expected = referenceBoxBlurPass(original, width: width, height: height, rowBytes: rowBytes, boxSize: box)
                    XCTAssertEqual(actual, expected, "w=\(width) h=\(height) pad=\(padding) box=\(box)")
                }
            }
        }
    }

    func testPlanMultiPassMatchesReferenceAndPreservesCallerBuffer() throws {
        for (width, height, padding, trailing) in [(130, 19, 0, 0), (19, 17, 4, 0), (17, 13, 3, 5), (4, 3, 0, 0)] {
            let rowBytes = width * 4 + padding
            let original = (0 ..< rowBytes * height + trailing).map {
                UInt8(truncatingIfNeeded: $0 &* 131 &+ ($0 / 7))
            }
            let snapshot = original
            for radius in [3.0, 15.0, 63.0, 65.0, 255.0, 1025.0] {
                for iterations in [1, 2, 3] {
                    let plan = try XCTUnwrap(BoxBlurPlan(radius: radius, iterations: iterations))
                    let actual = try XCTUnwrap(plan.apply(to: original, width: width, height: height, rowBytes: rowBytes))
                    XCTAssertEqual(original, snapshot)
                    var expected = original
                    for _ in 0 ..< iterations {
                        expected = referenceBoxBlurPass(expected, width: width, height: height, rowBytes: rowBytes, boxSize: plan.boxSize)
                    }
                    XCTAssertEqual(actual, expected, "w=\(width) h=\(height) pad=\(padding) r=\(radius) it=\(iterations)")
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
}
