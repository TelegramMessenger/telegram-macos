import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsWindowInfoTests: XCTestCase {
    private final class Windows: WindowsWindowSource {
        var details: [UInt: WindowsWindowDetails] = [:]
        var asked: [UInt] = []

        func window(_ handle: UInt) -> WindowsWindowDetails? {
            asked.append(handle)
            return details[handle]
        }
    }

    private let windows = Windows()

    private func screens(_ displays: TestWindowsDisplays? = nil) -> PlatformScreens {
        WindowsScreens(source: displays ?? TestWindowsDisplays([
            monitor("main", 0, 0, 1920, 1080, dpi: 96, primary: true),
            monitor("side", 1920, 0, 3840, 2160, dpi: 192),
        ]), windows: windows)
    }

    private func show(_ title: String? = "Inbox", bounds: WindowsRect = WindowsRect(left: 100, top: 50, right: 900, bottom: 650), topmost: Bool = false,
                     _ change: (inout WindowsWindowRecord) -> Void = { _ in }) {
        var record = WindowsWindowRecord(handle: 40, processIdentifier: 7, displayName: "Mail")
        change(&record)
        windows.details[40] = WindowsWindowDetails(window: record, title: title, visibleBounds: bounds, isTopmost: topmost)
    }

    func testDescribesAnotherAppsWindow() {
        show()
        XCTAssertEqual(screens().windowInfo(number: 40), PlatformWindowInfo(
            processIdentifier: 7, layer: 0, ownerName: "Mail", title: "Inbox", frame: CGRect(x: 100, y: 430, width: 800, height: 600)
        ))
    }

    func testFrameUsesTheScaleOfTheScreenThatShowsTheWindow() {
        show(bounds: WindowsRect(left: 2120, top: 200, right: 3720, bottom: 1400))
        XCTAssertEqual(screens().windowInfo(number: 40)?.frame, CGRect(x: 2020, y: 380, width: 800, height: 600))
    }

    func testFrameFollowsADisplayChange() {
        let displays = TestWindowsDisplays([monitor("main", 0, 0, 1920, 1080, dpi: 96, primary: true)])
        let current = screens(displays)
        show()
        XCTAssertEqual(current.windowInfo(number: 40)?.frame.size, CGSize(width: 800, height: 600))
        displays.emitChange([monitor("main", 0, 0, 1920, 1080, dpi: 192, primary: true)])
        XCTAssertEqual(current.windowInfo(number: 40)?.frame, CGRect(x: 50, y: 215, width: 400, height: 300))
    }

    func testFloatingWindowsAreNotOnTheNormalLayer() {
        show(topmost: true)
        XCTAssertEqual(screens().windowInfo(number: 40)?.layer, 3)
        show { $0.isToolWindow = true }
        XCTAssertEqual(screens().windowInfo(number: 40)?.layer, 3)
    }

    func testEmptyNamesAreMissingNames() {
        show("") { $0.displayName = "" }
        let info = screens().windowInfo(number: 40)
        XCTAssertNotNil(info)
        XCTAssertNil(info?.title)
        XCTAssertNil(info?.ownerName)
    }

    func testWindowsThatAreNotOnScreenHaveNoInfo() {
        let changes: [(inout WindowsWindowRecord) -> Void] = [
            { $0.isVisible = false }, { $0.isCloaked = true }, { $0.isMinimized = true }, { $0.isTopLevel = false }, { $0.processIdentifier = 0 },
        ]
        for (index, change) in changes.enumerated() {
            show("Inbox", change)
            XCTAssertNil(screens().windowInfo(number: 40), "\(index)")
        }
        show(bounds: WindowsRect(left: -32000, top: -32000, right: -31840, bottom: -31972))
        XCTAssertNil(screens().windowInfo(number: 40))
        show(bounds: WindowsRect(left: 100, top: 100, right: 100, bottom: 300))
        XCTAssertNil(screens().windowInfo(number: 40))
    }

    func testUnknownNumbersAreRejected() {
        show { $0.handle = 41 }
        XCTAssertNil(screens().windowInfo(number: 40))
        XCTAssertNil(screens().windowInfo(number: 99))
        windows.asked = []
        XCTAssertNil(screens().windowInfo(number: 0))
        XCTAssertNil(screens().windowInfo(number: -40))
        XCTAssertEqual(windows.asked, [])
    }

    func testScreensWithoutAWindowSourceHaveNoInfo() {
        XCTAssertNil(WindowsScreens(source: TestWindowsDisplays([])).windowInfo(number: 40))
    }
}
