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

    func testHeadlessPicturesKeepGeometry() throws {
        let picture = pictures.picture(try image(width: 4, height: 2, rgba: Array(repeating: red, count: 8)))
        XCTAssertEqual(picture.extent, CGRect(x: 0, y: 0, width: 4, height: 2))
        XCTAssertEqual(picture.transformed(by: AffineTransform(scaleByX: -2, byY: 3)).extent, CGRect(x: -8, y: 0, width: 8, height: 6))
        XCTAssertEqual(picture.cropped(to: CGRect(x: 1, y: 1, width: 9, height: 9)).extent, CGRect(x: 1, y: 1, width: 3, height: 1))
        XCTAssertEqual(pictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: picture.extent).composited(over: picture).extent, picture.extent)
        XCTAssertEqual(picture.resized(to: CGSize(width: 9, height: 5)).extent, CGRect(x: 0, y: 0, width: 9, height: 5))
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

    func testMemoryImageShadesPremultipliedPixelsAndPreservesTheSource() throws {
        let original = Data([1, 0, 0, 0, 0, 16, 32, 64, 128, 255, 130, 9, 255]).dropFirst()
        let pixels = PlatformPixels(premultipliedRGBA: original, colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 3, height: 1, scale: 2, pixels: pixels))
        let shaded = try XCTUnwrap(image.storage.blackOverlay(opacity: 0.5, asMask: false))
        XCTAssertEqual(shaded.size, image.size)
        XCTAssertEqual(shaded.pixels, PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 128, 8, 16, 32, 192, 127, 65, 4, 255]), colorSpace: .displayP3))
        XCTAssertEqual(image.pixels, pixels)
        XCTAssertEqual(image.storage.blackOverlay(opacity: -1, asMask: false)?.pixels, pixels)
        XCTAssertNil(image.storage.blackOverlay(opacity: .nan, asMask: true))
        XCTAssertNil(image.storage.blackOverlay(opacity: .infinity, asMask: false))
    }

    func testPatternCoversTheLastBatchAndRoundsWallpaperIntensityLikeTheMac() throws {
        let count = 16_385
        var bytes = Data(count: count * 4)
        bytes[bytes.endIndex - 1] = 12
        let image = try XCTUnwrap(PlatformImage(width: 5, height: count / 5, pixels: PlatformPixels(premultipliedRGBA: bytes)))
        let shaded = try XCTUnwrap(image.storage.blackOverlay(opacity: 1 - CGFloat(90) / 100, asMask: false)?.pixels)
        XCTAssertEqual(shaded.premultipliedRGBA.firstIndex(of: 26), 3)
        let mask = try XCTUnwrap(image.storage.blackOverlay(opacity: 1, asMask: true)?.pixels)
        XCTAssertEqual(mask.premultipliedRGBA.count, bytes.count)
        XCTAssertEqual(Array(mask.premultipliedRGBA.suffix(8)), [0, 0, 0, 255, 0, 0, 0, 243])
    }

    func testPNGExportConvertsDisplayP3AndRefusesAnUnknownProfile() throws {
        let platform = Platform.headless()
        func handle(_ colorSpace: PlatformColorSpace) throws -> AnyObject {
            let pixels = PlatformPixels(premultipliedRGBA: Data([170, 90, 45, 255]), colorSpace: colorSpace)
            return try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels)).storage.identity
        }
        let native = try handle(.displayP3)
        let png = try XCTUnwrap(platform.pngData(native))
        let picture = try XCTUnwrap(platform.pictures.picture(ofNative: native))
        let srgb = try XCTUnwrap(platform.pictures.renderer(managesColor: true).image(picture, in: picture.extent)?.pixels)
        XCTAssertEqual(srgb.colorSpace, .sRGB)
        XCTAssertNotEqual(srgb.premultipliedRGBA, platform.image(native)?.pixels?.premultipliedRGBA)
        XCTAssertEqual(png, PlatformPNG.encode(width: 1, height: 1, pixels: srgb))
        XCTAssertNil(platform.pngData(try handle(.named("unknown"))))
    }

    func testPatternClipsBothTheClearAndTheBlackFill() throws {
        let image = try image(width: 2, height: 2, rgba: [[0, 0, 0, 0], [0, 64, 32, 64], [75, 0, 0, 128], green])
        for (opacity, expected): (CGFloat, [UInt8]) in [(0, [255, 191, 127, 0]), (0.5, [255, 199, 159, 128]), (1, [255, 207, 191, 255])] {
            let output = try XCTUnwrap(image.storage.blackOverlay(opacity: opacity, asMask: true))
            let bytes = Data(expected.flatMap { [0, 0, 0, $0] })
            XCTAssertEqual(output.pixels?.premultipliedRGBA, bytes)
            let platform = Platform.headless(), native = output.storage.identity
            XCTAssertEqual(platform.image(native), output)
            let picture = try XCTUnwrap(platform.pictures.picture(ofNative: native))
            XCTAssertEqual(platform.pictures.renderer(managesColor: false).image(picture, in: picture.extent)?.pixels, output.pixels)
            let png = try XCTUnwrap(PlatformPNG.encode(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: bytes)))
            XCTAssertEqual(platform.pngData(native), png)
            XCTAssertEqual(platform.imageData(native, typeIdentifier: "public.png"), png)
            XCTAssertNotNil(platform.imageData(native, typeIdentifier: "public.jpeg"))
            XCTAssertNotNil(platform.imageData(native, typeIdentifier: "public.tiff"))
            XCTAssertNil(platform.imageData(native, typeIdentifier: "public.unknown"))
        }
    }

    func testEveryEffectIsDrawnWithItsOwnValues() throws {
        let bytes: [UInt8] = [40, 80, 140, 160, 200, 120, 40, 255, 10, 60, 90, 255], area = CGRect(x: 0, y: 0, width: 3, height: 1)
        let other = try pictures.testPicture([0, 0, 0, 255, 90, 30, 160, 192, 255, 255, 255, 255])
        let sea = pictures.color(PlatformColor(red: 0, green: 0, blue: 1)).cropped(to: area)
        let corners: [[Float]] = [[0, 0, 0, 1], [1, 0, 0, 1], [0, 1, 0, 1], [1, 1, 0, 1], [0, 0, 1, 1], [1, 0, 1, 1], [0, 1, 1, 1], [1, 1, 1, 1]]
        let whole = corners.joined().flatMap { value -> [UInt8] in value == 1 ? [0, 0, 128, 63] : [0, 0, 0, 0] }
        let cases: [(String, [PlatformPictureEffect], [UInt8])] = [
            ("controls", [.colorControls(brightness: 0.1, contrast: 1.2, saturation: 0.8)], [56, 87, 142, 160, 206, 135, 81, 255, 29, 65, 92, 255]),
            ("temperature", [.temperature(neutral: 6500, target: 4200)], [59, 79, 111, 160, 215, 116, 1, 255, 31, 59, 70, 255]),
            ("highlights and shadows", [.highlightShadow(highlights: 0.7, shadows: 0.4)], [21, 69, 138, 160, 201, 113, 19, 255, 0, 77, 113, 255]),
            ("encoded polynomial", [.encodeSRGB, .polynomial(0.2, 0.3, 0.9, -0.5), .decodeSRGB], [52, 82, 131, 160, 191, 125, 68, 255, 54, 80, 101, 255]),
            ("tone curve", [.toneCurve([0.06, 0.17, 0.62, 0.92, 1])], [27, 99, 156, 160, 240, 144, 23, 255, 16, 39, 85, 255]),
            ("vignette and grain", [.vignetteAndGrain(vignette: 0.8, grain: 0.3)], [29, 73, 137, 160, 199, 118, 31, 255, 5, 51, 81, 255]),
            ("blur", [.blur(sigma: 0.7)], [88, 88, 135, 180, 150, 102, 98, 235, 98, 77, 84, 254]),
            ("dissolve", [.dissolve(other, amount: 0.25)], [37, 75, 133, 184, 176, 103, 101, 239, 138, 145, 155, 255]),
            ("maximum", [.maximum(other)], [50, 103, 181, 255, 200, 120, 187, 255, 255, 255, 255, 255]),
            ("mask by alpha", [.masked(other, over: sea, byAlpha: true)], [40, 80, 140, 160, 176, 105, 140, 255, 10, 60, 90, 255]),
            ("mask by light", [.masked(other, over: sea)], [0, 0, 255, 255, 60, 32, 246, 255, 10, 60, 90, 255]),
            ("cube", [.colorCube(Data(whole), dimension: 2)], bytes),
        ]
        for (name, effects, expected) in cases {
            let result = try [UInt8](pictures.renderedData(effects.reduce(pictures.testPicture(bytes)) { $0.applying($1) }, linear: true))
            XCTAssertTrue(result.count == 12 && zip(result, expected).allSatisfy { abs(Int($0) - Int($1)) <= 1 }, "\(name): \(result)")
        }
    }

    func testEveryToolMatchesTheCoreImageKernel() throws {
        let source = try pictures.testPicture([40, 90, 200, 255, 220, 180, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128])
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
            var values = PlatformPictureAdjustments()
            edit(&values)
            let result = try pictures.renderedData(source.applying(.adjustments(values)))
            for (part, wanted) in zip(result, expected) { XCTAssertEqual(Int(part), Int(wanted), accuracy: 1, name) }
        }
    }

    func testPhotoOverVerticalGradientUsesRoundedMask() throws {
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10), frame = CGRect(x: 1, y: 1, width: 8, height: 8)
        let colors = (PlatformColor(red: 1, green: 0, blue: 0), PlatformColor(red: 0, green: 0, blue: 1))
        let background = pictures.linearGradient(colors, from: .zero, to: CGPoint(x: 0, y: bounds.maxY)).cropped(to: bounds)
        let photo = pictures.picture(try image(width: 8, height: 8, rgba: Array(repeating: green, count: 64)))
            .transformed(by: AffineTransform(translationByX: frame.minX, byY: frame.minY))
        let mask = pictures.roundedRect(frame, radius: 4, color: PlatformColor(red: 1, green: 1, blue: 1))
        let bytes = try pictures.renderedData(photo.applying(.masked(mask, over: background, byAlpha: true)).cropped(to: bounds))
        for (column, row, pixel): (Int, Int, [UInt8]) in [(0, 0, [13, 0, 242, 255]), (0, 9, [242, 0, 13, 255]), (1, 1, [38, 0, 217, 255]), (5, 5, green)] {
            XCTAssertEqual([UInt8](bytes.dropFirst((row * 10 + column) * 4).prefix(4)), pixel)
        }
    }

    func testRadialGradientInterpolatesBetweenItsRadii() throws {
        let colors = (PlatformColor(red: 1, green: 1, blue: 1), PlatformColor(red: 0, green: 0, blue: 0))
        let gradient = pictures.radialGradient(colors, center: CGPoint(x: 3.5, y: 2.5), radii: (1, 4)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 6))
        let row = try pictures.renderedData(gradient).dropFirst(3 * 8 * 4)
        XCTAssertEqual([3, 1, 5, 7].map { row[row.startIndex + $0 * 4] }, [255, 170, 170, 0])
    }

    func testMatchingRendererPreservesTheSpaceAndReadsSlicedBytes() throws {
        let bytes = Data([0, 0, 0, 0, 51, 0, 136, 187]).dropFirst(4)
        let pixels = PlatformPixels(premultipliedRGBA: bytes, colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels))
        let picture = pictures.picture(image)
        for linear in [false, true] {
            XCTAssertEqual(pictures.renderer(matching: image, blendsInLinearLight: linear).image(picture, in: picture.extent)?.pixels, pixels)
        }
        XCTAssertEqual(try pictures.renderedData(picture, linear: true), Data([56, 0, 142, 187]))
    }

    func testAnEnhancerReadsOnePictureAndChangesAnother() throws {
        let ramp = try pictures.testPicture((0 ..< 256).flatMap { index -> [UInt8] in
            let gray = UInt8(index * 80 / 255)
            return [gray, gray, gray, 255]
        })
        let enhancer = try XCTUnwrap(ramp.enhancer())
        let frame = try pictures.testPicture([40, 80, 140, 160, 200, 120, 40, 255]).transformed(by: AffineTransform(translationByX: -35, byY: 10))
        let enhanced = enhancer.enhance(frame)
        XCTAssertEqual(enhanced.extent, frame.extent)
        XCTAssertEqual(try [UInt8](pictures.renderedData(enhanced)), [78, 144, 160, 160, 255, 218, 77, 255])
        XCTAssertNil(try pictures.testPicture([0, 0, 0, 0]).enhancer())
        XCTAssertNil(try pictures.testPicture([32, 44, 2, 255], colorSpace: .named("Unsupported")).enhancer())
    }

    func testWrongInputsGiveNoPicture() throws {
        let renderer = pictures.renderer(managesColor: false), source = try pictures.testPicture([0, 0, 0, 255])
        for effect: PlatformPictureEffect in [.colorCube(Data(count: 127), dimension: 2), .colorCube(Data(count: 16), dimension: 1), .polynomial(0, .infinity, 0, 0), .toneCurve([0, .nan, 1]), .blur(sigma: .nan)] {
            XCTAssertNil(renderer.image(source.applying(effect), in: source.extent))
        }
        for area in [CGRect.null, .infinite, .zero] { XCTAssertNil(renderer.image(source, in: area)) }
        let missing = PlatformImage(width: Int.max, height: 3, storage: PlatformImage.empty.storage)
        XCTAssertNil(renderer.image(pictures.picture(missing), in: source.extent))
        XCTAssertNil(renderer.image(pictures.color(PlatformColor(space: .sRGB, components: [1, 0])), in: source.extent))
    }

    func testFilmRowsBeforeAndAfterAColorEdit() throws {
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 4, planes: [20, 40, 60, 80, 100, 120, 140, 160, 128, 128, 128, 128]))
        let image = try XCTUnwrap(frame.image)
        let copy = try XCTUnwrap(PlatformImage(width: 2, height: 4, pixels: XCTUnwrap(image.pixels)))
        let renderer = pictures.renderer(managesColor: true)
        let black = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 1))
        let area = CGRect(x: 0, y: 0, width: 2, height: 2)
        func placed(_ image: PlatformImage) -> PlatformPicture {
            pictures.picture(image).transformed(by: AffineTransform(translationByX: 0, byY: -1)).cropped(to: area).composited(over: black)
        }
        func bytes(_ picture: PlatformPicture, _ area: CGRect) throws -> [UInt8] {
            [UInt8](try XCTUnwrap(renderer.image(picture, in: area)?.pixels).premultipliedRGBA)
        }
        let film = placed(image), plain = placed(copy)
        XCTAssertEqual(try bytes(film, area), Array(frame.pixels()[8 ..< 24]))
        XCTAssertEqual(try bytes(film, area.insetBy(dx: 0, dy: -1)), try bytes(plain, area.insetBy(dx: 0, dy: -1)))
        let edit = PlatformPictureEffect.colorControls(brightness: 0.1, contrast: 1.2, saturation: 0.8)
        XCTAssertEqual(try bytes(film.applying(edit), area), try bytes(plain.applying(edit), area))
    }
}

extension PlatformPictures {
    func testPicture(_ bytes: [UInt8], colorSpace: PlatformColorSpace = .sRGB) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: colorSpace)
        return picture(try XCTUnwrap(PlatformImage(width: bytes.count / 4, height: 1, pixels: pixels)))
    }

    func renderedData(_ picture: PlatformPicture, linear: Bool = false) throws -> Data {
        try XCTUnwrap(renderer(managesColor: linear).image(picture, in: picture.extent)?.pixels).premultipliedRGBA
    }
}
