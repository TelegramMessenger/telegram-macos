import EncryptionProvider
import Foundation
@testable import MTProtoRustEngine
import NetworkPrimitives
import PlatformServices
import TelegramCore
import XCTest

final class SystemProxyTests: XCTestCase {
    private final class Service: PlatformSystemProxy, @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [(SystemProxyResolution) -> Void] = []
        private var answer: SystemProxyResolution?
        private var count = 0

        var questions: Int { lock.withLock { count } }

        func currentSettings() -> SystemProxySettings { SystemProxySettings() }
        func resolve(for url: URL) -> SystemProxyResolution { .unavailable }
        func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
            let ready: SystemProxyResolution? = lock.withLock {
                count += 1
                if answer == nil { waiting.append(completion) }
                return answer
            }
            ready.map(completion)
        }

        func say(_ answer: SystemProxyResolution?) {
            let ready: [(SystemProxyResolution) -> Void] = lock.withLock {
                self.answer = answer
                guard answer != nil else { return [] }
                defer { waiting = [] }
                return waiting
            }
            if let answer { ready.forEach { $0(answer) } }
        }
    }

    private final class Network: PlatformNetwork {
        private let lock = NSLock()
        private var report: ((PlatformNetworkPath) -> Void)?
        var isFollowed: Bool { lock.withLock { report != nil } }

        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            lock.withLock { report = { path in queue.async { handler(path) } } }
            move(to: 1)
            return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.report = nil } }
        }

        func move(to address: UInt8) { lock.withLock { report }?(PlatformNetworkPath(isConnected: true, isMetered: false, address: Data([10, 0, 0, address]))) }
    }

    private final class Settings: UserDefaults {
        private let lock = NSLock()
        private var values: [String: Any] = [:]

        override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
        override func set(_ value: Bool, forKey key: String) { lock.withLock { values[key] = value } }
    }

    private final class Serialization: MTSerialization {
        func currentLayer() -> UInt { 1 }
        func parseMessage(_ data: Data!) -> Any! { nil }
        func exportAuthorization(_ datacenterId: Int32, data: inout NSData?) -> MTExportAuthorizationResponseParser! { nil }
        func importAuthorization(_ authId: Int64, bytes: Data!) -> Data! { nil }
        func requestDatacenterAddress(with data: inout NSData?) -> MTRequestDatacenterAddressListParser! { nil }
        func requestNoop(_ data: inout NSData?) -> MTRequestNoopParser! { nil }
    }

    private struct LocalEngines: NetworkEngineFactory {
        let port: UInt16

        func makeEngine(context: MTContext) -> NetworkEngine { RustNetworkEngine(runtime: RustEngineRuntime.shared!, context: context, httpPort: port) }
    }

    private let datacenter = 2
    private var service = Service(), network = Network(), limits = SystemProxyFollower.Limits()
    private var telegram: LocalPort!, office: LocalPort!, own: LocalPort!
    private var follower: SystemProxyFollower!
    private var context: MTContext!, engine: NetworkEngine!, session: NetworkEngineSession!

    override class func setUp() { _ = testLogs }

    override func setUpWithError() throws {
        telegram = try XCTUnwrap(LocalPort())
        office = try XCTUnwrap(LocalPort(answer: Self.socks))
        own = try XCTUnwrap(LocalPort(answer: Self.socks))
        limits.firstAnswer = 60
        limits.retries = [0.05]
        RustNetworkSession.webEndpointOverride = ("telegram.example", telegram.number, "/api", "/apiws", "127.0.0.1")
    }

    private func disconnect() {
        session?.stop()
        engine?.deactivate()
        (session, engine, context, follower) = (nil, nil, nil, nil)
    }

    override func tearDown() {
        disconnect()
        for port in [telegram, office, own] { port?.stop() }
        RustNetworkSession.webEndpointOverride = nil
    }

    private static func http(_ part: Int, _ bytes: Data) -> Data? {
        bytes.starts(with: Data("CONNECT ".utf8)) ? Data("HTTP/1.1 200 Connection established\r\n\r\n".utf8) : nil
    }

    private static func socks(_ part: Int, _ bytes: Data) -> Data? {
        switch part {
        case 0: return Data([5, 0])
        case 1: return Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0])
        default: return nil
        }
    }

    private func connect(hasKey: Bool = false, chosen: LocalPort? = nil) {
        follower = SystemProxyFollower(service: service, network: network, url: SystemProxyEngineFactory.telegram, settings: Settings(), limits: limits)
        context = MTContext(serialization: Serialization(), encryptionProvider: PortableEncryptionProvider(), apiEnvironment: MTApiEnvironment().withUpdatedSocksProxySettings(chosen.map(settings)),
                            isTestingEnvironment: true, useTempAuthKeys: true)
        let address = MTDatacenterAddress(ip: "127.0.0.1", port: telegram.number, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: nil)
        context.setSeedAddressSetForDatacenterWithId(datacenter, seedAddressSet: MTDatacenterAddressSet(addressList: [address]))
        if hasKey {
            let key = Data((0 ..< 256).map { UInt8($0) })
            context.updateAuthInfoForDatacenter(withId: datacenter, authInfo: MTDatacenterAuthInfo(authKey: key, authKeyId: 1, validUntilTimestamp: .max, saltSet: [], authKeyAttributes: [:]), selector: .persistent)
        }
        engine = SystemProxyEngineFactory(LocalEngines(port: telegram.number), follower: follower).makeEngine(context: context)
        engine.activate()
        session = engine.makeSession(datacenterId: datacenter, role: .main, usageCalculationInfo: nil, delegate: nil)
        session.setPaused(false)
    }

    private func settings(_ port: LocalPort) -> MTSocksProxySettings { MTSocksProxySettings(ip: "127.0.0.1", port: port.number, username: nil, password: nil, secret: nil) }
    private func endpoint(_ port: LocalPort) -> SystemProxyResolution { .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: port.number)) }
    private func http(_ port: LocalPort) -> SystemProxyResolution { .http(SystemProxyEndpoint(host: "127.0.0.1", port: port.number)) }
    private func tunnels(_ port: LocalPort) -> Int { port.requests.filter { $0.starts(with: Data("CONNECT 127.0.0.1:\(telegram.number) HTTP/1.1\r\n".utf8)) }.count }
    private func choose(_ port: LocalPort?) { context.updateApiEnvironment { [self] in $0?.withUpdatedSocksProxySettings(port.map(settings)) } }

    private func waits(_ seconds: TimeInterval = 15, for condition: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < end else { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }

    private func reaches(_ port: LocalPort, file: StaticString = #filePath, line: UInt = #line) {
        let before = port.connections
        port.cut()
        XCTAssertTrue(waits { port.connections > before }, "no new connection", file: file, line: line)
    }

    func testNothingConnectsBeforeTheSystemAnswers() {
        for hasKey in [false, true] {
            connect(hasKey: hasKey)
            XCTAssertTrue(waits { service.questions == 1 })
            Thread.sleep(forTimeInterval: 3)
            XCTAssertEqual([telegram.connections, office.connections], [0, 0], "has a key: \(hasKey)")
            service.say(endpoint(office))
            XCTAssertTrue(waits { office.connections > 0 }, "has a key: \(hasKey)")
            XCTAssertTrue(waits { office.requests.contains(Data([5, 1, 0, 1, 127, 0, 0, 1, UInt8(telegram.number >> 8), UInt8(truncatingIfNeeded: telegram.number)])) })
            XCTAssertEqual(telegram.connections, 0, "has a key: \(hasKey)")
            tearDown()
            XCTAssertNoThrow(try setUpWithError())
            service = Service()
        }
    }

    func testAnAnswerDuringTheStartReachesEveryConnection() {
        service.say(endpoint(office))
        for turn in 0 ..< 100 {
            let before = office.connections
            connect(hasKey: turn % 2 == 0)
            guard waits(5, for: { office.connections > before }) else { return XCTFail("start \(turn) never connected") }
            disconnect()
        }
        XCTAssertEqual(telegram.connections, 0)
    }

    func testChangesOfTheChosenProxyNeverConnectDirectly() {
        service.say(endpoint(office))
        connect()
        XCTAssertTrue(waits { office.connections > 0 })
        for turn in 0 ..< 30 {
            choose(own)
            if turn % 10 == 0 { XCTAssertTrue(waits { context.apiEnvironment.socksProxySettings?.port == own.number }) }
            if turn % 10 == 0 { reaches(own) }
            choose(nil)
            if turn % 10 == 5 { reaches(office) }
        }
        reaches(office)
        XCTAssertEqual(telegram.connections, 0)
    }

    func testTurningTheChosenProxyOffWaitsForTheSystem() {
        connect(chosen: own)
        XCTAssertTrue(waits { own.connections > 0 })
        XCTAssertEqual(service.questions, 0, "the system is asked only without a chosen proxy")
        choose(nil)
        XCTAssertTrue(waits { service.questions == 1 })
        own.cut()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual([telegram.connections, office.connections], [0, 0])
        service.say(endpoint(office))
        reaches(office)
        XCTAssertEqual(telegram.connections, 0)
    }

    func testAChosenProxyThatIsAlsoTheOneOfTheSystemStaysAfterTheSystemHasNone() {
        service.say(endpoint(office))
        connect()
        XCTAssertTrue(waits { office.connections > 0 })
        choose(office)
        XCTAssertEqual(context.apiEnvironment.systemProxy, .waiting)
        service.say(.direct)
        network.move(to: 2)
        reaches(office)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(telegram.connections, 0)
    }

    func testTheProxyInUseStaysWhileTheSystemHasNoUsableAnswer() {
        service.say(endpoint(office))
        connect()
        XCTAssertTrue(waits { office.connections > 0 })
        let asked = service.questions
        service.say(.unavailable)
        network.move(to: 2)
        XCTAssertTrue(waits { service.questions > asked + 2 }, "the system is asked again and again")
        for _ in 0 ..< 3 { reaches(office) }
        XCTAssertEqual(telegram.connections, 0)
        service.say(.direct)
        XCTAssertTrue(waits { telegram.connections > 0 })
    }

    func testAnHTTPProxyOfTheSystemCarriesTheConnection() throws {
        for hasKey in [false, true] {
            let proxy = try XCTUnwrap(LocalPort(answer: Self.http))
            defer { proxy.stop() }
            service.say(http(proxy))
            connect(hasKey: hasKey)
            XCTAssertTrue(waits { tunnels(proxy) > 0 }, "has a key: \(hasKey)")
            XCTAssertTrue(waits { proxy.requests.contains { bytes in !["CONNECT ", "POST "].contains { bytes.starts(with: Data($0.utf8)) } } }, "nothing went through the tunnel")
            let asked = service.questions
            service.say(.unavailable)
            network.move(to: 2)
            XCTAssertTrue(waits { service.questions > asked + 2 })
            reaches(proxy)
            XCTAssertEqual(telegram.connections, 0, "has a key: \(hasKey)")
            disconnect()
        }
    }

    func testAnHTTPProxyThatRefusesIsNotPassedBy() throws {
        for status in ["403 Forbidden", "407 Proxy Authentication Required", "502 Bad Gateway"] {
            let proxy = try XCTUnwrap(LocalPort { _, _ in Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\n\r\n".utf8) })
            defer { proxy.stop() }
            service.say(http(proxy))
            connect()
            XCTAssertTrue(waits { tunnels(proxy) > 1 }, status)
            Thread.sleep(forTimeInterval: 2)
            XCTAssertEqual(telegram.connections, 0, status)
            disconnect()
        }
    }

    func testAChosenProxyIsUsedInsteadOfTheHTTPProxyOfTheSystem() throws {
        for isSameAddress in [false, true] {
            let proxy = try XCTUnwrap(LocalPort { part, bytes in bytes.first == 5 ? Self.socks(part, bytes) : Self.http(part, bytes) })
            defer { proxy.stop() }
            let mine: LocalPort = isSameAddress ? proxy : own
            service = Service()
            service.say(http(proxy))
            connect(chosen: mine)
            XCTAssertTrue(waits { mine.requests.contains { $0.first == 5 } })
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual([service.questions, tunnels(proxy)], [0, 0], "the same address: \(isSameAddress)")
            choose(nil)
            XCTAssertTrue(waits { tunnels(proxy) > 0 }, "the same address: \(isSameAddress)")
            choose(mine)
            XCTAssertTrue(waits { context.apiEnvironment.socksProxySettings == settings(mine) })
            let before = mine.requests.count
            mine.cut()
            XCTAssertTrue(waits { mine.requests.dropFirst(before).contains { $0.first == 5 } })
            XCTAssertEqual(telegram.connections, 0, "the same address: \(isSameAddress)")
            disconnect()
        }
    }

    func testTheSameAddressMayBecomeAProxyOfAnotherKind() throws {
        let proxy = try XCTUnwrap(LocalPort { part, bytes in bytes.first == 5 ? Self.socks(part, bytes) : Self.http(part, bytes) })
        defer { proxy.stop() }
        service.say(endpoint(proxy))
        connect()
        XCTAssertTrue(waits { proxy.requests.contains { $0.first == 5 } })
        XCTAssertEqual(tunnels(proxy), 0)
        service.say(http(proxy))
        network.move(to: 2)
        XCTAssertTrue(waits { tunnels(proxy) > 0 })
        service.say(endpoint(proxy))
        network.move(to: 3)
        XCTAssertTrue(waits { context.apiEnvironment.systemProxy == .socks5(host: "127.0.0.1", port: proxy.number) })
        let before = proxy.requests.count
        XCTAssertTrue(waits { proxy.requests.dropFirst(before).contains { $0.first == 5 } })
        XCTAssertEqual(telegram.connections, 0)
    }

    func testAnUnusableProxyThatWasNeverUsedConnectsAsBefore() {
        service.say(.unavailable)
        connect()
        XCTAssertTrue(waits { telegram.connections > 0 })
        XCTAssertEqual(office.connections, 0)
    }

    func testALateAnswerMovesTheConnectionToTheProxy() {
        limits.firstAnswer = 0.2
        connect()
        XCTAssertTrue(waits { telegram.connections > 0 })
        service.say(endpoint(office))
        XCTAssertTrue(waits { office.connections > 0 })
        let direct = telegram.connections
        reaches(office)
        XCTAssertEqual(telegram.connections, direct)
    }

    func testTheSwitchConnectsDirectlyAndBack() {
        service.say(endpoint(office))
        connect()
        XCTAssertTrue(waits { office.connections > 0 })
        follower.setEnabled(false)
        XCTAssertTrue(waits { telegram.connections > 0 })
        follower.setEnabled(true)
        XCTAssertTrue(waits { context.apiEnvironment.systemProxy == .socks5(host: "127.0.0.1", port: office.number) })
        reaches(office)
        let direct = telegram.connections
        telegram.cut()
        reaches(office)
        XCTAssertEqual(telegram.connections, direct)
    }

    func testAClosedAccountIsNoLongerFollowed() {
        connect()
        XCTAssertTrue(waits { service.questions == 1 })
        session.stop()
        (session, engine) = (nil, nil)
        service.say(.unavailable)
        Thread.sleep(forTimeInterval: 0.3)
        network.move(to: 2)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(network.isFollowed)
        XCTAssertEqual(service.questions, 1)
        XCTAssertEqual(context.apiEnvironment.systemProxy, .waiting)
    }

    func testAChosenProxyHasTheLastWord() {
        let start = MTApiEnvironment(), chosen = settings(own)
        XCTAssertNil(start.withUpdatedSocksProxySettings(nil).socksProxySettings)
        XCTAssertNil(start.withUpdatedSystemProxy(.direct).socksProxySettings)
        XCTAssertEqual(start.withUpdatedSystemProxy(.waiting).socksProxySettings?.port, 0)
        let system = start.withUpdatedSystemProxy(.socks5(host: "proxy.example.com", port: 1080))
        XCTAssertEqual(system.socksProxySettings?.description, "proxy.example.com:1080+socks5")
        XCTAssertNil(system.chosenProxySettings)
        let http = start.withUpdatedSystemProxy(.http(host: "proxy.example.com", port: 1080))
        XCTAssertEqual(http.socksProxySettings?.description, "proxy.example.com:1080+http")
        XCTAssertNotEqual(http.socksProxySettings, system.socksProxySettings)
        XCTAssertTrue(http.isBehindSystemProxy)
        XCTAssertEqual(system.withUpdatedSocksProxySettings(chosen).socksProxySettings, chosen)
        for answer in [system, http, start.withUpdatedSystemProxy(.direct)] {
            XCTAssertEqual(answer.withUpdatedSocksProxySettings(chosen).withUpdatedSocksProxySettings(nil).systemProxy, .waiting, "an old answer is not trusted after a chosen proxy")
        }
        XCTAssertNil(start.withUpdatedSocksProxySettings(chosen).withUpdatedSocksProxySettings(nil).systemProxy)
    }
}
