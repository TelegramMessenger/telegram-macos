import XCTest
import ImageDecodeXPC
import ImageDecodeCore
@testable import ImageDecodeServer

final class ImageDecodeIdleExitTests: XCTestCase {
    func testIdleExitDeadlineVisibilityActiveRequestsAndClosedSession() {
        var now: TimeInterval = 0, exits = 0
        let basic = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        now = 29.99; basic.check(); XCTAssertEqual(exits, 0)
        now = 30; basic.check(); basic.check(); XCTAssertEqual(exits, 1)

        now = 0; exits = 0
        let visible = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        let first = UUID(), second = UUID()
        visible.setVisible(true, owner: first); visible.setVisible(true, owner: second)
        now = 60; visible.check(); visible.setVisible(false, owner: first)
        now = 120; visible.check(); XCTAssertEqual(exits, 0)
        visible.setVisible(false, owner: second)
        now = 149.99; visible.check(); XCTAssertEqual(exits, 0)
        now = 150; visible.check(); XCTAssertEqual(exits, 1)

        now = 0; exits = 0
        let active = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        var activity: ImageDecodeIdleExit.Activity? = active.beginRequest()
        now = 60; active.check(); XCTAssertEqual(exits, 0)
        activity?.finish(); activity?.finish(); activity = nil
        now = 89.99; active.check(); XCTAssertEqual(exits, 0)
        now = 90; active.check(); XCTAssertEqual(exits, 1)

        now = 0; exits = 0
        let sessionIdle = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        let session = ImageDecodeSession(sandboxed: true, idle: sessionIdle)
        session.setVisibleConsumer(true)
        now = 60; sessionIdle.check(); XCTAssertEqual(exits, 0)
        session.close(); session.setVisibleConsumer(true)
        now = 90; session.ping { XCTAssertTrue($0) }; sessionIdle.check()
        XCTAssertEqual(exits, 1)
    }

    func testOutputBudgetAndScaledSVGDimensions() throws {
        let budget = ImageDecodeOutputBudget(maximumBytes: 128)
        let large = budget.reserve(bytes: 80)
        XCTAssertNotNil(large)
        XCTAssertNil(budget.reserve(bytes: 80))
        let small = budget.reserve(bytes: 16)
        XCTAssertNotNil(small)
        XCTAssertNil(budget.reserve(bytes: 33))
        large?.release()
        let another = budget.reserve(bytes: 80)
        XCTAssertNotNil(another)
        small?.release(); another?.release()
        XCTAssertNotNil(budget.reserve(bytes: 128))

        let source = Data("<svg width=\"10\" height=\"10\"><path d=\"M0 0H10V10H0Z\" fill=\"black\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 128, format: .svg)
        options.size = CGSize(width: 20, height: 10); options.scale = 2; options.foregroundRGBA = [1, 0, 0, 1]
        let reply = try XCTUnwrap(ImageDecodeEngine.decode(source, options: options))
        let result = try XCTUnwrap(ImageDecodeResult(surface: reply.0, pixels: reply.1, metadata: reply.2))
        XCTAssertEqual(result.image?.width, 40)
        XCTAssertEqual(result.image?.height, 20)
    }

    func testIdleExitAndWatchdogTimersStayQuietWhenIdleAndFireWhenTriggered() {
        let exited = expectation(description: "idle exit fires once")
        let idle = ImageDecodeIdleExit(timeout: 0.05, terminate: { exited.fulfill() })
        let window = UUID()
        idle.setVisible(true, owner: window); idle.start()
        Thread.sleep(forTimeInterval: 0.14)
        XCTAssertEqual(idle.timerFireCount, 0)
        let activity = idle.beginRequest()
        idle.setVisible(false, owner: window)
        Thread.sleep(forTimeInterval: 0.14)
        XCTAssertEqual(idle.timerFireCount, 0)
        activity.finish()
        wait(for: [exited], timeout: 1)
        XCTAssertEqual(idle.timerFireCount, 1)

        let expired = expectation(description: "blocked request expires")
        let done = DispatchSemaphore(value: 0)
        let watchdog = ImageDecodeWatchdog(limit: 0.05, terminate: { expired.fulfill(); done.signal() })
        watchdog.start()
        Thread.sleep(forTimeInterval: 1.15)
        XCTAssertEqual(watchdog.timerFireCount, 0)
        watchdog.guarded(marker: nil) {}
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(watchdog.timerFireCount, 0)
        DispatchQueue.global().async { watchdog.guarded(marker: nil) { _ = done.wait(timeout: .now() + 1) } }
        wait(for: [expired], timeout: 1)
    }
}
