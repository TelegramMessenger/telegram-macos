@testable import PlatformLinux
import PlatformServices
import XCTest

final class PortalDisplayAwakeTests: XCTestCase {
    private final class FakeBus: PortalInhibitBus {
        var asked: [(token: String, reason: String, reply: (String?) -> Void)] = []
        var losses: [Int: () -> Void] = [:]
        var closed: [String] = []
        var unavailable = false
        private var observed = 0

        func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
            asked.append((token, reason, reply))
            if unavailable { reply(nil) }
        }
        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            observed += 1
            let id = observed
            losses[id] = handler
            return PlatformBlockObservation { [weak self] in self?.losses[id] = nil }
        }
        func close(handle: String) { closed.append(handle) }
        func loseService() { losses.values.forEach { $0() } }
    }

    private let bus = FakeBus()
    private lazy var awake = PortalDisplayAwake(bus: bus)

    func testCancellingClosesTheInhibitionOnce() {
        let request = awake.request(reason: "Video Playing")
        XCTAssertEqual(bus.asked.map(\.reason), ["Video Playing"])
        bus.asked[0].reply("/video")
        XCTAssertEqual(bus.closed, [])
        request.cancel()
        request.cancel()
        XCTAssertEqual(bus.closed, ["/video"])
        XCTAssertTrue(bus.losses.isEmpty)
    }

    func testReleasingTheRequestClosesTheInhibition() {
        var request: PlatformObservation? = awake.request(reason: "Group Call")
        XCTAssertNotNil(request)
        bus.asked[0].reply("/call")
        request = nil
        XCTAssertEqual(bus.closed, ["/call"])
    }

    func testAHandleThatArrivesAfterCancellingIsClosed() {
        awake.request(reason: "Video Playing").cancel()
        XCTAssertEqual(bus.closed, [])
        bus.asked[0].reply("/late")
        XCTAssertEqual(bus.closed, ["/late"])
    }

    func testRequestsAreIndependent() {
        let video = awake.request(reason: "Video Playing")
        let call = awake.request(reason: "Group Call")
        XCTAssertNotEqual(bus.asked[0].token, bus.asked[1].token)
        bus.asked[1].reply("/call")
        bus.asked[0].reply("/video")
        video.cancel()
        XCTAssertEqual(bus.closed, ["/video"])
        call.cancel()
        XCTAssertEqual(bus.closed, ["/video", "/call"])
    }

    func testAHeldRequestAsksAgainWhenThePortalIsLost() {
        let request = awake.request(reason: "Video Playing")
        bus.asked[0].reply("/first")
        bus.loseService()
        XCTAssertEqual(bus.asked.map(\.reason), ["Video Playing", "Video Playing"])
        XCTAssertNotEqual(bus.asked[0].token, bus.asked[1].token)
        bus.asked[1].reply("/second")
        request.cancel()
        XCTAssertEqual(bus.closed, ["/second"])
        bus.loseService()
        XCTAssertEqual(bus.asked.count, 2)
    }

    func testAMissingPortalIsNotAskedInALoop() {
        let request = awake.request(reason: "Video Playing")
        bus.loseService()
        bus.asked[0].reply(nil)
        bus.loseService()
        XCTAssertEqual(bus.asked.count, 1)
        request.cancel()
        XCTAssertEqual(bus.closed, [])
    }

    private var retries: [(delay: TimeInterval, fire: () -> Void)] = []
    private lazy var player = PortalDisplayAwake(bus: bus) { [weak self] in self?.retries.append(($0, $1)) }

    func testAPlaybackRequestSurvivesASlowRestart() throws {
        let request = player.request(reason: "Video Playing")
        bus.asked[0].reply("/first")
        bus.loseService()
        bus.loseService()
        XCTAssertEqual(bus.asked.count, 2)
        XCTAssertTrue(retries.isEmpty)
        bus.asked[1].reply(nil)
        bus.loseService()
        XCTAssertEqual(bus.asked.count, 2)
        XCTAssertEqual(retries.map(\.delay), [1])
        try XCTUnwrap(retries.first).fire()
        XCTAssertEqual(bus.asked.map(\.reason), Array(repeating: "Video Playing", count: 3))
        XCTAssertEqual(Set(bus.asked.map(\.token)).count, 3)
        bus.asked.last?.reply("/second")
        request.cancel()
        request.cancel()
        XCTAssertEqual(bus.closed, ["/second"])
        XCTAssertTrue(bus.losses.isEmpty)
    }

    func testOnlyTheCurrentRecoveryCanAskAgain() throws {
        let request = player.request(reason: "Group Call")
        bus.asked[0].reply("/first")
        bus.loseService()
        bus.asked.last?.reply("/immediate")
        XCTAssertTrue(retries.isEmpty)
        bus.loseService()
        bus.asked.last?.reply(nil)
        let old = try XCTUnwrap(retries.first).fire
        old()
        bus.asked.last?.reply("/second")
        bus.loseService()
        bus.asked.last?.reply(nil)
        XCTAssertEqual(retries.count, 2)
        old()
        XCTAssertEqual(bus.asked.count, 5)
        retries.last?.fire()
        XCTAssertEqual(bus.asked.count, 6)
        request.cancel()
        bus.asked.last?.reply("/late")
        XCTAssertEqual(bus.closed, ["/late"])
    }

    func testAnUnavailablePortalIsRetriedOnlyOnceAfterAHold() {
        var delays: [TimeInterval] = []
        let provider = PortalDisplayAwake(bus: bus) { delay, fire in
            delays.append(delay)
            if delays.count == 1 { fire() }
        }
        let call = provider.request(reason: "Group Call")
        bus.asked[0].reply("/first")
        bus.unavailable = true
        bus.loseService()
        let video = provider.request(reason: "Video Playing")
        bus.loseService()
        XCTAssertEqual(delays, [1])
        XCTAssertEqual(bus.asked.map(\.reason), ["Group Call", "Group Call", "Group Call", "Video Playing"])
        call.cancel()
        video.cancel()
        XCTAssertEqual(bus.closed, [])
    }

    func testCancellingOnePendingRetryLeavesTheOtherAlone() {
        let call = player.request(reason: "Group Call")
        let video = player.request(reason: "Video Playing")
        bus.asked[0].reply("/call")
        bus.asked[1].reply("/video")
        bus.unavailable = true
        bus.loseService()
        XCTAssertEqual(retries.count, 2)
        call.cancel()
        bus.unavailable = false
        retries.forEach { $0.fire() }
        XCTAssertEqual(bus.asked.count, 5)
        XCTAssertEqual(bus.asked.last?.reason, "Video Playing")
        bus.asked.last?.reply("/resumed")
        video.cancel()
        XCTAssertEqual(bus.closed, ["/resumed"])
    }

    func testTheTimerDoesNotKeepTheRequestOrBusAlive() throws {
        weak var observed: FakeBus?
        var retry: (() -> Void)?
        func schedule() {
            let temporary = FakeBus()
            observed = temporary
            let provider = PortalDisplayAwake(bus: temporary) { _, fire in retry = fire }
            let request = provider.request(reason: "Video Playing")
            withExtendedLifetime(request) {
                temporary.asked[0].reply("/first")
                temporary.loseService()
                temporary.asked.last?.reply(nil)
            }
        }
        schedule()
        let fire = try XCTUnwrap(retry)
        XCTAssertNil(observed)
        fire()
    }

    func testTheApplicationHoldsTheDisplayThroughThePortal() {
        let app = LinuxApplication(host: LinuxApplicationTests.Host(), displayAwake: awake)
        let request = app.keepDisplayAwake(reason: "Video Playing")
        bus.asked[0].reply("/video")
        request?.cancel()
        XCTAssertEqual(bus.closed, ["/video"])
        XCTAssertNil(LinuxApplication(host: LinuxApplicationTests.Host()).keepDisplayAwake(reason: "Video Playing"))
    }
}
