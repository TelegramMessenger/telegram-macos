import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxScreensTests: XCTestCase {
    private final class FakeDisplaySource: LinuxDisplaySource {
        var monitors: [LinuxMonitor]
        private var handlers: [() -> Void] = []
        private(set) var activeObservations = 0

        init(_ monitors: [LinuxMonitor]) {
            self.monitors = monitors
        }

        func observeMonitors(_ handler: @escaping () -> Void) -> PlatformObservation {
            handlers.append(handler)
            activeObservations += 1
            return PlatformBlockObservation { [weak self] in
                self?.activeObservations -= 1
            }
        }

        func emit(_ monitors: [LinuxMonitor]) {
            self.monitors = monitors
            for handler in handlers {
                handler()
            }
        }
    }

    private func monitor(
        _ name: String,
        left: Int,
        top: Int,
        width: Int,
        height: Int,
        workTopInset: Int = 0,
        scale: CGFloat = 1,
        refreshRate: Double = 60,
        primary: Bool = false
    ) -> LinuxMonitor {
        LinuxMonitor(
            name: name,
            bounds: LinuxRect(left: left, top: top, right: left + width, bottom: top + height),
            workArea: LinuxRect(left: left, top: top + workTopInset, right: left + width, bottom: top + height),
            scale: scale,
            refreshRate: refreshRate,
            isPrimary: primary
        )
    }

    func testEmptyAndInvalidMonitorsAreFilteredAndClamped() {
        let empty = monitor("HDMI-0", left: 0, top: 0, width: 0, height: 0)
        let valid = monitor("HDMI-1", left: 0, top: 0, width: 1920, height: 1080, scale: .nan, refreshRate: .infinity)
        let layout = LinuxDisplayLayout([empty, valid])
        XCTAssertEqual(layout.screens.count, 1)
        XCTAssertEqual(layout.screens[0].backingScaleFactor, 1)
        XCTAssertEqual(layout.screens[0].maximumFramesPerSecond, 60)

        let fractional = monitor("DP-1", left: 0, top: 0, width: 100, height: 100, scale: 2, refreshRate: 144.4)
        XCTAssertEqual(fractional.framesPerSecond, 144)
        let uncapped = monitor("DP-2", left: 0, top: 0, width: 100, height: 100, scale: 1, refreshRate: 5000)
        XCTAssertEqual(uncapped.framesPerSecond, 1000)
        let defaultRate = monitor("DP-3", left: 0, top: 0, width: 100, height: 100, scale: 1, refreshRate: 0)
        XCTAssertEqual(defaultRate.framesPerSecond, 60)
    }

    func testPrimaryComesFirstRegardlessOfInputOrder() {
        let secondary = monitor("HDMI-1", left: -1280, top: 0, width: 1280, height: 1024)
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, primary: true)
        let layout = LinuxDisplayLayout([secondary, primary])
        XCTAssertEqual(layout.screens.count, 2)
        XCTAssertEqual(layout.screens[0].frame, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testCoordinatesFlipToLogicalYUp() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, primary: true)
        let right = monitor("HDMI-1", left: 1920, top: 0, width: 1280, height: 1024)
        let layout = LinuxDisplayLayout([primary, right])
        let second = layout.screens[1]
        XCTAssertEqual(second.frame.minX, 1920)
        XCTAssertEqual(second.frame.width, 1280)
        XCTAssertEqual(second.frame.height, 1024)
        // y up from the bottom of the primary screen: the bottom of the primary is y 0.
        XCTAssertEqual(layout.screens[0].frame.minY, 0)
        XCTAssertEqual(second.frame.minY - layout.screens[0].frame.minY, 1080 - 1024)
    }

    func testWorkAreaIsClippedToBoundsAndScaled() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, workTopInset: 32, scale: 2, primary: true)
        let layout = LinuxDisplayLayout([primary])
        let screen = layout.screens[0]
        XCTAssertEqual(screen.frame.height, 540)
        XCTAssertEqual(screen.visibleFrame.height, (1080 - 32) / 2)
        XCTAssertEqual(screen.visibleFrame.width, 960)
    }

    func testWorkAreaOutsideBoundsFallsBackToBounds() {
        var input = monitor("DP-1", left: 0, top: 0, width: 100, height: 100)
        input = LinuxMonitor(
            name: input.name,
            bounds: input.bounds,
            workArea: LinuxRect(left: 500, top: 500, right: 600, bottom: 600),
            scale: input.scale,
            refreshRate: 60,
            isPrimary: false
        )
        XCTAssertEqual(input.workArea, input.bounds)
    }

    func testDisplayIDsAreStableUniqueAndCaseInsensitive() {
        let a = monitor("DP-1", left: 0, top: 0, width: 100, height: 100, primary: true)
        let b = monitor("HDMI-1", left: 100, top: 0, width: 100, height: 100)
        let first = LinuxDisplayLayout([a, b])
        let second = LinuxDisplayLayout([b, a])
        XCTAssertEqual(first.screens.map(\.displayID), second.screens.map(\.displayID))
        XCTAssertEqual(Set(first.screens.compactMap(\.displayID)).count, 2)

        func fnv(_ string: String) -> UInt32 {
            string.lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
        }
        XCTAssertEqual(first.screens[0].displayID, fnv("DP-1"))

        // Colliding names differing only by case still get distinct IDs.
        let lower = monitor("dp-1", left: 0, top: 0, width: 100, height: 100, primary: true)
        let upper = monitor("DP-1", left: 100, top: 0, width: 100, height: 100)
        let colliding = LinuxDisplayLayout([lower, upper])
        XCTAssertEqual(Set(colliding.screens.compactMap(\.displayID)).count, 2)
    }

    func testMainAndAllReflectTheCurrentSnapshot() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, primary: true)
        let source = FakeDisplaySource([primary])
        let screens = LinuxScreens(source: source)
        XCTAssertEqual(screens.all.count, 1)
        XCTAssertEqual(screens.main, screens.all.first)
    }

    func testObserversFireOnlyOnEffectiveChanges() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, primary: true)
        let source = FakeDisplaySource([primary])
        let screens = LinuxScreens(source: source)
        var count = 0
        let observation = screens.observeParameters { count += 1 }

        // Emitting the same snapshot must not notify.
        source.emit([primary])
        XCTAssertEqual(count, 0)

        let resized = monitor("DP-1", left: 0, top: 0, width: 1280, height: 720, primary: true)
        source.emit([resized])
        XCTAssertEqual(count, 1)
        XCTAssertEqual(screens.all.first?.frame.width, 1280)

        observation.cancel()
        source.emit([primary])
        XCTAssertEqual(count, 1)
    }

    func testSourceObservationIsCancelledOnDeinit() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, primary: true)
        let source = FakeDisplaySource([primary])
        var screens: LinuxScreens? = LinuxScreens(source: source)
        XCTAssertEqual(source.activeObservations, 1)
        XCTAssertNotNil(screens)
        screens = nil
        XCTAssertEqual(source.activeObservations, 0)
    }

    func testWindowMappingUsesPhysicalPixels() {
        let primary = monitor("DP-1", left: 0, top: 0, width: 1920, height: 1080, scale: 2, primary: true)
        let right = monitor("HDMI-1", left: 1920, top: 0, width: 1280, height: 1024)
        let layout = LinuxDisplayLayout([primary, right])
        let window = LinuxRect(left: 2000, top: 100, right: 2100, bottom: 200)
        XCTAssertEqual(layout.screen(for: window)?.displayID, layout.screens[1].displayID)
        let frame = layout.frame(of: window)
        XCTAssertNotNil(frame)
        XCTAssertEqual(frame?.width, 100)
    }
}
