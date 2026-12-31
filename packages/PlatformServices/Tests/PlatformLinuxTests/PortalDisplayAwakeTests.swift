@testable import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class PortalDisplayAwakeTests: XCTestCase {
    private final class FakeBus: PortalInhibitBus {
        var asked: [(token: String, reason: String, reply: (String?) -> Void)] = []
        let losses = Listeners<() -> Void>()
        var closed: [String] = []

        func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
            asked.append((token, reason, reply))
        }
        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation { losses.add(handler) }
        func close(handle: String) { closed.append(handle) }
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

    func testTheApplicationHoldsTheDisplayThroughThePortal() {
        let app = LinuxApplication(host: LinuxApplicationTests.Host(), displayAwake: awake)
        let request = app.keepDisplayAwake(reason: "Video Playing")
        bus.asked[0].reply("/video")
        request?.cancel()
        XCTAssertEqual(bus.closed, ["/video"])
        XCTAssertNil(LinuxApplication(host: LinuxApplicationTests.Host()).keepDisplayAwake(reason: "Video Playing"))
    }
}
