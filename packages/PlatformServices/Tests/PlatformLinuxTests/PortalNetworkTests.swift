import PlatformLinux
import PlatformServices
import XCTest

final class PortalNetworkTests: XCTestCase {
    private final class FakeBus: PortalNetworkBus {
        var replies: [(PortalNetworkStatus?) -> Void] = []
        var changed: (() -> Void)?

        func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { replies.append(reply) }
        func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    private let bus = FakeBus()
    private let queue = DispatchQueue(label: "portal")
    private var paths: [PlatformNetworkPath] = []
    private var observation: PlatformObservation?
    private let wifi = PortalNetworkStatus(isAvailable: true, isMetered: false, connectivity: 4)

    override func setUp() {
        observation = PortalNetwork(bus: bus).observePath(on: queue) { [unowned self] in self.paths.append($0) }
    }

    private func reported() -> [PlatformNetworkPath] { queue.sync { paths } }

    func testStatusesMapToPaths() {
        let cases: [(PortalNetworkStatus, connected: Bool, metered: Bool)] = [
            (wifi, true, false),
            (.init(isAvailable: true, isMetered: true, connectivity: 4), true, true),
            (.init(isAvailable: true, isMetered: false, connectivity: 3), true, false),
            (.init(isAvailable: true, isMetered: true, connectivity: 2), true, true),
            (.init(isAvailable: true, isMetered: false, connectivity: 1), false, false),
            (.init(isAvailable: false, isMetered: true, connectivity: 4), false, true),
        ]
        for (status, connected, metered) in cases {
            bus.changed?()
            bus.replies.last?(status)
            XCTAssertEqual(reported().last, PlatformNetworkPath(isConnected: connected, isMetered: metered), "\(status)")
        }
    }

    func testAChangeAsksAgainAndALateAnswerIsIgnored() {
        XCTAssertEqual(bus.replies.count, 1)
        bus.changed?()
        XCTAssertEqual(bus.replies.count, 2)
        bus.replies[1](PortalNetworkStatus(isAvailable: true, isMetered: true, connectivity: 4))
        bus.replies[0](wifi)
        XCTAssertEqual(reported(), [PlatformNetworkPath(isConnected: true, isMetered: true)])
    }

    func testAMissingPortalLeavesTheConnectionUnknown() {
        bus.replies[0](wifi)
        XCTAssertEqual(reported().count, 1)
        bus.changed?()
        bus.replies[1](nil)
        XCTAssertEqual(reported().last, .unknown)
    }

    func testAnotherAddressIsAnotherNetwork() {
        let cable = Data([10, 0, 0, 2]), radio = Data([192, 168, 1, 7])
        var address = cable
        observation = nil
        observation = PortalNetwork(bus: bus) { address }.observePath(on: queue) { [unowned self] in self.paths.append($0) }
        for (next, isAvailable) in [(cable, true), (cable, true), (radio, true), (radio, false)] {
            address = next
            bus.replies.last?(PortalNetworkStatus(isAvailable: isAvailable, isMetered: false, connectivity: 4))
            _ = reported()
            bus.changed?()
        }
        XCTAssertEqual(reported().map(\.address), [cable, radio, radio])
        XCTAssertEqual(reported().map(\.isConnected), [true, true, false])
    }

    func testCancellingStopsListening() {
        observation?.cancel()
        XCTAssertNil(bus.changed)
        bus.replies[0](wifi)
        XCTAssertEqual(reported(), [])
    }
}
