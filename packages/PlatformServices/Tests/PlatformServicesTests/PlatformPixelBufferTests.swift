import Foundation
import PlatformServices
import XCTest

final class PlatformPixelBufferTests: XCTestCase {
    private let expected: [UInt8] = [10, 20, 30, 40, 50, 60, 70, 80]

    private func pixels(_ bytes: [UInt8], _ format: PlatformPixelFormat, row: Int, height: Int = 1, offset: Int = 0, opaque: Bool = false) -> [UInt8]? {
        let layout = PlatformPixelLayout(width: 2, height: height, bytesPerRow: row, offset: offset, format: format, isOpaque: opaque)
        return PlatformImage(data: Data(bytes), layout: layout)?.pixels.map { [UInt8]($0.premultipliedRGBA) }
    }

    func testEveryIntegerFormatReadsAsRGBA() {
        XCTAssertEqual(pixels(expected, .rgba8, row: 8), expected)
        XCTAssertEqual(pixels([30, 20, 10, 40, 70, 60, 50, 80], .bgra8, row: 8), expected)
        XCTAssertEqual(pixels(expected.flatMap { [0, $0] }, .rgba16, row: 16), expected)
        XCTAssertNil(pixels([UInt8](repeating: 0, count: 16), .rgba16Float, row: 16))
    }

    func testPaddingOffsetSlicesAndOpaquePixels() {
        XCTAssertEqual(pixels([9, 9] + expected + [7, 7] + expected + [7, 7], .rgba8, row: 10, height: 2, offset: 2), expected + expected)
        XCTAssertEqual(pixels(expected, .rgba8, row: 8, opaque: true), [10, 20, 30, 255, 50, 60, 70, 255])
        let slice = Data([1, 2, 3] + expected).dropFirst(3)
        XCTAssertEqual(PlatformImage(data: slice, layout: PlatformPixelLayout(width: 2, height: 1, bytesPerRow: 8, format: .rgba8))?.pixels?.premultipliedRGBA, Data(expected))
    }

    func testLayoutsThatDoNotFitTheBytesAreRejected() {
        XCTAssertNil(pixels(expected, .rgba8, row: 7))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, height: 2))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, offset: 1))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, offset: -1))
        XCTAssertNil(pixels(expected, .rgba8, row: 8, height: 0))
        XCTAssertNil(pixels(expected, .rgba8, row: .max, height: 2))
        XCTAssertNil(PlatformPixelLayout(width: .max, height: 1, bytesPerRow: .max, format: .bgra8).byteCount)
    }

    func testUnalignedWidthsAndBlackOverlayMatchReference() throws {
        func product(_ x: Int, _ y: Int) -> Int { (x * y + 127) / 255 }
        for width in [1, 3, 5, 17] {
            let height = 3
            let rgba = (0..<(width * height * 4)).map { UInt8(($0 * 53 + 17) & 255) }
            let bgraRow = width * 4 + 5
            var bgra = [UInt8](repeating: 0xEE, count: 3 + bgraRow * height)
            for y in 0..<height {
                for x in 0..<width {
                    let s = (y * width + x) * 4, d = 3 + y * bgraRow + x * 4
                    bgra[d] = rgba[s + 2]; bgra[d + 1] = rgba[s + 1]; bgra[d + 2] = rgba[s]; bgra[d + 3] = rgba[s + 3]
                }
            }
            let bgraLayout = PlatformPixelLayout(width: width, height: height, bytesPerRow: bgraRow, offset: 3, format: .bgra8)
            let bgraBuffer = try XCTUnwrap(PlatformPixelBuffer(data: Data(bgra), layout: bgraLayout))
            XCTAssertEqual(bgraBuffer.pixels()?.premultipliedRGBA, Data(rgba))

            let r16Row = width * 8 + 4
            var r16 = [UInt8](repeating: 0xAA, count: 2 + r16Row * height)
            for y in 0..<height {
                for x in 0..<width {
                    let s = (y * width + x) * 4, d = 2 + y * r16Row + x * 8
                    r16[d + 1] = rgba[s]; r16[d + 3] = rgba[s + 1]; r16[d + 5] = rgba[s + 2]; r16[d + 7] = rgba[s + 3]
                }
            }
            let r16Layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: r16Row, offset: 2, format: .rgba16, isOpaque: true)
            let r16Buffer = try XCTUnwrap(PlatformPixelBuffer(data: Data(r16), layout: r16Layout))
            var expectedOpaque = rgba
            for i in stride(from: 3, to: expectedOpaque.count, by: 4) { expectedOpaque[i] = 255 }
            XCTAssertEqual(r16Buffer.pixels()?.premultipliedRGBA, Data(expectedOpaque))

            let baseBuffer = try XCTUnwrap(PlatformPixelBuffer(data: Data(rgba), layout: PlatformPixelLayout(width: width, height: height, bytesPerRow: width * 4, format: .rgba8)))
            for opacity in [0.0, 0.37, 1.0] {
                let alpha = Int((Float(opacity) * 255).rounded())
                var expectedTint = [UInt8](repeating: 0, count: rgba.count)
                var expectedMask = [UInt8](repeating: 0, count: rgba.count)
                for i in stride(from: 0, to: rgba.count, by: 4) {
                    let cov = Int(rgba[i + 3])
                    let fill = alpha == 255 ? cov * cov / 255 : product(cov, product(cov, alpha))
                    expectedMask[i + 3] = UInt8(255 - cov + fill)
                    for c in 0..<3 { expectedTint[i + c] = UInt8(product(Int(rgba[i + c]), 255 - alpha)) }
                    expectedTint[i + 3] = UInt8(alpha + product(cov, 255 - alpha))
                }
                XCTAssertEqual(baseBuffer.blackOverlay(opacity: opacity, asMask: false)?.pixels?.premultipliedRGBA, Data(expectedTint))
                XCTAssertEqual(baseBuffer.blackOverlay(opacity: opacity, asMask: true)?.pixels?.premultipliedRGBA, Data(expectedMask))
            }
        }
    }
}
