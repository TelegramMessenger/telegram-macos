import PlatformLinux
import PlatformServices
import XCTest

final class LinuxSessionBusTests: XCTestCase {
    private let host = FakeSessionHost()
    private var received: [PlatformWorkspaceEvent] = []
    private var deliveries: [() -> Void] = []
    private var observations: [PlatformObservation] = []
    private var events: DesktopSessionEvents?

    private func start(observing: [PlatformWorkspaceEvent] = PlatformWorkspaceEvent.allCases) {
        let events = DesktopSessionEvents(bus: LinuxSessionBus(host: host), deliver: { [unowned self] in self.deliveries.append($0) })
        observations = observing.map { event in events.observe(event) { [unowned self] in self.received.append(event) } }
        self.events = events
    }

    private func deliver() -> [PlatformWorkspaceEvent] {
        deliveries.forEach { $0() }
        defer { (deliveries, received) = ([], []) }
        return received
    }

    private func events(after changes: LinuxSessionChange...) -> [PlatformWorkspaceEvent] {
        changes.forEach { host.send($0) }
        return deliver()
    }

    private func changeSession(active: Bool, locked: Bool) -> [PlatformWorkspaceEvent] {
        host.session = ["Active": active, "LockedHint": locked]
        return events(after: .properties(.login, changed: ["LockedHint"], invalidated: ["Active"]))
    }

    private func changeDisplays(_ mode: Int32?) -> [PlatformWorkspaceEvent] {
        host.powerSaveMode = mode
        return events(after: .properties(.display, changed: [], invalidated: ["PowerSaveMode"]))
    }

    func testAStartInALockedSessionWithDisplaysOffIsKnown() {
        host.session = ["Active": true, "LockedHint": true]
        host.powerSaveMode = 3
        host.answersLater = true
        start()
        XCTAssertEqual(events?.isSessionAvailable, true)
        XCTAssertNil(events?.isScreenLocked)
        host.answer()
        XCTAssertEqual(events?.isSessionAvailable, false)
        XCTAssertEqual(events?.isScreenLocked, true)
        XCTAssertEqual(deliver(), [.screenDidLock, .sessionDidResignActive, .screensDidSleep])
    }

    func testEqualValuesAndOtherPropertiesReportNothing() {
        start()
        let reads = host.reads
        XCTAssertEqual(events(after: .properties(.login, changed: ["IdleHint"], invalidated: ["State"]),
                              .properties(.display, changed: ["HasExternalMonitor"], invalidated: [])), [])
        XCTAssertEqual(host.reads, reads)
        XCTAssertEqual(changeSession(active: true, locked: false) + changeDisplays(0), [])
        XCTAssertEqual(host.reads, reads + 2)
        XCTAssertEqual(events(after: .screenSaver(false), .prepareForSleep(false)), [])
    }

    func testSleepWaitsForTheObserversAndTheNextSleepIsDelayedAgain() {
        start()
        for _ in 0..<2 {
            XCTAssertEqual(host.heldDelays, 1)
            host.send(.prepareForSleep(true))
            host.send(.prepareForSleep(true))
            XCTAssertEqual(host.heldDelays, 1)
            XCTAssertEqual(deliver(), [.willSleep])
            XCTAssertEqual(host.heldDelays, 0)
            XCTAssertEqual(events(after: .prepareForSleep(false)), [.didWake])
        }
        XCTAssertEqual(host.heldDelays, 1)
    }

    func testSleepIsNotDelayedWithoutObservers() {
        start(observing: [.didWake])
        host.send(.prepareForSleep(true))
        XCTAssertEqual(host.heldDelays, 0)
    }

    func testObserversThatFinishAfterTheWakeKeepTheNewDelay() {
        start()
        host.send(.prepareForSleep(true))
        host.send(.prepareForSleep(false))
        XCTAssertEqual(host.heldDelays, 1)
        XCTAssertEqual(deliver(), [.willSleep, .didWake])
        XCTAssertEqual(host.heldDelays, 1)
    }

