import AVFoundation
import XCTest
@testable import PlatformMac

final class MacStoryCameraRecorderTests: XCTestCase {
    static func makeVideoSampleBuffer() throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &pixelBuffer), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    func testAudioIsRecordedWhenTheSystemRecommendsNoSettings() throws {
        let settings = MacStoryCameraRecorder.writerAudioSettings(recommended: nil)
        XCTAssertEqual(settings[AVFormatIDKey] as? AudioFormatID, kAudioFormatMPEG4AAC)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        XCTAssertTrue(writer.canApply(outputSettings: settings, forMediaType: .audio))
    }

    func testNonCaptureSessionIsIgnored() {
        let recorder = MacStoryCameraRecorder(queue: .main)
        recorder.install(in: NSObject(), allowsAudio: true)
        XCTAssertFalse(recorder.hasVideoConnection)
    }

    func testStopAfterMinimumDurationFinishesValidMovie() throws {
        let recorder = MacStoryCameraRecorder(queue: .main)
        var started = false
        var finishedURL: URL?
        var finishedDuration = 0.0
        let finished = expectation(description: "stop")
        recorder.onStarted = { started = true }
        recorder.onFinished = { value, duration in finishedURL = value; finishedDuration = duration; finished.fulfill() }
        recorder.begin(audioSettings: nil, maximumDuration: 2)
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.0, preferredTimescale: 600))
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.25, preferredTimescale: 600))
        recorder.stop()
        XCTAssertNil(recorder.activeOutputURL)
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(started)
        let output = try XCTUnwrap(finishedURL)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        XCTAssertGreaterThan(asset.tracks(withMediaType: .video).count, 0)
        XCTAssertGreaterThan(asset.duration.seconds, 0)
        let trackDuration = try XCTUnwrap(asset.tracks(withMediaType: .video).first?.timeRange.duration.seconds)
        XCTAssertEqual(finishedDuration, trackDuration, accuracy: 0.05)
    }

    func testDurationLimitFinalizesRecordingAutomatically() throws {
        let recorder = MacStoryCameraRecorder(queue: .main)
        var startedCount = 0
        var finishedURL: URL?
        var finishedDuration = 0.0
        let finished = expectation(description: "limit")
        recorder.onStarted = { startedCount += 1 }
        recorder.onFinished = { value, duration in finishedURL = value; finishedDuration = duration; finished.fulfill() }
        recorder.begin(audioSettings: nil, maximumDuration: 0.25)
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.0, preferredTimescale: 600))
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.1, preferredTimescale: 600))
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.3, preferredTimescale: 600))
        XCTAssertNil(recorder.activeOutputURL)
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(startedCount, 1)
        let output = try XCTUnwrap(finishedURL)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        XCTAssertGreaterThan(asset.tracks(withMediaType: .video).count, 0)
        XCTAssertGreaterThan(asset.duration.seconds, 0)
        let trackDuration = try XCTUnwrap(asset.tracks(withMediaType: .video).first?.timeRange.duration.seconds)
        XCTAssertEqual(finishedDuration, trackDuration, accuracy: 0.05)
    }

    func testSingleVideoFrameDurationMatchesMovie() throws {
        let recorder = MacStoryCameraRecorder(queue: .main)
        var finishedURL: URL?
        var finishedDuration = 0.0
        let finished = expectation(description: "single-frame")
        recorder.onFinished = { value, duration in finishedURL = value; finishedDuration = duration; finished.fulfill() }
        recorder.begin(audioSettings: nil, maximumDuration: 1)
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1, preferredTimescale: 600))
        recorder.stop()
        wait(for: [finished], timeout: 5)
        let output = try XCTUnwrap(finishedURL)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        let trackDuration = try XCTUnwrap(asset.tracks(withMediaType: .video).first?.timeRange.duration.seconds)
        XCTAssertGreaterThan(finishedDuration, 0)
        XCTAssertEqual(finishedDuration, trackDuration, accuracy: 0.05)
    }

    func testCancelRemovesUnfinishedFileWithoutCallingOnFinished() throws {
        let recorder = MacStoryCameraRecorder(queue: .main)
        var finishedCount = 0
        recorder.onFinished = { _, _ in finishedCount += 1 }
        recorder.begin(audioSettings: nil, maximumDuration: 1)
        let url = try XCTUnwrap(recorder.activeOutputURL)
        defer { try? FileManager.default.removeItem(at: url) }
        recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: 1.0, preferredTimescale: 600))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        recorder.cancel()
        XCTAssertNil(recorder.activeOutputURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        recorder.cancel()
        XCTAssertEqual(finishedCount, 0)
    }

    func testUnstartedFinishCallsOnFinishedNilAndLeavesNoFile() throws {
        let recorder = MacStoryCameraRecorder(queue: .main)
        var finishedCount = 0
        var finishedURL: URL? = URL(fileURLWithPath: "/nonexistent")
        recorder.onFinished = { value, _ in finishedCount += 1; finishedURL = value }
        recorder.begin(audioSettings: nil, maximumDuration: 1)
        let url = try XCTUnwrap(recorder.activeOutputURL)
        defer { try? FileManager.default.removeItem(at: url) }
        recorder.finish()
        XCTAssertEqual(finishedCount, 1)
        XCTAssertNil(finishedURL)
        XCTAssertNil(recorder.activeOutputURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
