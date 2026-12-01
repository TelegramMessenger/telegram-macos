import XCTest
import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeIdleExitTests: XCTestCase {
    func testIdleExitRunsOnceAfterTheDeadline() {
        var now: TimeInterval = 0
        var exits = 0
        let idle = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        now = 29.99
        idle.check()
        XCTAssertEqual(exits, 0)
        now = 30
        idle.check()
        idle.check()
        XCTAssertEqual(exits, 1)
    }

    func testEveryVisibleConnectionMustReleaseBeforeIdleExit() {
        var now: TimeInterval = 0
        var exits = 0
        let idle = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        let first = UUID(), second = UUID()
        idle.setVisible(true, owner: first)
        idle.setVisible(true, owner: second)
        now = 60
        idle.check()
        idle.setVisible(false, owner: first)
        now = 120
        idle.check()
        XCTAssertEqual(exits, 0)
        idle.setVisible(false, owner: second)
        now = 149.99
        idle.check()
        XCTAssertEqual(exits, 0)
        now = 150
        idle.check()
        XCTAssertEqual(exits, 1)
    }

    func testQueuedOrActiveRequestsSuspendIdleExitUntilCompletion() {
        var now: TimeInterval = 0
        var exits = 0
        let idle = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        var activity: ImageDecodeIdleExit.Activity? = idle.beginRequest()
        now = 60
        idle.check()
        XCTAssertEqual(exits, 0)
        activity?.finish()
        activity?.finish()
        activity = nil
        now = 89.99
        idle.check()
        XCTAssertEqual(exits, 0)
        now = 90
        idle.check()
        XCTAssertEqual(exits, 1)
    }

    func testClosedSessionReleasesVisibilityAndPingDoesNotPreventExit() {
        var now: TimeInterval = 0
        var exits = 0
        let idle = ImageDecodeIdleExit(timeout: 30, clock: { now }, terminate: { exits += 1 })
        let session = ImageDecodeSession(sandboxed: true, idle: idle)
        session.setVisibleConsumer(true)
        now = 60
        idle.check()
        XCTAssertEqual(exits, 0)
        session.close()
        session.setVisibleConsumer(true)
        now = 90
        session.ping { XCTAssertTrue($0) }
        idle.check()
        XCTAssertEqual(exits, 1)
    }

    func testOutputBudgetAdmitsSmallRequestsPastALargeWaiter() {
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
        small?.release()
        another?.release()
        XCTAssertNotNil(budget.reserve(bytes: 128))
    }

    func testSvgUsesRequestedScaledPixelDimensions() throws {
        let source = Data("<svg width=\"10\" height=\"10\"><path d=\"M0 0H10V10H0Z\" fill=\"black\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 128, format: .svg)
        options.size = CGSize(width: 20, height: 10)
        options.scale = 2
        options.foregroundRGBA = [1, 0, 0, 1]
        let reply = try XCTUnwrap(ImageDecodeEngine.decode(source, options: options))
        let result = try XCTUnwrap(ImageDecodeResult(surface: reply.0, pixels: reply.1, metadata: reply.2))
        XCTAssertEqual(result.image?.width, 40)
        XCTAssertEqual(result.image?.height, 20)
    }
}
