import PlatformServices
import PlatformWindows
import XCTest

final class WindowsNetworkTests: XCTestCase {
    private final class FakeSource: WindowsNetworkSource {
        var state: WindowsNetworkState?
        var changed: (() -> Void)?

        func currentNetworkState() -> WindowsNetworkState? { state }
        func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    private let source = FakeSource()
    private let queue = DispatchQueue(label: "windows")
    private var paths: [PlatformNetworkPath] = []

    private func observe() -> PlatformObservation {
        WindowsNetwork(source: source).observePath(on: queue) { [unowned self] in self.paths.append($0) }
    }

    private func reported() -> [PlatformNetworkPath] {
        queue.sync {}
        return queue.sync { paths }
    }

    private func path(connectivity: UInt32, cost: UInt32) -> PlatformNetworkPath? {
        paths = []
        source.state = WindowsNetworkState(connectivity: .init(rawValue: connectivity), cost: .init(rawValue: cost))
        let observation = observe()
        defer { observation.cancel() }
        return reported().last
    }

    func testARoutedNetworkIsAConnection() {
        for connected in [0x20, 0x40, 0x200, 0x400, 0x440, 0x41] as [UInt32] {
            XCTAssertEqual(path(connectivity: connected, cost: 1)?.isConnected, true, String(connected, radix: 16))
        }
        for alone in [0, 0x1, 0x2, 0x3, 0x10, 0x100, 0x110] as [UInt32] {
            XCTAssertEqual(path(connectivity: alone, cost: 1)?.isConnected, false, String(alone, radix: 16))
        }
    }

    func testALimitedPlanRoamingOrAnExceededLimitCostsMoney() {
        for metered in [0x2, 0x4, 0x10000, 0x40000, 0x80002] as [UInt32] {
            XCTAssertEqual(path(connectivity: 0x40, cost: metered)?.isMetered, true, String(metered, radix: 16))
        }
        for free in [0, 0x1, 0x20001] as [UInt32] {
            XCTAssertEqual(path(connectivity: 0x40, cost: free)?.isMetered, false, String(free, radix: 16))
        }
    }

    func testAnotherAddressIsAnotherNetwork() {
        let cable = Data([10, 0, 0, 2]), radio = Data([192, 168, 1, 7])
        var address = cable
        source.state = WindowsNetworkState(connectivity: .ipv4Internet, cost: [])
        let observation = WindowsNetwork(source: source) { address }.observePath(on: queue) { [unowned self] in self.paths.append($0) }
        defer { observation.cancel() }
        for next in [cable, cable, radio] {
            queue.sync { address = next }
            source.changed?()
            _ = reported()
        }
        XCTAssertEqual(reported().map(\.address), [cable, radio])
    }

    func testChangesAreReadAgainAndOnlyDifferencesReported() {
        source.state = WindowsNetworkState(connectivity: .ipv4Internet, cost: [])
        let observation = observe()
        XCTAssertEqual(reported(), [PlatformNetworkPath(isConnected: true, isMetered: false)])
        source.changed?()
        XCTAssertEqual(reported().count, 1)
        source.state = nil
        source.changed?()
        XCTAssertEqual(reported().last, .unknown)
        observation.cancel()
        XCTAssertNil(source.changed)
    }
}
