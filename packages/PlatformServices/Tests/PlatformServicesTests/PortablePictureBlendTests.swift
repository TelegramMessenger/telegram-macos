import Foundation
import PlatformServices
import XCTest

final class PortablePictureBlendTests: XCTestCase {
    private let pictures = Platform.headless().pictures
    private let red = PlatformColor(red: 1, green: 0, blue: 0)
    private let blue = PlatformColor(red: 0, green: 0, blue: 1)
    private let white = PlatformColor(red: 1, green: 1, blue: 1)
    private let black = PlatformColor(red: 0, green: 0, blue: 0)

    private func render(_ picture: PlatformPicture, width: Int, height: Int) throws -> [UInt8] {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let image = try XCTUnwrap(pictures.renderer(managesColor: false).image(picture, in: bounds))
        XCTAssertEqual([image.width, image.height], [width, height])
        let bytes = try XCTUnwrap(image.pixels).premultipliedRGBA
        return try XCTUnwrap(bytes.count == width * height * 4 ? Array(bytes) : nil, "Получено \(bytes.count) байт RGBA")
    }

    private func pixel(_ bytes: [UInt8], width: Int, column: Int, rowFromTop: Int) -> [UInt8] {
        let offset = (rowFromTop * width + column) * 4
        return Array(bytes[offset ..< offset + 4])
    }

    func testPhotoOverVerticalGradientUsesRoundedMask() throws {
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let frame = CGRect(x: 1, y: 1, width: 8, height: 8)
        let background = pictures.linearGradient((red, blue), from: .zero, to: CGPoint(x: 0, y: bounds.maxY)).cropped(to: bounds)
        let green: [UInt8] = [0, 255, 0, 255]
        let photoPixels = Data(Array(repeating: green, count: 64).joined())
        let photo = try XCTUnwrap(PlatformImage(width: 8, height: 8, pixels: PlatformPixels(premultipliedRGBA: photoPixels)))
        let placedPhoto = pictures.picture(photo).transformed(by: AffineTransform(translationByX: frame.minX, byY: frame.minY))
        let mask = pictures.roundedRect(frame, radius: 4, color: white)
        let composite = placedPhoto.applying(.masked(mask, over: background, byAlpha: true)).cropped(to: bounds)

        let bytes = try render(composite, width: 10, height: 10)
        XCTAssertEqual(pixel(bytes, width: 10, column: 0, rowFromTop: 0), [13, 0, 242, 255])
        XCTAssertEqual(pixel(bytes, width: 10, column: 0, rowFromTop: 9), [242, 0, 13, 255])
        XCTAssertEqual(pixel(bytes, width: 10, column: 1, rowFromTop: 1), [38, 0, 217, 255])
        XCTAssertEqual(pixel(bytes, width: 10, column: 5, rowFromTop: 5), green)
    }

    func testOpaqueBlackMaskDistinguishesAlphaFromLuminance() throws {
        let foreground = pictures.color(red)
        let background = pictures.color(blue)
        let mask = pictures.color(black)

        let byAlpha = foreground.applying(.masked(mask, over: background, byAlpha: true))
        let byLuminance = foreground.applying(.masked(mask, over: background))
        XCTAssertEqual(try render(byAlpha, width: 1, height: 1), [255, 0, 0, 255])
        XCTAssertEqual(try render(byLuminance, width: 1, height: 1), [0, 0, 255, 255])
    }

    func testSourceOverProducesPremultipliedRGBA() throws {
        let foreground = pictures.color(PlatformColor(red: 1, green: 0, blue: 0, alpha: 0.2))
        let background = pictures.color(PlatformColor(red: 0, green: 0, blue: 1, alpha: 2.0 / 3.0))

        XCTAssertEqual(try render(foreground.composited(over: background), width: 1, height: 1), [51, 0, 136, 187])
    }

    func testRadialGradientInterpolatesBetweenItsRadii() throws {
        let gradient = pictures.radialGradient((white, black), center: CGPoint(x: 3.5, y: 2.5), radii: (1, 4))

        let bytes = try render(gradient, width: 8, height: 6)
        XCTAssertEqual(pixel(bytes, width: 8, column: 3, rowFromTop: 3), [255, 255, 255, 255])
        XCTAssertEqual(pixel(bytes, width: 8, column: 1, rowFromTop: 3), [170, 170, 170, 255])
        XCTAssertEqual(pixel(bytes, width: 8, column: 5, rowFromTop: 3), [170, 170, 170, 255])
        XCTAssertEqual(pixel(bytes, width: 8, column: 7, rowFromTop: 3), [0, 0, 0, 255])
    }