    func testADelayGrantedDuringSleepLastsUntilTheObserversFinished() {
        host.answersLater = true
        start()
        host.send(.prepareForSleep(true))
        host.answer()
        XCTAssertEqual(host.heldDelays, 1)
        XCTAssertEqual(deliver(), [.willSleep])
        XCTAssertEqual(host.heldDelays, 0)

        host.send(.prepareForSleep(false))
        XCTAssertEqual(events(after: .prepareForSleep(true)), [.didWake, .willSleep])
        host.answer()
        XCTAssertEqual(host.heldDelays, 0)
    }

    func testSleepIsReportedWhenTheDelayIsRefused() {
        host.grantsDelays = false
        start()
        XCTAssertEqual(events(after: .prepareForSleep(true), .prepareForSleep(false)), [.willSleep, .didWake])
    }

    func testTheLockComesFromTheSessionAndTheScreenSaverOnce() {
        start()
        let locked: [PlatformWorkspaceEvent] = [.screenDidLock, .sessionDidResignActive]
        let unlocked: [PlatformWorkspaceEvent] = [.screenDidUnlock, .sessionDidBecomeActive]
        XCTAssertEqual(changeSession(active: true, locked: true), locked)
        XCTAssertEqual(changeSession(active: true, locked: false), unlocked)
        XCTAssertEqual(events(after: .screenSaver(true)), locked)
        XCTAssertEqual(events(after: .screenSaver(false)), unlocked)

        XCTAssertEqual(changeSession(active: true, locked: true) + events(after: .screenSaver(true)), locked)
        XCTAssertEqual(changeSession(active: true, locked: false) + events(after: .screenSaver(false)), unlocked)
        XCTAssertEqual(events(after: .screenSaver(true)) + changeSession(active: true, locked: true), locked)
        XCTAssertEqual(events(after: .screenSaver(false)) + changeSession(active: true, locked: false), unlocked)
    }

    func testASessionThatIsSwitchedAndLockedNeverLooksAvailable() {
        start()
        XCTAssertEqual(changeSession(active: false, locked: false), [.sessionDidResignActive])
        XCTAssertEqual(changeSession(active: true, locked: true), [.screenDidLock])
        XCTAssertEqual(changeSession(active: false, locked: false), [.screenDidUnlock])
        XCTAssertEqual(changeSession(active: true, locked: false), [.sessionDidBecomeActive])
    }

    func testDisplaySleepIgnoresUnknownModes() {
        start()
        for mode in [-1, 4, nil] as [Int32?] { XCTAssertEqual(changeDisplays(mode), []) }
        for mode in 1...3 as ClosedRange<Int32> {
            XCTAssertEqual(changeDisplays(mode), [.screensDidSleep])
            XCTAssertEqual(changeDisplays(-1), [])
            XCTAssertEqual(changeDisplays(0), [.screensDidWake])
        }
    }

    func testARestartOfTheLoginServiceDuringSleepWhileLocked() {
        start()
        XCTAssertEqual(changeSession(active: true, locked: true), [.screenDidLock, .sessionDidResignActive])
        XCTAssertEqual(events(after: .prepareForSleep(true)), [.willSleep])
        XCTAssertEqual(host.heldDelays, 0)
        XCTAssertEqual(events(after: .owner(.login, isRunning: false)), [.didWake])
        XCTAssertEqual(events(after: .owner(.login, isRunning: true)), [])
        XCTAssertEqual(host.heldDelays, 1)
        XCTAssertEqual(changeSession(active: true, locked: false), [.screenDidUnlock, .sessionDidBecomeActive])
    }

