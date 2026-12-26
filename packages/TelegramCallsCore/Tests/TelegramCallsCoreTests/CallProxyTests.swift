import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramCallsCore

final class CallProxyTests: XCTestCase {
    private final class System: PlatformSystemProxy, PlatformNetwork, @unchecked Sendable {
        private let answer: SystemProxyResolution?
        init(_ answer: SystemProxyResolution?) { self.answer = answer }

        func currentSettings() -> SystemProxySettings { SystemProxySettings() }
        func resolve(for url: URL) -> SystemProxyResolution {
            XCTAssertNotNil(answer, "the system was asked for nothing")
            return answer ?? .unavailable
        }
        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            queue.async { handler(PlatformNetworkPath(isConnected: true, isMetered: false)) }
            return PlatformBlockObservation {}
        }
    }

    private let saved = ProxyServerSettings(host: "10.0.0.1", port: 1080, connection: .socks5(username: "me", password: "secret"))
    private let secret = ProxyServerSettings(host: "10.0.0.2", port: 443, connection: .mtp(secret: Data(count: 16)))
    private let endpoint = SystemProxyEndpoint(host: "192.0.2.10", port: 40000)

    private func proxy(_ server: ProxyServerSettings?, enabled: Bool = true, calls: Bool = true, _ system: System? = nil, isOn: Bool = true) throws -> ProxyServerSettings? {
        let name = "CallProxy." + UUID().uuidString, settings = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        settings.set(isOn, forKey: SystemProxyFollower.settingKey)
        let follower = try system.map { SystemProxyFollower(service: $0, network: $0, url: try XCTUnwrap(URL(string: "https://149.154.167.50:443/")), settings: settings) }
        let answered = expectation(description: "answered")
        var answers: [ProxyServerSettings?] = []
        let asking = callProxy(ProxySettings(enabled: enabled, servers: [], activeServer: server, useForCalls: calls), system: follower)
            .start(next: { answers.append($0) }, completed: { answered.fulfill() })
        wait(for: [answered], timeout: 4)
        asking.dispose()
        XCTAssertEqual(answers.count, 1)
        return answers.first ?? nil
    }

    func testACallTakesTheSOCKS5ProxyOfTheSystem() throws {
        let used = ProxyServerSettings(host: "192.0.2.10", port: 40000, connection: .socks5(username: nil, password: nil))
        XCTAssertEqual(try proxy(nil, enabled: false, System(.socks5(endpoint))), used)
        XCTAssertEqual(try proxy(saved, enabled: false, System(.socks5(endpoint))), used)
    }

    func testACallGoesOutDirectlyWhereTheSystemHasNoSOCKS5Proxy() throws {
        for answer in [.direct, .http(endpoint)] as [SystemProxyResolution] { XCTAssertNil(try proxy(nil, enabled: false, System(answer))) }
        XCTAssertNil(try proxy(nil, enabled: false))
    }

    func testACallNeverGoesOutDirectlyWhenTheSystemCannotSayItsProxy() throws {
        XCTAssertEqual(try proxy(nil, enabled: false, System(.unavailable)), ProxyServerSettings(host: "", port: 0, connection: .socks5(username: nil, password: nil)))
    }

    func testTheSystemIsNotAskedWhereItsProxyIsNotForTheCall() throws {
        let system = System(nil)
        XCTAssertEqual(try proxy(saved, system), saved)
        XCTAssertNil(try proxy(secret, system))
        XCTAssertNil(try proxy(nil, enabled: false, calls: false, system))
        XCTAssertNil(try proxy(saved, calls: false, system))
        XCTAssertNil(try proxy(nil, enabled: false, system, isOn: false))
    }
}
