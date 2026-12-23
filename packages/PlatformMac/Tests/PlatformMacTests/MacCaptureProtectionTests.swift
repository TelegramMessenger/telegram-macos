import AppKit
import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

@available(macOS 10.15, *)
final class MacCaptureProtectionTests: XCTestCase {
    private func host() throws -> (view: NSView, layer: CALayer) {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        view.layer = CALayer()
        view.wantsLayer = true
        return (view, try XCTUnwrap(view.layer))
    }

    func testProtectionMasksTheViewAndFollowsItsSize() throws {
        let (view, layer) = try host()
        let host: PlatformHost = view
        host.protectFromCapture(true)
        let mask = try XCTUnwrap(layer.mask as? AVSampleBufferDisplayLayer)
        XCTAssertTrue(mask.preventsCapture)
        XCTAssertEqual(mask.frame, view.bounds)
        view.setFrameSize(NSSize(width: 80, height: 30))
        host.protectFromCapture(true)
        XCTAssertTrue(layer.mask === mask)
        XCTAssertEqual(mask.frame, view.bounds)
        host.protectFromCapture(false)
        XCTAssertNil(layer.mask)
    }

    func testProtectionLeavesAnotherMaskAlone() throws {
        let (view, layer) = try host()
        let mask = CALayer()
        layer.mask = mask
        view.protectFromCapture(true)
        XCTAssertTrue(layer.mask === mask)
        view.protectFromCapture(false)
        XCTAssertTrue(layer.mask === mask)
    }

    func testAViewWithoutALayerStaysUnprotected() {
        let view = NSView()
        view.protectFromCapture(true)
        XCTAssertNil(view.layer)
    }
}