    func testRestartsOfTheScreenSaverAndTheDisplayService() {
        start()
        host.screenSaver = true
        host.powerSaveMode = 3
        for _ in 0..<2 {
            XCTAssertEqual(events(after: .owner(.screenSaver, isRunning: true)), [.screenDidLock, .sessionDidResignActive])
            XCTAssertEqual(events(after: .owner(.screenSaver, isRunning: false)), [.screenDidUnlock, .sessionDidBecomeActive])
            XCTAssertEqual(events(after: .owner(.display, isRunning: true)), [.screensDidSleep])
            XCTAssertEqual(events(after: .owner(.display, isRunning: false)), [.screensDidWake])
        }
        XCTAssertEqual(host.heldDelays, 1)
    }

    func testALateReplyNeverReplacesANewerSignal() {
        host.powerSaveMode = 3
        host.answersLater = true
        start()
        host.send(.screenSaver(true))
        host.send(.owner(.display, isRunning: false))
        host.answer()
        XCTAssertEqual(deliver(), [.screenDidLock, .sessionDidResignActive])
        XCTAssertEqual(events(after: .screenSaver(false)), [.screenDidUnlock, .sessionDidBecomeActive])
    }

    func testOnlyTheNewestReadOfTheSessionCountsAndAWakeKeepsIt() {
        host.answersLater = true
        start()
        XCTAssertEqual(changeSession(active: true, locked: true) + events(after: .prepareForSleep(false)), [])
        host.answer(newestFirst: true)
        XCTAssertEqual(deliver(), [.screenDidLock, .sessionDidResignActive])
    }

    func testCancelEndsTheSignalsAndReleasesTheDelay() {
        var signals: [DesktopSessionSignal] = []
        let bus = LinuxSessionBus(host: host)
        let running = bus.observe { signal, _ in signals.append(signal) }
        host.send(.prepareForSleep(true))
        XCTAssertEqual(host.heldDelays, 1)
        running.cancel()
        XCTAssertEqual(host.heldDelays, 0)
        XCTAssertFalse(host.isObserved)

        host.answersLater = true
        let pending = bus.observe { signal, _ in signals.append(signal) }
        signals = []
        pending.cancel()
        host.answer()
        XCTAssertEqual(host.heldDelays, 0)
        XCTAssertEqual(signals, [])
    }
}

private final class FakeSessionHost: LinuxSessionHost {
    var session: [String: Bool]? = ["Active": true, "LockedHint": false]
    var screenSaver: Bool? = false
    var powerSaveMode: Int32? = 0
    var grantsDelays = true
    var answersLater = false
    private(set) var reads = 0
    private(set) var heldDelays = 0
    private var answers: [() -> Void] = []
    private var handler: ((LinuxSessionChange) -> Void)?

    var isObserved: Bool { handler != nil }

    func send(_ change: LinuxSessionChange) { handler?(change) }

    func answer(newestFirst: Bool = false) {
        let answers = newestFirst ? self.answers.reversed() : self.answers
        self.answers = []
        answers.forEach { $0() }
    }

    private func schedule(_ answer: @escaping () -> Void) {
        if answersLater { answers.append(answer) } else { answer() }
    }

    private func read<Value>(_ value: Value, _ reply: @escaping (Value) -> Void) {
        reads += 1
        schedule { reply(value) }
    }

    func readLoginSession(_ reply: @escaping ([String: Bool]?) -> Void) { read(session, reply) }
    func readScreenSaver(_ reply: @escaping (Bool?) -> Void) { read(screenSaver, reply) }
    func readPowerSaveMode(_ reply: @escaping (Int32?) -> Void) { read(powerSaveMode, reply) }

    func inhibitSleep(_ reply: @escaping (PlatformObservation?) -> Void) {
        schedule { [unowned self] in
            guard self.grantsDelays else { return reply(nil) }
            self.heldDelays += 1
            reply(PlatformBlockObservation { [weak self] in self?.heldDelays -= 1 })
        }
    }

    func observe(_ handler: @escaping (LinuxSessionChange) -> Void) -> PlatformObservation {
        self.handler = handler
        return PlatformBlockObservation { [weak self] in self?.handler = nil }
    }
}
