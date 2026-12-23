import PlatformLinux
import PlatformServices
import XCTest

final class LinuxNetworkManagerBusTests: XCTestCase {
    func testNetworkManagerPaths() {
        var properties: [String: UInt32]?
        var signal: ((LinuxNetworkManagerBus.Change) -> Void)?
        let bus = LinuxNetworkManagerBus(readProperties: { $0(properties) }, observe: { handler in
            signal = handler
            return PlatformBlockObservation { signal = nil }
        })
        let queue = DispatchQueue(label: "network-manager")
        var paths: [PlatformNetworkPath] = []
        let observation = PortalNetwork(bus: bus).observePath(on: queue) { paths.append($0) }
        func reported() -> [PlatformNetworkPath] { queue.sync { paths } }
        XCTAssertEqual(reported(), [.unknown])

        properties = ["State": 50, "Metered": 2]
        signal?(.properties(changed: ["Version"], invalidated: []))
        XCTAssertEqual(reported(), [.unknown])
        signal?(.properties(changed: ["State"], invalidated: []))
        XCTAssertEqual(reported().last, PlatformNetworkPath(isConnected: false, isMetered: false))

        properties = ["State": 60, "Metered": 3]
        signal?(.properties(changed: ["State"], invalidated: []))
        XCTAssertEqual(reported().last, PlatformNetworkPath(isConnected: true, isMetered: true))
        properties = ["State": 70, "Metered": 4]
        signal?(.properties(changed: [], invalidated: ["Metered"]))
        XCTAssertEqual(reported().last, PlatformNetworkPath(isConnected: true, isMetered: false))

        properties = nil
        signal?(.owner)
        XCTAssertEqual(reported().last, .unknown)
        observation.cancel()
        XCTAssertNil(signal)
    }
}
