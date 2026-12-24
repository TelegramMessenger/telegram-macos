import Foundation
import PlatformServices
import XCTest
@testable import MediaRecorder

private final class MockVideoMessageCapture: PlatformVideoMessageCapture {
    let nativeSession: AnyObject = NSObject()
    private(set) var startCount = 0
    private(set) var stopSamplesCount = 0
    private(set) var stoppedPreviews: [AnyObject?] = []

    func start() {
        startCount += 1
    }

    func stopSamples() {
        stopSamplesCount += 1
    }

    func stopCapture(keepingAlive preview: AnyObject?) {
        stoppedPreviews.append(preview)
    }
}

final class VideoRecorderStopCaptureTests: XCTestCase {
    func testStopCaptureForwardsPreviewToCapture() {
        MediaRecorderHooks.install(MediaRecorderHooks(setPendingRecording: { _, _, _, _ in }, clearRecordingState: { _ in }))
        let capture = MockVideoMessageCapture()
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4").path
        let preview = NSObject()
        let pipeline = VideoRecorderPipeline(path: path, config: .defaultValue, liveUploading: nil, movies: nil, capture: capture)
        XCTAssertTrue(pipeline.session === capture.nativeSession)

        pipeline.stopCapture(keepingAlive: preview)
        XCTAssertEqual(capture.stoppedPreviews.count, 1)
        XCTAssertTrue(capture.stoppedPreviews.first as AnyObject? === preview)
    }
}
