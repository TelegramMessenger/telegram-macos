@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import WebProxyTransport
import XCTest

final class ClientProxyTests: XCTestCase {
    private static let key = Data(0 ..< 16)
    private let socks = ProxyServerSettings(host: "socks.example.com", port: 1080, connection: .socks5(username: "us+er name", password: "p&ss=w+rd"))
    private let plain = ProxyServerSettings(host: "192.0.2.7", port: 1081, connection: .socks5(username: nil, password: nil))
    private let mtproxy = ProxyServerSettings(host: "proxy.example.com", port: 443, connection: .mtp(secret: Data([0xdd]) + key))
    private let fakeTLS = ProxyServerSettings(host: "proxy.example.com", port: 8443, connection: .mtp(secret: Data([0xee]) + key + Data("www.example.com".utf8)))
    private let relay = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: key, path: ""))
    private let office = ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: Data([0xdd]) + key, path: "My/office_2"))
    private var servers: [ProxyServerSettings] { [socks, plain, mtproxy, fakeTLS, relay, office] }

    private func draft(_ server: ProxyServerSettings, _ change: (inout [String: Value]) -> Void = { _ in }, secret: String? = nil) -> ClientProxyDraft {
        var (state, saved, password) = ClientProxyDraft.opened(server)
        change(&state)
        func text(_ key: String) -> String { state[key]?.asString ?? "" }
        return ClientProxyDraft(fields: LoomProxyFields(text("kind"), text("host"), text("port"), state["username"]?.asString, state["hasPassword"]?.isTruthy == true), secret: secret ?? saved, password: password)
    }

    private func flag(_ draft: ClientProxyDraft, _ name: String, on saved: ProxyServerSettings? = nil) -> Bool? { draft.verdict(on: saved).fields?[name]?.isTruthy }

    func testEveryServerComesBackFromTheEditorAndTheStorageAsItWas() {
        for server in servers {
            XCTAssertEqual(draft(server).server, server)
            XCTAssertEqual(flag(draft(server), "changed", on: server), false)
        }
        let settings = ProxySettings(enabled: true, servers: servers, activeServer: fakeTLS, useForCalls: true)
        XCTAssertEqual(PreferencesEntry(settings)?.get(ProxySettings.self), settings)
        XCTAssertEqual(ClientProxyDraft.opened(office).state["host"], "relay.example.com/My/office_2")
    }

    func testLinksCarryEveryValueAndNothingForAServerWithoutAnAddress() {
        XCTAssertEqual(plain.link, "tg://socks?server=192.0.2.7&port=1081")
        XCTAssertEqual(socks.link, "tg://socks?server=socks.example.com&port=1080&user=us%2Ber%20name&pass=p%26ss%3Dw%2Brd")
        XCTAssertEqual(mtproxy.link, "tg://proxy?server=proxy.example.com&port=443&secret=dd000102030405060708090a0b0c0d0e0f")
        XCTAssertTrue(fakeTLS.link.hasSuffix("&port=8443&secret=ee000102030405060708090a0b0c0d0e0f7777772e6578616d706c652e636f6d"))
        for server in [relay, office] { XCTAssertEqual(parseWebProxySettingsLink(server.link), server) }
        XCTAssertEqual(ProxyServerSettings(host: "", port: 443, connection: .mtp(secret: Self.key)).link, "")
        XCTAssertEqual(ProxyServerSettings(host: "a.b", port: 0, connection: .socks5(username: nil, password: nil)).link, "")
    }

    func testTheVerdictNamesWhatIsWrong() {
        XCTAssertEqual(draft(plain, { $0["host"] = " 192.0.2.7 " }).server, plain)
        XCTAssertEqual(flag(draft(relay, { $0["host"] = " Relay.Example.com/a " }), "addressParsed"), true)
        for host in ["", "relay", "https://relay.example.com", "relay.example.com:8443", "relay.example.com//a", "192.0.2.7"] {
            let draft = draft(relay, { $0["host"] = .string(host) })
            XCTAssertEqual(flag(draft, "addressParsed"), false, host)
            XCTAssertNil(draft.server, host)
        }
        for (server, secret) in [(relay, "0011"), (relay, "ee000102030405060708090a0b0c0d0e0f7777"), (fakeTLS, "ee000102030405060708090a0b0c0d0e0f"), (mtproxy, "zz")] {
            XCTAssertEqual(flag(draft(server, secret: secret), "convertedSecretValid"), false, secret)
            XCTAssertNil(draft(server, secret: secret).server, secret)
        }
        XCTAssertEqual(flag(draft(mtproxy, secret: ""), "secretEmpty"), true)
        XCTAssertEqual(draft(mtproxy, { $0["port"] = "x" }).verdict(on: nil).fields?["port"], 0)
        XCTAssertEqual(flag(draft(relay, { $0["host"] = "relay.example.com/b" }), "changed", on: relay), true)
        XCTAssertEqual(flag(draft(relay), "changed"), true)
    }

    func testAddingSwitchingEditingAndRemovingServers() {
        var settings = ProxySettings.defaultSettings
        func change(_ changes: ClientProxyChange...) -> ProxyServerSettings? {
            for change in changes { change.apply(to: &settings) }
            return settings.effectiveActiveServer
        }
        XCTAssertNil(change(.enable), "there is no server to turn on")
        XCTAssertEqual(change(.save(socks, over: nil)), socks)
        XCTAssertEqual(change(.save(fakeTLS, over: nil), .save(relay, over: nil), .save(relay, over: nil)), relay)
        XCTAssertEqual(settings.servers, [socks, fakeTLS, relay])
        XCTAssertNil(change(.disable))
        XCTAssertEqual(change(.enable), relay, "the last server comes back")
        XCTAssertEqual(change(.connect(fakeTLS)), fakeTLS)
        XCTAssertEqual(change(.save(office, over: relay)), fakeTLS, "editing another server switches nothing")
        XCTAssertEqual(change(.save(mtproxy, over: fakeTLS)), mtproxy, "the server in use stays in use when it is edited")
        XCTAssertEqual(settings.servers, [socks, mtproxy, office])
        XCTAssertEqual(change(.remove(socks)), mtproxy)
        XCTAssertNil(change(.remove(mtproxy)), "without the server in use the connection is direct")
        XCTAssertEqual(change(.calls(true), .enable), office)
        XCTAssertTrue(settings.useForCalls)
    }

    func testEditingAServerIntoAnotherKeepsTheFirstOccurrence() {
        for servers in [[socks, office, relay], [relay, office, socks]] {
            var saved = settings(servers, active: socks)
            ClientProxyChange.save(relay, over: socks).apply(to: &saved)
            XCTAssertEqual(saved.servers, [relay, office])
            XCTAssertEqual(saved.effectiveActiveServer, relay)
            ClientProxyChange.save(plain, over: relay).apply(to: &saved)
            XCTAssertEqual(saved.servers, [plain, office])
        }
    }

    func testEditingAnExistingDuplicateKeepsTheProxyDisabled() {
        var saved = settings([relay, office, relay], active: relay)
        ClientProxyChange.disable.apply(to: &saved)
        ClientProxyChange.save(socks, over: relay).apply(to: &saved)
        XCTAssertEqual(saved.servers, [socks, office])
        XCTAssertEqual(saved.activeServer, socks)
        XCTAssertFalse(saved.enabled)
    }

    func testTheRelayAddressProvesTheSecretForItsHostAndPath() {
        func address(_ secret: Data, _ path: String) -> String? { WebProxyConfiguration(host: "proxy.example.com", path: path, secret: secret)?.bridgeAddress }
        XCTAssertEqual(address(Self.key, ""), "https://proxy.example.com/?bridge=MHLEY5PmW1GWqJkSrlmJpvJUiLhBH_QKy6yKg8a0JPk")
        XCTAssertEqual(address(Data([0xdd]) + Self.key, ""), "https://proxy.example.com/?bridge=IpJrt3e7sKtzPyoXy6w-Zj6GGEvsvclN66JzQEfPYLA")
        XCTAssertEqual(address(Self.key, "dobry-cola-super-app"), "https://proxy.example.com/dobry-cola-super-app/?bridge=hHz99Xs93EN1j91G9gpNepXwGNNt5YdAFkEVk_LlqdQ")
        XCTAssertEqual(address(Data([0xdd]) + Self.key, "dobry-cola-super-app"), "https://proxy.example.com/dobry-cola-super-app/?bridge=TGUkZaevsavLbHvlNWipnRoYxgzZ51ioWvbxgGT3wHo")
    }

    func testTheRelayIsWantedUntilTheLastSessionLetsGo() {
        var wanted: [Bool] = []
        let transport = WebProxyTransport { wanted.append($0) }
        for (token, holds) in [("main", true), ("media", true), ("media", true), ("main", false), ("media", false)] { transport.setCarrierDemand(token, wanted: holds) }
        XCTAssertEqual(wanted, [true, true, true, true, false])
    }

    private func settings(_ servers: [ProxyServerSettings], active: ProxyServerSettings? = nil) -> ProxySettings { ProxySettings(enabled: active != nil, servers: servers, activeServer: active, useForCalls: false) }

    func testEveryServerIsCheckedOnceAndLateAnswersChangeNothing() {
        var plan = ClientProxyPlan()
        XCTAssertEqual(plan.update(settings([socks, relay]), .online(proxyAddress: nil)), [socks, relay])
        XCTAssertEqual(plan.update(settings([socks, relay]), .updating(proxyAddress: nil)), [])
        plan.finish(socks, .works(0.1))
        plan.finish(socks, .fails(.silent))
        XCTAssertEqual(plan.results, [socks: .works(0.1)], "a second answer to one question")
        XCTAssertEqual(plan.update(settings([socks, office]), .online(proxyAddress: nil)), [office], "an edited server is a new one")
        plan.finish(relay, .works(0.2))
        XCTAssertEqual(plan.results, [socks: .works(0.1)], "the answer for the server before the edit")
        plan.finish(office, .fails(.secret))
        XCTAssertEqual(plan.update(settings([socks, office, relay]), .online(proxyAddress: nil)), [relay])
        XCTAssertEqual(plan.update(settings([]), .online(proxyAddress: nil)), [])
        XCTAssertTrue(plan.results.isEmpty)
    }

    func testAServerThatFailedIsCheckedAgainWhenItIsChosenAndWhenItConnects() {
        let waits = ConnectionStatus.connecting(proxyAddress: nil, proxyHasConnectionIssues: false)
        var plan = ClientProxyPlan()
        _ = plan.update(settings([socks, relay]), .online(proxyAddress: nil))
        plan.finish(socks, .works(0.1))
        plan.finish(relay, .fails(.unreachable))
        XCTAssertEqual(plan.update(settings([socks, relay], active: socks), waits), [])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), waits), [relay])
        XCTAssertEqual(plan.results[relay], .fails(.unreachable), "the last answer stays until the next one")
        plan.finish(relay, .fails(.silent))
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), waits), [])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), .online(proxyAddress: nil)), [relay])
        XCTAssertEqual(plan.update(settings([socks, relay], active: relay), .updating(proxyAddress: nil)), [])
    }

    func testTheWatchStopsAskingForServersThatAreGoneAndWhenItEnds() {
        var asked: [ProxyServerSettings] = [], stopped: [ProxyServerSettings] = [], answers: [ProxyServerSettings: ValuePipe<ClientProxyResult>] = [:], last = ClientProxyPlan()
        let stored = ValuePromise(settings([socks, relay]))
        var watch: ClientProxyWatch? = ClientProxyWatch(stored.get(), .single(.online(proxyAddress: nil)), check: { server in
            Signal { subscriber in
                asked.append(server)
                let pipe = ValuePipe<ClientProxyResult>()
                answers[server] = pipe
                let disposable = pipe.signal().start(next: { subscriber.putNext($0) })
                return ActionDisposable {
                    stopped.append(server)
                    disposable.dispose()
                }
            }
        }, changed: { last = $0 })
        XCTAssertNotNil(watch)
        XCTAssertEqual(Set(asked), [socks, relay])
        answers[socks]?.putNext(.works(0.25))
        XCTAssertEqual(last.results, [socks: .works(0.25)])
        stored.set(settings([socks, office]))
        XCTAssertEqual(asked.last, office)
        XCTAssertEqual(stopped, [relay])
        watch = nil
        XCTAssertEqual(Set(stopped), [socks, relay, office])
        answers[office]?.putNext(.works(0.5))
        XCTAssertEqual(last.results, [socks: .works(0.25)])
    }

    func testTheServerInUseIsAskedAgainUntilItConnects() {
        let waits = ConnectionStatus.connecting(proxyAddress: nil, proxyHasConnectionIssues: true)
        var plan = ClientProxyPlan()
        XCTAssertEqual(plan.retry(), [], "nothing is in use")
        _ = plan.update(settings([socks, relay], active: relay), waits)
        XCTAssertEqual(plan.retry(), [], "the first answer is still on its way")
        plan.finish(relay, .fails(.silent))
        XCTAssertEqual(plan.retry(), [relay])
        XCTAssertEqual(plan.retry(), [])
        XCTAssertEqual(plan.failure(of: relay), .silent, "the reason stays until the next answer")
        plan.finish(relay, .fails(.certificate))
        XCTAssertEqual(plan.failure(of: relay), .certificate)
        plan.finish(socks, .fails(.login))
        XCTAssertEqual(plan.failure(of: socks), .login, "a server that is not in use keeps its reason too")
        _ = plan.update(settings([socks, relay], active: relay), .online(proxyAddress: nil))
        XCTAssertNil(plan.failure(of: relay), "a connection says more than an old answer")
        XCTAssertEqual(plan.retry(), [])
        XCTAssertEqual(plan.failure(of: socks), .login)
        XCTAssertNil(plan.failure(of: plain), "a server that was never asked")
        XCTAssertNil(plan.failure(of: nil))
    }

    func testTheWatchAsksAgainUntilTheConnectionIsThere() {
        let connection = ValuePromise(ConnectionStatus.connecting(proxyAddress: nil, proxyHasConnectionIssues: true)), again = expectation(description: "asked again")
        var count = 0
        let watch = ClientProxyWatch(.single(settings([relay], active: relay)), connection.get(), every: 0.02, check: { _ in
            count += 1
            if count == 3 { again.fulfill() }
            return .single(.fails(.silent))
        }, changed: { _ in })
        wait(for: [again], timeout: 20)
        connection.set(.online(proxyAddress: nil))
        let last = count
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertLessThanOrEqual(count, last + 1, "one more question for the ping, then silence")
        withExtendedLifetime(watch) {}
    }

    private func strings() throws -> Environment {
        try Environment(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized)
    }

    func testEveryFailureNamesTheServerAndNoCredentials() throws {
        let strings = try strings()
        for server in servers {
            let texts = ClientProxyFailure.allCases.map { $0.text(server, strings) }
            XCTAssertEqual(Set(texts).count, ClientProxyFailure.allCases.count)
            for text in texts {
                XCTAssertTrue(text.contains(server.host), text)
                for credential in ["us+er", "p&ss", "000102", "AAEC"] { XCTAssertFalse(text.contains(credential), text) }
            }
        }
    }

    func testEveryWrongFieldHasAText() throws {
        let strings = try strings()
        func text(_ field: String, _ kind: String) -> String? { strings.formatted(ClientProxyDraft.mistake(field, kind), []) }
        for field in ["host", "port", "secret"] {
            for kind in ["socks5", "mtp", "web"] { XCTAssertNotNil(text(field, kind), "\(field) \(kind)") }
        }
        XCTAssertEqual(Set([text("host", "mtp"), text("host", "web"), text("port", "mtp"), text("secret", "mtp"), text("secret", "web")]).count, 5)
        XCTAssertEqual(text("host", "socks5"), text("host", "mtp"))
    }

    func testAnAnswerOfTheNativeCheckKeepsItsReason() {
        func addresses(_ list: String...) -> MTDatacenterAddressSet { MTDatacenterAddressSet(addressList: list.map { MTDatacenterAddress(ip: $0, port: 443, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: nil) }) }
        let datacenter = addresses("2001:67c:4e8:f002::a", "149.154.167.40")
        XCTAssertEqual(ClientProxyWatch.goal(datacenter), "149.154.167.40:443", "not every proxy reaches IPv6")
        XCTAssertEqual(ClientProxyWatch.goal(addresses("2001:67c:4e8:f002::a")), "[2001:67c:4e8:f002::a]:443")
        func ask(_ host: String, _ port: Int32, _ connection: ProxyServerConnection) -> ClientProxyResult { ClientProxyWatch.ask(ProxyServerSettings(host: host, port: port, connection: connection), id: 10_002, at: datacenter) }
        XCTAssertEqual(ask("127.0.0.1", 1, .socks5(username: "user", password: "word")), .fails(.unreachable))
        XCTAssertEqual(ask("127.0.0.1", 1, .mtp(secret: Self.key)), .fails(.unreachable))
        XCTAssertEqual(ask("127.0.0.1", 1, .mtp(secret: Data([1]))), .fails(.secret))
        XCTAssertEqual(ask("proxy.invalid", 1, .socks5(username: nil, password: nil)), .fails(.name))
        XCTAssertEqual(ask("proxy.invalid", 1, .web(secret: Self.key, path: "a")), .fails(.name))
        XCTAssertEqual(ClientProxyWatch.ask(socks, id: 2, at: addresses()), .fails(.telegram))
    }

    func testTheSampleShowsEveryKindWithoutANetwork() {
        let kinds = ClientSample.proxySettings.servers.map(\.kind)
        XCTAssertEqual(Set(kinds), ["socks5", "mtp", "web"])
        XCTAssertTrue(ClientSample.proxySettings.servers.allSatisfy { ["example.com", "example.org", "example.net"].contains($0.host.split(separator: ".").suffix(2).joined(separator: ".")) })
    }
}
