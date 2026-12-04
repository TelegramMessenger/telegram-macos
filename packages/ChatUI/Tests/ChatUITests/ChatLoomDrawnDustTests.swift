import AppKit
import XCTest
@testable import ChatUI

final class ChatLoomDrawnDustTests: XCTestCase {
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    private func scene() throws -> (window: NSWindow, root: NSView, layer: CALayer) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 120, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = try XCTUnwrap(window.contentView)
        let root = FlippedView(frame: CGRect(x: 10, y: 15, width: 80, height: 70))
        root.wantsLayer = true
        content.addSubview(root)
        return (window, root, try XCTUnwrap(root.layer))
    }

    private func layer(in parent: CALayer, frame: CGRect, color: NSColor) -> CALayer {
        let layer = CALayer()
        layer.frame = frame
        layer.backgroundColor = color.cgColor
        parent.addSublayer(layer)
        return layer
    }

    private func alpha(_ image: NSBitmapImageRep, x: Int, y: Int) throws -> CGFloat {
        try XCTUnwrap(image.colorAt(x: x, y: y)).alphaComponent
    }

    func testDustCapturesOnlyVisibleBubbleLayersAtTheirWindowPosition() throws {
        let (window, root, backing) = try scene()
        defer { window.close() }
        let wallpaper = layer(in: backing, frame: root.bounds, color: .orange)
        let top = layer(in: backing, frame: CGRect(x: 24, y: 42, width: 20, height: 10), color: .blue)
        let bottom = layer(in: backing, frame: CGRect(x: 33, y: 55, width: 15, height: 8), color: .red)
        let bubble = CGRect(x: 20, y: 40, width: 36, height: 34)
        let visible = bubble.intersection(root.bounds).intersection(root.visibleRect)

        let snapshot = try XCTUnwrap(ChatLoomDrawnDustSnapshot(frame: bubble, in: root, layers: [top, bottom]))
        XCTAssertEqual(snapshot.windowFrame, CGRect(x: 30, y: 15, width: 36, height: 30))
        XCTAssertEqual(snapshot.image.size, visible.size)
        let cgImage = try XCTUnwrap(snapshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let scale = CGFloat(cgImage.width) / visible.width
        XCTAssertEqual(try alpha(bitmap, x: Int(6 * scale), y: Int(5 * scale)), 1)
        XCTAssertEqual(try alpha(bitmap, x: Int(16 * scale), y: Int(18 * scale)), 1)
        XCTAssertEqual(try alpha(bitmap, x: Int(2 * scale), y: Int(4 * scale)), 0)
        XCTAssertEqual(try alpha(bitmap, x: Int(6 * scale), y: Int(19 * scale)), 0)
        XCTAssertFalse(wallpaper.isHidden)
    }

    func testLayerlessBubbleUsesPaintOrderAndIgnoresHiddenAncestors() throws {
        let (window, root, backing) = try scene()
        defer { window.close() }
        let bounds = CGRect(x: 15, y: 12, width: 40, height: 30)
        let top = layer(in: backing, frame: bounds.insetBy(dx: 5, dy: 5), color: .green)
        top.zPosition = 1
        let bottom = layer(in: backing, frame: bounds, color: .blue)
        let hidden = layer(in: backing, frame: root.bounds, color: .clear)
        hidden.isHidden = true
        let hiddenChild = layer(in: hidden, frame: bounds, color: .red)

        let snapshot = try XCTUnwrap(ChatLoomDrawnDustSnapshot(frame: bounds, in: root, layers: [top, bottom, hiddenChild]))
        let cgImage = try XCTUnwrap(snapshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let scale = CGFloat(cgImage.width) / bounds.width
        let center = try XCTUnwrap(bitmap.colorAt(x: Int(10 * scale), y: Int(10 * scale))?.usingColorSpace(.deviceRGB))
        let edge = try XCTUnwrap(bitmap.colorAt(x: Int(2 * scale), y: Int(2 * scale))?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(center.greenComponent, 0.9)
        XCTAssertGreaterThan(edge.blueComponent, 0.9)
    }

    func testOnlyAStartedDustEffectHidesTheRemovedRow() throws {
        let (window, root, backing) = try scene()
        defer { window.close() }
        let bounds = CGRect(x: 0, y: 10, width: 36, height: 18)
        let foreground = layer(in: backing, frame: bounds, color: .blue)
        let sibling = layer(in: backing, frame: bounds.offsetBy(dx: 0, dy: 20), color: .red)
        let snapshot = try XCTUnwrap(ChatLoomDrawnDustSnapshot(frame: bounds, in: root, layers: [foreground]))

        XCTAssertFalse(snapshot.start { _, _ in false })
        XCTAssertFalse(foreground.isHidden)
        XCTAssertTrue(snapshot.start { windowFrame, image in
            XCTAssertEqual(windowFrame, root.convert(bounds, to: nil))
            XCTAssertEqual(image.size, bounds.size)
            XCTAssertFalse(foreground.isHidden)
            return true
        })
        XCTAssertTrue(foreground.isHidden)
        XCTAssertFalse(sibling.isHidden)
    }

    func testARealizedRowOutsideTheViewportDoesNotStartDust() throws {
        let (window, root, backing) = try scene()
        defer { window.close() }
        let bounds = CGRect(x: 10, y: root.bounds.maxY + 1, width: 20, height: 12)
        let foreground = layer(in: backing, frame: bounds, color: .blue)

        XCTAssertNil(ChatLoomDrawnDustSnapshot(frame: bounds, in: root, layers: [foreground]))
        XCTAssertFalse(foreground.isHidden)
    }
}
