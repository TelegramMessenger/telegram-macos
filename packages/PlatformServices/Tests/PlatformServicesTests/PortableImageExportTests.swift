import Foundation
import XCTest
@testable import PlatformServices

final class PortableImageExportTests: XCTestCase {
    private let platform = Platform.headless()
    private let profileMarker = Data("ICC_PROFILE\0".utf8)

    private func image(_ width: Int, _ height: Int, space: PlatformColorSpace = .sRGB) throws -> AnyObject {
        var bytes = Data([1, 2, 3])
        for y in 0..<height {
            for x in 0..<width {
                bytes.append(contentsOf: [UInt8(x * 255 / width), UInt8(y * 255 / height), 117, 255])
            }
        }
        let pixels = PlatformPixels(premultipliedRGBA: bytes.dropFirst(3), colorSpace: space)
        return try XCTUnwrap(PlatformImage(width: width, height: height, scale: 2, pixels: pixels)).storage.identity
    }

    private func checkJPEG(_ file: Data?, width: Int, height: Int, frameMarker: UInt8 = 192, filePath: StaticString = #filePath, line: UInt = #line) throws {
        let bytes = try XCTUnwrap(file, file: filePath, line: line)
        XCTAssertEqual(bytes.prefix(2), Data([255, 216]), file: filePath, line: line)
        XCTAssertEqual(bytes.suffix(2), Data([255, 217]), file: filePath, line: line)
        let frame = Data([255, frameMarker, 0, 17, 8, UInt8(height >> 8), UInt8(height & 255), UInt8(width >> 8), UInt8(width & 255), 3])
        XCTAssertNotNil(bytes.range(of: frame), file: filePath, line: line)
    }

    func testJPEGHandlesOddEdgesQualityAndThumbnailSizing() throws {
        let native = try image(301, 113)
        let full = try XCTUnwrap(platform.jpegData(native, quality: 1))
        try checkJPEG(full, width: 301, height: 113, frameMarker: 194)
        XCTAssertEqual(full, platform.jpegData(native, quality: 1))
        let compact = try XCTUnwrap(platform.jpegData(native, quality: 0))
        XCTAssertLessThan(compact.count, full.count)
        try checkJPEG(platform.jpegData(native, quality: 0.1, maximumPixelSize: 90), width: 90, height: 34)
        try checkJPEG(platform.jpegData(native, quality: 0.8, maximumPixelSize: 500), width: 301, height: 113)
        let whole = platform.jpegData(native, quality: 0.8, maximumPixelSize: nil)
        try checkJPEG(whole, width: 301, height: 113)
        XCTAssertEqual(whole, platform.jpegData(native, quality: 0.8, maximumPixelSize: 301))
        try checkJPEG(platform.jpegData(try image(1, 19), quality: 0.8, maximumPixelSize: 1), width: 1, height: 1)
        try checkJPEG(platform.imageData(native, typeIdentifier: "public.jpeg"), width: 301, height: 113)
    }

    func testJPEGPreservesP3WhenRequestedAndConvertsOtherwise() throws {
        let native = try image(9, 17, space: .displayP3)
        let p3 = try XCTUnwrap(platform.jpegData(native, quality: 0.7, preservingColorProfile: true))
        try checkJPEG(p3, width: 9, height: 17)
        XCTAssertNotNil(p3.range(of: profileMarker))
        XCTAssertNotNil(p3.range(of: Data("acsp".utf8)))
        let untagged = try XCTUnwrap(platform.jpegData(native, quality: 0.7))
        XCTAssertNil(untagged.range(of: profileMarker))
        let picture = platform.pictures.picture(try XCTUnwrap(platform.image(native)))
        let srgb = try XCTUnwrap(platform.pictures.renderer(managesColor: true).image(picture, in: picture.extent))
        XCTAssertEqual(untagged, platform.jpegData(srgb.storage.identity, quality: 0.7))
    }

