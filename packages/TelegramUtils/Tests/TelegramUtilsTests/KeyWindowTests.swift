import Cocoa
import LoomAppKit
import XCTest
@testable import TelegramUtils

final class KeyWindowTests: XCTestCase {
    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private var first: Window!
    private var second: Window!
    private var panel: NSPanel!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let rect = NSRect(x: 0, y: 0, width: 200, height: 100)
        first = Window(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        second = Window(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        panel = NSPanel(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: true)
        first.isReleasedWhenClosed = false
        second.isReleasedWhenClosed = false
        panel.isReleasedWhenClosed = false
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    func testALocalKeyWindowIsUsedInsteadOfTheFallback() {
        windows.update(first) { $0.isKey = true }
        XCTAssertTrue(keyWindow(or: second) === first)
    }

    func testWithoutAKeyWindowTheFallbackIsUsed() {
        XCTAssertTrue(keyWindow(or: second) === second)
        windows.update(first) { $0.isVisible = true; $0.isOrderedIn = true }
        XCTAssertTrue(keyWindow(or: second) === second)
    }

    func testAKeyPanelThatIsNotOneOfOurWindowsIsIgnored() {
        windows.update(panel) { $0.isKey = true }
        XCTAssertTrue(keyWindow(or: second) === second)
    }

    func testTheKeyWindowFollowsFocusAndStopsWhenItCloses() {
        windows.update(first) { $0.isKey = true }
        windows.update(first) { $0.isKey = false }
        windows.update(second) { $0.isKey = true }
        XCTAssertTrue(keyWindow(or: first) === second)

        windows.close(second)
        XCTAssertTrue(keyWindow(or: first) === first)
    }

    func testAReleasedKeyWindowIsNotRetained() {
        weak var released: Window?
        autoreleasepool {
            let window = Window(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            released = window
            windows.update(window) { $0.isKey = true }
            XCTAssertTrue(keyWindow(or: second) === window)
        }
        XCTAssertNil(released)
        XCTAssertTrue(keyWindow(or: second) === second)
    }
}
