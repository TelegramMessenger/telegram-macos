import AppKit
import XCTest
import LoomCore
import TGUIKit
@testable import ChatUI

final class ChatInputRootGlassLoomHostTests: XCTestCase {
    private typealias Host = ChatInputRootGlassLoomHost

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    func testTransitionsMapToTheLegacyGhostCurves() {
        XCTAssertFalse(Host.Motion(ContainedViewLayoutTransition.immediate).isAnimated)
        let easeOut = Host.Motion(.animated(duration: 0.2, curve: .easeOut))
        XCTAssertEqual(easeOut, Host.Motion(duration: 0.2, curve: "easeOut"))
        XCTAssertEqual(Host.Motion(.animated(duration: 0.3, curve: .easeInOut)).curve, "easeInOut")
        XCTAssertEqual(Host.Motion(.animated(duration: 0.3, curve: .legacy)).curve, "easeInOut")
        XCTAssertEqual(Host.Motion(.animated(duration: 0.3, curve: .linear)).curve, "linear")
        XCTAssertEqual(Host.Motion(.animated(duration: 0.4, curve: .spring)).curve, "cubic-bezier(0.5, 1.133333, 1, 1)")
        XCTAssertEqual(Host.Motion.fieldSpring, Host.Motion(duration: 0.5, curve: "cubic-bezier(0.35, 1.35, 0.5, 1)"))
    }

    func testCanvasOnlyGrowsInSteps() {
        XCTAssertEqual(Host.canvasHeight(for: 0, current: 0), 512)
        XCTAssertEqual(Host.canvasHeight(for: 120, current: 0), 512)
        XCTAssertEqual(Host.canvasHeight(for: 600, current: 512), 768)
        XCTAssertEqual(Host.canvasHeight(for: 90, current: 768), 768)
    }

    func testRecordsFlipLegacyFramesIntoTheCanvas() {
        let value = Host.record(frame: NSRect(x: 12, y: 12, width: 40, height: 40), on: true, motion: Host.Motion(duration: 0.2, curve: "easeOut"), height: 512)
        XCTAssertEqual(field(value, "on"), .bool(true))
        XCTAssertEqual(field(value, "x")?.asDouble, 12)
        XCTAssertEqual(field(value, "y")?.asDouble, 460)
        XCTAssertEqual(field(value, "w")?.asDouble, 40)
        XCTAssertEqual(field(value, "h")?.asDouble, 40)
        XCTAssertEqual(field(value, "d")?.asDouble, 0.2)
        XCTAssertEqual(field(value, "c")?.asString, "easeOut")

        let parked = Host.record(frame: NSRect(x: 13, y: -108, width: 574, height: 108), on: true, motion: .immediate, height: 512)
        XCTAssertEqual(field(parked, "y")?.asDouble, 512)
        XCTAssertEqual(field(parked, "d")?.asDouble, 0)

        let missing = Host.record(frame: nil, on: true, motion: .immediate, height: 512)
        XCTAssertEqual(field(missing, "on"), .bool(false))
    }

    func testTintKeepsSRGBComponents() {
        let color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.4)
        guard case let .list(components) = Host.tintValue(color) else {
            return XCTFail("tint is a component list")
        }
        let values = components.compactMap(\.asDouble)
        XCTAssertEqual(values.count, 4)
        XCTAssertEqual(values[0], 0.2, accuracy: 0.0001)
        XCTAssertEqual(values[1], 0.4, accuracy: 0.0001)
        XCTAssertEqual(values[2], 0.6, accuracy: 0.0001)
        XCTAssertEqual(values[3], 0.4, accuracy: 0.0001)
    }

    func testPressRelayMirrorsGlassTouchEffect() {
        let control = ChatInputGlassPressImageButton()
        control.frame = NSRect(x: 0, y: 0, width: 40, height: 40)
        var presses: [(CATransform3D?, String)] = []
        control.glassPress.referenceSize = { _ in NSSize(width: 40, height: 40) }
        control.glassPress.onPress = { transform, motion in
            presses.append((transform, "\(motion)"))
        }
        let window = NSWindow(contentRect: control.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(control)
        defer { window.close() }
        func event(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: control.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        control.glassPress.mouseDown(control, event(.leftMouseDown, NSPoint(x: 20, y: 20)))
        control.glassPress.mouseDragged(control, event(.leftMouseDragged, NSPoint(x: 20, y: 20)))
        control.glassPress.mouseDragged(control, event(.leftMouseDragged, NSPoint(x: 30, y: 24)))
        control.glassPress.mouseUp()
        control.glassPress.mouseUp()
        XCTAssertEqual(presses.map(\.1), ["liftOn", "immediate", "liftOff"])
        XCTAssertEqual(presses[0].0?.m11 ?? 0, 1.1, accuracy: 0.000001)
        XCTAssertNotEqual(presses[1].0?.m41 ?? 0, 0)
        XCTAssertNil(presses[2].0)
    }
}
