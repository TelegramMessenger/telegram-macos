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

    private let network = Network()
    private let cable = PlatformNetworkPath(isConnected: true, isMetered: false, address: Data([10, 0, 0, 2]))
    private let phone = PlatformNetworkPath(isConnected: true, isMetered: true, address: Data([172, 20, 10, 2]))
    private let none = PlatformNetworkPath(isConnected: false, isMetered: false)
    private var heard: [Bool] = []

    override func setUp() { Platform.install(Platform.headless(network: network)) }

    override func tearDown() { Platform.install(Platform.headless()) }

    func networkAvailabilityChanged(_ networkAvailability: MTNetworkAvailability!, networkIsAvailable: Bool) { heard.append(networkIsAvailable) }

    private func hear(_ paths: PlatformNetworkPath...) -> [Bool] {
        heard = []
        let availability = MTNetworkAvailability(delegate: self)
        paths.forEach { network.report?($0) }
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

    func testNothingIsFollowedAfterTheEngine() {
        XCTAssertEqual(hear(cable), [])
        XCTAssertNil(network.report)
    }
}
