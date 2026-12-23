import XCTest
@testable import PlatformServices

final class PlatformWindowHitTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let first = FakeWindow(), second = FakeWindow()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private func show(_ window: FakeWindow, _ frame: CGRect) {
        windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        windows.bringToFront(window, frame: frame)
    }

    private func hit(_ x: CGFloat, _ y: CGFloat) -> PlatformWindowHit? {
        Platform.current.application.windowHit(at: CGPoint(x: x, y: y))
    }

    func testAHitNamesTheWindowAndTheLocalPoint() {
        XCTAssertNil(hit(150, 380))
        show(first, CGRect(x: 100, y: 100, width: 400, height: 300))

        let found = hit(150, 380)
        XCTAssertTrue(found?.window === first)
        XCTAssertEqual(found?.point, CGPoint(x: 50, y: 280))
        XCTAssertNil(hit(50, 50))
        XCTAssertNil(hit(150, 450))
        XCTAssertNil(hit(550, 300))
    }

    func testOverlappingWindowsAnswerForTheTopOne() {
        show(first, CGRect(x: 0, y: 0, width: 400, height: 400))
        show(second, CGRect(x: 200, y: 200, width: 400, height: 400))

        XCTAssertTrue(hit(300, 300)?.window === second)
        XCTAssertEqual(hit(300, 300)?.point, CGPoint(x: 100, y: 100))
        XCTAssertTrue(hit(100, 100)?.window === first)
        XCTAssertEqual(hit(100, 100)?.point, CGPoint(x: 100, y: 100))

        windows.bringToFront(first, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        XCTAssertTrue(hit(300, 300)?.window === first)
        XCTAssertEqual(hit(300, 300)?.point, CGPoint(x: 300, y: 300))
        XCTAssertTrue(hit(500, 500)?.window === second)
    }

    func testAForeignWindowOnTopIsNotAMatch() {
        show(first, CGRect(x: 0, y: 0, width: 400, height: 400))
        windows.bringForeignToFront(frame: CGRect(x: 100, y: 100, width: 100, height: 100))

        XCTAssertNil(hit(150, 150))
        XCTAssertTrue(hit(50, 50)?.window === first)
        XCTAssertTrue(hit(250, 250)?.window === first)
    }

    func testHiddenAndClosedWindowsAreSkipped() {
        show(first, CGRect(x: 0, y: 0, width: 400, height: 400))
        show(second, CGRect(x: 200, y: 200, width: 400, height: 400))

        windows.update(second) { $0 = PlatformWindowState(isMinimized: true, isOrderedIn: true) }
        XCTAssertTrue(hit(300, 300)?.window === first)
        XCTAssertNil(hit(500, 500))

        windows.update(second) { $0.isMinimized = false; $0.isVisible = true }
        XCTAssertTrue(hit(500, 500)?.window === second)

        windows.close(second)
        XCTAssertTrue(hit(300, 300)?.window === first)
        XCTAssertNil(hit(500, 500))

        windows.close(first)
        XCTAssertNil(hit(300, 300))
    }

    func testASecondDisplayWithANegativeOriginKeepsLocalCoordinates() {
        show(first, CGRect(x: -1920, y: 200, width: 800, height: 600))
        show(second, CGRect(x: 0, y: 0, width: 1440, height: 900))

        let left = hit(-1800, 500)
        XCTAssertTrue(left?.window === first)
        XCTAssertEqual(left?.point, CGPoint(x: 120, y: 300))
        XCTAssertTrue(hit(100, 100)?.window === second)
        XCTAssertEqual(hit(100, 100)?.point, CGPoint(x: 100, y: 100))
        XCTAssertNil(hit(-1921, 500))
        XCTAssertNil(hit(-1100, 500))
        XCTAssertNil(hit(-1800, 100))
    }

    func testAReleasedWindowIsNotRetainedOrHit() {
        weak var released: FakeWindow?
        autoreleasepool {
            let window = FakeWindow()
            released = window
            show(window, CGRect(x: 0, y: 0, width: 100, height: 100))
            XCTAssertTrue(hit(50, 50)?.window === window)
        }
        XCTAssertNil(released)
        XCTAssertNil(hit(50, 50))
    }
}
