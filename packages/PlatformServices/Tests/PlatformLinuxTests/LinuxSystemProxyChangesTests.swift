import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxSystemProxyChangesTests: XCTestCase {
    private final class Bus: PortalProxyBus, @unchecked Sendable {
        private let lock = NSLock()
        private var entries = ["socks5://127.0.0.1:1080"]

        func answer(_ entries: [String]) { lock.withLock { self.entries = entries } }
        func lookUpProxies(for uri: String, _ reply: @escaping @Sendable (PortalProxyReply) -> Void) { reply(.proxies(lock.withLock { entries })) }
    }

    private final class Network: PlatformNetwork {
        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            queue.async { handler(PlatformNetworkPath(isConnected: true, isMetered: false, address: Data([10, 0, 0, 1]))) }
            return PlatformBlockObservation {}
        }
    }

    private var settings = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        settings = FileManager.default.temporaryDirectory.appendingPathComponent("proxy-changes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: settings) }

    private func write(_ name: String, _ text: String, options: Data.WritingOptions = .atomic) throws {
        let file = settings.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: options)
    }

    private func proxy(_ bus: PortalProxyBus?) -> LinuxSystemProxy {
        LinuxSystemProxy(bus: bus, environment: { [settings] in ["XDG_CONFIG_HOME": settings.path] })
    }

    private func reports(_ expected: Bool, of proxy: LinuxSystemProxy, after change: () throws -> Void) throws {
        let report = expectation(description: "report")
        report.assertForOverFulfill = false
        report.isInverted = !expected
        let observation = try XCTUnwrap(proxy.observeSettings { report.fulfill() })
        try change()
        wait(for: [report], timeout: expected ? 5 : 0.5)
        observation.cancel()
    }

    func testTheSettingsOfGnomeAndKDEAreFollowed() throws {
        try write("dconf/user", "one")
        for (name, options) in [("dconf/user", .atomic), ("dconf/user", []), ("kioslaverc", .atomic), ("kioslaverc", [])] as [(String, Data.WritingOptions)] {
            try reports(true, of: proxy(Bus())) { try write(name, options.isEmpty ? "third" : "another", options: options) }
        }
    }

    func testTheFirstSettingOfANewComputerIsNotLost() throws {
        try reports(true, of: proxy(Bus())) { try write("dconf/user", "first") }
    }

    func testOtherFilesAreNotReported() throws {
        try reports(false, of: proxy(Bus())) { try write("monitors.xml", "one") }
    }

    func testNothingIsFollowedWithoutTheDesktop() {
        XCTAssertNil(proxy(nil).observeSettings {})
    }

    func testNothingIsReportedAfterTheEnd() throws {
        let report = expectation(description: "report")
        report.isInverted = true
        try XCTUnwrap(proxy(Bus()).observeSettings { report.fulfill() }).cancel()
        try write("kioslaverc", "one")
        wait(for: [report], timeout: 0.5)
    }

    func testTheAppLeavesAProxyThatWasTurnedOff() throws {
        let bus = Bus(), used = expectation(description: "proxy"), left = expectation(description: "direct")
        let choice = try XCTUnwrap(UserDefaults(suiteName: settings.lastPathComponent))
        defer { choice.removePersistentDomain(forName: settings.lastPathComponent) }
        let follower = SystemProxyFollower(service: proxy(bus), network: Network(), url: try XCTUnwrap(URL(string: "https://149.154.167.50")), settings: choice)
        let observation = follower.observe {
            if $0.route == .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080)) { used.fulfill() }
            if $0.route == .direct { left.fulfill() }
        }
        wait(for: [used], timeout: 5)
        bus.answer(["direct://"])
        try write("dconf/user", "none")
        wait(for: [left], timeout: 5)
        observation.cancel()
    }
}
