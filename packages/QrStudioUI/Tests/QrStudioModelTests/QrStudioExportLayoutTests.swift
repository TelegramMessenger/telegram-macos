import Foundation
import QrStudioModel
import XCTest

final class QrStudioExportLayoutTests: XCTestCase {
    func testStoryCanvas() {
        XCTAssertEqual(QrStudioExportCanvas.story.pixelSize, CGSize(width: 1080.0, height: 1920.0))
    }

    func testFrameStepKeepsThirtyFramesPerSecond() {
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 60.0), 2)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 30.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 24.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 120.0), 4)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 0.0), 1)
    }
}
