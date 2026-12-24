import Foundation
import PlatformServices
import XCTest

final class PlatformPixelColorTests: XCTestCase {
    private let p3 = PlatformPixels(premultipliedRGBA: Data([9, 8, 7, 70, 130, 196, 255, 36, 72, 108, 144]).dropFirst(3), colorSpace: .displayP3)
    private let rgb = PlatformPixels(premultipliedRGBA: Data([44, 132, 202, 255, 18, 73, 111, 144]))

    func testWideGamutPixelsAreMatchedBeforeAveraging() throws {
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, scale: 2, pixels: p3))
        XCTAssertEqual(image.pixels(width: 2, height: 1, colorSpace: .sRGB), rgb)
        XCTAssertEqual(image.pixels(width: 1, height: 1, colorSpace: .sRGB)?.premultipliedRGBA, Data([31, 102, 156, 199]))
        XCTAssertEqual(image.pixels(width: 2, height: 1, colorSpace: .displayP3), p3)
        XCTAssertEqual(image.pixels, p3)
        XCTAssertEqual(PlatformPNG.notification(image), PlatformPNG.encode(width: 2, height: 1, pixels: rgb))
    }

    func testRequestedP3KeepsCoverageAndClearsHiddenColour() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 140, 0, 140, 4, 9, 10, 0]))
        let image = try XCTUnwrap(PlatformImage(width: 3, height: 1, pixels: pixels))
        let expected = PlatformPixels(premultipliedRGBA: Data([234, 51, 35, 255, 64, 138, 42, 140, 0, 0, 0, 0]), colorSpace: .displayP3)
        XCTAssertEqual(image.pixels(width: 3, height: 1, colorSpace: .displayP3), expected)
        XCTAssertEqual(image.pixels(width: 6, height: 1, colorSpace: .displayP3)?.premultipliedRGBA.suffix(8), Data(repeating: 0, count: 8))
    }

    func testAverageColourUsesAnOpaqueBlackBackingAndTheRequestedSpace() throws {
        let platform = Platform.headless()
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: p3))
        let source = image.storage.identity
        XCTAssertEqual(platform.averageColor(of: source, in: .sRGB), PlatformColor(red: 31 / 255, green: 103 / 255, blue: 157 / 255))
        let expected: [CGFloat] = [53 / 255, 101 / 255, 152 / 255, 1]
        XCTAssertEqual(platform.averageColor(of: source, in: .displayP3), PlatformColor(space: .displayP3, components: expected))
        XCTAssertNil(platform.averageColor(of: NSObject(), in: .sRGB))
    }

    func testSlicedRowsAcrossBatchBoundaries() throws {
        let width = 137, height = 127
        var source = Data([1, 2, 3])
        let clear = Data(repeating: 0, count: (width * height - 2) * 4)
        source.append(p3.premultipliedRGBA.prefix(4))
        source.append(clear)
        source.append(p3.premultipliedRGBA.suffix(4))
        let pixels = PlatformPixels(premultipliedRGBA: source.dropFirst(3), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: pixels))
        let matched = try XCTUnwrap(image.pixels(width: width, height: height, colorSpace: .sRGB))
        XCTAssertEqual(matched.premultipliedRGBA, rgb.premultipliedRGBA.prefix(4) + clear + rgb.premultipliedRGBA.suffix(4))
    }

    func testInvalidSizesFailWithoutAllocatingTheTarget() {
        let image = PlatformImage(width: 2, height: 2, storage: PlatformImage.empty.storage)
        XCTAssertNil(image.pixels(width: 1, height: 1, colorSpace: .displayP3))
        XCTAssertNil(PlatformImage.empty.pixels(width: Int.max, height: Int.max, colorSpace: .displayP3))
        XCTAssertNil(PlatformImage.empty.pixels(width: 1, height: 16_777_217))
    }

    func testUnknownProfilesAreNeverRelabelled() throws {
        let custom = PlatformPixels(premultipliedRGBA: p3.premultipliedRGBA, colorSpace: .profile(Data([1, 2, 3])))
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: custom))
        XCTAssertNil(image.pixels(width: 2, height: 1, colorSpace: .sRGB))
        XCTAssertNil(Platform.headless().averageColor(of: image.storage.identity, in: .displayP3))
        XCTAssertEqual(image.pixels(width: 2, height: 1, colorSpace: custom.colorSpace), custom)
    }

    func testAllChannelLevelsConvertAndAverageExactAcrossOddSizes() throws {
        func decode(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func encode(_ c: Float) -> Float {
            if c <= 0 { return 0 }
            if c >= 1 { return 1 }
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        var raw = [UInt8]()
        raw.reserveCapacity(256 * 3 * 4)
        for alpha in [UInt8(0), 127, 255] {
            for level in 0...255 {
                let r = UInt8(level), g = UInt8((level * 3 + 7) & 255), b = UInt8((level * 7 + 19) & 255)
                raw.append(contentsOf: [r, g, b, alpha])
            }
        }
        let source = PlatformPixels(premultipliedRGBA: Data(raw), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 256, height: 3, pixels: source))
        let converted = try XCTUnwrap(image.pixels(width: 256, height: 3, colorSpace: .sRGB))
        let actual = [UInt8](converted.premultipliedRGBA)
        for i in stride(from: 0, to: raw.count, by: 4) {
            let a = raw[i + 3]
            if a == 0 {
                XCTAssertEqual(Array(actual[i..<(i + 4)]), [0, 0, 0, 0])
                continue
            }
            let af = Float(a) / 255
            let r = decode((Float(min(raw[i], a)) / 255) / af)
            let g = decode((Float(min(raw[i + 1], a)) / 255) / af)
            let b = decode((Float(min(raw[i + 2], a)) / 255) / af)
            let sr = encode(1.22494018 * r - 0.22494018 * g) * (af * 255)
            let sg = encode(-0.04205695 * r + 1.04205695 * g) * (af * 255)
            let sb = encode(-0.01963755 * r - 0.07863605 * g + 1.09827360 * b) * (af * 255)
            XCTAssertEqual(actual[i], UInt8(clamping: Int(sr.rounded())))
            XCTAssertEqual(actual[i + 1], UInt8(clamping: Int(sg.rounded())))
            XCTAssertEqual(actual[i + 2], UInt8(clamping: Int(sb.rounded())))
            XCTAssertEqual(actual[i + 3], a)
        }

        let smallW = 19, smallH = 11
        let smallBytes = (0..<(smallW * smallH * 4)).map { UInt8(($0 * 41 + 9) & 255) }
        let smallImg = try XCTUnwrap(PlatformImage(width: smallW, height: smallH, pixels: PlatformPixels(premultipliedRGBA: Data(smallBytes))))
        for (tw, th) in [(1, 1), (7, 5), (23, 13)] {
            let resized = try XCTUnwrap(smallImg.pixels(width: tw, height: th))
            var expected = [UInt8]()
            for y in 0..<th {
                let r0 = y * smallH / th, r1 = max(r0 + 1, (y + 1) * smallH / th)
                for x in 0..<tw {
                    let c0 = x * smallW / tw, c1 = max(c0 + 1, (x + 1) * smallW / tw)
                    let area = (r1 - r0) * (c1 - c0)
                    for ch in 0..<4 {
                        var sum = 0
                        for row in r0..<r1 {
                            for col in c0..<c1 { sum += Int(smallBytes[(row * smallW + col) * 4 + ch]) }
                        }
                        expected.append(UInt8(sum / area))
                    }
                }
            }
            XCTAssertEqual(resized.premultipliedRGBA, Data(expected))
        }
    }
}
