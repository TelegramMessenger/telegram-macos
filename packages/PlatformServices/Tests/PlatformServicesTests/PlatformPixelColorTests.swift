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
}