    func testJPEGFlattensOnWhiteAndTIFFPreservesAssociatedAlpha() throws {
        let bytes = Data([0, 0, 0, 0, 99, 20, 5, 128, 1, 2, 3, 255])
        let native = try XCTUnwrap(PlatformImage(width: 3, height: 1, pixels: PlatformPixels(premultipliedRGBA: bytes))).storage.identity
        let flat = Data([255, 255, 255, 255, 226, 147, 132, 255, 1, 2, 3, 255])
        let white = try XCTUnwrap(PlatformImage(width: 3, height: 1, pixels: PlatformPixels(premultipliedRGBA: flat))).storage.identity
        let encoded = try XCTUnwrap(platform.jpegData(native, quality: 1))
        XCTAssertEqual(encoded, platform.jpegData(white, quality: 1))
        let file = try XCTUnwrap(platform.tiffData(native))
        XCTAssertEqual(file, platform.imageData(native, typeIdentifier: "public.tiff"))
        XCTAssertEqual(file.prefix(8), Data([77, 77, 0, 42, 0, 0, 0, 8]))
        XCTAssertNotNil(file.range(of: Data([1, 82, 0, 3, 0, 0, 0, 1, 0, 1, 0, 0])))
        XCTAssertEqual(file.suffix(bytes.count), bytes)
    }

