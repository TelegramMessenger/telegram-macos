import CoreImage
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacPicturesTests: XCTestCase {
    private let pictures: PlatformPictures = MacPictures()
    private let ramp: PlatformImage = {
        var data = Data()
        for index in 0 ..< 32 { data.append(contentsOf: [UInt8(index * 8), UInt8(255 - index * 8), 90, 255]) }
        return PlatformImage(width: 8, height: 4, pixels: PlatformPixels(premultipliedRGBA: data))!
    }()
    private lazy var source = pictures.picture(ramp)

    private func bytes(_ picture: PlatformPicture, managesColor: Bool = false) throws -> [UInt8] {
        let image = try XCTUnwrap(pictures.renderer(managesColor: managesColor).image(picture, in: CGRect(x: 0, y: 0, width: 8, height: 4)))
        XCTAssertEqual([image.width, image.height], [8, 4])
        return [UInt8](try XCTUnwrap(image.pixels).premultipliedRGBA)
    }

    func testICCAndPortableDisplayP3AgreeOnSRGB() throws {
        let profile = try XCTUnwrap(PlatformColorSpace.displayP3.cgColorSpace?.copyICCData())
        let p3 = PlatformColor(space: .displayP3, components: [0.65, 0.45, 0.25, 0.75])
        let native = try XCTUnwrap(PlatformColor(space: .profile(profile as Data), components: p3.components).convertedToSRGBUsingColorSync())
        let portable = try XCTUnwrap(p3.convertedToSRGB())
        XCTAssertEqual(native.space, .sRGB)
        XCTAssertEqual(native.alpha, p3.alpha)
        for (a, b) in zip(native.components, portable.components) { XCTAssertEqual(a, b, accuracy: 0.0005) }
    }

    func testPlainPictureKeepsItsPixels() throws {
        let result = try bytes(source, managesColor: true)
        for index in 0 ..< 32 {
            XCTAssertEqual(Int(result[index * 4]), index * 8, accuracy: 1)
            XCTAssertEqual(Int(result[index * 4 + 1]), 255 - index * 8, accuracy: 1)
        }
    }

    func testGeometryFollowsTheTransformAndTheCrop() {
        let moved = source.transformed(by: AffineTransform(translationByX: 3, byY: 2))
        XCTAssertEqual(moved.extent, CGRect(x: 3, y: 2, width: 8, height: 4))
        XCTAssertEqual(moved.cropped(to: CGRect(x: 0, y: 0, width: 5, height: 5)).extent, CGRect(x: 3, y: 2, width: 2, height: 3))
        XCTAssertEqual(source.transformed(by: CGAffineTransform(scaleX: 2, y: 3)).extent, CGRect(x: 0, y: 0, width: 16, height: 12))
    }

    func testMaskPicksBetweenThePictureAndTheOneBelow() throws {
        let red = pictures.color(PlatformColor(red: 1, green: 0, blue: 0)), blue = pictures.color(PlatformColor(red: 0, green: 0, blue: 1))
        let white = pictures.color(PlatformColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        for byAlpha in [false, true] {
            let result = try bytes(red.applying(.masked(white, over: blue, byAlpha: byAlpha)))
            XCTAssertEqual(Array(result[0 ..< 4]), [255, 0, 0, 255])
            XCTAssertEqual(Array(result[28 ..< 32]), [0, 0, 255, 255])
        }
    }

    func testBlurKeepsTheExtentAndFlatColour() throws {
        let flat = pictures.color(PlatformColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 4)).applying(.blur(sigma: 3))
        XCTAssertEqual(flat.extent, CGRect(x: 0, y: 0, width: 8, height: 4))
        XCTAssertEqual(Array(try bytes(flat).prefix(4)), [255, 0, 0, 255])
    }

    func testResizedPictureFillsTheSizeAndKeepsFlatEdges() throws {
        let red = PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data([UInt8]([255, 0, 0, 255] + [255, 0, 0, 255] + [255, 0, 0, 255] + [255, 0, 0, 255]))))!
        let grown = pictures.picture(red).resized(to: CGSize(width: 8, height: 4))
        XCTAssertEqual(grown.extent, CGRect(x: 0, y: 0, width: 8, height: 4))
        let pixels = try bytes(grown)
        for index in 0 ..< 32 { XCTAssertEqual(Array(pixels[index * 4 ..< index * 4 + 4]), [255, 0, 0, 255], "\(index)") }
        XCTAssertTrue(source.resized(to: source.extent.size) === source)
    }

    func testMatchingRendererKeepsTheSpaceAndDepthOfThePhoto() throws {
        for (name, deep) in [(CGColorSpace.displayP3, false), (CGColorSpace.extendedDisplayP3, true)] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            let layout = deep ? CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
            let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: layout))
            context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [deep ? 2 : 1, 0.5, 0.25, 1])))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            let photo = PlatformImage(try XCTUnwrap(context.makeImage()))
            let result = try XCTUnwrap(pictures.renderer(matching: photo, blendsInLinearLight: false).image(pictures.picture(photo), in: CGRect(x: 0, y: 0, width: 4, height: 4))?.cgImage)
            XCTAssertEqual(result.colorSpace?.name, name)
            XCTAssertEqual(result.bitsPerComponent, deep ? 16 : 8)
            XCTAssertEqual(result.bitmapInfo.contains(.floatComponents), deep)
        }
    }

    func testTallPictureKeepsEveryRowInPlace() throws {
        var rows: [UInt8] = []
        for row in 0 ..< 1500 {
            let start: [UInt8] = [UInt8(row % 256), UInt8(row / 256 * 40)]
            rows += start + [0, 255] + start + [200, 255]
        }
        let tall = PlatformImage(width: 2, height: 1500, pixels: PlatformPixels(premultipliedRGBA: Data(rows)))!
        let result = try XCTUnwrap(pictures.renderer(matching: tall, blendsInLinearLight: false).image(pictures.picture(tall), in: CGRect(x: 0, y: 100, width: 2, height: 1300)))
        XCTAssertEqual([result.width, result.height], [2, 1300])
        XCTAssertEqual([UInt8](try XCTUnwrap(result.pixels).premultipliedRGBA), Array(rows[800 ..< 11200]))
    }

    func testAdjustmentsMatchThePortableRenderer() throws {
        var data = Data()
        for index in 0 ..< 32 {
            let alpha = index % 4 == 3 ? 128 : 255, red = index * 8
            data.append(contentsOf: [red, 255 - red, index * 53 % 256, 255].map { UInt8($0 * alpha / 255) })
        }
        let image = try XCTUnwrap(PlatformImage(width: 8, height: 4, pixels: PlatformPixels(premultipliedRGBA: data)))
        let portable = Platform.headless().pictures, renderer = portable.renderer(managesColor: false)
        let tools: [WritableKeyPath<PlatformPictureAdjustments, Double>] = [
            \.shadows, \.highlights, \.contrast, \.fade, \.saturation, \.exposure, \.warmth, \.vignette, \.shadowsTint, \.highlightsTint,
        ]
        let sets = tools.enumerated().map { ("\($0)", [$1]) } + [("all", tools)]
        for (name, used) in sets {
            for amount in [-50, -1, -0.4, 0.4, 1, 50] where amount > 0 || !["7", "8", "9"].contains(name) {
                var values = PlatformPictureAdjustments()
                (values.shadowsColor, values.highlightsColor) = (SIMD3(0.3, 0.6, 0.85), SIMD3(0.95, 0.55, 0.5))
                for tool in used { values[keyPath: tool] = amount }
                let native = try bytes(pictures.picture(image).applying(.adjustments(values)))
                let moved = AffineTransform(translationByX: 11, byY: 5)
                let shifted = pictures.picture(image).transformed(by: moved).applying(.adjustments(values))
                XCTAssertEqual(try bytes(shifted.transformed(by: AffineTransform(translationByX: -11, byY: -5))), native)
                let other = try XCTUnwrap(renderer.image(portable.picture(image).applying(.adjustments(values)), in: CGRect(x: 0, y: 0, width: 8, height: 4)))
                for (a, b) in zip(native, try XCTUnwrap(other.pixels).premultipliedRGBA) { XCTAssertEqual(Int(a), Int(b), accuracy: 1, "\(name), \(amount)") }
            }
        }
    }

    func testNeutralVignetteAndGrainKeepAnUnboundedColor() throws {
        let solid = pictures.color(PlatformColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(try bytes(solid.applying(.vignetteAndGrain(vignette: 0, grain: 0))), try bytes(solid))
    }

    func testVignetteAndGrainApplyInSequence() throws {
        let dark = try bytes(source.applying(.vignetteAndGrain(vignette: 1, grain: 0)))
        let light = try bytes(source.applying(.vignetteAndGrain(vignette: -1, grain: 0)))
        let textured = try bytes(source.applying(.vignetteAndGrain(vignette: 1, grain: 1)))

        XCTAssertLessThan(dark[1], 255)
        XCTAssertGreaterThan(light[0], 0)
        XCTAssertNotEqual(textured, dark)
    }

    func testEveryEffectMatchesItsCoreImageFilter() throws {
        let image = CIImage(cgImage: try XCTUnwrap(ramp.cgImage))
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let cases: [(PlatformPictureEffect, String, [String: Any])] = [
            (.colorControls(brightness: 0.1, contrast: 1.2, saturation: 0.5), "CIColorControls", [kCIInputBrightnessKey: 0.1, kCIInputContrastKey: 1.2, kCIInputSaturationKey: 0.5]),
            (.highlightShadow(highlights: 0.7, shadows: 0.4), "CIHighlightShadowAdjust", ["inputShadowAmount": 0.4, "inputHighlightAmount": 0.7]),
            (.temperature(neutral: 6500, target: 5000), "CITemperatureAndTint", ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5000, y: 0)]),
            (.encodeSRGB, "CILinearToSRGBToneCurve", [:]),
            (.decodeSRGB, "CISRGBToneCurveToLinear", [:]),
            (.toneCurve([0, 0.1, 0.6, 0.8, 1]), "CIToneCurve", ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0.25, y: 0.1), "inputPoint2": CIVector(x: 0.5, y: 0.6),
                                                               "inputPoint3": CIVector(x: 0.75, y: 0.8), "inputPoint4": CIVector(x: 1, y: 1)]),
        ]
        for (effect, name, parameters) in cases {
            let expected = try XCTUnwrap(context.createCGImage(image.applyingFilter(name, parameters: parameters), from: image.extent))
            XCTAssertEqual(try bytes(source.applying(effect)), [UInt8](try XCTUnwrap(PlatformImage(expected).pixels).premultipliedRGBA), name)
        }
    }

    func testRendererFillsAPixelBuffer() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 8, 4, kCVPixelFormatType_32BGRA, nil, &buffer)
        let target = try XCTUnwrap(buffer)
        XCTAssertTrue(pictures.renderer(managesColor: true).draw(pictures.color(PlatformColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 4)), into: target))
        XCTAssertEqual(Array(try bytes(MacPictures.picture(of: target)).prefix(4)), [255, 0, 0, 255])
        XCTAssertFalse(pictures.renderer(managesColor: true).draw(source, into: self))
    }
}
