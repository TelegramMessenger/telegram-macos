import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsScreensTests: XCTestCase {
    private final class DisplaySource: WindowsDisplaySource {
        var monitors: [WindowsMonitor]
        private var handlers: [() -> Void] = []
        var monitorsAtSubscription: [WindowsMonitor]?
        var afterSnapshot: (() -> Void)?
        var cancelledObservations = 0

        init(_ monitors: [WindowsMonitor]) {
            self.monitors = monitors
        }

        func currentMonitors() -> [WindowsMonitor] {
            let snapshot = monitors
            let change = afterSnapshot
            afterSnapshot = nil
            change?()
            return snapshot
        }

        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            if let monitorsAtSubscription { monitors = monitorsAtSubscription }
            handlers.append(handler)
            return PlatformBlockObservation { [weak self] in
                self?.cancelledObservations += 1
            }
        }

        func emitChange() {
            handlers.forEach { $0() }
        }
    }

    private func monitor(
        _ path: String,
        _ x: Int,
        _ y: Int,
        _ width: Int,
        _ height: Int,
        dpi: Int = 96,
        taskbar: Int = 0,
        primary: Bool = false
    ) -> WindowsMonitor {
        WindowsMonitor(
            devicePath: path,
            bounds: WindowsRect(left: x, top: y, right: x + width, bottom: y + height),
            workArea: WindowsRect(left: x, top: y, right: x + width, bottom: y + height - taskbar),
            dpi: dpi,
            refreshRate: 60,
            isPrimary: primary
        )
    }

    func testExposesPrimaryAndAllScreensAndDelegatesWindowGeometry() {
        let primary = monitor("main", 0, 0, 1920, 1080, dpi: 96, taskbar: 48, primary: true)
        let side = monitor("side", 1920, 0, 3840, 2160, dpi: 192)
        let source = DisplaySource([side, primary])
        let screens = WindowsScreens(source: source)

        XCTAssertEqual(screens.all.count, 2)
        XCTAssertEqual(screens.main, screens.all[0])
        XCTAssertEqual(screens.main?.frame, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(screens.main?.visibleFrame, CGRect(x: 0, y: 48, width: 1920, height: 1032))

        let mostlySide = WindowsRect(left: 1520, top: 100, right: 2520, bottom: 700)
        XCTAssertEqual(screens.screen(for: mostlySide), screens.all[1])
        XCTAssertEqual(screens.frame(of: mostlySide), CGRect(x: 1720, y: 730, width: 500, height: 300))
    }

    func testInitialLayoutIncludesChangesBeforeObservationStarts() {
        let primary = monitor("main", 0, 0, 1920, 1080, primary: true)
        let source = DisplaySource([])
        source.monitorsAtSubscription = [primary]
        let screens = WindowsScreens(source: source)
        XCTAssertEqual(screens.currentLayout(), WindowsDisplayLayout([primary]))
        XCTAssertEqual(screens.main?.frame.size, CGSize(width: 1920, height: 1080))
    }

    func testDisplayChangeDuringEnumerationKeepsTheLatestLayout() {
        let primary = monitor("main", 0, 0, 1920, 1080, primary: true)
        let side = monitor("side", 1920, 0, 1920, 1080)
        let source = DisplaySource([])
        let screens = WindowsScreens(source: source)
        var layouts: [WindowsDisplayLayout] = []
        let observation = screens.observeParameters { layouts.append(screens.currentLayout()) }
        defer { observation.cancel() }

        source.monitors = [primary]
        source.afterSnapshot = {
            source.monitors = [primary, side]
            source.emitChange()
        }
        source.emitChange()
        let latest = WindowsDisplayLayout([primary, side])
        XCTAssertEqual(screens.currentLayout(), latest)
        source.emitChange()
        XCTAssertEqual(layouts, [latest])
    }

    func testCancellationCanReleaseAnotherScreenObservation() {
        let screens = WindowsScreens(source: DisplaySource([]))
        let observation = screens.observeParameters { [other = screens.observeParameters({})] in
            other.cancel()
        }
        let cancelled = expectation(description: "nested screen observation cancelled")
        DispatchQueue.global().async {
            observation.cancel()
            cancelled.fulfill()
        }
        withExtendedLifetime(screens) {
            wait(for: [cancelled], timeout: 2)
        }
    }

    func testNotifiesOnlyWhenLayoutChangesAndRespectsCancellation() {
        let primary = monitor("main", 0, 0, 1920, 1080, primary: true)
        let side = monitor("side", 1920, 0, 1920, 1080)
        let source = DisplaySource([primary])
        let screens = WindowsScreens(source: source)

        var firstCalls = 0
        var secondCalls = 0
        let firstObs = screens.observeParameters { firstCalls += 1 }
        let secondObs = screens.observeParameters { secondCalls += 1 }

        source.emitChange()
        XCTAssertEqual(firstCalls, 0)
        XCTAssertEqual(secondCalls, 0)

        source.monitors = [primary, side]
        source.emitChange()
        XCTAssertEqual(firstCalls, 1)
        XCTAssertEqual(secondCalls, 1)
        XCTAssertEqual(screens.all.count, 2)

        source.emitChange()
        XCTAssertEqual(firstCalls, 1)
        XCTAssertEqual(secondCalls, 1)

        firstObs.cancel()
        source.monitors = [primary]
        source.emitChange()
        XCTAssertEqual(firstCalls, 1)
        XCTAssertEqual(secondCalls, 2)
        XCTAssertEqual(screens.all.count, 1)

        secondObs.cancel()
        source.monitors = []
        source.emitChange()
        XCTAssertNil(screens.main)
        XCTAssertEqual(screens.all, [])
        XCTAssertEqual(secondCalls, 2)
    }

    func testCancelsSourceObservationOnDeinit() {
        let source = DisplaySource([monitor("main", 0, 0, 1920, 1080, primary: true)])
        do {
            let screens = WindowsScreens(source: source)
            XCTAssertEqual(screens.all.count, 1)
            XCTAssertEqual(source.cancelledObservations, 0)
        }
        XCTAssertEqual(source.cancelledObservations, 1)
    }

    func testHandlesEmptyMonitorListAndDPIUpdate() {
        let source = DisplaySource([])
        let screens = WindowsScreens(source: source)
        XCTAssertNil(screens.main)
        XCTAssertTrue(screens.all.isEmpty)

        var updates = 0
        let obs = screens.observeParameters { updates += 1 }
        source.monitors = [monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)]
        source.emitChange()
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(screens.main?.backingScaleFactor, 2)
        XCTAssertEqual(screens.main?.frame, CGRect(x: 0, y: 0, width: 1920, height: 1080))

        source.monitors = [monitor("main", 0, 0, 3840, 2160, dpi: 144, primary: true)]
        source.emitChange()
        XCTAssertEqual(updates, 2)
        XCTAssertEqual(screens.main?.backingScaleFactor, 1.5)
        obs.cancel()
    }
}
