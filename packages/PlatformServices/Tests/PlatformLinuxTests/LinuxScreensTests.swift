import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxScreensTests: XCTestCase {
    private final class DisplaySource: LinuxDisplaySource {
        var monitors: [LinuxMonitor]
        var monitorsAtSubscription: [LinuxMonitor]?
        var monitorsDuringRead: [LinuxMonitor]?
        private var handlers: [() -> Void] = []
        var cancelledObservations = 0

        init(_ monitors: [LinuxMonitor]) {
            self.monitors = monitors
        }

        func currentMonitors() -> [LinuxMonitor] {
            let snapshot = monitors
            if let monitorsDuringRead {
                self.monitorsDuringRead = nil
                monitors = monitorsDuringRead
                emitChange()
            }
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

    func testOrdersPrimaryFirstFlipsCoordinatesAndClipsWorkArea() {
        let primary = LinuxMonitor(
            name: "DP-1",
            geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080),
            workArea: LinuxRect(x: 0, y: 32, width: 1920, height: 1048),
            scale: 1.5,
            refreshRate: 143.98,
            isPrimary: true
        )
        let left = LinuxMonitor(
            name: "HDMI-1",
            geometry: LinuxRect(x: -1920, y: -120, width: 1920, height: 1200),
            workArea: LinuxRect(x: -2500, y: -500, width: 500, height: 500),
            refreshRate: 0
        )
        let empty = LinuxMonitor(name: "VIRTUAL-1", geometry: LinuxRect(x: 0, y: 0, width: 0, height: 1080))
        let layout = LinuxDisplayLayout([left, empty, primary])

        XCTAssertEqual(layout.screens.count, 2)
        XCTAssertEqual(layout.screens[0].frame, CGRect(x: 0, y: 0, width: 1280, height: 720))
        XCTAssertEqual(layout.screens[0].visibleFrame, CGRect(x: 0, y: 0, width: 1280, height: 1048.0 / 1.5))
        XCTAssertEqual(layout.screens[0].backingScaleFactor, 1.5)
        XCTAssertEqual(layout.screens[0].maximumFramesPerSecond, 144)

        XCTAssertEqual(layout.screens[1].frame, CGRect(x: -1920, y: -360, width: 1920, height: 1200))
        XCTAssertEqual(layout.screens[1].visibleFrame, layout.screens[1].frame)
        XCTAssertEqual(layout.screens[1].maximumFramesPerSecond, 60)

        XCTAssertEqual(LinuxDisplayLayout([primary, left]), layout)
    }

    func testDisplayIDsStayStableAndUniqueForDuplicateNames() {
        let first = LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), isPrimary: true)
        let second = LinuxMonitor(name: "DP-2", geometry: LinuxRect(x: 1920, y: 0, width: 1920, height: 1080))
        let before = LinuxDisplayLayout([first, second])
        let moved = LinuxDisplayLayout([first, LinuxMonitor(name: "dp-2", geometry: LinuxRect(x: -1920, y: 0, width: 1920, height: 1080))])
        XCTAssertEqual(before.screens[1].displayID, moved.screens[1].displayID)

        let twins = LinuxDisplayLayout([first, LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 1920, y: 0, width: 1920, height: 1080))])
        XCTAssertEqual(Set(twins.screens.map(\.displayID)).count, 2)
    }

    func testInitialLayoutKeepsLogicalBoundsOfOutputsConnectedAtSubscription() {
        let source = DisplaySource([])
        let primary = LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 1920, y: 200, width: 2560, height: 1440),
                                   workArea: LinuxRect(x: 1920, y: 232, width: 2560, height: 1408), scale: 1.5, isPrimary: true)
        let left = LinuxMonitor(name: "DP-2", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        source.monitorsAtSubscription = [left, primary]
        let screens = LinuxScreens(source: source)
        XCTAssertEqual(screens.main?.frame, CGRect(x: 0, y: 0, width: 2560, height: 1440))
        XCTAssertEqual(screens.main?.visibleFrame, CGRect(x: 0, y: 0, width: 2560, height: 1408))
        XCTAssertEqual(screens.screen(containing: CGPoint(x: -1800, y: 600))?.frame, CGRect(x: -1920, y: 560, width: 1920, height: 1080))
    }

    func testAnOlderReadCannotRestoreAnUnpluggedMonitor() {
        let laptop = LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080))
        let external = LinuxMonitor(name: "HDMI-1", geometry: LinuxRect(x: 1920, y: 0, width: 1920, height: 1080))
        for initiallyConnected in [true, false] {
            let source = DisplaySource(initiallyConnected ? [laptop, external] : [laptop])
            let screens = LinuxScreens(source: source)
            var counts: [Int] = []
            let observation = screens.observeParameters { counts.append(screens.all.count) }
            source.monitors = [laptop, external]
            source.monitorsDuringRead = [laptop]
            source.emitChange()
            XCTAssertEqual(screens.all, LinuxDisplayLayout([laptop]).screens)
            XCTAssertNil(screens.screen(for: CGRect(x: 2200, y: 120, width: 640, height: 480)))
            XCTAssertEqual(counts, initiallyConnected ? [1] : [])
            observation.cancel()
        }
    }

    func testNotifiesOnlyOnChangesAndCancelsCleanly() {
        let primary = LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1, isPrimary: true)
        let source = DisplaySource([primary])
        var calls = 0

        do {
            let screens = LinuxScreens(source: source)
            let obs = screens.observeParameters { calls += 1 }
            XCTAssertEqual(screens.main?.backingScaleFactor, 1)

            source.emitChange()
            XCTAssertEqual(calls, 0)

            source.monitors = [LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2, isPrimary: true)]
            source.emitChange()
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(screens.main?.backingScaleFactor, 2)
            XCTAssertEqual(screens.main?.frame.size, CGSize(width: 1920, height: 1080))

            obs.cancel()
            source.monitors = []
            source.emitChange()
            XCTAssertEqual(calls, 1)
            XCTAssertNil(screens.main)
            XCTAssertEqual(source.cancelledObservations, 0)
        }

        XCTAssertEqual(source.cancelledObservations, 1)
    }

    func testCancellingObserverCanReleaseAnotherObservation() {
        let source = DisplaySource([])
        let screens = LinuxScreens(source: source)
        let observation = screens.observeParameters { [other = screens.observeParameters({ XCTFail("Cancelled observer was notified") })] in
            other.cancel()
        }
        let cancelled = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            observation.cancel()
            cancelled.signal()
        }
        guard cancelled.wait(timeout: .now() + 2) == .success else { return XCTFail("Nested cancellation blocked") }
        source.monitors = [LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080))]
        screens.refresh()
    }

    func testMixedScalesFormAContinuousLogicalSpace() {
        let primary = LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1.5, isPrimary: true)
        let right = LinuxMonitor(name: "DP-2", geometry: LinuxRect(x: 1920, y: 0, width: 2560, height: 1440), scale: 2.0)
        let layout = LinuxDisplayLayout([right, primary])
        XCTAssertEqual(layout.screens[0].frame, CGRect(x: 0, y: 0, width: 1280, height: 720))
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: 1280, y: 0, width: 1280, height: 720))
        XCTAssertEqual(layout.screens[1].frame.minX, layout.screens[0].frame.maxX)
    }

    func testScaledMonitorAboveKeepsItsOwnLogicalSize() {
        let primary = LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1.0, isPrimary: true)
        let above = LinuxMonitor(name: "DP-2", geometry: LinuxRect(x: 0, y: -1440, width: 2560, height: 1440), scale: 2.0)
        let layout = LinuxDisplayLayout([above, primary])
        XCTAssertEqual(layout.screens[1].frame.width, 1280)
        XCTAssertEqual(layout.screens[1].frame.height, 720)
        XCTAssertEqual(layout.screens[1].frame.minY, layout.screens[0].frame.maxY)
    }

    func testCornerOnlyContactDoesNotBreakEdgeAlignment() {
        let primary = LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1.5, isPrimary: true)
        let corner = LinuxMonitor(name: "DP-3", geometry: LinuxRect(x: 1920, y: -800, width: 800, height: 800), scale: 1.0)
        let right = LinuxMonitor(name: "DP-2", geometry: LinuxRect(x: 1920, y: 0, width: 2560, height: 1440), scale: 2.0)
        let layout = LinuxDisplayLayout([right, corner, primary])
        XCTAssertEqual(layout.screens[2].frame, CGRect(x: 1280, y: 0, width: 1280, height: 720))
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: 1280, y: 720, width: 800, height: 800))
        XCTAssertEqual(layout.screens[1].frame.minY, layout.screens[2].frame.maxY)
    }

    func testDisconnectedMonitorsFallBackToScaledRelativePositions() {
        let primary = LinuxMonitor(name: "DP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2.0, isPrimary: true)
        let far = LinuxMonitor(name: "DP-9", geometry: LinuxRect(x: 5000, y: 3000, width: 1920, height: 1080), scale: 1.0)
        let layout = LinuxDisplayLayout([far, primary])
        XCTAssertEqual(layout.screens[1].frame.minX, 2500)
    }

    func testScreensReportTheirColorAndHeadroom() {
        let geometry = LinuxRect(x: 0, y: 0, width: 1920, height: 1080)
        let source = DisplaySource([LinuxMonitor(name: "DP-1", geometry: geometry, isPrimary: true)])
        let screens = LinuxScreens(source: source)
        XCTAssertEqual(screens.main?.maximumPotentialExtendedDynamicRangeColorComponentValue, 1)
        XCTAssertNil(screens.main?.colorSpace)
        var updates = 0
        let observation = screens.observeParameters { updates += 1 }
        source.monitors = [LinuxMonitor(name: "DP-1", geometry: geometry, isPrimary: true, color: .composited(peakLuminance: 800, whiteLuminance: 200))]
        source.emitChange()
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(screens.main?.maximumPotentialExtendedDynamicRangeColorComponentValue, 4)
        XCTAssertEqual(screens.main?.colorSpace, .sRGB)
        observation.cancel()
    }
}
