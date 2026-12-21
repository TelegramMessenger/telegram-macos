import XCTest
import CoreImage
import CoreMedia
import CoreVideo
@testable import MediaDecodeXPC

final class MediaDecodeGeometryTests: XCTestCase {
    private func info(_ transform: [Double]) -> MediaDecodeInfo? {
        let values: [Int64] = [20, 10, 0, 0, 1, 1, 0, Int64(bitPattern: Double(1).bitPattern)] + transform.map { Int64(bitPattern: $0.bitPattern) } + [1]
        return MediaDecodeInfo(wire: MediaDecodeWire.encode(values))
    }

    func testReflectedTrackTransformPreservesItsHandedness() throws {
        let info = try XCTUnwrap(info([-1, 0, 0, 1, 20, 0]))
        XCTAssertEqual(info.displayTransform.a, -1)
        XCTAssertEqual(info.displayTransform.d, 1)
        let input = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 20, height: 10))
        let image = try XCTUnwrap(MediaDecodeImages.preparedImage(input, info: info, maximumSize: CGSize(width: 100, height: 100)))
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 20, height: 10))
    }

    func testRotatedReflectionKeepsPortraitBounds() throws {
        let info = try XCTUnwrap(info([0, -1, -1, 0, 10, 20]))
        XCTAssertEqual(info.displayTransform.b, -1)
        XCTAssertEqual(info.displayTransform.c, -1)
        let input = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 20, height: 10))
        let image = try XCTUnwrap(MediaDecodeImages.preparedImage(input, info: info, maximumSize: CGSize(width: 100, height: 100)))
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 10, height: 20))
    }

    func testPortraitTrackMapsLeftEdgeToCorrectEndOfFrame() throws {
        let left = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let right = CIImage(color: .blue).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
        let input = left.composited(over: right)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        for direction: Double in [1, -1] {
            let track = try XCTUnwrap(info([0, direction, -direction, 0, direction > 0 ? 1 : 0, direction > 0 ? 0 : 2]))
            let image = try XCTUnwrap(MediaDecodeImages.preparedImage(input, info: track, maximumSize: CGSize(width: 1, height: 2)))
            let top = image.cropped(to: CGRect(x: 0, y: 1, width: 1, height: 1))
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(top, toBitmap: &pixel, rowBytes: 4, bounds: top.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            XCTAssertEqual(pixel, direction > 0 ? [255, 0, 0, 255] : [0, 0, 255, 255])
        }
    }

    func testReflectionSwapsRenderedColumns() throws {
        let info = try XCTUnwrap(info([-1, 0, 0, 1, 2, 0]))
        let left = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let right = CIImage(color: .blue).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
        let image = try XCTUnwrap(MediaDecodeImages.preparedImage(left.composited(over: right), info: info, maximumSize: CGSize(width: 2, height: 1)))
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var reference = [UInt8](repeating: 0, count: 8)
        context.render(left.composited(over: right), toBitmap: &reference, rowBytes: 8, bounds: CGRect(x: 0, y: 0, width: 2, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        guard reference == [255, 0, 0, 255, 0, 0, 255, 255] else { throw XCTSkip("Core Image cannot render the untransformed control in this execution environment") }
        var pixels = [UInt8](repeating: 0, count: 8)
        context.render(image, toBitmap: &pixels, rowBytes: 8, bounds: CGRect(x: 0, y: 0, width: 2, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        XCTAssertEqual(pixels, [0, 0, 255, 255, 255, 0, 0, 255])
    }

    func testAlphaPlanarFrameKeepsItsAlphaInTheImage() throws {
        let info = try XCTUnwrap(info([1, 0, 0, 1, 0, 0]))
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 100, 100, MediaDecodePixels.alphaPlanarFormat, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let frame = MediaDecodeVideoFrame(pixelBuffer: try XCTUnwrap(buffer), pts: .zero, duration: .zero)
        let image = try XCTUnwrap(MediaDecodeImages.image(frame, info: info, maximumSize: CGSize(width: 40, height: 40)))
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 40)
        XCTAssertFalse([CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo))
        var pixels = [UInt8](repeating: 255, count: 40 * 40 * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(CIImage(cgImage: image), toBitmap: &pixels, rowBytes: 40 * 4, bounds: CGRect(x: 0, y: 0, width: 40, height: 40), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        XCTAssertEqual(stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max(), 0)
    }

    func testInvalidTransformIsRejected() {
        XCTAssertNil(info([0, 0, 0, 0, 0, 0]))
        XCTAssertNil(info([.infinity, 0, 0, 1, 0, 0]))
        XCTAssertNil(info([1, 0, 0, .nan, 0, 0]))
    }
}
