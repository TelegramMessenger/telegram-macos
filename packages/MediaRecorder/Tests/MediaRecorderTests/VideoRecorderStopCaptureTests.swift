import AVFoundation
import XCTest
@testable import MediaRecorder

private final class TrackedPreviewLayer: AVCaptureVideoPreviewLayer {
    var onDeinit: ((Bool) -> Void)?

    deinit {
        onDeinit?(Thread.isMainThread)
    }
}

final class VideoRecorderStopCaptureTests: XCTestCase {
    func testPreviewLayerStaysAliveWhileStopIsQueuedAndIsReleasedOnMain() {
        let queueBlocked = DispatchSemaphore(value: 0)
        let releaseQueue = DispatchSemaphore(value: 0)
        VideoRecorderPipeline.queue.async {
            queueBlocked.signal()
            releaseQueue.wait()
        }
        XCTAssertEqual(queueBlocked.wait(timeout: .now() + 5), .success)

        let session = AVCaptureSession()
        var deinitOnMain: Bool?
        weak var weakLayer: AVCaptureVideoPreviewLayer?
        autoreleasepool {
            let layer = TrackedPreviewLayer()
            layer.onDeinit = { deinitOnMain = $0 }
            layer.session = session
            weakLayer = layer
            VideoRecorderPipeline.stopRunning(session, keepingAlive: layer)
        }

        XCTAssertNotNil(weakLayer)
        releaseQueue.signal()

        let drained = expectation(description: "stop drained")
        VideoRecorderPipeline.queue.async {
            DispatchQueue.main.async {
                drained.fulfill()
            }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(weakLayer)
        XCTAssertEqual(deinitOnMain, true)
    }
}
