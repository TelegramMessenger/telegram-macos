import XCTest
@testable import PlatformServices

final class PlatformNamedWindowTests: XCTestCase {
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

    private func has(_ name: String) -> Bool {
        Platform.current.application.hasWindow(named: name)
    }

    func testAWindowIsFoundOnlyByItsOwnName() {
        XCTAssertFalse(has("reactions"))
        windows.setName("reactions", of: first)
        XCTAssertTrue(has("reactions"))
        XCTAssertFalse(has("volume"))
        XCTAssertFalse(has(""))
    }

    func testAWindowThatWasNeverNamedMatchesNothing() {
        windows.update(first) { $0.isVisible = true; $0.isOrderedIn = true }
        XCTAssertFalse(has("reactions"))
        XCTAssertFalse(has(""))
    }

    func testTheNameStaysUntilTheLastWindowWithItCloses() {
        windows.setName("reactions", of: first)
        windows.setName("reactions", of: second)
        windows.close(first)
        XCTAssertTrue(has("reactions"))
        windows.close(second)
        XCTAssertFalse(has("reactions"))
    }

    func testRenamingMovesTheMatch() {
        windows.setName("reactions", of: first)
        windows.setName("volume", of: first)
        XCTAssertFalse(has("reactions"))
        XCTAssertTrue(has("volume"))
    }

    func testAReleasedWindowIsNotRetainedOrMatched() {
        weak var released: FakeWindow?
        autoreleasepool {
            let window = FakeWindow()
            released = window
            windows.setName("reactions", of: window)
            XCTAssertTrue(has("reactions"))
        }
        XCTAssertNil(released)
        XCTAssertFalse(has("reactions"))
    }
}
