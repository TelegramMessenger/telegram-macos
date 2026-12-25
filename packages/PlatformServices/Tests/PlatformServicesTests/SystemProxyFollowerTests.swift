import Foundation
@testable import PlatformServices
import XCTest

final class SystemProxyFollowerTests: XCTestCase {
    private final class Service: PlatformSystemProxy, @unchecked Sendable {
        private(set) var asked: [URL] = []
        private var waiting: [Int: (SystemProxyResolution) -> Void] = [:]
        var openQuestions: Int { waiting.count }
        private var changed: (() -> Void)?
        private(set) var isFollowed = false

        func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? {
            (self.changed, isFollowed) = (changed, true)
            return PlatformBlockObservation { [weak self] in self?.isFollowed = false }
        }

        func change() { changed?() }

        func currentSettings() -> SystemProxySettings { SystemProxySettings() }
        func resolve(for url: URL) -> SystemProxyResolution { .unavailable }
        func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
            waiting[asked.count] = completion
            asked.append(url)
        }

        func reply(_ question: Int, _ answer: SystemProxyResolution, keeps: Bool = false) {
            let completion = waiting[question]
            if !keeps { waiting[question] = nil }
            completion?(answer)
        }
    }

    private final class Network: PlatformNetwork {
        private var handler: ((PlatformNetworkPath) -> Void)?
        private var path: PlatformNetworkPath?
        private(set) var isFollowed = false

        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
            (self.handler, isFollowed) = (handler, true)
            if let path { queue.async { handler(path) } }
            return PlatformBlockObservation { [weak self] in self?.isFollowed = false }
        }

        func report(_ address: UInt8?, isConnected: Bool = true, isMetered: Bool = false) {
            let path = PlatformNetworkPath(isConnected: isConnected, isMetered: isMetered, address: address.map { Data([10, 0, 0, $0]) })
            self.path = path
            handler?(path)
        }
    }

    private final class Settings: UserDefaults {
        private var values: [String: Any] = [:]

        override func object(forKey key: String) -> Any? { values[key] }
        override func set(_ value: Bool, forKey key: String) { values[key] = value }
    }

    private final class Clock {
        private(set) var timers: [(id: UUID, delay: TimeInterval, action: () -> Void)] = [], started = 0
        var delays: [TimeInterval] { timers.map(\.delay) }

        func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
            let id = UUID()
            started += 1
            timers.append((id, delay, action))
            return PlatformBlockObservation { [weak self] in self?.timers.removeAll { $0.id == id } }
        }

        func fire(_ delay: TimeInterval) {
            guard let index = timers.firstIndex(where: { $0.delay == delay }) else { return XCTFail("no timer of \(delay) s in \(delays)") }
            timers.remove(at: index).action()
        }
    }

    private let office = SystemProxyEndpoint(host: "proxy.office.example", port: 1080), other = SystemProxyEndpoint(host: "10.0.0.9", port: 1081)
    private let url = URL(string: "https://149.154.167.50:443/")!
    private let queue = DispatchQueue(label: "follower")
    private var service = Service(), network = Network(), settings = Settings(), clock = Clock()
    private var follower: SystemProxyFollower!
    private var heard: [SystemProxyStatus] = []
    private var observation: PlatformObservation?

    override func setUp() { follower = makeFollower() }

    private func makeFollower() -> SystemProxyFollower {
        SystemProxyFollower(service: service, network: network, url: url, settings: settings, queue: queue) { [clock] in clock.schedule($0, $1) }
    }

    private func observe(at address: UInt8? = 1, isConnected: Bool = true) {
        queue.sync { network.report(address, isConnected: isConnected) }
        observation = follower.observe { [unowned self] status in
            dispatchPrecondition(condition: .onQueue(queue))
            heard.append(status)
        }
        settle()
    }

    private func settle() { for _ in 0 ..< 3 { queue.sync {} } }

    private func on(_ action: () -> Void) {
        queue.sync(execute: action)
        settle()
    }

    private func reply(_ question: Int, _ answer: SystemProxyResolution) { on { service.reply(question, answer) } }

    private var routes: [SystemProxyRoute] { heard.map(\.route) }

    func testTheSystemIsAskedOnceForTheAddressOfTelegram() {
        observe()
        XCTAssertEqual(service.asked, [url])
        XCTAssertEqual(heard, [SystemProxyStatus(isEnabled: true, answer: nil, route: .waiting)])
        reply(0, .socks5(office))
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: true, answer: .socks5(office), route: .socks5(office)))
        on { network.report(1) }
        on { network.report(1, isMetered: true) }
        XCTAssertEqual(service.asked.count, 1)
        XCTAssertEqual(clock.delays, [])
    }

    func testNobodyIsAskedUntilSomeoneNeedsTheAnswer() {
        settle()
        XCTAssertTrue(service.asked.isEmpty)
        XCTAssertFalse(network.isFollowed)
        XCTAssertEqual(clock.delays, [])
    }

    func testAPlainAnswerMeansADirectConnection() {
        observe()
        reply(0, .direct)
        XCTAssertEqual(routes, [.waiting, .direct])
        XCTAssertEqual(clock.delays, [])
    }

    func testAnUnusableProxyThatWasNeverUsedLeavesTheConnectionAsItWas() {
        observe()
        reply(0, .unavailable)
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: true, answer: .unavailable, route: .direct))
        XCTAssertEqual(clock.delays, [5])
    }

    func testTheProxyInUseStaysUntilTheSystemNamesAnotherOrNone() {
        observe()
        reply(0, .socks5(office))
        on { network.report(1) }
        on { network.report(2) }
        XCTAssertEqual(service.asked.count, 2)
        reply(1, .unavailable)
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: true, answer: .unavailable, route: .socks5(office)))
        on { clock.fire(5) }
        reply(2, .unavailable)
        on { clock.fire(10) }
        reply(3, .socks5(other))
        on { network.report(3) }
        reply(4, .direct)
        on { network.report(4) }
        reply(5, .unavailable)
        XCTAssertEqual(routes, [.waiting, .socks5(office), .socks5(office), .socks5(other), .direct, .direct])
    }

    func testOneRuleDecidesAboutAnUnusableProxy() {
        for proxy in [nil, .socks5(office), .http(office)] as [SystemProxyRoute?] {
            XCTAssertEqual(SystemProxyFollower.route(for: .unavailable, using: proxy), proxy ?? .direct)
            XCTAssertEqual(SystemProxyFollower.route(for: .direct, using: proxy), .direct)
            XCTAssertEqual(SystemProxyFollower.route(for: .socks5(other), using: proxy), .socks5(other))
            XCTAssertEqual(SystemProxyFollower.route(for: .http(other), using: proxy), .http(other))
        }
    }

    func testTheKindOfTheProxyInUseIsRemembered() {
        observe()
        reply(0, .http(office))
        on { network.report(2) }
        reply(1, .unavailable)
        observation?.cancel()
        settle()
        observe(at: 2)
        reply(2, .unavailable)
        XCTAssertEqual(routes, [.waiting] + Array(repeating: .http(office), count: 4))
        on { network.report(3) }
        reply(3, .socks5(office))
        on { network.report(4) }
        reply(4, .http(office))
        XCTAssertEqual(routes.suffix(2), [.socks5(office), .http(office)], "the same address speaks another protocol")
        for isEnabled in [false, true] { follower.setEnabled(isEnabled) }
        settle()
        reply(5, .unavailable)
        XCTAssertEqual(routes.suffix(3), [.direct, .waiting, .direct], "a proxy from before the switch is forgotten")
    }

    func testThePausesGrowUpToTheLongestAndStartAgainAfterAnAnswer() {
        observe()
        for (question, delay) in ([5, 10, 20, 40, 80, 160, 300, 300, 300] as [TimeInterval]).enumerated() {
            reply(question, .unavailable)
            XCTAssertEqual(clock.delays, [delay])
            on { clock.fire(delay) }
        }
        reply(9, .direct)
        XCTAssertEqual(clock.delays, [])
        on { network.report(1) }
        on { network.report(2) }
        reply(10, .unavailable)
        XCTAssertEqual(clock.delays, [5])
    }

    func testAnotherNetworkReplacesTheNextRetry() {
        observe()
        reply(0, .unavailable)
        on { clock.fire(5) }
        reply(1, .unavailable)
        XCTAssertEqual(clock.delays, [10])
        on { network.report(1) }
        on { network.report(2) }
        XCTAssertEqual(clock.delays, [])
        XCTAssertEqual(service.asked.count, 3)
        reply(2, .unavailable)
        XCTAssertEqual(clock.delays, [5])
    }

    func testANetworkThatComesBackIsAskedAgainAndALostOneIsNot() {
        observe()
        reply(0, .direct)
        on { network.report(1) }
        on { network.report(nil, isConnected: false) }
        XCTAssertEqual(service.asked.count, 1)
        on { network.report(1) }
        XCTAssertEqual(service.asked.count, 2)
    }

    func testAnotherAddressAfterOneThatIsNotKnownIsAnotherNetwork() {
        observe()
        for address in [1, nil, 1, nil] as [UInt8?] { on { network.report(address) } }
        XCTAssertEqual(service.asked.count, 1)
        on { network.report(2) }
        XCTAssertEqual(service.asked.count, 2)
    }

    func testWithoutANetworkNothingIsAskedAndNoAnswerCounts() {
        observe(at: nil, isConnected: false)
        XCTAssertTrue(service.asked.isEmpty)
        XCTAssertEqual(clock.delays, [], "the wait for the first answer starts with the network")
        on { network.report(1) }
        XCTAssertEqual(service.asked.count, 1)
        XCTAssertEqual(clock.delays, [5])
        on { network.report(nil, isConnected: false) }
        reply(0, .direct)
        XCTAssertEqual(routes, [.waiting])
        on { network.report(1) }
        reply(1, .unavailable)
        XCTAssertEqual(routes, [.waiting, .direct])
        on { network.report(nil, isConnected: false) }
        XCTAssertEqual(clock.delays, [])
        XCTAssertEqual(service.asked.count, 2)
    }

    func testANetworkThatNeverReportsHoldsTheConnectionNoLongerThanAnAnswer() {
        observation = follower.observe { [unowned self] in heard.append($0) }
        settle()
        XCTAssertTrue(service.asked.isEmpty)
        on { clock.fire(5) }
        XCTAssertEqual(routes, [.waiting, .direct])
        on { network.report(1) }
        reply(0, .socks5(office))
        XCTAssertEqual(routes, [.waiting, .direct, .socks5(office)])
    }

    func testTheFirstAddressAfterOneThatWasNotKnownIsAskedAbout() {
        observe(at: nil)
        XCTAssertEqual(service.asked.count, 1)
        on { network.report(1) }
        XCTAssertEqual(service.asked.count, 2)
    }

    func testTheFirstAnswerIsNotAwaitedForever() {
        observe()
        XCTAssertEqual(clock.delays, [5])
        on { clock.fire(5) }
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: true, answer: nil, route: .direct))
        XCTAssertEqual(service.asked.count, 1)
        reply(0, .socks5(office))
        XCTAssertEqual(routes, [.waiting, .direct, .socks5(office)])
        XCTAssertEqual(service.asked.count, 1)
    }

    func testAnOldAnswerNeverReplacesANewerOne() {
        observe()
        on { network.report(1) }
        on { network.report(2) }
        XCTAssertEqual(service.asked.count, 2)
        reply(0, .direct)
        XCTAssertEqual(routes, [.waiting])
        reply(1, .socks5(office))
        XCTAssertEqual(routes, [.waiting, .socks5(office)])

        on { network.report(3) }
        on { network.report(4) }
        reply(3, .socks5(other))
        reply(2, .direct)
        XCTAssertEqual(routes, [.waiting, .socks5(office), .socks5(other)])
    }

    func testASecondReplyToTheSameQuestionIsIgnored() {
        observe()
        on {
            service.reply(0, .socks5(office), keeps: true)
            service.reply(0, .direct)
        }
        XCTAssertEqual(routes, [.waiting, .socks5(office)])
    }

    func testQuestionsThatHangDoNotPileUp() {
        observe()
        for address in 1 ... 20 as ClosedRange<UInt8> { on { network.report(address) } }
        XCTAssertEqual(service.asked.count, 3)
        XCTAssertEqual(clock.started, 1, "another network does not make the wait longer")
        reply(2, .direct)
        XCTAssertEqual(routes, [.waiting], "the answer is about a network that is gone")
        XCTAssertEqual(service.asked.count, 4)
        reply(0, .direct)
        reply(1, .direct)
        XCTAssertEqual(service.asked.count, 4)
        reply(3, .socks5(office))
        XCTAssertEqual(routes, [.waiting, .socks5(office)])
        XCTAssertEqual(service.openQuestions, 0)
    }

    func testQuestionsThatHangAskNothingMoreAfterTheLastObserver() {
        observe()
        for address in 1 ... 5 as ClosedRange<UInt8> { on { network.report(address) } }
        observation?.cancel()
        settle()
        for question in 0 ..< 3 { reply(question, .direct) }
        on { network.report(6) }
        XCTAssertEqual(service.asked.count, 3)
        XCTAssertEqual(routes, [.waiting])
    }

    func testAProxyTurnedOnOrOffInTheSystemIsAskedAboutOnceItsSettingsRest() {
        observe()
        reply(0, .direct)
        let started = clock.started
        on { service.change() }
        on { service.change() }
        XCTAssertEqual(clock.started, started + 1)
        XCTAssertEqual(clock.delays, [0.5])
        XCTAssertEqual(service.asked.count, 1)
        on { clock.fire(0.5) }
        reply(1, .socks5(office))
        on { service.change() }
        on { clock.fire(0.5) }
        reply(2, .direct)
        XCTAssertEqual(routes, [.waiting, .direct, .socks5(office), .direct])
        XCTAssertEqual(service.asked.count, 3)
        XCTAssertEqual(clock.delays, [])
    }

    func testChangedSettingsReplaceTheNextRetryAndStartThePausesAgain() {
        observe()
        reply(0, .unavailable)
        on { clock.fire(5) }
        reply(1, .unavailable)
        XCTAssertEqual(clock.delays, [10])
        on { service.change() }
        on { clock.fire(0.5) }
        XCTAssertEqual(clock.delays, [])
        reply(2, .unavailable)
        XCTAssertEqual(clock.delays, [5])
    }

    func testChangedSettingsWithoutANetworkWaitForIt() {
        observe()
        reply(0, .direct)
        on { service.change() }
        on { network.report(nil, isConnected: false) }
        XCTAssertEqual(clock.delays, [])
        on { service.change() }
        XCTAssertEqual(clock.delays, [])
        on { network.report(1) }
        XCTAssertEqual(service.asked.count, 2)
    }

    func testAnotherNetworkAsksForTheChangedSettingsToo() {
        observe()
        reply(0, .direct)
        on { service.change() }
        on { network.report(2) }
        XCTAssertEqual(clock.delays, [])
        XCTAssertEqual(service.asked.count, 2)
    }

    func testChangedSettingsAreFollowedOnlyWhileSomeoneNeedsTheAnswer() {
        settle()
        XCTAssertFalse(service.isFollowed)
        observe()
        XCTAssertTrue(service.isFollowed)
        reply(0, .direct)
        on { service.change() }
        follower.setEnabled(false)
        settle()
        XCTAssertFalse(service.isFollowed)
        on { service.change() }
        XCTAssertEqual(clock.delays, [])
        follower.setEnabled(true)
        settle()
        XCTAssertTrue(service.isFollowed)
        observation?.cancel()
        settle()
        XCTAssertFalse(service.isFollowed)
        on { service.change() }
        XCTAssertEqual(clock.delays, [])
    }

    func testTheSwitchAsksOnlyWhenItChangesAndSomeoneNeedsTheAnswer() {
        for isEnabled in [false, true] { follower.setEnabled(isEnabled) }
        settle()
        XCTAssertTrue(service.asked.isEmpty)
        observe()
        follower.setEnabled(true)
        settle()
        XCTAssertEqual(service.asked.count, 1)
        XCTAssertEqual(routes, [.waiting])
    }

    func testWhoWatchesOnlyTheSwitchNeverAsksTheSystem() {
        var switches: [Bool] = []
        let watching = follower.observeSwitch { [unowned self] isEnabled in
            dispatchPrecondition(condition: .onQueue(queue))
            switches.append(isEnabled)
        }
        settle()
        for isEnabled in [true, false, false, true] { follower.setEnabled(isEnabled) }
        settle()
        XCTAssertEqual(switches, [true, false, true])
        XCTAssertTrue(service.asked.isEmpty)
        XCTAssertFalse(network.isFollowed || service.isFollowed)
        observe()
        reply(0, .socks5(office))
        XCTAssertEqual(switches, [true, false, true], "an answer of the system doesn't touch the switch")
        watching.cancel()
        follower.setEnabled(false)
        settle()
        XCTAssertEqual(switches, [true, false, true])
        XCTAssertEqual(routes, [.waiting, .socks5(office), .direct])
    }

    func testTheSwitchIsOnByDefaultAndSaved() {
        XCTAssertTrue(SystemProxyFollower.isEnabled(in: settings))
        observe()
        reply(0, .socks5(office))
        follower.setEnabled(false)
        settle()
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: false, answer: nil, route: .direct))
        XCTAssertFalse(network.isFollowed)

        observation = nil
        settle()
        (heard, follower) = ([], makeFollower())
        observe()
        XCTAssertEqual(heard, [SystemProxyStatus(isEnabled: false, answer: nil, route: .direct)])
        XCTAssertEqual(service.asked.count, 1)
        follower.setEnabled(true)
        settle()
        XCTAssertEqual(heard.last, SystemProxyStatus(isEnabled: true, answer: nil, route: .waiting))
        XCTAssertEqual(service.asked.count, 2)
    }

    func testAnAnswerAfterTheSwitchIsOffChangesNothing() {
        observe()
        follower.setEnabled(false)
        settle()
        reply(0, .socks5(office))
        XCTAssertEqual(routes, [.waiting, .direct])
        XCTAssertEqual(clock.delays, [])
        follower.setEnabled(true)
        settle()
        reply(1, .socks5(office))
        for isEnabled in [false, true] { follower.setEnabled(isEnabled) }
        settle()
        reply(2, .unavailable)
        XCTAssertEqual(routes, [.waiting, .direct, .waiting, .socks5(office), .direct, .waiting, .direct], "a proxy from before the switch is forgotten")
    }

    func testNothingIsFollowedWithoutObservers() {
        observe()
        var second: PlatformObservation? = follower.observe { _ in }
        settle()
        XCTAssertEqual(service.asked.count, 1)
        reply(0, .unavailable)
        second?.cancel()
        settle()
        XCTAssertTrue(network.isFollowed)
        observation?.cancel()
        settle()
        XCTAssertFalse(network.isFollowed)
        XCTAssertEqual(clock.delays, [])
        second = nil
    }

    func testAReturningObserverStartsFromTheProxyThatWasInUse() {
        observe()
        reply(0, .socks5(office))
        observation?.cancel()
        settle()
        observe()
        XCTAssertEqual(routes, [.waiting, .socks5(office), .socks5(office)])
        XCTAssertEqual(service.asked.count, 2)
        XCTAssertEqual(clock.delays, [])
        reply(1, .unavailable)
        XCTAssertEqual(heard.last?.route, .socks5(office))
    }

    func testAReturningObserverWaitsAgainAfterADirectAnswer() {
        observe()
        reply(0, .direct)
        observation?.cancel()
        settle()
        observe()
        XCTAssertEqual(routes, [.waiting, .direct, .waiting])
    }

    func testAReturningObserverStartsAfresh() {
        observe()
        on { network.report(1) }
        reply(0, .unavailable)
        on { clock.fire(5) }
        reply(1, .unavailable)
        on { network.report(nil, isConnected: false) }
        observation?.cancel()
        settle()
        observe(at: 2)
        XCTAssertEqual(service.asked.count, 3)
        reply(2, .unavailable)
        XCTAssertEqual(clock.delays, [5])
    }

    func testTheOwnTimerAsksAgain() {
        var limits = SystemProxyFollower.Limits()
        limits.retries = [0.02]
        follower = SystemProxyFollower(service: service, network: network, url: url, settings: settings, limits: limits, queue: queue)
        observe()
        reply(0, .unavailable)
        for _ in 0 ..< 200 where queue.sync(execute: { service.asked.count }) < 2 { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(queue.sync { service.asked.count }, 2)
    }

    func testPlatformInstallSystemProxyAndOverlay() {
        final class Overlay: PlatformServicing {
            let base: PlatformServicing
            init(_ base: PlatformServicing = Platform.headless()) { self.base = base }
            var workspace: PlatformWorkspace { base.workspace }
            var accessibility: PlatformAccessibility { base.accessibility }
            var pasteboard: PlatformPasteboard { base.pasteboard }
            var screens: PlatformScreens { base.screens }
            var cursor: PlatformCursor { base.cursor }
            var haptics: PlatformHaptics { base.haptics }
            var sounds: PlatformSounds { base.sounds }
            var notifications: PlatformNotifications { base.notifications }
            var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
            var filePanels: PlatformFilePanels { base.filePanels }
            var sharing: PlatformSharing { base.sharing }
            var mediaControls: PlatformMediaControls { base.mediaControls }
            var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
            var location: PlatformLocation { base.location }
            var userVerification: PlatformUserVerification { base.userVerification }
            var application: PlatformApplication { base.application }
            var input: PlatformInput { base.input }
            var glass: PlatformGlassFactory { base.glass }
            var fonts: PlatformFonts { base.fonts }
            var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
            var compositor: PlatformCompositor { base.compositor }
            func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
        }

        final class Overriding: PlatformServicing {
            let base: PlatformServicing
            let own: PlatformSystemProxy
            init(_ base: PlatformServicing = Platform.headless(), own: PlatformSystemProxy) {
                self.base = base
                self.own = own
            }
            var systemProxy: PlatformSystemProxy { own }
            var workspace: PlatformWorkspace { base.workspace }
            var accessibility: PlatformAccessibility { base.accessibility }
            var pasteboard: PlatformPasteboard { base.pasteboard }
            var screens: PlatformScreens { base.screens }
            var cursor: PlatformCursor { base.cursor }
            var haptics: PlatformHaptics { base.haptics }
            var sounds: PlatformSounds { base.sounds }
            var notifications: PlatformNotifications { base.notifications }
            var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
            var filePanels: PlatformFilePanels { base.filePanels }
            var sharing: PlatformSharing { base.sharing }
            var mediaControls: PlatformMediaControls { base.mediaControls }
            var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
            var location: PlatformLocation { base.location }
            var userVerification: PlatformUserVerification { base.userVerification }
            var application: PlatformApplication { base.application }
            var input: PlatformInput { base.input }
            var glass: PlatformGlassFactory { base.glass }
            var fonts: PlatformFonts { base.fonts }
            var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
            var compositor: PlatformCompositor { base.compositor }
            func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
        }

        let previous = Platform.current
        defer {
            Platform.installSystemProxy(nil)
            Platform.install(previous)
        }

        Platform.installSystemProxy(nil)
        Platform.install(Platform.headless())
        XCTAssertTrue(Platform.current.systemProxy is NoopSystemProxy)

        let installed = Service()
        XCTAssertTrue(Platform.installSystemProxy(installed))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === installed)

        Platform.install(Overlay(Platform.current))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === installed)

        let own = Service()
        Platform.install(Overriding(own: own))
        XCTAssertFalse(Platform.installSystemProxy(installed))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === own)

        Platform.install(Platform.headless())
        let direct = Platform.headless(systemProxy: own)
        XCTAssertTrue((direct.systemProxy as AnyObject) === own)

        XCTAssertTrue(Platform.installSystemProxy(NoopSystemProxy()))
        XCTAssertTrue(Platform.current.systemProxy is NoopSystemProxy)

        XCTAssertTrue(Platform.installSystemProxy(nil))
        XCTAssertTrue(Platform.current.systemProxy is NoopSystemProxy)
    }
}
