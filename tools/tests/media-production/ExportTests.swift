import XCTest
import AVFoundation
@testable import MediaDecodeXPC

final class ExportTests: XCTestCase {
    func testUneditedPreviewReusesTheReturnedPixelBuffer() throws {
        let spec = EditVideoRenderSpec(url: URL(fileURLWithPath: "/preview"), trimStart: 0, trimEnd: 1, isMuted: false)
        let player = EditVideoPreview(spec: spec)
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([2, 2, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)])))
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        let frame = MediaDecodeVideoFrame(pixelBuffer: pixel, pts: .zero, duration: CMTime(value: 1, timescale: 30))
        let sample = try XCTUnwrap(player.sample(.video(frame), info: info))
        XCTAssertTrue(CMSampleBufferGetImageBuffer(sample) === pixel)
        XCTAssertEqual(CMSampleBufferGetDuration(sample), frame.duration)
    }

    private let spec = EditVideoRenderSpec(url: URL(fileURLWithPath: "/fixture.mp4"), trimStart: 1, trimEnd: 2, isMuted: false)

    func testExportOpenAndFrameNeverWaitOnMain() {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(EditVideoIsolatedReader(spec))
        XCTAssertNil(EditVideoRenderer.isolatedFrame(url: spec.url, seconds: 1, maximumSide: 800))
    }

    func testDecodedAudioRetainsEverySampleAndPresentationTime() {
        let done = expectation(description: "audio")
        DispatchQueue.global().async {
            let bytes = Data((0 ..< 40).map(UInt8.init))
            let frame = MediaDecodeAudioFrame(data: bytes, sampleCount: 10, sampleRate: 48000, channels: 2, pts: CMTime(value: 4801, timescale: 48000), duration: CMTime(value: 10, timescale: 48000))
            var values: [MediaDecodeOutput?] = [.audio(frame), nil]
            let output = EditVideoIsolatedOutput(read: { $0(.success(values.removeFirst())) }, close: {}, spec: self.spec, outputSize: nil)
            let sample = output.copyNextSampleBuffer()
            XCTAssertEqual(sample.map(CMSampleBufferGetPresentationTimeStamp), frame.pts)
            XCTAssertEqual(sample.map(CMSampleBufferGetNumSamples), 10)
            if let sample, let block = CMSampleBufferGetDataBuffer(sample) {
                var actual = Data(count: 40)
                let status = actual.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 40, destination: $0.baseAddress!) }
                XCTAssertEqual(status, noErr)
                XCTAssertEqual(actual, bytes)
            } else { XCTFail("No decoded audio") }
            XCTAssertNil(output.copyNextSampleBuffer())
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testDecoderFailureEndsOutputAndCloseIsIdempotent() {
        let done = expectation(description: "failure")
        DispatchQueue.global().async {
            var reads = 0
            var closes = 0
            var failures = 0
            let output = EditVideoIsolatedOutput(read: { reads += 1; $0(.failure(.poisoned)) }, close: { closes += 1 }, spec: self.spec, outputSize: nil)
            output.failed = { failures += 1 }
            XCTAssertNil(output.copyNextSampleBuffer())
            XCTAssertNil(output.copyNextSampleBuffer())
            XCTAssertEqual(reads, 1)
            XCTAssertEqual(failures, 1)
            output.close(); output.close()
            XCTAssertEqual(closes, 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testMainOutputReadDoesNotCallTheService() {
        let output = EditVideoIsolatedOutput(read: { _ in XCTFail("Must not wait on main") }, close: {}, spec: spec, outputSize: nil)
        XCTAssertNil(output.copyNextSampleBuffer())
    }

    func testOutputGeometryKeepsCropOrientationAndEncodingAlignment() {
        var value = spec
        value.orientation = EditVideoOrientation(degrees: 90, mirrored: true)
        value.crop = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
        value.quality = .high
        let size = EditVideoRenderer.outputSize(display: CGSize(width: 1920, height: 1080), spec: value)
        XCTAssertEqual(size.width.truncatingRemainder(dividingBy: 16), 0)
        XCTAssertEqual(size.height.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertLessThanOrEqual(max(size.width, size.height), 1280)
    }
}
