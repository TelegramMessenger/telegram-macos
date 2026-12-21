import XCTest
import CoreGraphics
@testable import AIAssistantUI

final class AIAssistantActivityLayerTests: XCTestCase {
    private func image() -> CGImage {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context.makeImage()!
    }

    func testPlaysAsMediaInTheOverlayWindow() {
        for host in [AIAssistantActivityLayer(), AIAssistantActivityLayer(image: image())] {
            XCTAssertTrue(host.playsMedia)
            XCTAssertTrue(host.playsInBackgroundWindow)
            XCTAssertEqual(host.layer.sublayers?.count, 1)
            host.setPlayable(true)
            host.setPlayable(false)
        }
    }

    func testFinishWithoutMarkCompletesAtOnce() {
        var finished = false
        AIAssistantActivityLayer().finish(mark: nil, markSize: .zero) { finished = true }
        XCTAssertTrue(finished)
    }

    func testMosaicSettlesBeforeCompleting() {
        let done = expectation(description: "settled")
        let start = CACurrentMediaTime()
        let host = AIAssistantActivityLayer(image: image())
        host.finish(mark: nil, markSize: .zero) {
            XCTAssertGreaterThanOrEqual(CACurrentMediaTime() - start, 0.6)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }
}
