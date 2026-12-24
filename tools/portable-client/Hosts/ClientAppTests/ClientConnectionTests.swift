@testable import ClientApp
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientConnectionTests: XCTestCase {
    private final class Network: PlatformNetwork {
        private let lock = NSLock()
        private var path = PlatformNetworkPath.unknown
        private var reports: [(PlatformNetworkPath) -> Void] = []

        func change(_ isConnected: Bool) {
            lock.withLock {
                path = PlatformNetworkPath(isConnected: isConnected, isMetered: false)
                reports.forEach { $0(path) }
            }
        }

        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            let report = { path in queue.async { handler(path) } }
            lock.withLock {
                reports.append(report)
                report(path)
            }
            return PlatformBlockObservation {}
        }
    }

    override func tearDown() { Platform.install(Platform.headless()) }

    private func line(_ sample: SampleApp) -> String { sample.texts("chat-info").dropFirst().first ?? "" }

    func testTheOpenChatSaysWhyNothingArrives() throws {
        let network = Network()
        Platform.install(Platform.headless(network: network))
        let sample = try SampleApp(self, ["tg://user?id=3"], opensSettings: false)
        func use(_ server: ProxyServerSettings?) {
            _ = updateProxySettingsInteractively(accountManager: sample.app.session.manager) { settings in
                var settings = settings
                (settings.enabled, settings.activeServer) = (server != nil, server)
                return settings
            }.start()
        }
        try sample.settle("chat") { !line(sample).isEmpty }
        let seen = line(sample), refused = try XCTUnwrap(ClientSample.proxySettings.servers.last)
        network.change(false)
        try sample.settle("lost network") { line(sample) == "waiting for network" }
        use(refused)
        network.change(true)
        try sample.settle("refused proxy") { line(sample) == "connecting to proxy" }
        use(nil)
        try sample.settle("status") { line(sample) == seen }
    }

    func testAStateShorterThanASecondIsNotShown() {
        let connection = ValuePromise(ConnectionStatus.online(proxyAddress: nil)), isUpdating = ValuePromise(false)
        var seen: [String] = []
        let running = ClientHistory.shown(connection.get(), isUpdating.get()).start(next: { seen.append(ClientHistory.name($0)) })
        defer { running.dispose() }
        connection.set(.waitingForNetwork)
        connection.set(.online(proxyAddress: nil))
        isUpdating.set(true)
        isUpdating.set(false)
        XCTAssertEqual(Set(seen), [""])
    }

    func testTheHeaderHasTheWordsOfEveryState() throws {
        let sample = try SampleApp(self, opensSettings: false)
        func shown(_ connection: ConnectionStatus, typing: String = "") -> String {
            sample.app.show(["chat": ["title": "Ada Park", "status": "online", "connection": .string(ClientHistory.name(connection)), "typing": .string(typing)]])
            sample.draw()
            return line(sample)
        }
        XCTAssertEqual(shown(.waitingForNetwork), "waiting for network")
        XCTAssertEqual(shown(.connecting(proxyAddress: nil, proxyHasConnectionIssues: false)), "connecting")
        XCTAssertEqual(shown(.connecting(proxyAddress: "a.example", proxyHasConnectionIssues: true)), "connecting to proxy")
        XCTAssertEqual(shown(.updating(proxyAddress: nil)), "updating")
        XCTAssertEqual(shown(.online(proxyAddress: "a.example")), "online")
        XCTAssertEqual(shown(.waitingForNetwork, typing: "typing"), "typing")
    }
}
