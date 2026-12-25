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

    func testTheEngineAnswersWithItsReason() {
        let datacenter = addresses("149.154.167.40")
        func ask(_ host: String, _ connection: ProxyServerConnection) -> ProxyCheckResult {
            ProxyCheckWatch.ask(ProxyServerSettings(host: host, port: 1, connection: connection), datacenter: 10_002, at: datacenter)
        }
        XCTAssertEqual(ask("127.0.0.1", .socks5(username: "user", password: "word")), .fails(.unreachable))
        XCTAssertEqual(ask("127.0.0.1", .mtp(secret: Self.key)), .fails(.unreachable))
        XCTAssertEqual(ask("127.0.0.1", .mtp(secret: Data([1]))), .fails(.secret))
        XCTAssertEqual(ask("proxy.invalid", .socks5(username: nil, password: nil)), .fails(.name))
        XCTAssertEqual(ask("proxy.invalid", .web(secret: Self.key, path: "a")), .fails(.name))
        XCTAssertEqual(ProxyCheckWatch.ask(ProxyServerSettings(host: "127.0.0.1", port: 1, connection: .mtp(secret: Self.key)), datacenter: 2, at: addresses()), .fails(.telegram))
    }
}
