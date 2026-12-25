import Foundation
import PlatformWindows
import XCTest

final class WindowsPointerTests: XCTestCase {
    private var cursor: (x: Int, y: Int)?
    private var monitors: [WindowsMonitor] = []
    private var held: Set<Int32> = []
    private var swapped = false

    private func makePointer() -> WindowsPointer {
        WindowsPointer(cursor: { self.cursor }, layout: { WindowsDisplayLayout(self.monitors) },
                       isPressed: { self.held.contains($0) }, buttonsAreSwapped: { self.swapped })
    }

    private func location(_ x: Int, _ y: Int) -> CGPoint {
        cursor = (x, y)
        return makePointer().location
    }

    func testLocationIsInPointsFromTheBottomOfThePrimaryScreen() {
        for (dpi, scale) in [(96, 1), (144, 1.5), (192, 2)] as [(Int, CGFloat)] {
            monitors = [monitor("main", 0, 0, 3840, 2160, dpi: dpi, taskbar: 72, primary: true)]
            XCTAssertEqual(location(0, 0), CGPoint(x: 0, y: 2160 / scale))
            XCTAssertEqual(location(1200, 600), CGPoint(x: 1200 / scale, y: 1560 / scale))
            XCTAssertEqual(location(3839, 2159).y, 1 / scale, accuracy: 0.001)
        }
    }

    func testEveryScreenUsesItsOwnScaleAndTheHeightOfThePrimaryScreen() {
        monitors = [monitor("main", 0, 0, 3840, 2160, dpi: 192, primary: true), monitor("left", -1920, 540, 1920, 1080),
                    monitor("above", 0, -1440, 2560, 1440, dpi: 144)]
        XCTAssertEqual(location(100, 200), CGPoint(x: 50, y: 980))
        XCTAssertEqual(location(-1920, 540), CGPoint(x: -1920, y: 810))
        XCTAssertEqual(location(-20, 640), CGPoint(x: -20, y: 710))
        XCTAssertEqual(location(300, -150), CGPoint(x: 200, y: 1180))
    }

    func testLocationAgreesWithTheLayoutOnScreensWithDifferentScales() throws {
        monitors = [monitor("main", 0, 0, 1920, 1080, primary: true), monitor("left", -2560, 0, 2560, 1440, dpi: 144), monitor("right", 1920, 0, 3840, 2160, dpi: 192)]
        let layout = WindowsDisplayLayout(monitors)
        var found = [0, 0, 0]
        for x in Array(stride(from: -2560, to: 5760, by: 97)) + [-1, 0, 1919, 1920, 5759] {
            for y in [0, 1, 539, 1079, 1080, 1439, 1440, 2159] {
                guard let screen = layout.screen(for: WindowsRect(left: x, top: y, right: x, bottom: y)) else { continue }
                let point = location(x, y)
                let window = try XCTUnwrap(layout.frame(of: WindowsRect(left: x, top: y, right: x + 1, bottom: y + 1)))
                XCTAssertEqual(point.x, window.minX, accuracy: 0.001, "\(x) \(y)")
                XCTAssertEqual(point.y, window.maxY, accuracy: 0.001, "\(x) \(y)")
                let screens = layout.screens.indices.filter {
                    let frame = layout.screens[$0].frame
                    return frame.minX <= point.x && point.x < frame.maxX && frame.minY < point.y && point.y <= frame.maxY
                }
                XCTAssertEqual(screens.map { layout.screens[$0] }, [screen], "\(x) \(y)")
                screens.forEach { found[$0] += 1 }
            }
        }
        XCTAssertTrue(found.allSatisfy { $0 > 50 }, "\(found)")
    }

    func testAPointerOnARemovedScreenMovesToTheNearestOne() {
        monitors = [monitor("main", 0, 0, 1920, 1080, primary: true), monitor("right", 1920, 0, 3840, 2160, dpi: 192)]
        XCTAssertEqual(location(2920, 1500), CGPoint(x: 2420, y: 330))
        monitors.removeLast()
        XCTAssertEqual(location(2920, 1500), CGPoint(x: 1919, y: 1))
        XCTAssertEqual(location(-50, -50), CGPoint(x: 0, y: 1080))
        monitors = [monitor("main", 0, 0, 1920, 1080, primary: true), monitor("far", 4000, 0, 1920, 1080)]
        XCTAssertEqual(location(3900, 80), CGPoint(x: 4000, y: 1000))
        XCTAssertEqual(location(2000, 80), CGPoint(x: 1919, y: 1000))
    }

    func testLocationStaysWhenWindowsGivesNoAnswer() {
        let pointer = makePointer()
        XCTAssertEqual(pointer.location, CGPoint())
        monitors = [monitor("main", 0, 0, 1920, 1080, primary: true)]
        cursor = (300, 80)
        XCTAssertEqual(pointer.location, CGPoint(x: 300, y: 1000))
        cursor = nil
        XCTAssertEqual(pointer.location, CGPoint(x: 300, y: 1000))
        cursor = (500, 80)
        monitors = []
        XCTAssertEqual(pointer.location, CGPoint(x: 300, y: 1000))
        monitors = [monitor("main", 0, 0, 1920, 1080, primary: true)]
        XCTAssertEqual(pointer.location, CGPoint(x: 500, y: 1000))
    }

    func testEveryButtonHasItsOwnBit() {
        XCTAssertEqual(makePointer().pressedButtons, 0)
        for (key, buttons) in [(1, 1), (2, 2), (4, 4), (5, 8), (6, 16)] as [(Int32, Int)] {
            held = [key]
            XCTAssertEqual(makePointer().pressedButtons, buttons)
        }
        held = [1, 2, 4, 5, 6]
        XCTAssertEqual(makePointer().pressedButtons, 31)
        held = [3, 8]
        XCTAssertEqual(makePointer().pressedButtons, 0)
    }

    func testSwappedButtonsKeepTheirMeaning() {
        swapped = true
        for (key, buttons) in [(2, 1), (1, 2), (4, 4), (5, 8), (6, 16)] as [(Int32, Int)] {
            held = [key]
            XCTAssertEqual(makePointer().pressedButtons, buttons)
        }
    }

    func testButtonsAreReadEveryTime() {
        let pointer = makePointer()
        held = [1]
        XCTAssertEqual(pointer.pressedButtons, 1)
        swapped = true
        XCTAssertEqual(pointer.pressedButtons, 2)
        held = []
        XCTAssertEqual(pointer.pressedButtons, 0)
    }

    private func monitor(_ path: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int, dpi: Int = 96, taskbar: Int = 0, primary: Bool = false) -> WindowsMonitor {
        WindowsMonitor(devicePath: path, bounds: WindowsRect(left: x, top: y, right: x + width, bottom: y + height),
                       workArea: WindowsRect(left: x, top: y, right: x + width, bottom: y + height - taskbar), dpi: dpi, refreshRate: 60, isPrimary: primary)
    }
}
