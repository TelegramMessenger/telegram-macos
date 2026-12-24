import CoreMedia
import PlatformMac
import PlatformServices
import XCTest

final class MacH264EncoderTests: XCTestCase {
    private func configuration(width: Int = 64, height: Int = 64) -> PlatformH264EncoderConfiguration {
        PlatformH264EncoderConfiguration(width: width, height: height, frameRate: 30, keyFrameInterval: 30, bitRate: 200_000, timescale: 90000)
    }

    private func sample(at index: Int) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &pixels), kCVReturnSuccess)
        let frame = try XCTUnwrap(pixels)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(frame, []), kCVReturnSuccess)
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)), Int32(index * 5), CVPixelBufferGetBytesPerRow(frame) * 64)
        CVPixelBufferUnlockBaseAddress(frame, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(index) * 1001, timescale: 30000), decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &result), noErr)
        return try XCTUnwrap(result)
    }

    func testFramesAreEncodedAsLengthPrefixedHighProfileWithTicks() throws {
        let encoder = try XCTUnwrap(MacPlatform().makeH264Encoder(configuration()))
        let lock = NSLock()
        var frames: [PlatformH264Frame] = []
        for index in 0 ..< 40 {
            let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample(at: index)))
            XCTAssertEqual(buffer.presentationTime, Double(index) * 1001 / 30000, accuracy: 0.000001)
            XCTAssertTrue(encoder.encode(buffer) { output in
                guard case let .frame(frame) = output else { return XCTFail("\(index)") }
                lock.withLock { frames.append(frame) }
            })
        }
        encoder.finish()
        let encoded = lock.withLock { frames }
        XCTAssertEqual(encoded.map(\.presentationTime).sorted(), (0 ..< 40).map { $0 * 3003 })
        XCTAssertEqual(encoded.first?.presentationTime, 0)
        XCTAssertEqual(encoded.first?.isKeyFrame, true)
        XCTAssertTrue((2 ... 5).contains(encoded.filter(\.isKeyFrame).count))
        XCTAssertTrue(encoded.allSatisfy { $0.duration == nil })
        for frame in encoded {
            let header = [UInt8](try XCTUnwrap(frame.decoderConfiguration))
            XCTAssertEqual(header.prefix(2), [1, 100])
            var units: [UInt8] = [], bytes = [UInt8](frame.data)[...]
            while bytes.count > 4 {
                let length = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                units.append(bytes[bytes.startIndex + 4] & 0x1f)
                bytes = bytes.dropFirst(4 + length)
            }
            XCTAssertTrue(bytes.isEmpty)
            XCTAssertEqual(units.contains(5), frame.isKeyFrame)
        }
    }

    func testInvalidSizesAndObjectsAreRefused() throws {
        for (width, height) in [(0, 64), (64, 0), (-1, 64), (Int.max, 64)] {
            XCTAssertNil(MacPlatform().makeH264Encoder(configuration(width: width, height: height)))
        }
        let encoder = try XCTUnwrap(MacPlatform().makeH264Encoder(configuration()))
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
        var empty: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &empty), noErr)
        XCTAssertNil(encoder.prepareBuffer(from: try XCTUnwrap(empty)))
    }

    func testAnInvalidatedEncoderRefusesFrames() throws {
        let encoder = try XCTUnwrap(MacPlatform().makeH264Encoder(configuration()))
        let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample(at: 0)))
        let refused = expectation(description: "refused")
        encoder.invalidate()
        encoder.invalidate()
        if !encoder.encode(buffer, completion: { XCTAssertEqual($0, .failed); refused.fulfill() }) { refused.fulfill() }
        encoder.finish()
        wait(for: [refused], timeout: 10)
    }
}
