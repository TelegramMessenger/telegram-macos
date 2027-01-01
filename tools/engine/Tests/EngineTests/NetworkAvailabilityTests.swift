import Foundation
import NetworkPrimitives
import PlatformServices
import XCTest

final class NetworkAvailabilityTests: XCTestCase, MTNetworkAvailabilityDelegate {
    private final class Network: PlatformNetwork {
        private(set) var report: ((PlatformNetworkPath) -> Void)?

        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            report = { path in queue.sync { handler(path) } }
            return PlatformBlockObservation { [weak self] in self?.report = nil }
        }
    }

    private final class Session: DesktopSessionSource {
        let isScreenLocked: Bool? = nil
        private(set) var send: [PlatformWorkspaceEvent: () -> Void] = [:]

        func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
            send[event] = handler
            return PlatformBlockObservation {}
        }
    }

    private let network = Network(), session = Session()
    private let cable = PlatformNetworkPath(isConnected: true, isMetered: false, address: Data([10, 0, 0, 2]))
    private let phone = PlatformNetworkPath(isConnected: true, isMetered: true, address: Data([172, 20, 10, 2]))
    private let none = PlatformNetworkPath(isConnected: false, isMetered: false)
    private var heard: [Bool] = [], renewals = 0

    override func setUp() {
        Platform.install(Platform.headless(workspace: DesktopWorkspace(base: Platform.headless().workspace, sessionEvents: session), network: network))
    }

    override func tearDown() { Platform.install(Platform.headless()) }

    func networkAvailabilityChanged(_ networkAvailability: MTNetworkAvailability!, networkIsAvailable: Bool) {
        heard.append(networkIsAvailable)
        XCTAssertEqual(renewals, heard.filter { $0 }.count, "the WEB proxy hears of a network before the engine")
    }

    private func hear(_ paths: PlatformNetworkPath..., then next: () -> Void = {}) -> [Bool] {
        (heard, renewals) = ([], 0)
        let availability = MTNetworkAvailability(delegate: self) { self.renewals += 1 }
        paths.forEach { network.report?($0) }
        next()
        return withExtendedLifetime(availability) { heard }
    }

    func testTheEngineHearsOfALostNetworkAndOfItsReturn() {
        XCTAssertEqual(hear(.unknown, cable, none, cable), [false, true])
        XCTAssertEqual(hear(none, phone), [false, true])
        XCTAssertEqual(hear(cable, none, none, phone), [false, true])
    }

    func testTheEngineHearsWhenAnotherNetworkTakesThePlace() {
        XCTAssertEqual(hear(.unknown, cable, phone), [true])
        XCTAssertEqual(hear(cable, phone, cable), [true, true])
        XCTAssertEqual(hear(cable, .unknown, phone), [true])
    }

    func testAnUnknownStateNeverStopsTheEngine() {
        XCTAssertEqual(hear(.unknown), [])
        XCTAssertEqual(hear(cable, .unknown, cable), [])
        XCTAssertEqual(hear(cable, PlatformNetworkPath(isConnected: true, isMetered: true, address: cable.address)), [])
        XCTAssertEqual(hear(none, .unknown), [false, true])
    }

    func testAnAddressOutweighsASystemThatSaysNothingIsThere() {
        let unmanaged = PlatformNetworkPath(isConnected: false, isMetered: false, address: cable.address)
        XCTAssertEqual(hear(unmanaged, cable, unmanaged), [])
        XCTAssertEqual(hear(cable, none, unmanaged, cable), [false, true])
        XCTAssertEqual(hear(unmanaged, PlatformNetworkPath(isConnected: false, isMetered: false, address: phone.address)), [true])
    }

    func testTheEngineStartsItsConnectionsAnewAfterSleep() {
        for (path, afterSleep) in [(cable, [true]), (none, [])] {
            _ = hear(path) {
                for (isAsleep, expected) in [(true, []), (false, afterSleep)] {
                    (heard, renewals) = ([], 0)
                    session.send[isAsleep ? .willSleep : .didWake]?()
                    network.report?(path)
                    XCTAssertEqual(heard, expected, "asleep: \(isAsleep)")
                }
            }
        }
    }

    func testNothingIsFollowedAfterTheEngine() {
        XCTAssertEqual(hear(cable), [])
        XCTAssertNil(network.report)
    }
}
