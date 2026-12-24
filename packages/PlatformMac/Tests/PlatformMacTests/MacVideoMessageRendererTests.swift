import CoreMedia
import CoreVideo
@testable import PlatformMac
import XCTest

final class MacVideoMessageRendererTests: XCTestCase {
    static func frame(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> CVPixelBuffer {
        var pixels = Data(capacity: width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let (red, green, blue) = pixel(column, row)
                pixels.append(contentsOf: [blue, green, red, 255])
            }
        }
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                          provider: XCTUnwrap(CGDataProvider(data: pixels as CFData)), decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
        let result = try XCTUnwrap(buffer)
        CIContext(options: [.workingColorSpace: NSNull()]).render(CIImage(cgImage: image, options: [.colorSpace: NSNull()]), to: result, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        return result
    }

    static func colors(_ buffer: CVPixelBuffer) throws -> (Int, Int) -> [Int] {
        let context = CIContext(options: [.workingColorSpace: NSNull()]), image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        let bitmap = try XCTUnwrap(context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
        let bytes = [UInt8](try XCTUnwrap(bitmap.dataProvider?.data as Data?)), stride = bitmap.bytesPerRow
        return { column, row in (0 ..< 3).map { Int(bytes[row * stride + column * 4 + $0]) } }
    }

    private func image(width: Int, height: Int, color: CGColor) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        return try XCTUnwrap(context.makeImage())
    }

    func testTheCircleIsTheMirroredMiddleOfTheCameraOnADarkBlur() throws {
        for (width, height) in [(200, 200), (320, 200)] {
            let camera = try Self.frame(width: width, height: height) { column, row in (UInt8(column * 200 / width), UInt8(row), column == width / 2 ? 255 : 40) }
            var input: CMFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: camera, formatDescriptionOut: &input)
            let dimensions = CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(input))
            let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1), decoration = PlatformVideoMessageDecoration(watermark: PlatformImage(try image(width: 60, height: 60, color: red)), planeFrames: PlatformImage(try image(width: 20, height: 40, color: red)), planeFrameCount: 2)
            var renderers = [try XCTUnwrap(MacVideoMessageRenderer(dimensions: dimensions, planeFrameCount: 2, drawing: XCTUnwrap(MacVideoMessageCoreImage(dimensions: dimensions, decoration: decoration))))]
            if let metal = MacVideoMessageMetal(dimensions: dimensions, decoration: decoration) { renderers.append(try XCTUnwrap(MacVideoMessageRenderer(dimensions: dimensions, planeFrameCount: 2, drawing: metal))) }
            let source = try Self.colors(camera)
            for renderer in renderers {
                let first = try Self.colors(XCTUnwrap(renderer.render(camera, decorationFrame: 2))), second = try Self.colors(XCTUnwrap(renderer.render(camera, decorationFrame: 3)))
                for (column, row) in [(100, 100), (99, 100), (30, 100), (170, 60), (100, 5), (100, 190)] {
                    XCTAssertEqual(first(column, row), source((width + 200) / 2 - 1 - column, row))
                }
                let corner = first(2, 2)
                XCTAssertTrue(zip(corner, [40, 2, 11]).allSatisfy { abs($0 - $1) < 12 }, "\(corner)")
                XCTAssertGreaterThan(first(195, 155)[0], 240)
                XCTAssertLessThan(first(195, 195)[0], 60)
                XCTAssertGreaterThan(first(3, 190)[0], 240)
                XCTAssertLessThan(second(3, 190)[0], 60)
            }
            XCTAssertNil(renderers[0].render(try Self.frame(width: 64, height: 64) { _, _ in (0, 0, 0) }, decorationFrame: 0))
        }
    }
}
