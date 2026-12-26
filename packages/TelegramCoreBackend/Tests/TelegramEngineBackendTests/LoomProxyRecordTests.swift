import Foundation
import PeerDisplayName
import Postbox
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomProxyRecordTests: XCTestCase {
    private func roundTrip(_ server: ProxyServerSettings) -> ProxyServerSettings? {
        let record = LoomAppDataAccountBackend.proxyServerRecord(server)
        return LoomAppData.proxyServer(record).flatMap(LoomAppDataAccountBackend.proxyServer)
    }

    func testOfferedServersComeBackUnchangedFromTheDocument() throws {
        let socks = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: "sam", password: "pw"))
        XCTAssertEqual(roundTrip(socks), socks); let plain = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: nil, password: nil)); XCTAssertEqual(roundTrip(plain), plain)
        let secret = try XCTUnwrap(MTProxySecret.parse("dd00112233445566778899aabbccddeeff")?.serialize())
        let mtp = ProxyServerSettings(host: "proxy.example", port: 443, connection: .mtp(secret: secret))
        XCTAssertEqual(roundTrip(mtp), mtp); let marked = Data([0x70] + Array(repeating: UInt8(0x11), count: 16)); let web = ProxyServerSettings(host: "proxy.example", port: 443, connection: .web(secret: marked, path: "relay")); XCTAssertEqual(roundTrip(web), web)
        guard case let .record(fields) = LoomAppDataAccountBackend.proxyServerRecord(web) else { return XCTFail() }
        XCTAssertEqual(fields["address"], .string("proxy.example/relay"))
    }

    func testLinksWithoutAHostOrWithAPortOutOfRangeAreRefused() {
        for (host, port, accepted) in [("proxy.example", 1080, true), ("", 1080, false), (String(repeating: "a", count: 256), 1080, false), ("proxy.example", 99999, false), ("proxy.example", -1, false)] as [(String, Int32, Bool)] {
            XCTAssertEqual(LoomAppDataAccountBackend.acceptsProxy(ProxyServerSettings(host: host, port: port, connection: .socks5(username: nil, password: nil))), accepted)
        }
    }

    func testPeerDisplayNamePrefersAFullNameThenAPhoneThenATitleAndNamesADeletedAccount() {
        func user(_ first: String?, _ last: String?, _ phone: String?) -> Peer {
            PickerPeers.user(1, first, last: last, phone: phone)
        }
        XCTAssertEqual(PeerDisplayRule.named(user("Ada", "Lovelace", "1")), "Ada Lovelace"); XCTAssertEqual(PeerDisplayRule.named(user("Ada", "", nil)), "Ada"); XCTAssertEqual(PeerDisplayRule.named(user("", "Lovelace", "9")), "Lovelace")
        XCTAssertEqual(PeerDisplayRule.named(user(" ", nil, "1555")), " "); XCTAssertEqual(PeerDisplayRule.named(user("", nil, "1555")), "1555"); XCTAssertEqual(PeerDisplayRule.named(user(nil, nil, nil)), PeerDisplayRule.named(user(nil, nil, "1555")))
        XCTAssertFalse(PeerDisplayRule.named(user(nil, nil, nil)).trimmingCharacters(in: .whitespaces).isEmpty)
        XCTAssertEqual(PeerDisplayRule.named(PickerPeers.group(2, "Group")), "Group")
        XCTAssertEqual(PeerDisplayRule.named(PickerPeers.channel(3, "Channel", group: true)), "Channel")
        XCTAssertEqual(PeerDisplayRule.named(TelegramCommunity(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4)), accessHash: nil, title: "Town", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)), "Town")
    }
}
