import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsDisplayLayoutTests: XCTestCase {
    func testScalesAndTaskbarOnOneMonitor() {
        for (dpi, scale) in [(96, 1), (144, 1.5), (192, 2)] as [(Int, CGFloat)] {
            let screen = WindowsDisplayLayout([monitor("a", 0, 0, 3840, 2160, dpi: dpi, taskbar: 72, primary: true)]).screens[0]
            XCTAssertEqual(screen.backingScaleFactor, scale)
            XCTAssertEqual(screen.frame, CGRect(x: 0, y: 0, width: 3840 / scale, height: 2160 / scale))
            XCTAssertEqual(screen.visibleFrame, CGRect(x: 0, y: 72 / scale, width: 3840 / scale, height: 2088 / scale))
        }
    }

    func testMixedScalesKeepTouching() {
        let layout = WindowsDisplayLayout([
            monitor("right", 1920, 0, 3840, 2160, dpi: 192),
            monitor("left", -2560, 0, 2560, 1440, dpi: 144),
            monitor("main", 0, 0, 1920, 1080, dpi: 96, primary: true)
        ])
        let (main, left, right) = (layout.screens[0].frame, layout.screens[1].frame, layout.screens[2].frame)
        XCTAssertEqual(main, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(right, CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(left, CGRect(x: -2560 / 1.5, y: 1080 - 960, width: 2560 / 1.5, height: 960))
        XCTAssertEqual(PlatformScreen.logicalFrame(left: -2560 / 1.5, bottom: 960, width: 2560 / 1.5, height: 960, topY: 1080), left)
    }

    func testNegativeOriginsAboveAndToTheLeft() {
        let layout = WindowsDisplayLayout([
            monitor("main", 0, 0, 1920, 1080, dpi: 96, primary: true),
            monitor("above", -640, -2160, 3840, 2160, dpi: 192)
        ])
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: -320, y: 1080, width: 1920, height: 1080))
        let left = WindowsDisplayLayout([
            monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true),
            monitor("left", -1920, 540, 1920, 1080, dpi: 96)
        ])
        XCTAssertEqual(left.screens[1].frame, CGRect(x: -1920, y: 1080 - 270 - 1080, width: 1920, height: 1080))
    }

    func testAChainOfMonitorsIsPlacedThroughItsNeighbors() {
        let layout = WindowsDisplayLayout([
            monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true),
            monitor("middle", 3840, 0, 1920, 1080, dpi: 96),
            monitor("far", 5760, 0, 2880, 1620, dpi: 144)
        ])
        XCTAssertEqual(layout.screens.map(\.frame.minX), [0, 1920, 3840])
        XCTAssertEqual(layout.screens.map(\.frame.width), [1920, 1920, 1920])
    }

    func testNeighborsAcrossAGapKeepTheirSharedEdge() {
        let main = monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)
        let middle = monitor("middle", 4000, 0, 1920, 1080)
        let far = monitor("far", 5920, 0, 2880, 1620, dpi: 144)
        let layout = WindowsDisplayLayout([far, main, middle])
        XCTAssertEqual(layout.screens.map(\.frame.minX), [0, 2000, 3920])
        XCTAssertEqual(layout.frame(of: far.bounds), CGRect(x: 3920, y: 0, width: 1920, height: 1080))
    }

    func testGapsOnNegativeAxesStayOutsideThePrimary() {
        let main = monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)
        let left = monitor("left", -2080, 0, 1920, 1080)
        let far = monitor("far", -4960, 0, 2880, 1620, dpi: 144)
        let above = monitor("above", 0, -1240, 1920, 1080)
        let layout = WindowsDisplayLayout([far, left, main, above])
        XCTAssertEqual(layout.frame(of: left.bounds)?.maxX, -80)
        XCTAssertEqual(layout.frame(of: far.bounds)?.maxX, -2000)
        XCTAssertEqual(layout.frame(of: above.bounds)?.minY, 1160)
    }

    func testStackedDisplaysBesideAScaledPrimaryHaveDistinctCoordinates() {
        let main = monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)
        let upper = monitor("upper", 3840, 0, 1920, 1080)
        let lower = monitor("lower", 3840, 1080, 1920, 1080)
        let layout = WindowsDisplayLayout([lower, main, upper])
        XCTAssertEqual(layout.screens[1].frame.minY, layout.screens[2].frame.maxY)
        XCTAssertNotEqual(layout.location(x: 4000, y: 600), layout.location(x: 4000, y: 1140))
    }

    func testAdjacentDisplaysBelowAScaledPrimaryHaveDistinctCoordinates() {
        let main = monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)
        let left = monitor("left", 0, 2160, 1920, 1080)
        let right = monitor("right", 1920, 2160, 1920, 1080)
        let layout = WindowsDisplayLayout([main, left, right])
        XCTAssertEqual(layout.screens[1].frame.maxX, layout.screens[2].frame.minX)
    }

    func testRoundingDoesNotMoveATouchingDisplayAway() {
        let main = monitor("main", 0, 0, 2560, 1440, dpi: 96, primary: true)
        let left = monitor("left", -3840, -360, 3840, 2160, dpi: 144)
        let lower = monitor("lower", -2560, 1800, 2560, 1600, dpi: 144)
        let layout = WindowsDisplayLayout([main, left, lower])
        XCTAssertEqual(layout.screens[1].frame.minY, layout.screens[2].frame.maxY, accuracy: 0.001)
    }

    func testSharedEdgeTakesPrecedenceOverPrimaryCorner() {
        let main = monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true)
        let right = monitor("right", 3840, 0, 1920, 2160)
        let below = monitor("below", 3840, 2160, 1920, 1080)
        let layout = WindowsDisplayLayout([below, main, right])
        let upper = layout.screens[1].frame
        let lower = layout.screens[2].frame
        XCTAssertEqual(lower.maxY, upper.minY)
        XCTAssertEqual(lower.minX, upper.minX)
        XCTAssertEqual(layout.frame(of: below.bounds), lower)
    }

    func testCornerOnlyNeighborStillTouchesAtMixedScales() {
        let layout = WindowsDisplayLayout([
            monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true),
            monitor("aboveLeft", -1920, -1080, 1920, 1080)
        ])
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: -1920, y: 1080, width: 1920, height: 1080))
    }

    func testPrimaryComesFirstAndOrderDoesNotDependOnEnumeration() {
        let monitors = [monitor("b", -1920, 0, 1920, 1080), monitor("a", 0, 0, 1920, 1080, primary: true), monitor("c", 1920, 0, 1920, 1080)]
        let expected = WindowsDisplayLayout(monitors)
        XCTAssertEqual(expected.screens.map(\.frame.minX), [0, -1920, 1920])
        XCTAssertEqual(WindowsDisplayLayout(monitors.reversed()), expected)
        let unmarked = WindowsDisplayLayout([monitor("b", -1920, 0, 1920, 1080), monitor("a", 0, 0, 1920, 1080)])
        XCTAssertEqual(unmarked.screens.map(\.frame.minX), [0, -1920])
    }

    func testASpanningWindowBelongsToTheScreenWithMostOfItsPixels() {
        let layout = WindowsDisplayLayout([
            monitor("main", 0, 0, 1920, 1080, dpi: 96, primary: true),
            monitor("right", 1920, 0, 3840, 2160, dpi: 192)
        ])
        let mostlyRight = WindowsRect(left: 1520, top: 100, right: 2520, bottom: 700)
        XCTAssertEqual(layout.screen(for: mostlyRight), layout.screens[1])
        XCTAssertEqual(layout.frame(of: mostlyRight), CGRect(x: 1720, y: 1080 - 350, width: 500, height: 300))
        let mostlyMain = WindowsRect(left: 1320, top: 100, right: 2320, bottom: 700)
        XCTAssertEqual(layout.screen(for: mostlyMain), layout.screens[0])
        XCTAssertEqual(layout.frame(of: mostlyMain), CGRect(x: 1320, y: 380, width: 1000, height: 600))
        XCTAssertNil(layout.screen(for: WindowsRect(left: 9000, top: 0, right: 9100, bottom: 100)))
        XCTAssertEqual(layout.screen(for: WindowsRect(left: 1920, top: 0, right: 1920, bottom: 0)), layout.screens[1])
    }

    func testUnplugAndReplugKeepTheDisplayIdentity() {
        let main = monitor("main", 0, 0, 1920, 1080, primary: true)
        let side = monitor("side", 1920, 0, 1920, 1080)
        let before = WindowsDisplayLayout([main, side])
        XCTAssertEqual(WindowsDisplayLayout([main]).screens, [before.screens[0]])
        XCTAssertEqual(WindowsDisplayLayout([side, main]), before)
        let moved = WindowsDisplayLayout([main, monitor("SIDE", -1920, 0, 1920, 1080)])
        XCTAssertEqual(moved.screens[1].displayID, before.screens[1].displayID)
        XCTAssertNotEqual(before.screens[0].displayID, before.screens[1].displayID)
        let twins = WindowsDisplayLayout([main, monitor("main", 1920, 0, 1920, 1080)])
        XCTAssertEqual(Set(twins.screens.map(\.displayID)).count, 2)
    }

    func testMissingValuesFallBack() {
        let bounds = WindowsRect(left: 0, top: 0, right: 1920, bottom: 1080)
        for (rate, expected) in [(0, 60), (1, 60), (.nan, 60), (59.94, 60), (143.98, 144), (240, 240)] as [(Double, Int)] {
            let value = WindowsMonitor(devicePath: "a", bounds: bounds, workArea: WindowsRect(left: 0, top: 0, right: 0, bottom: 0), dpi: 0, refreshRate: rate, isPrimary: true)
            let screen = WindowsDisplayLayout([value]).screens[0]
            XCTAssertEqual(screen.maximumFramesPerSecond, expected)
            XCTAssertEqual(screen.backingScaleFactor, 1)
            XCTAssertEqual(screen.visibleFrame, screen.frame)
        }
        XCTAssertEqual(WindowsDisplayLayout([]).screens, [])
        XCTAssertEqual(WindowsDisplayLayout([monitor("a", 0, 0, 0, 0)]).screens, [])
        let apart = WindowsDisplayLayout([monitor("a", 0, 0, 1920, 1080, dpi: 192, primary: true), monitor("b", 4000, 0, 1920, 1080)])
        XCTAssertEqual(apart.screens[1].frame.minX, 2000)
    }
}

func monitor(_ path: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int, dpi: Int = 96, taskbar: Int = 0, primary: Bool = false,
             color: DesktopDisplayColor = .unknown) -> WindowsMonitor {
    WindowsMonitor(devicePath: path, bounds: WindowsRect(left: x, top: y, right: x + width, bottom: y + height),
                   workArea: WindowsRect(left: x, top: y, right: x + width, bottom: y + height - taskbar), dpi: dpi, refreshRate: 60, isPrimary: primary, color: color)
}