    func testConstantBlocksHaveExpectedDCAndEscapedScanBytes() throws {
        let cases: [(UInt8, [UInt8])] = [
            (0, [0xff, 0, 0x3f, 0xfa, 0]),
            (128, [0x28, 0x03]),
            (255, [0xfe, 0xfe, 0x28, 0x03])
        ]
        for (gray, scan) in cases {
            let pixels = PlatformPixels(premultipliedRGBA: Data([gray, gray, gray, 255]))
            let native = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels)).storage.identity
            let file = try XCTUnwrap(platform.jpegData(native, quality: 1, preservingColorProfile: true))
            let start = try XCTUnwrap(file.range(of: Data([0xff, 0xda, 0, 12])))
            XCTAssertEqual(file.dropFirst(start.lowerBound + 14).dropLast(2), Data(scan))
        }
    }

    func testJPEGKeepsItsExactBytes() throws {
        func noise(_ place: Int) -> UInt8 {
            let mixed = UInt32(place + 1) &* 2_654_435_761
            return UInt8(truncatingIfNeeded: (mixed ^ mixed >> 15) &* 2_246_822_519 >> 21)
        }
        let cases: [(name: String, width: Int, height: Int, quality: Double, digest: UInt64, byte: (Int, Int) -> UInt8)] = [
            ("colors", 17, 9, 0.1, 16_740_253_786_523_851_447, { $1 == 3 ? 255 : noise($0 * 4 + $1) }),
            ("grey", 9, 10, 0.83, 10_653_656_300_542_098_324, { $1 == 3 ? 255 : noise($0) }),
            ("half", 8, 8, 1, 16_059_551_930_203_562_604, { $1 == 3 ? 255 : $0 == 0 ? 132 : 128 }),
            ("minus half", 8, 8, 1, 3_612_486_439_028_709_414, { $1 == 3 ? 255 : $0 == 0 ? 124 : 128 }),
        ]
        for item in cases {
            let bytes = (0..<item.width * item.height).flatMap { pixel in (0..<4).map { item.byte(pixel, $0) } }
            let file = try XCTUnwrap(PlatformJPEG.encode(width: item.width, height: item.height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)), quality: item.quality, tagged: false))
            let digest = file.reduce(14_695_981_039_346_656_037 as UInt64) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            XCTAssertEqual(digest, item.digest, item.name)
        }
    }

    func testJPEGKeepsEveryByte() throws {
        var seed: UInt64 = 1
        func noise(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % limit
        }
        let kinds: [(name: String, digest: UInt64, color: (Int, Int) -> [Int])] = [
            ("noise", 0xdacc_3c2a_40bf_104d, { _, _ in (0..<4).map { _ in noise(256) } }),
            ("sharp", 0x4c74_cc12_2b51_0dae, { _, _ in (0..<3).map { _ in noise(2) * 255 } + [255] }),
            ("one color", 0xee49_e846_3df8_f437, { _, _ in [31, 140, 219, 255] }),
            ("tiles", 0x90ba_a785_d20e_a117, { x, y in (x / 24 + y / 16) % 2 == 0 ? [250, 250, 252, 255] : [x % 5 * 50, 90, 0, 255] }),
            ("ramp", 0xf91a_c35d_1d47_74fe, { x, y in [x % 256, y % 256, (x + y) % 256, 255] }),
            ("see-through", 0x3ac3_7eac_443d_df19, { x, y in [noise(y % 200 + 1), 0, noise(y % 200 + 1), y % 200] })
        ]
        for kind in kinds {
            var digest: UInt64 = 0xcbf2_9ce4_8422_2325
            for (width, height) in [(1, 1), (8, 8), (7, 9), (33, 17), (24, 41), (301, 113)] {
                let pixels = (0..<height).flatMap { y in (0..<width).flatMap { x in kind.color(x, y).map { UInt8($0) } } }
                let picture = PlatformPixels(premultipliedRGBA: Data(pixels))
                for quality: Float in [0, 0.3, 0.5, 0.9, 1] {
                    for byte in try XCTUnwrap(PlatformJPEG.encode(width: width, height: height, pixels: picture, quality: Double(quality), tagged: false)) { digest = (digest ^ UInt64(byte)) &* 0x100_0000_01b3 }
                }
            }
            XCTAssertEqual(digest, kind.digest, kind.name)
        }
    }

    func testEmbeddedProfileSpansJPEGSegmentsAndStaysWholeInTIFF() throws {
        var bytes = Data(repeating: 0x32, count: 65_519 + 4)
        bytes.append(contentsOf: [0x10, 0x20, 0x30])
        let profile = bytes.dropFirst(4)
        let native = try image(2, 1, space: .profile(profile))
        let jpeg = try XCTUnwrap(platform.jpegData(native, quality: 0.7, preservingColorProfile: true))
        var first = Data([0xff, 0xe2, 0xff, 0xff]) + profileMarker + Data([1, 2])
        first.append(profile.prefix(65_519))
        let second = Data([0xff, 0xe2, 0, 19]) + profileMarker + Data([2, 2, 0x10, 0x20, 0x30])
        XCTAssertNotNil(jpeg.range(of: first + second))
        let tiff = try XCTUnwrap(platform.tiffData(native))
        XCTAssertEqual(tiff.dropLast(8).suffix(profile.count), profile)
        XCTAssertNil(platform.jpegData(native, quality: 0.7))
    }

    func testInvalidParametersDoNotEncode() throws {
        let native = try image(3, 2)
        for quality in [-0.1, 1.1, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertNil(platform.jpegData(native, quality: Float(quality)))
            XCTAssertNil(platform.jpegData(native, quality: quality, maximumPixelSize: 10))
            XCTAssertNil(platform.jpegData(native, quality: quality, maximumPixelSize: nil))
        }
        for size in [0, -1, Int.min] {
            XCTAssertNil(platform.jpegData(native, quality: 0.8, maximumPixelSize: size))
        }
        let unknown = try image(3, 2, space: .named("unknown"))
        XCTAssertNil(platform.jpegData(unknown, quality: 1))
        XCTAssertNil(platform.jpegData(unknown, quality: 1, preservingColorProfile: true))
        XCTAssertNil(platform.tiffData(unknown))
        let truncated = try image(1, 1, space: .profile(Data(count: 127)))
        XCTAssertNil(platform.jpegData(truncated, quality: 1, preservingColorProfile: true))
        XCTAssertNil(platform.tiffData(truncated))
        let wide = try image(65_501, 1)
        XCTAssertNil(platform.jpegData(wide, quality: 1))
        try checkJPEG(platform.jpegData(wide, quality: 1, maximumPixelSize: 16), width: 16, height: 1)
        XCTAssertNil(platform.imageData(native, typeIdentifier: "public.heic"))
    }
}
