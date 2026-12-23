import CoreVideo
import PlatformMac
import PlatformServices
import XCTest

final class MacPixelBufferTests: XCTestCase {
    func testPixelBufferKeepsRowsAndColorsWithoutAlpha() throws {
        let colors: [[UInt8]] = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 255], [0, 0, 0], [90, 168, 234]]
        let rgba = Data(colors.flatMap { $0 + [255] })
        let source = try XCTUnwrap(PlatformImage(width: 3, height: 2, pixels: PlatformPixels(premultipliedRGBA: rgba, colorSpace: .sRGB)))
        let buffer = try XCTUnwrap(source.opaquePixelBuffer)
        XCTAssertEqual([CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)], [3, 2])
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32ARGB)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        for (index, color) in colors.enumerated() {
            let start = index / 3 * CVPixelBufferGetBytesPerRow(buffer) + index % 3 * 4
            for channel in 0 ..< 3 {
                XCTAssertEqual(Int(bytes[start + 1 + channel]), Int(color[channel]), accuracy: 2, "\(index), \(channel)")
            }
        }
    }

    func testVideoFrameRoundTripKeepsPixelsOverBlack() throws {
        let rgba = Data([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0] as [UInt8])
        let source = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: rgba, colorSpace: .sRGB)))
        var frame: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &frame), kCVReturnSuccess)
        let buffer = try XCTUnwrap(frame)
        XCTAssertTrue(source.fill(videoFrame: buffer))
        let result = [UInt8](try XCTUnwrap(PlatformImage(videoFrame: buffer)?.pixels).premultipliedRGBA)
        for (index, value) in ([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 0, 0, 0, 255] as [Int]).enumerated() {
            XCTAssertEqual(Int(result[index]), value, accuracy: 2, "\(index)")
        }
        let planar = try XCTUnwrap(source.opaquePixelBuffer)
        XCTAssertFalse(source.fill(videoFrame: planar))
        XCTAssertNil(PlatformImage(videoFrame: planar))
    }
}
