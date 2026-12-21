import XCTest
@testable import PlatformServices

final class PlatformWindowWatchTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let first = FakeWindow(), second = FakeWindow()
    private var trace: [String] = []

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        trace = []
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private func makeWatch(_ events: [PlatformWindowEvent] = PlatformWindowEvent.allCases) -> PlatformWindowWatch {
        weak var owner: PlatformWindowWatch?
        let watch = PlatformWindowWatch(events) { [weak self] event in
            guard let self, let state = owner?.state else { return }
            let flags = [state.isKey ? "key" : "", state.isVisible ? "visible" : "", state.isMinimized ? "minimized" : ""]
            self.trace.append("\(event): " + flags.filter { !$0.isEmpty }.joined(separator: " "))
        }
        owner = watch
        return watch
    }

    private func show(_ window: FakeWindow) {
        windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
    }

    func testEveryTransitionReportsTheCurrentState() {
        show(first)
        let watch = makeWatch()
        watch.watch(first)
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true))
        XCTAssertTrue(trace.isEmpty)

        windows.update(first) { $0.isKey = false }
        windows.update(first) { $0.isMinimized = true; $0.isVisible = false }
        windows.update(first) { $0.isMinimized = false }
        windows.update(first) { $0.isVisible = true }
        windows.update(first) { $0.isKey = true }
        windows.update(first) { $0.isKey = true }

        XCTAssertEqual(trace, ["focus: visible", "minimization: minimized", "occlusion: minimized", "minimization: ", "occlusion: visible", "focus: key visible"])
    }

    func testAWatchHearsOnlyTheEventsItAskedFor() {
        show(first)
        let watch = makeWatch([.focus])
        watch.watch(first)
        windows.update(first) { $0.isVisible = false }
        windows.send(.close, to: first)
        XCTAssertTrue(trace.isEmpty)
        windows.update(first) { $0.isKey = false }
        XCTAssertEqual(trace, ["focus: "])
    }

    func testRebindingDropsTheOldWindowAndRepeatedAttachmentKeepsOneToken() {
        show(first)
        show(second)
        let watch = makeWatch()
        watch.watch(first)
        watch.watch(first)
        XCTAssertEqual(windows.observationCount, 1)

        watch.watch(second)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(windows.observationCount(of: second), 1)
        windows.update(first) { $0 = PlatformWindowState() }
        XCTAssertTrue(trace.isEmpty)
        XCTAssertTrue(watch.state.isVisible)
        windows.update(second) { $0.isVisible = false }
        XCTAssertEqual(trace, ["occlusion: key"])
    }

    func testDoubleDetachAndReleaseLeaveNoTokens() {
        show(first)
        var watch: PlatformWindowWatch? = makeWatch()
        watch?.watch(first)
        watch?.watch(nil)
        watch?.watch(nil)
        XCTAssertEqual(windows.observationCount, 0)
        XCTAssertEqual(watch?.state, PlatformWindowState())
        windows.update(first) { $0.isVisible = false }
        XCTAssertTrue(trace.isEmpty)

        watch?.watch(first)
        XCTAssertEqual(windows.observationCount, 1)
        watch = nil
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testDetachingInsideTheCloseCallbackEndsTheObservation() {
        show(first)
        var closed = 0
        weak var owner: PlatformWindowWatch?
        let watch = PlatformWindowWatch(PlatformWindowEvent.allCases) { event in
            closed += event == .close ? 1 : 10
            owner?.watch(nil)
        }
        owner = watch
        watch.watch(first)
        windows.close(first)
        windows.close(first)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testAReleasedWindowLeavesNoStateAndDetachingStillCancels() {
        let watch = makeWatch()
        autoreleasepool {
            let window = FakeWindow()
            show(window)
            watch.watch(window)
            XCTAssertTrue(watch.state.isVisible)
        }
        XCTAssertNil(watch.window)
        XCTAssertEqual(watch.state, PlatformWindowState())
        watch.watch(nil)
        XCTAssertEqual(windows.observationCount, 0)
    }
}
