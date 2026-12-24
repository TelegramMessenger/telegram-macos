import Foundation
import PlatformServices
import XCTest

final class PictureAdjustmentsTests: XCTestCase {
    private let pictures = Platform.headless().pictures
    private let row: [UInt8] = [40, 90, 200, 255, 220, 180, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128]

    private func picture(_ bytes: [UInt8], width: Int) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes))
        return pictures.picture(try XCTUnwrap(PlatformImage(width: width, height: bytes.count / 4 / width, pixels: pixels)))
    }

    private func bytes(_ picture: PlatformPicture) throws -> [UInt8] {
        let image = try XCTUnwrap(pictures.renderer(managesColor: false).image(picture, in: picture.extent))
        return [UInt8](try XCTUnwrap(image.pixels).premultipliedRGBA)
    }

    private func adjusted(_ picture: PlatformPicture, _ edit: (inout PlatformPictureAdjustments) -> Void) throws -> [UInt8] {
        var values = PlatformPictureAdjustments()
        edit(&values)
        return try bytes(picture.applying(.adjustments(values)))
    }

    func testEveryToolMatchesTheCoreImageKernel() throws {
        let source = try picture(row, width: 4)
        let cases: [(String, [UInt8], (inout PlatformPictureAdjustments) -> Void)] = [
            ("shadows", [40, 90, 200, 255, 220, 180, 60, 255, 30, 24, 61, 255, 67, 34, 17, 128], { $0.shadows = 0.8 }),
            ("highlights", [44, 93, 201, 255, 223, 186, 76, 255, 15, 12, 30, 255, 64, 32, 16, 128], { $0.highlights = 0.6 }),
            ("contrast", [58, 98, 185, 255, 201, 169, 74, 255, 39, 36, 50, 255, 64, 39, 26, 128], { $0.contrast = -0.7 }),
            ("fade", [57, 96, 195, 255, 212, 177, 71, 255, 41, 39, 50, 255, 65, 37, 26, 128], { $0.fade = 0.5 }),
            ("saturation", [10, 92, 255, 255, 245, 180, 0, 255, 16, 11, 40, 255, 81, 28, 2, 128], { $0.saturation = 0.6 }),
            ("exposure", [55, 117, 226, 255, 240, 210, 81, 255, 21, 17, 41, 255, 80, 43, 22, 128], { $0.exposure = 0.4 }),
            ("warmth", [63, 102, 197, 255, 241, 191, 57, 255, 20, 14, 29, 255, 75, 38, 14, 128], { $0.warmth = 0.9 }),
            ("vignette", [28, 74, 188, 255, 220, 179, 59, 255, 15, 12, 29, 255, 56, 25, 11, 128], { $0.vignette = 1 }),
            ("shadows tint", [48, 102, 199, 255, 220, 180, 86, 255, 26, 46, 67, 255, 65, 41, 34, 128], {
                ($0.shadowsTint, $0.shadowsColor) = (0.5, SIMD3(0.2, 0.6, 0.8))
            }),
            ("highlights tint", [40, 89, 176, 255, 216, 167, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128], {
                ($0.highlightsTint, $0.highlightsColor) = (0.5, SIMD3(0.9, 0.5, 0.3))
            }),
        ]
        for (name, expected, edit) in cases {
            for (part, wanted) in zip(try adjusted(source, edit), expected) { XCTAssertEqual(Int(part), Int(wanted), accuracy: 1, name) }
        }
    }

    func testTranslucentColorsAreAdjustedAsTheOpaqueOnes() throws {
        let opaque = try picture([200, 100, 50, 255], width: 1), clear = try picture([80, 40, 20, 102], width: 1)
        for edit: (inout PlatformPictureAdjustments) -> Void in [{ $0.warmth = 1 }, { $0.fade = -1 }, { $0.contrast = 0.8 }, { $0.exposure = 0.7 }] {
            let solid = try adjusted(opaque, edit), veiled = try adjusted(clear, edit)
            XCTAssertNotEqual(solid, [200, 100, 50, 255])
            XCTAssertEqual(veiled[3], 102)
            for channel in 0 ..< 3 { XCTAssertEqual(Double(veiled[channel]), Double(solid[channel]) * 0.4, accuracy: 1) }
        }
        XCTAssertEqual(try adjusted(picture([0, 0, 0, 0], width: 1)) { $0.fade = 1 }, [0, 0, 0, 0])
    }

    func testNeutralAmountsKeepEveryByte() throws {
        let source = try picture(row, width: 4)
        XCTAssertEqual(try adjusted(source) { _ in }, row)
        XCTAssertEqual(try adjusted(source) { ($0.warmth, $0.vignette, $0.shadowsColor) = (0.005, -0.005, SIMD3(1, 0, 0)) }, row)
    }

    func testAmountsOutsideTheRangeAreLimitedAndNonFiniteOnesDrawNothing() throws {
        let source = try picture(row, width: 4)
        XCTAssertEqual(try adjusted(source) { $0.exposure = 50 }, try adjusted(source) { $0.exposure = 1 })
        for broken in [Double.nan, .infinity] {
            var values = PlatformPictureAdjustments()
            values.fade = broken
            XCTAssertNil(pictures.renderer(managesColor: false).image(source.applying(.adjustments(values)), in: source.extent))
        }
    }

    func testVignetteFollowsTheFrameAndNotItsPosition() throws {
        let flat = try picture(Array(repeating: [180, 180, 180, 255], count: 45).flatMap { $0 }, width: 9)
        var values = PlatformPictureAdjustments()
        values.vignette = 1
        let result = try bytes(flat.applying(.adjustments(values)))
        func level(_ x: Int, _ y: Int) -> UInt8 { result[(y * 9 + x) * 4] }
        XCTAssertEqual(level(4, 2), 180)
        XCTAssertLessThan(level(0, 0), 140)
        XCTAssertEqual([level(8, 0), level(0, 4), level(8, 4)], Array(repeating: level(0, 0), count: 3))
        let moved = flat.transformed(by: AffineTransform(translationByX: 70, byY: -30))
        XCTAssertEqual(try bytes(moved.applying(.adjustments(values))), result)
    }
}
