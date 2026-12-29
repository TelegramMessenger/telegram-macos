import PlatformServices
import SwiftSignalKit
import XCTest
@testable import TelegramContext

final class AccountPresenceTests: XCTestCase {
    private var isInUse = true, isLocked = false, idleTime = 0.0, support: Set<String> = []
    private var kept: [String: [String]] = [:]
    private var observers: [PlatformWorkspaceEvent: () -> Void] = [:]
    private let accounts = Promise<[(account: String, isPrimary: Bool)]>(), clock = ValuePipe<Void>()

    private func open(_ names: String...) { accounts.set(.single(names.map { ($0, $0 == names[0]) })) }

    private func presence() -> AccountPresence {
        let device = AccountPresence.Device(isInUse: { self.isInUse }, idleTime: { self.idleTime }, changes: clock.signal()) { event, handler in
            self.observers[event] = handler
            return PlatformBlockObservation { self.observers[event] = nil }
        }
        return AccountPresence(accounts.get(), device: device, isLocked: { self.isLocked }, isSupport: { self.support.contains($0) }) { account, isConnected, isOnline in
            self.kept[account, default: []].append(isOnline ? "online" : isConnected ? "connected" : "off")
        }
    }

    private func changes(_ change: () -> Void = {}) -> [String: [String]] {
        kept = [:]
        change()
        return kept
    }

    func testOpenedAccountsStayConnectedAndOnlyTheFirstOneIsOnline() {
        let presence = presence()
        XCTAssertEqual(changes { open("first") }, ["first": ["connected"]])
        XCTAssertEqual(changes(tick), ["first": ["online"]])
        XCTAssertEqual(changes { open("first", "second") }, ["first": ["online"], "second": ["connected"]])
        XCTAssertEqual(changes { open("second", "first") }, ["first": ["connected"], "second": ["online"]])
        XCTAssertEqual(changes { open("second") }, ["second": ["online"]])
        withExtendedLifetime(presence) {}
    }

    func testAnOpenSupportAccountIsOnlineToo() {
        let presence = presence()
        open("first", "support")
        support = ["support"]
        XCTAssertEqual(changes(tick), ["first": ["online"], "support": ["online"]])
        withExtendedLifetime(presence) {}
    }

    func testEveryTickSaysTheStateAgain() {
        let presence = presence()
        open("first")
        XCTAssertEqual(changes { (0 ..< 10).forEach { _ in tick() } }, ["first": Array(repeating: "online", count: 10)])
        withExtendedLifetime(presence) {}
    }

    func testTheUserIsOfflineAfterThirtySecondsWithoutInputBehindAnotherAppAndWithThePasscode() {
        let presence = presence()
        open("first")
        idleTime = 29.9
        XCTAssertEqual(changes(tick), ["first": ["online"]])
        idleTime = 30
        XCTAssertEqual(changes(tick), ["first": ["connected"]])
        idleTime = 0
        XCTAssertEqual(changes(tick), ["first": ["online"]])
        isInUse = false
        XCTAssertEqual(changes(tick), ["first": ["connected"]])
        (isInUse, isLocked) = (true, true)
        XCTAssertEqual(changes(presence.update), ["first": ["connected"]])
        isLocked = false
        XCTAssertEqual(changes(presence.update), ["first": ["online"]])
    }

    func testAccountsStayConnectedWhileOnlyTheScreensSleep() {
        let presence = presence()
        open("first", "second")
        tick()
        XCTAssertEqual(changes(observers[.screensDidSleep]!), ["first": ["connected"], "second": ["connected"]])
        XCTAssertEqual(changes(tick), ["first": ["connected"], "second": ["connected"]])
        XCTAssertEqual(changes(observers[.screensDidWake]!), ["first": ["online"], "second": ["connected"]])
        withExtendedLifetime(presence) {}
    }

    func testSleepEndsTheConnectionUntilTheComputerIsAwake() {
        let presence = presence()
        open("first", "second")
        tick()
        observers[.screensDidSleep]!()
        XCTAssertEqual(changes(observers[.willSleep]!), ["first": ["off"], "second": ["off"]])
        XCTAssertEqual(changes(tick), ["first": ["off"], "second": ["off"]])
        XCTAssertEqual(changes(observers[.didWake]!), ["first": ["connected"], "second": ["connected"]])
        XCTAssertEqual(changes(observers[.willSleep]!), ["first": ["off"], "second": ["off"]])
        XCTAssertEqual(changes(observers[.screensDidWake]!), ["first": ["off"], "second": ["off"]])
        XCTAssertEqual(changes(observers[.didWake]!), ["first": ["online"], "second": ["connected"]])
        withExtendedLifetime(presence) {}
    }

    func testNothingIsObservedAfterTheEnd() {
        do {
            let presence = presence()
            open("first")
            XCTAssertEqual(observers.count, 4)
            withExtendedLifetime(presence) {}
        }
        XCTAssertEqual(changes(tick), [:])
        XCTAssertEqual(changes { open("second") }, [:])
        XCTAssertTrue(observers.isEmpty)
    }

    func testDeviceChangesStopsTimerWhileInactiveHiddenOrOccluded() {
        let center = NotificationCenter(), changed = Notification.Name("test.presence.changed")
        var active = false, ticks = 0
        let token = AccountPresence.Device.changes(center: center, interval: 0.02, isActive: { active }, names: [changed]).start(next: { ticks += 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(ticks, 0)
        active = true
        center.post(name: changed, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertGreaterThanOrEqual(ticks, 3)
        active = false
        center.post(name: changed, object: nil)
        let afterPause = ticks
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(ticks, afterPause)
        token.dispose()
        active = true
        center.post(name: changed, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(ticks, afterPause)
    }

    private func tick() { clock.putNext(()) }
}
