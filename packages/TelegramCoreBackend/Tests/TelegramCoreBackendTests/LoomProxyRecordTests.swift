import Foundation
import LoomCore
import LoomTelegramAPI
import MtProtoKit
import TelegramCore
import XCTest
@testable import TelegramCoreBackend

final class LoomProxyRecordTests: XCTestCase {
    private func roundTrip(_ server: ProxyServerSettings) -> ProxyServerSettings? {
        let record = LoomAppDataAccountBackend.proxyServerRecord(server)
        return LoomAppData.proxyServer(record).flatMap(LoomAppDataAccountBackend.proxyServer)
    }

    func testOfferedServersComeBackUnchangedFromTheDocument() throws {
        let socks = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: "sam", password: "pw"))
        XCTAssertEqual(roundTrip(socks), socks)
        let plain = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: nil, password: nil))
        XCTAssertEqual(roundTrip(plain), plain)
        let secret = try XCTUnwrap(MTProxySecret.parse("dd00112233445566778899aabbccddeeff")?.serialize())
        let mtp = ProxyServerSettings(host: "proxy.example", port: 443, connection: .mtp(secret: secret))
        XCTAssertEqual(roundTrip(mtp), mtp)
        let marked = Data([0x70] + Array(repeating: UInt8(0x11), count: 16))
        let web = ProxyServerSettings(host: "proxy.example", port: 443, connection: .web(secret: marked, path: "relay"))
        XCTAssertEqual(roundTrip(web), web)
        guard case let .record(fields) = LoomAppDataAccountBackend.proxyServerRecord(web) else { return XCTFail() }
        XCTAssertEqual(fields["address"], .string("proxy.example/relay"))
    }
}
