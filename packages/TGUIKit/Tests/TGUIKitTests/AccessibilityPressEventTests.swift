import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class AccessibilityPressEventTests: XCTestCase {
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(0, 0, 300, 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() {
        window.close()
        window = nil
        super.tearDown()
    }

    func testPressGivesHandlersAnEventAtTheControlCenter() {
        let control = Control(frame: NSMakeRect(40, 20, 100, 30))
        control.setAccessibilityLabel("More")
        window.contentView?.addSubview(control)
        var received: [NSPoint] = []
        control.set(handler: { control in
            if let event = control.interactionEvent {
                received.append(control.convert(event.locationInWindow, from: nil))
            }
        }, for: .Down)
        XCTAssertTrue(control.accessibilityPerformPress())
        XCTAssertEqual(received.count, 1, "a menu button that needs the click event must still open when VoiceOver presses it")
        XCTAssertEqual(received.first?.x ?? -1, 50, accuracy: 0.5)
        XCTAssertEqual(received.first?.y ?? -1, 15, accuracy: 0.5)
    }

    func testEventIsOnlyLentDuringThePress() {
        let control = Control(frame: NSMakeRect(0, 0, 50, 50))
        window.contentView?.addSubview(control)
        control.set(handler: { _ in }, for: .Click)
        XCTAssertTrue(control.accessibilityPerformPress())
        XCTAssertTrue(control.interactionEvent === NSApp.currentEvent)
    }
}
