import XCTest
import ColorPalette
@testable import LottiePlayer
#if !canImport(MacVideoPixels)
import MediaDecodeXPC
#endif

final class PortableVideoFilterTests: XCTestCase {
    private typealias Plane = ContentFilterVideoFrames.Plane
    private let frames = ContentFilterVideoFrames()

    func testOddPlanesKeepLumaAndRangeWhenSaturationChanges() throws {
        let luma = Array(UInt8(1)...9)
        let bytes = luma + [0, 254, 128, 128, 255, 1, 16, 240]
        for format in [Plane.Format.fullRange, .videoRange] {
            let source = try XCTUnwrap(Plane(format: format, width: 3, height: 3, bytes: bytes))
            source.color = Plane.Color(matrix: 2, primaries: 1, transfer: 1)
            source.lease = NSObject()
            XCTAssertNil(frames.filtered(source, filter: .none))
            let half = try XCTUnwrap(frames.filtered(source, filter: ContentFilter(saturation: 0.5)))
            XCTAssertEqual(half.bytes, luma + [64, 191, 128, 128, 192, 65, 72, 184])
            XCTAssertEqual(half.format, format)
            XCTAssertEqual(half.width, 3)
            XCTAssertEqual(half.height, 3)
            XCTAssertEqual(half.color, source.color)
            XCTAssertNil(half.lease)
            XCTAssertNotNil(source.lease)
            let grey = try XCTUnwrap(frames.filtered(source, filter: .monochrome))
            XCTAssertEqual(grey.bytes, luma + Array(repeating: 128, count: 8))
            XCTAssertEqual(source.bytes, bytes)
        }
    }

    func testTintAndSaturationAreAppliedOnceToPremultipliedBGRA() throws {
        let source = try XCTUnwrap(Plane(format: .bgra, width: 1, height: 1, bytes: [20, 40, 100, 128]))
        XCTAssertEqual(frames.filtered(source, filter: ContentFilter(tint: 0xff0000))?.bytes, [0, 0, 100, 128])
        let combined = ContentFilter(saturation: 0.5, tint: 0xff0000)
        XCTAssertEqual(frames.filtered(source, filter: combined)?.bytes, [0, 0, 78, 128])
        XCTAssertEqual(source.bytes, [20, 40, 100, 128])
    }

    func testTintConvertsVideoToBGRAWithAndWithoutAlpha() throws {
        let tint = ContentFilter(tint: 0x00ff00)
        let white = try XCTUnwrap(Plane(format: .fullRange, width: 1, height: 1, bytes: [255, 128, 128]))
        XCTAssertEqual(frames.filtered(white, filter: tint)?.bytes, [0, 255, 0, 255])
        let bytes: [UInt8] = [235, 235, 235, 128, 128, 128, 128, 0, 127, 255]
        let source = try XCTUnwrap(Plane(format: .videoRangeAlpha, width: 3, height: 1, bytes: bytes))
        let output = try XCTUnwrap(frames.filtered(source, filter: tint))
        XCTAssertEqual(output.format, .bgra)
        XCTAssertEqual(output.bytes, [0, 0, 0, 0, 0, 127, 0, 127, 0, 255, 0, 255])
        let grey = try XCTUnwrap(frames.filtered(source, filter: .monochrome))
        XCTAssertEqual(grey.format, .bgra)
        XCTAssertEqual(grey.bytes, [0, 0, 0, 0, 127, 127, 127, 127, 255, 255, 255, 255])
        source.color.transfer = 4
        XCTAssertNil(frames.filtered(source, filter: .monochrome))
        XCTAssertEqual(source.bytes, bytes)
    }

    func testHDRAllowsOnlyPlanarChromaAdjustment() throws {
        let plane = try XCTUnwrap(Plane(format: .videoRange, width: 1, height: 1, bytes: [64, 0, 254]))
        let bgra = try XCTUnwrap(Plane(format: .bgra, width: 1, height: 1, bytes: [0, 64, 0, 255]))
        for transfer: Int64 in [3, 4] {
            plane.color.transfer = transfer
            bgra.color.transfer = transfer
            XCTAssertNil(frames.filtered(bgra, filter: .monochrome))
            XCTAssertNil(frames.filtered(plane, filter: ContentFilter(tint: 0x00ff00)))
            XCTAssertEqual(frames.filtered(plane, filter: .monochrome)?.bytes, [64, 128, 128])
        }
    }

    #if !canImport(MacVideoPixels)
    func testSampleAppliesFilterOnceAndPreservesTimeOnFallback() throws {
        let previous = ContentFilter.current
        defer { ContentFilter.current = previous }
        let source = try XCTUnwrap(Plane(format: .videoRange, width: 1, height: 1, bytes: [64, 0, 254]))
        source.color.transfer = 4
        let frame = MediaDecodeVideoFrame(pixels: source, pts: MediaTime(value: 3, timescale: 30), duration: MediaTime(value: 1, timescale: 30))
        let offset = try XCTUnwrap(MediaDecodeTimestamp(value: 1, timescale: 1))
        func sample(_ filter: ContentFilterVideoFrames?) throws -> Plane {
            let track = try XCTUnwrap(isolatedMediaTrackFrame(frame, offset: offset, filterFrames: filter))
            XCTAssertEqual(track.positionSeconds, 33.0 / 30, accuracy: 1e-9)
            XCTAssertEqual(track.durationSeconds, 1.0 / 30, accuracy: 1e-9)
            guard case let .video(picture) = track.sampleBuffer.content else {
                XCTFail("Expected a video sample")
                return source
            }
            return picture
        }
        ContentFilter.current = ContentFilter(saturation: 0.5)
        XCTAssertTrue(try sample(nil) === source)
        let result = try sample(frames)
        XCTAssertFalse(result === source)
        XCTAssertEqual(result.bytes, [64, 64, 191])
        XCTAssertEqual(result.color, source.color)
        ContentFilter.current = ContentFilter(tint: 0xff0000)
        XCTAssertTrue(try sample(frames) === source)
        XCTAssertEqual(source.bytes, [64, 0, 254])
    }
    #endif
}
