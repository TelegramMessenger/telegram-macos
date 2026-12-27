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

    private func checkMovie(limit: Double, frames: [Double], stops: Bool) throws {
        let recorder = MacStoryCameraRecorder(queue: .main), finished = expectation(description: "finished")
        var startedCount = 0
        var movie: (url: URL?, duration: Double)?
        recorder.onStarted = { startedCount += 1 }
        recorder.onFinished = { value, duration in movie = (value, duration); finished.fulfill() }
        recorder.begin(audioSettings: nil, maximumDuration: limit)
        for frame in frames { recorder.appendVideo(try Self.makeVideoSampleBuffer(), at: CMTime(seconds: frame, preferredTimescale: 600)) }
        if stops { recorder.stop() }
        if frames.count > 1 { XCTAssertNil(recorder.activeOutputURL) }
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(startedCount, 1)
        let output = try XCTUnwrap(movie), url = try XCTUnwrap(output.url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let trackDuration = try XCTUnwrap(asset.tracks(withMediaType: .video).first?.timeRange.duration.seconds)
        XCTAssertGreaterThan(asset.duration.seconds, 0)
        XCTAssertGreaterThan(output.duration, 0)
        XCTAssertEqual(output.duration, trackDuration, accuracy: 0.05)
    }

    func testStopAfterMinimumDurationFinishesValidMovie() throws {
        try checkMovie(limit: 2, frames: [1, 1.25], stops: true)
    }

    func testDurationLimitFinalizesRecordingAutomatically() throws {
        try checkMovie(limit: 0.25, frames: [1, 1.1, 1.3], stops: false)
    }

    func testSingleVideoFrameDurationMatchesMovie() throws {
        try checkMovie(limit: 1, frames: [1], stops: true)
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
