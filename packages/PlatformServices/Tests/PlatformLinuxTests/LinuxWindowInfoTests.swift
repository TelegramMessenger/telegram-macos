import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxWindowInfoTests: XCTestCase {
    private final class Displays: LinuxDisplaySource {
        var monitors: [LinuxMonitor]
        var changed: (() -> Void)?

        init(_ monitors: [LinuxMonitor]) { self.monitors = monitors }
        func currentMonitors() -> [LinuxMonitor] { monitors }

        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation {}
        }
    }

    private final class Windows: LinuxWindowSource {
        var details: [UInt: LinuxWindowDetails] = [:]
        var asked: [UInt] = []

        func window(_ handle: UInt) -> LinuxWindowDetails? {
            asked.append(handle)
            return details[handle]
        }
    }

    private let windows = Windows()

    private func monitor(_ name: String, x: Double, width: Double, height: Double, scale: Double = 1, primary: Bool = false) -> LinuxMonitor {
        let geometry = LinuxRect(x: x, y: 0, width: width, height: height)
        return LinuxMonitor(name: name, geometry: geometry, workArea: geometry, scale: scale, refreshRate: 60, isPrimary: primary)
    }

    private func screens(_ displays: Displays? = nil) -> PlatformScreens {
        LinuxScreens(source: displays ?? Displays([
            monitor("DP-1", x: 0, width: 1920, height: 1080, scale: 1, primary: true),
            monitor("HDMI-1", x: 1920, width: 1920, height: 1080, scale: 2),
        ]), windows: windows)
    }

    private func show(_ title: String? = "Inbox", bounds: LinuxRect = LinuxRect(x: 100, y: 50, width: 800, height: 600),
                      above: Bool = false, _ change: (inout LinuxWindowRecord) -> Void = { _ in }) {
        var record = LinuxWindowRecord(handle: 40, processIdentifier: 7, applicationName: "Mail")
        change(&record)
        windows.details[40] = LinuxWindowDetails(window: record, title: title, frameBounds: bounds, isAbove: above)
    }

    func testDescribesAnotherAppsWindow() {
        show()
        XCTAssertEqual(screens().windowInfo(number: 40), PlatformWindowInfo(
            processIdentifier: 7, layer: 0, ownerName: "Mail", title: "Inbox", frame: CGRect(x: 100, y: 430, width: 800, height: 600)
        ))
    }

    func testPhysicalLayoutUsesScaleOfMostOverlappedScreen() {
        let layout = LinuxDisplayLayout([
            monitor("DP-1", x: 0, width: 1920, height: 1080, scale: 1, primary: true),
            monitor("HDMI-1", x: 1920, width: 3840, height: 2160, scale: 2),
        ])
        let onSide = LinuxRect(x: 2120, y: 200, width: 1600, height: 1200)
        XCTAssertEqual(layout.frame(of: onSide), CGRect(x: 2020, y: 380, width: 800, height: 600))
        XCTAssertEqual(layout.screen(for: onSide)?.backingScaleFactor, 2)
        let spanning = LinuxRect(x: 1800, y: 0, width: 1000, height: 1000)
        XCTAssertEqual(layout.screen(for: spanning)?.backingScaleFactor, 2)
        XCTAssertNil(layout.frame(of: LinuxRect(x: 9000, y: 0, width: 200, height: 200)))
    }

    func testFrameFollowsADisplayChange() {
        let displays = Displays([monitor("DP-1", x: 0, width: 1920, height: 1080, primary: true)])
        let current = screens(displays)
        show()
        XCTAssertEqual(current.windowInfo(number: 40)?.frame, CGRect(x: 100, y: 430, width: 800, height: 600))
        displays.monitors = [monitor("DP-1", x: 0, width: 1280, height: 720, primary: true)]
        displays.changed?()
        XCTAssertEqual(current.windowInfo(number: 40)?.frame, CGRect(x: 100, y: 70, width: 800, height: 600))
    }

    func testAboveAndUtilityWindowsUseFloatingLayer() {
        show(above: true)
        XCTAssertEqual(screens().windowInfo(number: 40)?.layer, 3)
        show { $0.isUtility = true }
        XCTAssertEqual(screens().windowInfo(number: 40)?.layer, 3)
    }

    func testEmptyNamesBecomeNil() {
        show("") { $0.applicationName = "" }
        let info = screens().windowInfo(number: 40)
        XCTAssertNotNil(info)
        XCTAssertNil(info?.title)
        XCTAssertNil(info?.ownerName)
    }

    func testOffscreenAndInvalidWindowsReturnNil() {
        let changes: [(inout LinuxWindowRecord) -> Void] = [
            { $0.isVisible = false },
            { $0.isHidden = true },
            { $0.isMinimized = true },
            { $0.isTopLevel = false },
            { $0.processIdentifier = 0 },
            { $0.processIdentifier = -5 },
        ]
        for (index, change) in changes.enumerated() {
            show { change(&$0) }
            XCTAssertNil(screens().windowInfo(number: 40), "\(index)")
        }
        show(bounds: LinuxRect(x: 100, y: 50, width: 0, height: 600))
        XCTAssertNil(screens().windowInfo(number: 40))
        show(bounds: LinuxRect(x: 9000, y: 0, width: 400, height: 300))
        XCTAssertNil(screens().windowInfo(number: 40))
        show()
        XCTAssertNil(screens().windowInfo(number: 0))
        XCTAssertNil(screens().windowInfo(number: -1))
        XCTAssertNil(screens().windowInfo(number: 99))
        let mismatched = LinuxWindowRecord(handle: 41, processIdentifier: 7, applicationName: "Other")
        windows.details[42] = LinuxWindowDetails(window: mismatched, title: "Mismatch", frameBounds: LinuxRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertNil(screens().windowInfo(number: 42))
    }
}
