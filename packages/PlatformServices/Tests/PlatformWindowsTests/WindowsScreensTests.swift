import Foundation
import PlatformServices
import PlatformWindows
import PlatformTestSupport
import XCTest

final class TestWindowsDisplays: StandInDisplaySource<WindowsMonitor>, WindowsDisplaySource {}

final class WindowsScreensTests: XCTestCase {
    private var primary: WindowsMonitor { monitor("main", 0, 0, 1920, 1080, primary: true) }

    func testExposesPrimaryAndAllScreensAndDelegatesWindowGeometry() {
        let primary = monitor("main", 0, 0, 1920, 1080, dpi: 96, taskbar: 48, primary: true)
        let side = monitor("side", 1920, 0, 3840, 2160, dpi: 192)
        let screens = WindowsScreens(source: TestWindowsDisplays([side, primary]))

        XCTAssertEqual(screens.all.count, 2)
        XCTAssertEqual(screens.main, screens.all[0])
        XCTAssertEqual(screens.main?.frame, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(screens.main?.visibleFrame, CGRect(x: 0, y: 48, width: 1920, height: 1032))

        let mostlySide = WindowsRect(left: 1520, top: 100, right: 2520, bottom: 700)
        XCTAssertEqual(screens.screen(for: mostlySide), screens.all[1])
        XCTAssertEqual(screens.frame(of: mostlySide), CGRect(x: 1720, y: 730, width: 500, height: 300))
    }

    func testInitialLayoutIncludesChangesBeforeObservationStarts() {
        let source = TestWindowsDisplays([])
        source.beforeObserving = { [unowned source, primary] in source.state = [primary] }
        let screens = WindowsScreens(source: source)
        XCTAssertEqual(screens.currentLayout(), WindowsDisplayLayout([primary]))
        XCTAssertEqual(screens.main?.frame.size, CGSize(width: 1920, height: 1080))
    }

    func testDisplayChangeDuringEnumerationKeepsTheLatestLayout() {
        let primary = monitor("main", 0, 0, 1920, 1080, primary: true)
        let side = monitor("side", 1920, 0, 1920, 1080)
        let source = TestWindowsDisplays([])
        let screens = WindowsScreens(source: source)
        var layouts: [WindowsDisplayLayout] = []
        let observation = screens.observeParameters { layouts.append(screens.currentLayout()) }
        defer { observation.cancel() }

        source.state = [primary]
        source.duringRead = {
            source.state = [primary, side]
            source.emitChange()
        }
        source.emitChange()
        let latest = WindowsDisplayLayout([primary, side])
        XCTAssertEqual(screens.currentLayout(), latest)
        source.emitChange()
        XCTAssertEqual(layouts, [latest])
    }

    func testCancellationCanReleaseAnotherScreenObservation() {
        let screens = WindowsScreens(source: TestWindowsDisplays([]))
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

    func testTaskbarAndHotPlugChangesRespectScaleAndCancellation() throws {
        func side(_ dpi: Int, taskbar: Int = 0) -> WindowsMonitor {
            monitor("side", -3840, 0, 3840, 2160, dpi: dpi, taskbar: taskbar)
        }
        let source = TestWindowsDisplays([primary])
        let screens = WindowsScreens(source: source)
        var calls = [0, 0]
        let firstObs = screens.observeParameters { calls[0] += 1 }
        let secondObs = screens.observeParameters { calls[1] += 1 }

        func check(_ monitors: [WindowsMonitor]?, _ expected: [Int], line: UInt = #line) {
            source.emitChange(monitors)
            XCTAssertEqual(calls, expected, line: line)
        }
        check(nil, [0, 0])
        check([primary, side(144)], [1, 1])
        XCTAssertEqual(screens.all.count, 2)
        let id = try XCTUnwrap(screens.all.last?.displayID)
        XCTAssertEqual(screens.all.last?.visibleFrame, CGRect(x: -2560, y: -360, width: 2560, height: 1440))
        check([primary, side(144, taskbar: 72)], [2, 2])
        XCTAssertEqual(screens.all.last?.visibleFrame, CGRect(x: -2560, y: -312, width: 2560, height: 1392))
        check(nil, [2, 2])
        firstObs.cancel()
        check([primary], [2, 3])
        XCTAssertEqual(screens.all.count, 1)
        check([side(192, taskbar: 72), primary], [2, 4])
        XCTAssertEqual(screens.all.last?.displayID, id)
        XCTAssertEqual(screens.all.last?.visibleFrame, CGRect(x: -1920, y: 36, width: 1920, height: 1044))
        secondObs.cancel()
        check([], [2, 4])
        XCTAssertNil(screens.main)
        XCTAssertEqual(screens.all, [])
    }

    func testNestedWorkAreaChangesSupersedePendingDeliveryEvenWhenRestored() {
        let inset = monitor("main", 0, 0, 1920, 1080, taskbar: 48, primary: true)
        let smaller = monitor("main", 0, 0, 1920, 1080, taskbar: 32, primary: true)
        let source = TestWindowsDisplays([primary])
        let screens = WindowsScreens(source: source)
        var heights: [CGFloat?] = []
        let observations = (0..<2).map { _ in
            screens.observeParameters {
                heights.append(screens.main?.visibleFrame.minY)
                if heights.count == 1 { source.emitChange([smaller]) }
                else if heights.count == 2 { source.emitChange([inset]) }
            }
        }
        source.emitChange([inset])
        observations.forEach { $0.cancel() }
        XCTAssertEqual(heights, [48, 32, 48, 48])
    }

    func testCancellationDuringWorkAreaChangeSkipsPendingObserver() {
        let source = TestWindowsDisplays([primary])
        let screens = WindowsScreens(source: source)
        var observations: [PlatformObservation] = []
        var frames: [CGRect?] = []
        func cancelBoth() {
            frames.append(screens.main?.visibleFrame)
            observations.forEach { $0.cancel() }
        }
        observations = [screens.observeParameters(cancelBoth), screens.observeParameters(cancelBoth)]
        source.emitChange([monitor("main", 0, 0, 1920, 1080, taskbar: 48, primary: true)])
        source.emitChange()
        observations.forEach { $0.cancel() }
        source.emitChange([primary])
        XCTAssertEqual(frames, [CGRect(x: 0, y: 48, width: 1920, height: 1032)])
    }

    func testCancelsSourceObservationOnDeinit() {
        let source = TestWindowsDisplays([primary])
        do {
            let screens = WindowsScreens(source: source)
            XCTAssertEqual(screens.all.count, 1)
            XCTAssertEqual(source.cancelled, 0)
        }
        XCTAssertEqual(source.cancelled, 1)
    }

    func testHandlesEmptyMonitorListAndDPIUpdate() {
        let source = TestWindowsDisplays([])
        let screens = WindowsScreens(source: source)
        XCTAssertNil(screens.main)
        XCTAssertTrue(screens.all.isEmpty)

        var updates = 0
        let obs = screens.observeParameters { updates += 1 }
        source.emitChange([monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)])
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(screens.main?.backingScaleFactor, 2)
        XCTAssertEqual(screens.main?.frame, CGRect(x: 0, y: 0, width: 1920, height: 1080))

        source.emitChange([monitor("main", 0, 0, 3840, 2160, dpi: 144, primary: true)])
        XCTAssertEqual(updates, 2)
        XCTAssertEqual(screens.main?.backingScaleFactor, 1.5)
        obs.cancel()
    }

    func testScreensReportTheirColorAndHeadroom() {
        let plain = monitor("plain", 0, 0, 1920, 1080, primary: true)
        let bright = monitor("bright", 1920, 0, 1920, 1080, color: .composited(peakLuminance: 1000, sdrWhiteLevel: 2500))
        let screens = WindowsScreens(source: TestWindowsDisplays([plain, bright]))
        XCTAssertEqual(screens.all.map(\.maximumPotentialExtendedDynamicRangeColorComponentValue), [1, 5])
        XCTAssertEqual(screens.all.map(\.colorSpace), [nil, .sRGB])
    }

    func testBrightnessChangeNotifies() {
        let source = TestWindowsDisplays([monitor("main", 0, 0, 1920, 1080, primary: true, color: .composited(peakLuminance: 800, sdrWhiteLevel: 1000))])
        let screens = WindowsScreens(source: source)
        XCTAssertEqual(screens.main?.maximumPotentialExtendedDynamicRangeColorComponentValue, 10)
        var updates = 0
        let observation = screens.observeParameters { updates += 1 }
        source.state = [monitor("main", 0, 0, 1920, 1080, primary: true, color: .composited(peakLuminance: 800, sdrWhiteLevel: 5000))]
        source.emitChange()
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(screens.main?.maximumPotentialExtendedDynamicRangeColorComponentValue, 2)
        observation.cancel()
    }
}