    func testDissolveAndLinearLightChangeTheMiddleGray() throws {
        let blend = pictures.color(black).applying(.dissolve(pictures.color(white), amount: 0.5))
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(try render(blend, width: 1, height: 1), [128, 128, 128, 255])
        let linear = pictures.renderer(managesColor: true)
        let image = try XCTUnwrap(linear.image(blend, in: rect))
        XCTAssertEqual(image.pixels?.premultipliedRGBA, Data([188, 188, 188, 255]))
        let maximum = pictures.color(red).applying(.maximum(pictures.color(blue)))
        XCTAssertEqual(try render(maximum, width: 1, height: 1), [255, 0, 255, 255])
    }

    func testMatchingRendererPreservesTheSpaceAndReadsSlicedBytes() throws {
        let bytes = Data([0, 0, 0, 0, 51, 0, 136, 187]).dropFirst(4)
        let pixels = PlatformPixels(premultipliedRGBA: bytes, colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels))
        let picture = pictures.picture(image)
        for linear in [false, true] {
            let renderer = pictures.renderer(matching: image, blendsInLinearLight: linear)
            XCTAssertEqual(renderer.image(picture, in: picture.extent)?.pixels, pixels)
        }
        let standard = pictures.renderer(managesColor: true)
        let converted = try XCTUnwrap(standard.image(picture, in: picture.extent)?.pixels)
        XCTAssertEqual(converted, PlatformPixels(premultipliedRGBA: Data([56, 0, 142, 187])))
    }

    func testMatchingP3PhotoAcceptsTheStandardWhiteMask() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([86, 122, 151, 192]), colorSpace: .displayP3)
        let photo = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: pixels))
        let foreground = pictures.picture(photo)
        let mask = pictures.roundedRect(foreground.extent, radius: 0, color: white)
        let layer = foreground.applying(.masked(mask, over: pictures.color(red), byAlpha: true))
        for linear in [false, true] {
            let renderer = pictures.renderer(matching: photo, blendsInLinearLight: linear)
            XCTAssertEqual(renderer.image(layer, in: foreground.extent)?.pixels, pixels)
            let solid = try XCTUnwrap(renderer.image(pictures.color(red), in: foreground.extent)?.pixels)
            XCTAssertEqual(solid, PlatformPixels(premultipliedRGBA: Data([234, 51, 35, 255]), colorSpace: .displayP3))
        }
    }

    func testLinearBlendingKeepsWideGamutUntilTheOutput() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let foreground = pictures.color(PlatformColor(space: .displayP3, components: [1, 0, 0, 0.5]))
        let background = pictures.color(PlatformColor(red: 0.5, green: 0.5, blue: 0.5))
        let renderer = pictures.renderer(managesColor: true)
        let blended = try XCTUnwrap(renderer.image(foreground.composited(over: background), in: bounds)?.pixels)
        XCTAssertEqual(Array(blended.premultipliedRGBA), [221, 83, 88, 255])
        let single = try XCTUnwrap(renderer.image(foreground, in: bounds)?.pixels)
        XCTAssertEqual(Array(single.premultipliedRGBA), [128, 0, 0, 128])
    }

    func testFractionalMaskKeepsTheOpaqueBackgroundOutsideTheCrop() throws {
        let frame = CGRect(x: 1.75, y: 1, width: 4, height: 5)
        let bounds = CGRect(x: 0, y: 0, width: 8, height: 7)
        let foreground = pictures.color(red).cropped(to: frame)
        let mask = pictures.roundedRect(frame, radius: 2, color: white)
        let overlay = foreground.applying(.masked(mask, over: pictures.color(blue), byAlpha: true))
        let bytes = try render(overlay.cropped(to: bounds), width: 8, height: 7)
        XCTAssertEqual(pixel(bytes, width: 8, column: 1, rowFromTop: 3), [0, 0, 255, 255])
        XCTAssertEqual(pixel(bytes, width: 8, column: 3, rowFromTop: 3), [255, 0, 0, 255])
        XCTAssertTrue(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 })
    }

    func testNoPartialImageForUnavailableInputsOrExcessiveWork() {
        let renderer = pictures.renderer(managesColor: false)
        let solid = pictures.color(red)
        let bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        for bad in [CGRect.null, .infinite, .zero, CGRect(x: 0, y: 0, width: 8192, height: 8192)] {
            XCTAssertNil(renderer.image(solid, in: bad))
        }
        let invalid = PlatformImage(width: Int.max, height: 3, storage: PlatformImage.empty.storage)
        XCTAssertNil(renderer.image(pictures.picture(invalid), in: bounds))
        XCTAssertNil(renderer.image(pictures.color(PlatformColor(red: .nan, green: 0, blue: 1)), in: bounds))
        XCTAssertNil(renderer.image(solid.transformed(by: AffineTransform(scale: 0)), in: bounds))
        XCTAssertNil(renderer.image(solid.applying(.temperature(neutral: 6500, target: 4500)), in: bounds))
        var many = solid
        for _ in 0..<80 { many = many.composited(over: many) }
        XCTAssertNil(renderer.image(many, in: bounds))
    }
}
