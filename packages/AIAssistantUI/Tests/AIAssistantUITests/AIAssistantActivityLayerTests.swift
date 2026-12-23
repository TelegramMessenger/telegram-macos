import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import AIAssistantUI

final class AIAssistantActivityLayerTests: XCTestCase {
    private func image() throws -> LoomPixelImage {
        let pixels = Array(repeating: [0, 0, 255, 255] as [UInt8], count: 64).flatMap { $0 }
        return try XCTUnwrap(LoomBitmap.image(pixels, width: 8, height: 8, bytesPerRow: 32, space: LoomRasterSpace.sRGB))
    }

    func testPlaysAsMediaInTheOverlayWindow() throws {
        for host in [AIAssistantActivityLayer(), AIAssistantActivityLayer(image: try image())] {
            XCTAssertTrue(host.playsMedia)
            XCTAssertTrue(host.playsInBackgroundWindow)
            XCTAssertEqual(host.nativeContent.appKitLayer?.sublayers?.count, 1)
            host.setPlayable(true)
            host.setPlayable(false)
        }
    }

    func testFinishWithoutMarkCompletesAtOnce() {
        var finished = false
        AIAssistantActivityLayer().finish(mark: nil, markSize: .zero) { finished = true }
        XCTAssertTrue(finished)
    }

    func testMosaicSettlesBeforeCompleting() throws {
        let done = expectation(description: "settled")
        let start = ProcessInfo.processInfo.systemUptime
        let host = AIAssistantActivityLayer(image: try image())
        host.finish(mark: nil, markSize: .zero) {
            XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 0.6)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }
}
