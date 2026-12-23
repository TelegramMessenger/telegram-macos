import Foundation
import XCTest
@testable import PlatformServices

final class PlatformPicturesTests: XCTestCase {
    private let pictures = Platform.headless().pictures
    private let red: [UInt8] = [255, 0, 0, 255]
    private let green: [UInt8] = [0, 255, 0, 255]
    private let blue: [UInt8] = [0, 0, 255, 255]
    private let yellow: [UInt8] = [255, 255, 0, 255]
    private let magenta: [UInt8] = [255, 0, 255, 255]
    private let cyan: [UInt8] = [0, 255, 255, 255]

    private func image(width: Int, height: Int, rgba: [[UInt8]]) throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba.joined()))))
    }

    private func asymmetricImage() throws -> PlatformImage {
        try image(width: 2, height: 3, rgba: [red, green, blue, yellow, magenta, cyan])
    }

    private func assertPixels(
        _ renderer: PlatformPictureRenderer, _ picture: PlatformPicture, in rect: CGRect, equal expected: [[UInt8]],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let result = try XCTUnwrap(renderer.image(picture, in: rect), file: file, line: line)
        XCTAssertEqual(CGSize(width: result.width, height: result.height), rect.size, file: file, line: line)
        let pixels = try XCTUnwrap(result.pixels, file: file, line: line)
        XCTAssertEqual(pixels.premultipliedRGBA, Data(expected.joined()), file: file, line: line)
    }

    func testStraightColorConversionKeepsTransparentP3Channels() throws {
        let source = PlatformColor(space: .displayP3, components: [0.65, 0.45, 0.25, 0])
        let rgb = try XCTUnwrap(source.convertedToSRGB())
        XCTAssertEqual(rgb.space, .sRGB)
        XCTAssertEqual(rgb.alpha, 0)
        XCTAssertEqual(rgb.components[0], 0.685172, accuracy: 0.000001)
        XCTAssertEqual(rgb.components[1], 0.438972, accuracy: 0.000001)
        XCTAssertEqual(rgb.components[2], 0.205964, accuracy: 0.000001)
        XCTAssertEqual(rgb.convertedToSRGB(), rgb)
        XCTAssertNil(PlatformColor(space: .displayP3, components: [.nan, 0, 0, 1]).convertedToSRGB())
        XCTAssertNil(PlatformColor(space: .profile(Data()), components: source.components).convertedToSRGB())
    }

    func testHeadlessPicturesKeepGeometryAndRejectPrograms() throws {
        let picture = pictures.picture(try image(width: 4, height: 2, rgba: Array(repeating: red, count: 8)))
        XCTAssertEqual(picture.extent, CGRect(x: 0, y: 0, width: 4, height: 2))
        XCTAssertEqual(picture.transformed(by: AffineTransform(scaleByX: -2, byY: 3)).extent, CGRect(x: -8, y: 0, width: 8, height: 6))
        XCTAssertEqual(picture.cropped(to: CGRect(x: 1, y: 1, width: 9, height: 9)).extent, CGRect(x: 1, y: 1, width: 3, height: 1))
        XCTAssertEqual(pictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: picture.extent).composited(over: picture).extent, picture.extent)
        XCTAssertEqual(picture.resized(to: CGSize(width: 9, height: 5)).extent, CGRect(x: 0, y: 0, width: 9, height: 5))
        XCTAssertNil(pictures.program("kernel vec4 same(__sample s) { return s; }"))
    }

    func testIdentityPreservesTopFirstRowsInBothRendererModes() throws {
        let source = try asymmetricImage()
        let picture = pictures.picture(source)
        let expected = [red, green, blue, yellow, magenta, cyan]
        for enabled in [false, true] {
            try assertPixels(pictures.renderer(managesColor: enabled), picture, in: picture.extent, equal: expected)
            try assertPixels(pictures.renderer(matching: source, blendsInLinearLight: enabled), picture, in: picture.extent, equal: expected)
        }
    }

    func testTranslationReflectionAndCropUseBottomLeftCoordinates() throws {
        let picture = pictures.picture(try asymmetricImage())
        let moved = picture.transformed(by: AffineTransform(translationByX: 5, byY: -4))
        let reflected = moved.transformed(by: AffineTransform(scaleByX: -1, byY: 1))
        let renderer = pictures.renderer(managesColor: false)
        let reflectedExtent = CGRect(x: -7, y: -4, width: 2, height: 3)
        XCTAssertEqual(reflected.extent, reflectedExtent)
        try assertPixels(renderer, reflected, in: reflectedExtent, equal: [green, red, yellow, blue, cyan, magenta])

        let cropped = reflected.cropped(to: CGRect(x: -8, y: -4, width: 2, height: 2))
        let croppedExtent = CGRect(x: -7, y: -4, width: 1, height: 2)
        XCTAssertEqual(cropped.extent, croppedExtent)
        try assertPixels(renderer, cropped, in: croppedExtent, equal: [yellow, cyan])
    }

    func testQuarterTurnReordersPixelsAtTheirCenters() throws {
        let picture = pictures.picture(try asymmetricImage())
        let rotated = picture.transformed(by: AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 0, tY: 0))
        let extent = CGRect(x: -3, y: 0, width: 3, height: 2)
        XCTAssertEqual(rotated.extent, extent)
        try assertPixels(pictures.renderer(managesColor: false), rotated, in: extent, equal: [green, yellow, cyan, red, blue, magenta])
    }

    func testResizeFillsEveryPixelOfTheFlatPicture() throws {
        let picture = pictures.picture(try image(width: 2, height: 2, rgba: Array(repeating: red, count: 4)))
        let extent = CGRect(x: 0, y: 0, width: 5, height: 3)
        let resized = picture.resized(to: extent.size)
        XCTAssertEqual(resized.extent, extent)
        try assertPixels(pictures.renderer(managesColor: false), resized, in: extent, equal: Array(repeating: red, count: 15))
    }
}
