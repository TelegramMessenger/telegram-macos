import XCTest
#if os(Linux) && !SWIFT_PACKAGE
@main enum StickerTests {
    static func main() {
        XCTMain([testCase([("testLayout", SubjectStickerTests.testLayout),
                           ("testOutline", SubjectStickerTests.testOutline),
                           ("testInvalidBuffer", SubjectStickerTests.testInvalidBuffer)])])
    }
}
#else
@testable import OnDeviceSpeech
#endif

final class SubjectStickerTests: XCTestCase {
    func testLayout() {
        let cases = [(300, 600, false, 256, 512), (300, 600, true, 266, 512), (8, 3, true, 512, 205),
                     (1, 2000, true, 21, 512), (2000, 1, false, 512, 1)]
        for (w, h, outlined, width, height) in cases {
            let sticker = SubjectSticker(width: w, height: h, outline: outlined)
            XCTAssertEqual([sticker.canvasWidth, sticker.canvasHeight, sticker.inset], [width, height, outlined ? 10 : 0])
        }
        XCTAssertEqual(SubjectSticker(width: 6000, height: 3000, side: 2560).height, 1280)
    }

    func testOutline() {
        for (width, height) in [(1, 1), (1, 25), (29, 1), (8, 5), (17, 7), (21, 22), (45, 37)] {
            let stride = width * 4 + 3
            var pixels = [UInt8](repeating: 0, count: stride * height)
            for y in 0 ..< height { pixels[(y + 1) * stride - 1] = 71 }
            for (x, y, a) in [(0, 0, 255), (width / 2, height / 2, 127), (width - 1, height - 1, 43)] {
                let i = y * stride + x * 4
                pixels[i ..< i + 4] = [UInt8(a / 2), 0, UInt8(a), UInt8(a)]
            }
            var expected = pixels
            for y in 0 ..< height {
                for x in 0 ..< width {
                    var peak: UInt8 = 0
                    for dy in -10 ... 10 where (0 ..< height).contains(y + dy) {
                        for dx in -10 ... 10 where (0 ..< width).contains(x + dx) && dx * dx + dy * dy <= 100 {
                            peak = max(peak, pixels[(y + dy) * stride + (x + dx) * 4 + 3])
                        }
                    }
                    let i = y * stride + x * 4
                    let white = (Double(peak) * (1 - Double(pixels[i + 3]) / 255)).rounded()
                    for c in i ..< i + 4 { expected[c] += UInt8(white) }
                }
            }
            SubjectSticker.outline(&pixels, width: width, height: height, bytesPerRow: stride)
            XCTAssertEqual(pixels, expected)
        }
    }

    func testInvalidBuffer() {
        var pixels: [UInt8] = [0, 0, 0, 128]
        for (w, h, stride) in [(0, 1, 4), (1, 1, 0), (1, 1, 3), (1, 2, 4), (Int.max, 1, 4), (1, Int.max, Int.max)] {
            SubjectSticker.outline(&pixels, width: w, height: h, bytesPerRow: stride)
            XCTAssertEqual(pixels, [0, 0, 0, 128])
        }
    }
}
