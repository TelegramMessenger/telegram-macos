import Foundation
import PlatformServices
import XCTest

final class PortablePictureEnhancementTests: XCTestCase {
    private let pictures = Platform.headless().pictures

    private func picture(_ bytes: [UInt8], space: PlatformColorSpace = .sRGB) throws -> PlatformPicture {
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: space)
        return pictures.picture(try XCTUnwrap(PlatformImage(width: bytes.count / 4, height: 1, pixels: pixels)))
    }

    private func render(_ picture: PlatformPicture, linear: Bool = false) throws -> [UInt8] {
        let image = try XCTUnwrap(pictures.renderer(managesColor: linear).image(picture, in: picture.extent))
        return Array(try XCTUnwrap(image.pixels).premultipliedRGBA)
    }

    private func ramp(_ start: Int, _ end: Int) throws -> PlatformPicture {
        try picture((0 ... 255).flatMap { index -> [UInt8] in
            let value = UInt8(start + (end - start) * index / 255)
            return [value, value, value, 255]
        })
    }

    func testEnhanceLiftsDimFramesAndExpandsContrast() throws {
        let still = try ramp(15, 78)
        let enhancer = try XCTUnwrap(still.enhancer())
        let result = try render(enhancer.enhance(still))
        let gray = stride(from: 0, to: result.count, by: 4).map { result[$0] }
        XCTAssertEqual(gray.sorted(), gray)
        XCTAssertGreaterThan(Int(gray[255]) - Int(gray[0]), 90)
        XCTAssertGreaterThan(gray[128], 90)
        for i in stride(from: 0, to: result.count, by: 4) {
            XCTAssertEqual(result[i], result[i + 1])
            XCTAssertEqual(result[i], result[i + 2])
            XCTAssertEqual(result[i + 3], 255)
        }
    }

    func testSameEnhancerAndDissolveAcrossDifferentFrames() throws {
        let reference = try ramp(0, 80)
        let correction = try XCTUnwrap(reference.enhancer())
        let other = try XCTUnwrap(ramp(149, 243).enhancer())
        let first = try picture([48, 48, 48, 255, 24, 24, 24, 128])
        let second = try picture([48, 48, 48, 255, 225, 225, 225, 255])
            .transformed(by: AffineTransform(translationByX: -35, byY: 10))
        let adjusted = correction.enhance(second)
        XCTAssertEqual(adjusted.extent, second.extent)
        let full = try render(adjusted)
        XCTAssertEqual(full[0], try render(correction.enhance(first))[0])
        XCTAssertNotEqual(full, try render(other.enhance(second)))
        let half = try render(second.applying(.dissolve(adjusted, amount: 0.5)))
        XCTAssertLessThanOrEqual(abs(2 * Int(half[0]) - 48 - Int(full[0])), 1)
        XCTAssertEqual(try render(adjusted), full)
    }

    func testToneAndShadowLevelsAgainstCoreImage() throws {
        func check(_ input: PlatformPicture, samples: [Int]) throws {
            let enhancer = try XCTUnwrap(input.enhancer())
            let result = try render(enhancer.enhance(input))
            for (x, expected) in zip([0, 32, 64, 128, 192, 224, 255], samples) {
                XCTAssertEqual(Int(result[4 * x]), expected, accuracy: 6, "sample \(x)")
            }
        }
        try check(ramp(0, 255), samples: [0, 61, 103, 165, 213, 236, 255])
        try check(ramp(15, 78), samples: [43, 66, 92, 132, 162, 174, 184])
        let steps = try picture((0 ..< 256).flatMap { i -> [UInt8] in
            let value = UInt8(48 + (i / 64) * 32)
            return [value, value, value, 255]
        })
        try check(steps, samples: [50, 50, 106, 158, 205, 205, 205])
    }

    func testNonOpaqueFramesRemainPremultiplied() throws {
        let first = try ramp(15, 78)
        let adjustment = try XCTUnwrap(first.enhancer())
        let bytes: [UInt8] = [0, 0, 0, 0, 8, 24, 16, 32, 32, 96, 64, 128, 64, 191, 128, 255]
        let frame = try picture(bytes)
        let result = adjustment.enhance(frame)
        for linear in [false, true] {
            let pixels = try render(result, linear: linear)
            XCTAssertNotEqual(pixels, bytes)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                XCTAssertEqual(pixels[i + 3], bytes[i + 3])
                for channel in 0 ..< 3 { XCTAssertLessThanOrEqual(pixels[i + channel], bytes[i + 3]) }
            }
        }
    }

    func testSaturatedDisplayP3FrameKeepsItsColorSpaceAndEndpoints() throws {
        var bytes = [UInt8]()
        for y in 0 ..< 32 {
            for x in 0 ..< 64 {
                let red = UInt8(x * 255 / 63)
                bytes += [red, UInt8(y * 255 / 31), 255 - red, 255]
            }
        }
        let pixels = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 64, height: 32, pixels: pixels))
        let frame = pictures.picture(image)
        let enhanced = try XCTUnwrap(frame.enhancer()).enhance(frame)
        for linear in [false, true] {
            let renderer = pictures.renderer(matching: image, blendsInLinearLight: linear)
            let result = try XCTUnwrap(renderer.image(enhanced, in: frame.extent)?.pixels)
            XCTAssertEqual(result.colorSpace, .displayP3)
            XCTAssertEqual(result.premultipliedRGBA.count, bytes.count)
            let difference = zip(bytes, result.premultipliedRGBA).map { abs(Int($0) - Int($1)) }.max()
            XCTAssertLessThanOrEqual(try XCTUnwrap(difference), 2)
        }
    }

    func testEnhancerUsesABoundedSampleAndRejectsMissingInput() throws {
        let black = PlatformColor(red: 0, green: 0, blue: 0)
        let white = PlatformColor(red: 1, green: 1, blue: 1)
        let gradient = pictures.linearGradient((black, white), from: .zero, to: CGPoint(x: 100000, y: 0))
        XCTAssertNil(gradient.enhancer())
        let large = gradient.cropped(to: CGRect(x: 0, y: -10, width: 100000, height: 2))
        let correction = try XCTUnwrap(large.enhancer())
        XCTAssertEqual(correction.enhance(large).extent, large.extent)
        XCTAssertNil(try picture([0, 0, 0, 0]).enhancer())
        XCTAssertNil(try picture([32, 44, 2, 255], space: .named("Unsupported")).enhancer())
        XCTAssertNil(try ramp(0, 255).applying(.blur(sigma: .nan)).enhancer())
    }
}
