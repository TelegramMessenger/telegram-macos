import PlatformLinux
import PlatformServices
import XCTest

final class PortalDisplayAwakeTests: XCTestCase {
    private final class FakeBus: PortalInhibitBus {
        var asked: [(token: String, reason: String, reply: (String?) -> Void)] = []
        var losses: [Int: () -> Void] = [:]
        var closed: [String] = []
        private var observed = 0

        func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
            asked.append((token, reason, reply))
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

    func testTheApplicationHoldsTheDisplayThroughThePortal() {
        let app = LinuxApplication(host: LinuxApplicationTests.Host(), displayAwake: awake)
        let request = app.keepDisplayAwake(reason: "Video Playing")
        bus.asked[0].reply("/video")
        request?.cancel()
        XCTAssertEqual(bus.closed, ["/video"])
        XCTAssertNil(LinuxApplication(host: LinuxApplicationTests.Host()).keepDisplayAwake(reason: "Video Playing"))
    }
}
