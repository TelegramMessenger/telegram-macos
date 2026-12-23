import AppKit
import XCTest
@testable import LoomAppKit

final class LayerMountFillingTests: XCTestCase {
    func testMountingScalesTheLayerToFillTheSlot() {
        let slot = CALayer()
        slot.frame = CGRect(x: 30, y: 40, width: 100, height: 80)
        let sticker = CALayer()
        sticker.frame = CGRect(x: 7, y: 9, width: 50, height: 50)

        let container = sticker.mountFilling(slot)

        XCTAssertTrue(container.superlayer === slot)
        XCTAssertTrue(sticker.superlayer === container)
        XCTAssertEqual(container.frame, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertEqual(sticker.position, CGPoint(x: 50, y: 40))
        XCTAssertTrue(CATransform3DEqualToTransform(sticker.transform, CATransform3DMakeScale(2, 1.6, 1)))
        XCTAssertEqual(sticker.convert(sticker.bounds, to: slot), slot.bounds)
    }

    func testMountingHonoursTheAnchorPoint() {
        let slot = CALayer()
        slot.bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        let sticker = CALayer()
        sticker.bounds = CGRect(x: 0, y: 0, width: 20, height: 30)
        sticker.anchorPoint = CGPoint(x: 0, y: 1)

        _ = sticker.mountFilling(slot)

        XCTAssertEqual(sticker.position, CGPoint(x: 0, y: 60))
        XCTAssertEqual(sticker.convert(sticker.bounds, to: slot), slot.bounds)
    }

    func testAViewOutsideAWindowHasNoScreenFrame() {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.wantsLayer = true
        let layer = CALayer()
        layer.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
        view.layer?.addSublayer(layer)

        XCTAssertNil(layer.frameOnScreen(in: view, root: view.layer))
    }

    func testTheScreenFrameAddsTheWindowOrigin() throws {
        let window = NSWindow(contentRect: CGRect(x: 100, y: 150, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        view.wantsLayer = true
        let layer = CALayer()
        layer.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
        try XCTUnwrap(view.layer).addSublayer(layer)

        XCTAssertEqual(layer.frameOnScreen(in: view, root: view.layer), CGRect(x: 110, y: 170, width: 30, height: 40))
    }
}
