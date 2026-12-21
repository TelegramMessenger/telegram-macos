import XCTest
import AppKit
import LoomAppKit; import Colors
import InAppSettings
@testable import GroupCallScreenUI
final class PushToTalkReleaseTests: XCTestCase {
    private let spaceKeyCode: UInt16 = 49
    private var window: Window!
    private var handler: KeyboardGlobalHandler!
    private var events: [String] = []

    override func setUp() {
        super.setUp()
        window = Window(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        handler = KeyboardGlobalHandler(mode: .local(WindowAttachment(window: window)))
        events = []
        let space = PushToTalkValue(keyCodes: [spaceKeyCode], otherMouse: [], modifierFlags: [], string: "⎵")
        handler.setKeyDownHandler(space, success: { [weak self] _ in self?.events.append("down") })
        handler.setKeyUpHandler(space, success: { [weak self] _ in self?.events.append("up") })
    }

    override func tearDown() {
        handler = nil
        window = nil
        super.tearDown()
    }

    private func space(_ type: NSEvent.EventType, windowNumber: Int) -> NSEvent {
        return NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: spaceKeyCode)!
    }

    private var otherWindowNumber: Int {
        return window.windowNumber + 1000
    }

    func testPressAndReleaseInsideTheCallWindow() {
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        handler.process(space(.keyUp, windowNumber: window.windowNumber))
        XCTAssertEqual(events, ["down", "up"])
    }

    func testPressInAnotherWindowIsIgnored() {
        handler.process(space(.keyDown, windowNumber: otherWindowNumber))
        handler.process(space(.keyUp, windowNumber: otherWindowNumber))
        XCTAssertEqual(events, [])
    }

    func testReleaseInAnotherWindowClosesTheMic() {
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        handler.process(space(.keyUp, windowNumber: otherWindowNumber))
        XCTAssertEqual(events, ["down", "up"])
        XCTAssertEqual(handler.activeCount, 0)
    }

    func testCallWindowLosingFocusWhileHeldClosesTheMic() {
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(events, ["down", "up"])
        XCTAssertEqual(handler.activeCount, 0)
    }

    func testAppDeactivationWhileHeldClosesTheMic() {
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertEqual(events, ["down", "up"])
    }

    func testLosingFocusWithoutAHeldKeyDoesNothing() {
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(events, [])
    }

    func testNextPressAfterAForcedReleaseWorks() {
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        handler.process(space(.keyDown, windowNumber: window.windowNumber))
        handler.process(space(.keyUp, windowNumber: window.windowNumber))
        XCTAssertEqual(events, ["down", "up", "down", "up"])
    }
}
