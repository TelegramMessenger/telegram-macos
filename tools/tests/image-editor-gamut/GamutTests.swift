import XCTest
import Cocoa
import CoreImage
import ImageIO

private extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}

private extension CGSize {
    func fitted(_ maximum: CGSize) -> CGSize {
        let scale = min(maximum.width / width, maximum.height / height)
        return CGSize(width: width * scale, height: height * scale)
    }
}

private func uniformBlurOutput(_ image: CGImage, format: CIFormat, colorSpace: CGColorSpace) -> CGImage? {
    let bits = format == .RGBA8 ? 8 : 16
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0) | (format == .RGBAh ? CGBitmapInfo.floatComponents.rawValue : 0)
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: bits, bytesPerRow: 0, space: colorSpace, bitmapInfo: info) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

__BLUR__

private struct ArchiveValues {
    let codingPath: [CodingKey] = []
}

private func archiveImage(_ image: CGImage) throws -> Data {
    let values = ArchiveValues()
__ARCHIVE__
    return encodedImage
}

final class GamutTests: XCTestCase {
    private func image(extended: Bool, wideInteger: Bool = false, alpha: Float16 = 1) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: extended ? CGColorSpace.extendedLinearSRGB : wideInteger ? CGColorSpace.itur_2020 : CGColorSpace.sRGB))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (extended ? CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue : wideInteger ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: extended || wideInteger ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: info))
        let bytes = try XCTUnwrap(context.data)
        for y in 0 ..< 16 {
            for x in 0 ..< 16 {
                if extended {
                    let pixel = bytes.advanced(by: y * context.bytesPerRow + x * 8).assumingMemoryBound(to: UInt16.self)
                    for (index, value) in [Float16(-0.25) * alpha, Float16(1.25) * alpha, Float16(0.5) * alpha, alpha].enumerated() { pixel[index] = value.bitPattern }
                } else if wideInteger {
                    let pixel = bytes.advanced(by: y * context.bytesPerRow + x * 8).assumingMemoryBound(to: UInt16.self)
                    for (index, value) in [UInt16(13107), 39321, 58982, 65535].enumerated() { pixel[index] = value }
                } else {
                    let pixel = bytes.advanced(by: y * context.bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
                    for (index, value) in [UInt8(51), 153, 230, 255].enumerated() { pixel[index] = value }
                }
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func samples(_ image: CGImage, extended: Bool) throws -> [Double] {
        let space = try XCTUnwrap(CGColorSpace(name: extended ? CGColorSpace.extendedLinearSRGB : CGColorSpace.sRGB))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Little.rawValue | CGBitmapInfo.floatComponents.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: info))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: Float.self)
        return (0 ..< 4).map { Double(pixels[$0]) }
    }

    func testBlurPreservesNegativeAndOverOneComponents() throws {
        let original = try image(extended: true)
        let blurred = try XCTUnwrap(editImageCanvasBlurredImage(original))
        XCTAssertEqual(blurred.bitsPerComponent, 16)
        XCTAssertTrue(blurred.bitmapInfo.contains(.floatComponents))
        let actual = try samples(blurred, extended: true)
        for (value, expected) in zip(actual, [-0.25, 1.25, 0.5, 1]) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }

    func testBlurPreservesNamedSixteenBitSourceFormat() throws {
        let original = try image(extended: false, wideInteger: true)
        let blurred = try XCTUnwrap(editImageCanvasBlurredImage(original))
        XCTAssertEqual(blurred.bitsPerComponent, 16)
        XCTAssertFalse(blurred.bitmapInfo.contains(.floatComponents))
        let actual = try samples(blurred, extended: true)
        let expected = try samples(original, extended: true)
        for (value, expected) in zip(actual, expected) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }

    func testOrdinaryBlurRetainsEightBitFormatAndColors() throws {
        let original = try image(extended: false)
        let blurred = try XCTUnwrap(editImageCanvasBlurredImage(original))
        XCTAssertEqual(blurred.bitsPerComponent, 8)
        XCTAssertFalse(blurred.bitmapInfo.contains(.floatComponents))
        let actual = try samples(blurred, extended: false)
        let expected = try samples(original, extended: false)
        for (value, expected) in zip(actual, expected) {
            XCTAssertEqual(value, expected, accuracy: 0.01)
        }
    }

    func testFloatStickerArchiveRoundTripPreservesExtendedComponents() throws {
        let encoded = try archiveImage(image(extended: true))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.tiff")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let actual = try samples(decoded, extended: true)
        for (value, expected) in zip(actual, [-0.25, 1.25, 0.5, 1]) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }

    func testFloatStickerArchivePreservesSemitransparentPixels() throws {
        let original = try image(extended: true, alpha: 0.5)
        let encoded = try archiveImage(original)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let actual = try samples(decoded, extended: true)
        let expected = try samples(original, extended: true)
        XCTAssertGreaterThan(actual[3], 0)
        XCTAssertLessThan(actual[3], 1)
        for (value, expected) in zip(actual, expected) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }

    func testNamedSixteenBitStickerArchiveKeepsPNGAndColors() throws {
        let original = try image(extended: false, wideInteger: true)
        let encoded = try archiveImage(original)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.bitsPerComponent, 16)
        let actual = try samples(decoded, extended: true)
        let expected = try samples(original, extended: true)
        for (value, expected) in zip(actual, expected) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }

    func testOrdinaryStickerArchiveStillUsesPNG() throws {
        let original = try image(extended: false)
        let encoded = try archiveImage(original)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let actual = try samples(decoded, extended: false)
        let expected = try samples(original, extended: false)
        for (value, expected) in zip(actual, expected) {
            XCTAssertEqual(value, expected, accuracy: 0.005)
        }
    }
}
