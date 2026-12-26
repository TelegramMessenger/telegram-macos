import XCTest
@testable import PlatformServices

class HeadlessWindowTestCase: XCTestCase {
    final class FakeWindow {}

    var previous: PlatformServicing!
    var windows: HeadlessWindows!
    let first = FakeWindow(), second = FakeWindow()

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
}

final class PlatformKeyWindowTests: HeadlessWindowTestCase {

    private var key: AnyObject? { Platform.current.application.keyWindow }

    func testNoWindowIsKeyUntilOneBecomesKey() {
        XCTAssertNil(key)
        windows.update(first) { $0.isVisible = true; $0.isOrderedIn = true }
        XCTAssertNil(key)
        windows.update(first) { $0.isKey = true }
        XCTAssertTrue(key === first)
    }

    func testTheKeyWindowFollowsFocusAndClosing() {
        windows.update(first) { $0.isKey = true }
        windows.update(first) { $0.isKey = false }
        windows.update(second) { $0.isKey = true }
        XCTAssertTrue(key === second)

        windows.close(second)
        XCTAssertNil(key)
    }

    func testAReleasedKeyWindowIsNotRetained() {
        weak var released: FakeWindow?
        autoreleasepool {
            let window = FakeWindow()
            released = window
            windows.update(window) { $0.isKey = true }
            XCTAssertTrue(key === window)
        }
        XCTAssertNil(released)
        XCTAssertNil(key)
    }
}
