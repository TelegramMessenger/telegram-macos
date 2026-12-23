import AVFoundation
import XCTest
@testable import PlatformMac

final class MacStoryCameraTests: XCTestCase {
    func testPreviewLayerIsCoreAnimationLayer() {
        let camera = MacStoryCamera()
        XCTAssertTrue(camera.previewLayer is CALayer)
        XCTAssertTrue(camera.captureSession is AVCaptureSession)
        XCTAssertFalse(camera.isRunning)
    }

    func testCameraStartsWithoutAConfiguredVideoInput() {
        let camera = MacStoryCamera()
        XCTAssertFalse(camera.startRunning())
        XCTAssertFalse(camera.hasVideoInput)
    }
}
