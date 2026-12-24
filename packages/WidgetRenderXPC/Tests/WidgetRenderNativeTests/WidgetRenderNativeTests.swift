import XCTest
import WidgetRenderCore
import WidgetRenderNative

final class WidgetRenderNativeTests: XCTestCase {
    private func apply(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, _ coefficients: [Int16], divisor: Int32 = 1024) -> Bool {
        let length = pixels.count
        return WRPixelsApplyColorMatrix(&pixels, length, width, height, bytesPerRow, coefficients, coefficients.count, divisor)
    }

    private func identity(_ scale: Int16 = 1024) -> [Int16] {
        var values = [Int16](repeating: 0, count: 16)
        for index in [0, 5, 10, 15] { values[index] = scale }
        return values
    }

    func testIdentityKeepsEveryByteAndTheRowPadding() {
        var pixels: [UInt8] = []
        for row in 0 ..< 3 {
            pixels += (0 ..< 12).map { UInt8(row * 40 + $0 * 7) }
            pixels += [0xAB, 0xCD, 0xEF, 0x01]
        }
        let before = pixels
        XCTAssertTrue(apply(&pixels, width: 3, height: 3, bytesPerRow: 16, identity()))
        XCTAssertEqual(pixels, before)
    }

    func testChannelRotationsAreExactAndKeepAlpha() throws {
        var pixels: [UInt8] = [10, 40, 90, 128, 10, 40, 90, 128]
        let first = try XCTUnwrap(WidgetColorMatrix([0, 1, 0, 0, 0, 1, 1, 0, 0]))
        let second = try XCTUnwrap(WidgetColorMatrix([0, 0, 1, 1, 0, 0, 0, 1, 0]))
        XCTAssertTrue(apply(&pixels, width: 2, height: 1, bytesPerRow: 8, first.coefficients, divisor: WidgetColorMatrix.divisor))
        XCTAssertEqual(pixels, [90, 10, 40, 128, 90, 10, 40, 128])
        XCTAssertTrue(apply(&pixels, width: 2, height: 1, bytesPerRow: 8, second.coefficients, divisor: WidgetColorMatrix.divisor))
        XCTAssertEqual(pixels, [10, 40, 90, 128, 10, 40, 90, 128])
    }

    func testMonochromeMatrixGraysAPixelAndKeepsAlpha() throws {
        let luma = [0.299, 0.587, 0.114]
        let matrix = try XCTUnwrap(WidgetColorMatrix((0 ..< 3).flatMap { _ in luma }))
        var pixels: [UInt8] = [0, 0, 255, 255]
        XCTAssertTrue(apply(&pixels, width: 1, height: 1, bytesPerRow: 4, matrix.coefficients, divisor: WidgetColorMatrix.divisor))
        XCTAssertEqual(pixels[0], pixels[1])
        XCTAssertEqual(pixels[1], pixels[2])
        XCTAssertEqual(Int(pixels[2]), 76, accuracy: 1)
        XCTAssertEqual(pixels[3], 255)
    }

    func testResultsAreRoundedToNearestAndClampedToBytes() {
        var coefficients = identity()
        coefficients[0] = 512
        coefficients[5] = 4096
        coefficients[10] = -1024
        var pixels: [UInt8] = [1, 100, 30, 255, 3, 10, 200, 0]
        XCTAssertTrue(apply(&pixels, width: 2, height: 1, bytesPerRow: 8, coefficients))
        XCTAssertEqual(pixels, [1, 255, 0, 255, 2, 40, 0, 0])
    }

    func testInvalidInputsAreRejectedWithoutTouchingPixels() {
        let original: [UInt8] = (0 ..< 32).map { UInt8($0 * 5) }
        var pixels = original
        XCTAssertFalse(apply(&pixels, width: 2, height: 2, bytesPerRow: 8, [Int16](repeating: 1, count: 15)))
        XCTAssertFalse(apply(&pixels, width: 2, height: 2, bytesPerRow: 8, [Int16](repeating: 1, count: 17)))
        XCTAssertFalse(apply(&pixels, width: 2, height: 2, bytesPerRow: 8, []))
        XCTAssertFalse(apply(&pixels, width: 2, height: 2, bytesPerRow: 8, identity(), divisor: 0))
        XCTAssertFalse(apply(&pixels, width: 2, height: 2, bytesPerRow: 8, identity(), divisor: -1024))
        XCTAssertFalse(apply(&pixels, width: 0, height: 2, bytesPerRow: 8, identity()))
        XCTAssertFalse(apply(&pixels, width: 2, height: 0, bytesPerRow: 8, identity()))
        XCTAssertFalse(apply(&pixels, width: 3, height: 2, bytesPerRow: 8, identity()))
        XCTAssertFalse(apply(&pixels, width: 2, height: 5, bytesPerRow: 8, identity()))
        XCTAssertFalse(apply(&pixels, width: 1, height: 3, bytesPerRow: Int.max, identity()))
        XCTAssertEqual(pixels, original)
        XCTAssertTrue(apply(&pixels, width: 2, height: 4, bytesPerRow: 8, identity()))
        XCTAssertEqual(pixels, original)
    }

    func testMatchesAnIndependentReferenceOnPseudoRandomFrames() {
        var seed: UInt64 = 0x2545F4914F6CDD1D
        func next(_ range: ClosedRange<Int>) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Int((seed >> 33) % UInt64(range.count))
        }
        for _ in 0 ..< 200 {
            let width = next(1 ... 9), height = next(1 ... 5), bytesPerRow = width * 4 + next(0 ... 3) * 4
            let divisor = Int32(next(1 ... 4096))
            let coefficients = (0 ..< 16).map { _ in Int16(next(-3000 ... 3000)) }
            var pixels = (0 ..< bytesPerRow * height).map { _ in UInt8(next(0 ... 255)) }
            var expected = pixels
            for row in 0 ..< height {
                for column in 0 ..< width {
                    let start = row * bytesPerRow + column * 4
                    let source = (0 ..< 4).map { Int(pixels[start + $0]) }
                    for destination in 0 ..< 4 {
                        let sum = (0 ..< 4).reduce(Int(divisor) / 2) { $0 + source[$1] * Int(coefficients[$1 * 4 + destination]) }
                        expected[start + destination] = UInt8(min(255, max(0, sum / Int(divisor))))
                    }
                }
            }
            XCTAssertTrue(apply(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, coefficients, divisor: divisor))
            XCTAssertEqual(pixels, expected)
        }
    }
}
