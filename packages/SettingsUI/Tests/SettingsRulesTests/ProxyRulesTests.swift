import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import TelegramCore
import XCTest
@testable import SettingsRules

final class ProxyRulesTests: XCTestCase {
    private static let key = Data(0 ..< 16)
    private let socks = ProxyServerSettings(host: "socks.example.com", port: 1080, connection: .socks5(username: "us+er name", password: "p&ss=w+rd"))
    private let plain = ProxyServerSettings(host: "192.0.2.7", port: 1081, connection: .socks5(username: nil, password: nil))
    private let named = ProxyServerSettings(host: "192.0.2.7", port: 1081, connection: .socks5(username: "user", password: nil))
    private let mtproxy = ProxyServerSettings(host: "proxy.example.com", port: 443, connection: .mtp(secret: Data([0xdd]) + key))
    private let fakeTLS = ProxyServerSettings(host: "proxy.example.com", port: 8443, connection: .mtp(secret: Data([0xee]) + key + Data("www.example.com".utf8)))
    private let relay = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: key, path: ""))
    private let office = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: Data([0xdd]) + key, path: "My/office_2"))

    private func fields(_ form: ProxyForm, _ change: [String: Value]) -> LoomProxyFields {
        let state = form.state.merging(change) { $1 }
        func text(_ key: String) -> String { state[key]?.asString ?? "" }
        return LoomProxyFields(text("kind"), text("host"), text("port"), state["username"]?.asString, state["hasPassword"]?.isTruthy == true)
    }

    private func server(_ server: ProxyServerSettings, _ change: [String: Value] = [:], secret: String? = nil) -> ProxyServerSettings {
        let form = ProxyForm(server)
        return ProxyForm.server(fields(form, change), secret: secret ?? form.secret, password: form.password)
    }

    private func check(_ server: ProxyServerSettings, _ change: [String: Value] = [:], secret: String? = nil, over saved: ProxyServerSettings? = nil) -> LoomRecord {
        let form = ProxyForm(server)
        return ProxyForm(saved).check(fields(form, change), secret: secret ?? form.secret, password: form.password).record ?? [:]
    }

    func testWebProxyActionsResolveTheSelectedPath() {
        let servers = (1...100).map { ProxyServerSettings(host: relay.host, port: 443, connection: .web(secret: Self.key, path: "office/\($0)")) }
        XCTAssertEqual(servers.map { target in servers.firstIndex { $0.loomId == target.loomId } }, servers.indices.map { Optional($0) })
    }

    func testEveryServerComesBackFromTheFormAsItWas() {
        for saved in [socks, plain, named, mtproxy, fakeTLS, relay, office] {
            XCTAssertEqual(server(saved), saved)
            XCTAssertEqual(check(saved, over: saved)["changed"], false)
            XCTAssertEqual(check(saved)["changed"], true, "a new server is a change")
            XCTAssertEqual(ProxyForm(nil, prefill: saved).state["savedKind"], .null)
        }
        XCTAssertEqual(ProxyForm(office).state["host"], "relay.example.com/My/office_2")
        XCTAssertEqual(ProxyForm(nil).state, ["savedKind": .null, "kind": "socks5", "host": "", "port": "", "username": .null, "hasPassword": false, "secretLength": 0])
        XCTAssertEqual([socks, plain, mtproxy, fakeTLS, relay].map { ProxyForm($0).state["secretLength"] }, [9, 0, 34, 43, 32])
    }

    func testLinksKeepReservedCharactersInCredentials() {
        XCTAssertEqual(plain.link, "tg://socks?server=192.0.2.7&port=1081")
        XCTAssertEqual(named.link, "tg://socks?server=192.0.2.7&port=1081&user=user")
        XCTAssertEqual(socks.link, "tg://socks?server=socks.example.com&port=1080&user=us%2Ber%20name&pass=p%26ss%3Dw%2Brd")
        XCTAssertEqual(ProxyServerSettings(host: "127.0.0.1", port: 1080, connection: .socks5(username: "team&a=b", password: "p#1&50%25+ü")).link, "tg://socks?server=127.0.0.1&port=1080&user=team%26a%3Db&pass=p%231%2650%2525%2B%C3%BC")
        XCTAssertEqual(mtproxy.link, "tg://proxy?server=proxy.example.com&port=443&secret=dd000102030405060708090a0b0c0d0e0f")
        XCTAssertTrue(fakeTLS.link.hasSuffix("&port=8443&secret=ee000102030405060708090a0b0c0d0e0f7777772e6578616d706c652e636f6d"))
        for server in [relay, office] { XCTAssertEqual(parseWebProxySettingsLink(server.link), server) }
    }

    func testANegativePortIsNoServer() {
        let saved = ProxyServerSettings(host: "a.example", port: -5, connection: .socks5(username: nil, password: nil))
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(check(saved, over: saved)["changed"], false)
        XCTAssertTrue(server(plain, ["port": "-5"]).isEmpty)
    }

    func testTheCheckNamesWhatIsWrongAndSuchAServerHasNoLink() {
        for host in ["", "relay", "https://relay.example.com", "relay.example.com:8443", "relay.example.com//a", "192.0.2.7"] {
            XCTAssertEqual(check(relay, ["host": .string(host)])["addressParsed"], false, host)
            XCTAssertTrue(server(relay, ["host": .string(host)]).isEmpty, host)
        }
        for (saved, secret) in [(relay, "0011"), (relay, "ee000102030405060708090a0b0c0d0e0f7777"), (fakeTLS, "ee000102030405060708090a0b0c0d0e0f"), (mtproxy, "zz")] {
            XCTAssertEqual(check(saved, secret: secret)["convertedSecretValid"], false, secret)
            XCTAssertTrue(server(saved, secret: secret).isEmpty, secret)
            XCTAssertEqual(ProxyForm.link(fields(ProxyForm(saved), [:]), secret: secret, password: ""), "")
        }
        XCTAssertEqual(check(mtproxy, secret: "")["secretEmpty"], true)
        XCTAssertEqual(check(mtproxy, ["port": "x"])["port"], 0)
        XCTAssertEqual(check(plain)["passwordEmpty"], true)
        XCTAssertEqual(check(relay, ["host": "relay.example.com/b"], over: relay)["changed"], true)
        XCTAssertTrue(ProxyServerSettings(host: "a.b", port: 0, connection: .socks5(username: nil, password: nil)).isEmpty)
    }

    func testTheRecordShowsTheNetworkOfTheServerInUse() {
        let settings = ProxySettings(enabled: true, servers: [socks, office], activeServer: office, useForCalls: true)
        let summary: Value = ["enabled": true, "selectedKind": "web", "serverCount": 2, "calls": true]
        XCTAssertEqual(proxySettingsRecord(settings), summary)
        let used = proxyServerRecord(office, id: "a", settings: settings, network: "online", status: .available(0.2)).record, other = proxyServerRecord(socks, id: "b", settings: settings, network: "online", status: .notAvailable).record
        for (name, first, second) in [("id", "a", "b"), ("kind", "web", "socks5"), ("host", "relay.example.com", "socks.example.com"), ("port", 443, 1080), ("address", "relay.example.com/My/office_2", ""), ("availability", "available", "unavailable"),
                                      ("seconds", 0.2, .null), ("selected", true, false), ("active", true, false), ("network", "online", .null)] as [(String, Value, Value)] {
            XCTAssertEqual([used?[name], other?[name]], [first, second], name)
        }
    }
}
