import BoundedMemory
import CoreMedia
import IOSurface
import MacVideoPixels
@testable import MediaDecodeXPC
import XCTest

final class PortableMediaTests: XCTestCase {
    private let values: [(Int64, Int32)] = [(0, 1), (1, 3), (-7, 24), (1001, 30000), (44100, 44100), (-1024, 48000), (90_000 * 7200, 90_000), (123_456_789, 1_000_000_007), (5, 600)]

    func testTimeArithmeticMatchesCoreMedia() {
        for left in values {
            for right in values {
                let native = (CMTime(value: left.0, timescale: left.1), CMTime(value: right.0, timescale: right.1))
                let portable = (PortableMediaTime(value: left.0, timescale: left.1), PortableMediaTime(value: right.0, timescale: right.1))
                XCTAssertEqual((portable.0 + portable.1).seconds, (native.0 + native.1).seconds, accuracy: 1e-8)
                XCTAssertEqual((portable.0 - portable.1).seconds, (native.0 - native.1).seconds, accuracy: 1e-8)
                XCTAssertEqual(portable.0 < portable.1, native.0 < native.1)
                XCTAssertEqual(portable.0 == portable.1, native.0 == native.1)
                XCTAssertEqual(portable.0.roundedUp(timescale: right.1), native.0.convertScale(right.1, method: .roundTowardPositiveInfinity).value, "\(left) to \(right.1)")
            }
        }
    }

    func testTimeFromSecondsMatchesCoreMedia() {
        for seconds in [0, 0.1, 1.0 / 3, 12.345, -4.5, 7200.000001] {
            for scale in [1, 24, 600, 44100, 1_000_000] as [Int32] {
                let native = CMTime(seconds: seconds, preferredTimescale: scale), portable = PortableMediaTime(seconds: seconds, preferredTimescale: scale)
                XCTAssertEqual(portable.value, native.value, "\(seconds) at \(scale)")
                XCTAssertEqual(portable.timescale, native.timescale)
            }
        }
        XCTAssertFalse(PortableMediaTime(seconds: .nan, preferredTimescale: 600).isValid)
        XCTAssertFalse(PortableMediaTime(value: 1, timescale: 0).isNumeric)
        XCTAssertLessThan(PortableMediaTime.zero, .positiveInfinity)
        XCTAssertFalse(PortableMediaTime.positiveInfinity.isNumeric)
    }

    func testPlanesConvertLikeTheNativeBuffers() throws {
        let width = 7, height = 5
        for (format, native) in [(MediaPlaneBuffer.Format.videoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (.fullRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)] {
            let flat = (UInt8(180), UInt8(90), UInt8(150))
            let luma = [UInt8](repeating: flat.0, count: width * height), chroma = (0 ..< (width + 1) / 2 * ((height + 1) / 2)).flatMap { _ in [flat.1, flat.2] }
            let planes = try XCTUnwrap(MediaPlaneBuffer(format: format, width: width, height: height, bytes: luma + chroma))
            let target = try makePixelBuffer(width: width, height: height, format: native), surface = try XCTUnwrap(CVPixelBufferGetIOSurface(target)?.takeUnretainedValue() as IOSurface?)
            for (plane, bytes) in [(0, [flat.0]), (1, [flat.1, flat.2])] {
                let count = surface.bytesPerRowOfPlane(at: plane) * surface.heightOfPlane(at: plane)
                XCTAssertTrue(SurfaceBytes.write(Data((0 ..< count).map { bytes[$0 % bytes.count] }), to: surface, at: Int(BMSurfacePlaneOffset(surface, plane))))
            }
            let expected = [UInt8](try XCTUnwrap(MacVideoPixels.webm(target, width: width, height: height, bytesPerRow: width * 4, unpremultiply: false)))
            let converted = planes.bgra()
            XCTAssertEqual(converted.count, expected.count)
            for (index, pair) in zip(converted, expected).enumerated() { XCTAssertEqual(Int(pair.0), Int(pair.1), accuracy: 2, "\(format) byte \(index)") }
        }
    }

    func testStandardRangeWideColorLooksLikeTheNativePicture() throws {
        for step in 0 ..< 60 {
            let luma = UInt8(30 + step * 37 % 180), cb = UInt8(98 + step * 23 % 60), cr = UInt8(98 + step * 41 % 60)
            let target = try makePixelBuffer(width: 16, height: 16, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), surface = try XCTUnwrap(CVPixelBufferGetIOSurface(target)?.takeUnretainedValue() as IOSurface?)
            for (plane, bytes) in [(0, [luma]), (1, [cb, cr])] {
                let count = surface.bytesPerRowOfPlane(at: plane) * surface.heightOfPlane(at: plane)
                XCTAssertTrue(SurfaceBytes.write(Data((0 ..< count).map { bytes[$0 % bytes.count] }), to: surface, at: Int(BMSurfacePlaneOffset(surface, plane))))
            }
            XCTAssertTrue(MacVideoColor.attach(matrix: 3, primaries: 3, transfer: 1, to: target))
            let image = try XCTUnwrap(MacVideoImages.image(target, transform: .identity, aspect: 1, maximumSize: CGSize(width: 16, height: 16)))
            let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            let data = try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data, native = data[8 * 64 + 32 ..< 8 * 64 + 35].map { Int($0) }
            let planes = try XCTUnwrap(MediaPlaneBuffer(format: .videoRange, width: 1, height: 1, bytes: [luma, cb, cr]))
            planes.color = MediaPlaneBuffer.Color(matrix: 3, primaries: 3, transfer: 1)
            for (value, expected) in zip(planes.bgra().prefix(3).reversed(), native) { XCTAssertEqual(Int(value), expected, accuracy: 2, "\([luma, cb, cr])") }
        }
    }

    func testAlphaPlaneAndWrongSizes() throws {
        let bytes: [UInt8] = [235, 235, 235, 235, 128, 128, 255, 128, 0, 64]
        let buffer = try XCTUnwrap(MediaPlaneBuffer(format: .videoRangeAlpha, width: 2, height: 2, bytes: bytes))
        XCTAssertEqual(buffer.bgra(), [255, 255, 255, 255, 128, 128, 128, 128, 0, 0, 0, 0, 64, 64, 64, 64])
        XCTAssertEqual(buffer.bgra(premultiplied: false), [255, 255, 255, 255, 255, 255, 255, 128, 0, 0, 0, 0, 255, 255, 255, 64])
        XCTAssertNil(MediaPlaneBuffer(format: .videoRangeAlpha, width: 2, height: 2, bytes: Array(bytes.dropLast())))
        XCTAssertNil(MediaPlaneBuffer(format: .bgra, width: 0, height: 2, bytes: []))
        XCTAssertNil(MediaPlaneBuffer(format: .bgra, width: 8193, height: 1, bytes: [UInt8](repeating: 0, count: 8193 * 4)))
    }
}
