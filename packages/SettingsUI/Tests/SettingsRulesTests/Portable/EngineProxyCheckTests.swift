import Foundation
import NetworkPrimitives
@testable import SettingsRules
import TelegramCore
import XCTest

final class EngineProxyCheckTests: XCTestCase {
    private static let key = Data(0 ..< 16)

    private func addresses(_ list: String...) -> MTDatacenterAddressSet {
        MTDatacenterAddressSet(addressList: list.map { MTDatacenterAddress(ip: $0, port: 443, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: nil) })
    }

    func testAProxyIsAskedForAnIPv4AddressWhereThereIsOne() {
        XCTAssertEqual(ProxyCheckWatch.goal(addresses("2001:67c:4e8:f002::a", "149.154.167.40")), "149.154.167.40:443")
        XCTAssertEqual(ProxyCheckWatch.goal(addresses("2001:67c:4e8:f002::a")), "[2001:67c:4e8:f002::a]:443")
        XCTAssertNil(ProxyCheckWatch.goal(addresses()))
    }

    func testTheListOfProxiesAsksTheEngineOfTheApp() { XCTAssertNotNil(ProxyCheckWatch.engine) }

    func testTheEngineAnswersWithItsReasonWithoutAConnection() {
        func ask(_ connection: ProxyServerConnection, datacenter: Int = 10_002, at addresses: MTDatacenterAddressSet) -> ProxyCheckResult {
            ProxyCheckWatch.ask(ProxyServerSettings(host: "127.0.0.1", port: 1, connection: connection), datacenter: datacenter, at: addresses)
        }
        XCTAssertEqual(ask(.mtp(secret: Data([1])), at: addresses("149.154.167.40")), .fails(.secret))
        XCTAssertEqual(ask(.mtp(secret: Self.key), datacenter: 2, at: addresses()), .fails(.telegram))
    }
}
