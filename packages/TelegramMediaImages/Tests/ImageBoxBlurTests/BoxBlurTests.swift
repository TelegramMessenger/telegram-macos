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
}
