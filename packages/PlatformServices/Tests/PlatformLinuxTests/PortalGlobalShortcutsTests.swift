import PlatformLinux
import PlatformServices
import XCTest

final class PortalGlobalShortcutsTests: XCTestCase {
    private final class Bus: PortalGlobalShortcutsBus {
        let uniqueName = ":1.42"
        var tokens: [String] = []
        var sessions: [String] = []
        var bound: [(shortcut: PortalShortcut, parent: String)] = []
        var replies: [(String?) -> Void] = []
        var responses: [String: (PortalShortcutResponse) -> Void] = [:]
        var signals: [Int: (PortalShortcutSignal) -> Void] = [:]
        var closed: [String] = []
        private var lastID = 0
        var request: String { "/org/freedesktop/portal/desktop/request/1_42/\(tokens.last ?? "")" }
        var session: String { "/org/freedesktop/portal/desktop/session/1_42/\(sessions.last ?? "")" }

        func createSession(token: String, sessionToken: String, reply: @escaping (String?) -> Void) {
            tokens.append(token)
            sessions.append(sessionToken)
            replies.append(reply)
        }

        func bind(session: String, shortcut: PortalShortcut, parent: String, token: String, reply: @escaping (String?) -> Void) {
            XCTAssertEqual(session, self.session)
            tokens.append(token)
            bound.append((shortcut, parent))
            replies.append(reply)
        }

        func onResponse(handle: String, _ handler: @escaping (PortalShortcutResponse) -> Void) -> PlatformObservation {
            responses[handle] = handler
            return PlatformBlockObservation { [weak self] in self?.responses[handle] = nil }
        }

        func onSignal(_ handler: @escaping (PortalShortcutSignal) -> Void) -> PlatformObservation {
            lastID += 1
            let id = lastID
            signals[id] = handler
            return PlatformBlockObservation { [weak self] in self?.signals[id] = nil }
        }

        func close(request: String) { closed.append(request) }
        func close(session: String) { closed.append(session) }
        func send(_ signal: PortalShortcutSignal) { signals.values.forEach { $0(signal) } }
        func press() { send(.activated(session: session, id: "talk")) }
        func release() { send(.deactivated(session: session, id: "talk")) }
        func reply() { replies.removeFirst()(request) }
        func respond(_ response: PortalShortcutResponse) { responses[request]?(response) }
    }

    private final class SessionBus: DesktopSessionBus {
        var send: (DesktopSessionSignal, @escaping () -> Void) -> Void = { _, _ in }

        func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
            send = handler
            return PlatformBlockObservation {}
        }
    }

    private final class Window: PortalParentWindow {
        let portalIdentifier = "wayland:call"
        func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private let bus = Bus()
    private let sessionBus = SessionBus()
    private let window = Window()
    private var timers: [Int: (delay: TimeInterval, action: () -> Void)] = [:]
    private var lastTimer = 0
    private var received: [PortalShortcutEvent] = []
    private var binding: PlatformObservation?
    private lazy var sessionEvents = DesktopSessionEvents(bus: sessionBus, deliver: { $0() })
    private lazy var shortcuts = PortalGlobalShortcuts(bus: bus, sessionEvents: sessionEvents, schedule: { [unowned self] delay, action in
        self.lastTimer += 1
        let id = self.lastTimer
        self.timers[id] = (delay, action)
        return PlatformBlockObservation { [weak self] in self?.timers[id] = nil }
    }, deliver: { $0() })
    private let talk = PortalShortcut(id: "talk", description: "Push to talk", preferredTrigger: "CTRL+space")!

    private func begin() {
        binding = shortcuts.bind(talk, parent: window) { [unowned self] in self.received.append($0) }
    }

    private func create() {
        bus.reply()
        bus.respond(.init(code: 0, session: bus.session))
    }

    private func bind(trigger: String? = "Ctrl+Space") {
        create()
        bus.reply()
        bus.respond(.init(code: 0, shortcuts: [.init(id: "talk", triggerDescription: trigger)]))
    }

    private func beginAndBind() {
        begin()
        bind()
        XCTAssertEqual(received, [.bound(trigger: "Ctrl+Space")])
        received = []
    }

    private func fire() {
        let actions = timers.values.map(\.action)
        timers = [:]
        actions.forEach { $0() }
    }

    private func assertEnded(_ expected: [PortalShortcutEvent], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(received, expected, file: file, line: line)
        XCTAssertTrue(bus.responses.isEmpty && bus.signals.isEmpty && timers.isEmpty, file: file, line: line)
        XCTAssertEqual(bus.closed.last, bus.session, file: file, line: line)
    }

    func testAPressAndItsReleaseAreReportedOnce() {
        begin()
        bus.press()
        XCTAssertEqual(timers.values.map(\.delay), [PortalGlobalShortcuts.timeout])
        create()
        bus.press()
        XCTAssertEqual(bus.bound.map(\.shortcut), [talk])
        XCTAssertEqual(bus.bound.map(\.parent), ["wayland:call"])
        bus.reply()
        XCTAssertTrue(timers.isEmpty)
        bus.respond(.init(code: 0, shortcuts: [.init(id: "other", triggerDescription: "F1"), .init(id: "talk", triggerDescription: " Ctrl+\nSpace ")]))
        for _ in 0 ..< 2 { bus.press() }
        for _ in 0 ..< 2 { bus.release() }
        XCTAssertEqual(received, [.bound(trigger: "Ctrl+Space"), .pressed, .released(isCancelled: false)])
        XCTAssertEqual(bus.closed, [])
    }

    func testOtherSessionsAndShortcutsAreIgnored() {
        beginAndBind()
        bus.send(.activated(session: "/other", id: "talk"))
        bus.send(.activated(session: bus.session, id: "other"))
        bus.press()
        bus.send(.deactivated(session: "/other", id: "talk"))
        bus.send(.deactivated(session: bus.session, id: "other"))
        bus.send(.changed(session: "/other", shortcuts: [.init(id: "talk", triggerDescription: "F1")]))
        bus.send(.changed(session: bus.session, shortcuts: [.init(id: "other", triggerDescription: "F1")]))
        bus.send(.closed(session: "/other"))
        XCTAssertEqual(received, [.pressed])
    }

    func testResponsesMayArriveBeforeTheirReplies() {
        begin()
        let created = bus.request
        bus.respond(.init(code: 0, session: bus.session))
        bus.replies.removeFirst()(created)
        XCTAssertEqual(timers.count, 1)
        let bound = bus.request
        bus.respond(.init(code: 0, shortcuts: [.init(id: "talk", triggerDescription: nil)]))
        bus.replies.removeFirst()(bound)
        XCTAssertEqual(received, [.bound(trigger: nil)])
        XCTAssertTrue(timers.isEmpty)
        XCTAssertEqual(bus.closed, [])
    }

    func testRefusalsAndMalformedAnswersFailOnce() {
        let creating: [(PortalShortcutResponse, PortalShortcutError)] = [
            (.init(code: 1), .denied), (.init(code: 2), .unavailable), (.init(code: 9), .unavailable),
            (.init(code: 0), .unavailable), (.init(code: 0, session: "/other"), .unavailable),
        ]
        for (response, error) in creating {
            received = []
            begin()
            bus.reply()
            let respond = bus.responses[bus.request]
            respond?(response)
            respond?(.init(code: 0, session: bus.session))
            assertEnded([.failed(error)])
        }
        XCTAssertTrue(bus.bound.isEmpty)
        let own = PortalBoundShortcut(id: "talk", triggerDescription: "F1")
        let binding: [(PortalShortcutResponse, PortalShortcutError)] = [
            (.init(code: 1), .denied), (.init(code: 2), .unavailable), (.init(code: 0), .unavailable),
            (.init(code: 0, shortcuts: []), .denied), (.init(code: 0, shortcuts: [own, own]), .unavailable),
        ]
        for (response, error) in binding {
            received = []
            begin()
            create()
            bus.reply()
            let respond = bus.responses[bus.request]
            respond?(response)
            respond?(.init(code: 0, shortcuts: [own]))
            assertEnded([.failed(error)])
        }
    }

    func testRejectedCallsAndForeignHandlesFail() {
        for (handle, error) in [(nil, .unsupported), ("/other", .unavailable)] as [(String?, PortalShortcutError)] {
            received = []
            begin()
            bus.replies.removeFirst()(handle)
            assertEnded([.failed(error)])
            received = []
            begin()
            create()
            bus.replies.removeFirst()(handle)
            assertEnded([.failed(.unavailable)])
        }
    }

    func testMissingRepliesTimeOutButTheDialogMayStayOpen() {
        begin()
        fire()
        assertEnded([.failed(.unavailable)])
        bus.closed = []
        bus.reply()
        XCTAssertEqual(bus.closed, [bus.request, bus.session])

        received = []
        begin()
        create()
        fire()
        assertEnded([.failed(.unavailable)])
        bus.replies = []

        received = []
        begin()
        create()
        bus.reply()
        XCTAssertTrue(timers.isEmpty)
        XCTAssertEqual(received, [])
    }

    func testCancellationIsSilentAndClosesWhatWasOpened() {
        begin()
        binding?.cancel()
        assertEnded([])
        bus.closed = []
        bus.reply()
        XCTAssertEqual(bus.closed, [bus.request, bus.session])

        begin()
        create()
        bus.reply()
        bus.closed = []
        binding?.cancel()
        XCTAssertEqual(bus.closed, [bus.request, bus.session])
        assertEnded([])

        beginAndBind()
        bus.press()
        received = []
        bus.closed = []
        binding = nil
        XCTAssertEqual(bus.closed, [bus.session])
        assertEnded([])
    }

    func testARestartedServiceReleasesTheHoldAndBindsAgain() {
        beginAndBind()
        let first = bus.session
        for _ in 0 ..< PortalGlobalShortcuts.restarts {
            received = []
            bus.press()
            bus.send(.serviceLost)
            XCTAssertEqual(received, [.pressed, .released(isCancelled: true)])
            XCTAssertEqual(timers.values.map(\.delay), [PortalGlobalShortcuts.restartDelay])
            fire()
            bind()
            XCTAssertEqual(received.last, .bound(trigger: "Ctrl+Space"))
        }
        XCTAssertEqual(bus.signals.count, 1)
        XCTAssertNotEqual(bus.session, first)
        received = []
        bus.send(.activated(session: first, id: "talk"))
        bus.press()
        bus.send(.serviceLost)
        assertEnded([.pressed, .released(isCancelled: true), .failed(.unavailable)])
    }

    func testALossWhileOpeningFailsAndACancelledRestartStaysClosed() {
        begin()
        bus.send(.serviceLost)
        assertEnded([.failed(.unavailable)])
        bus.replies = []
        received = []
        beginAndBind()
        bus.send(.serviceLost)
        let count = bus.sessions.count
        let restart = timers.values.first?.action
        binding?.cancel()
        XCTAssertTrue(timers.isEmpty)
        restart?()
        XCTAssertEqual(bus.sessions.count, count)
        XCTAssertEqual(received, [])
    }

    func testAClosedSessionEndsTheHold() {
        beginAndBind()
        bus.press()
        bus.send(.closed(session: bus.session))
        assertEnded([.pressed, .released(isCancelled: true), .failed(.unavailable)])
    }

    func testAChangedTriggerEndsTheHold() {
        beginAndBind()
        bus.press()
        bus.send(.changed(session: bus.session, shortcuts: [.init(id: "talk", triggerDescription: "F9")]))
        bus.release()
        XCTAssertEqual(received, [.pressed, .released(isCancelled: true), .bound(trigger: "F9")])
    }

    func testSleepAndLockEndTheHoldAndTheNextPressWorks() {
        beginAndBind()
        for (starts, ends) in [(.sleeping(true), .sleeping(false)), (.displaysAsleep(true), .displaysAsleep(false)), (.locked(true), .locked(false))] as [(DesktopSessionSignal, DesktopSessionSignal)] {
            received = []
            bus.press()
            sessionBus.send(starts) {}
            sessionBus.send(ends) {}
            bus.release()
            XCTAssertEqual(received, [.pressed, .released(isCancelled: true)])
        }
        received = []
        bus.press()
        XCTAssertEqual(received, [.pressed])
    }

    func testALockEndsTheHoldAfterTheCallerDropsTheProvider() {
        var events: DesktopSessionEvents? = DesktopSessionEvents(bus: sessionBus, deliver: { $0() })
        var provider: PortalGlobalShortcuts? = PortalGlobalShortcuts(bus: bus, sessionEvents: events!, schedule: { _, _ in PlatformBlockObservation {} }, deliver: { $0() })
        binding = provider?.bind(talk) { [unowned self] in self.received.append($0) }
        weak var kept = events
        (events, provider) = (nil, nil)
        XCTAssertNotNil(kept)
        bind()
        received = []
        bus.press()
        sessionBus.send(.locked(true)) {}
        bus.press()
        XCTAssertEqual(received, [.pressed, .released(isCancelled: true)])
        sessionBus.send(.locked(false)) {}
        bus.press()
        XCTAssertEqual(received.last, .pressed)
        binding = nil
        XCTAssertNil(kept)
    }

    func testALongTriggerDescriptionIsBounded() {
        begin()
        bind(trigger: "a" + String(repeating: "\u{301}", count: 10_000))
        guard case let .bound(trigger?) = received.first else { return XCTFail("\(received)") }
        XCTAssertEqual(trigger.unicodeScalars.count, 100)
    }

    func testTheHandlerMayCancelDuringAnEvent() {
        binding = shortcuts.bind(talk) { [unowned self] in
            self.received.append($0)
            if $0 == .pressed { self.binding?.cancel() }
        }
        bind()
        bus.press()
        bus.release()
        XCTAssertEqual(bus.bound.last?.parent, "")
        assertEnded([.bound(trigger: "Ctrl+Space"), .pressed])
    }

    func testInvalidShortcutsAreRefused() {
        XCTAssertNil(PortalShortcut(id: "", description: "Talk", preferredTrigger: nil))
        XCTAssertNil(PortalShortcut(id: "talk", description: "a\0b", preferredTrigger: nil))
        XCTAssertNil(PortalShortcut(id: "talk", description: "Talk", preferredTrigger: "F1\0"))
    }

    func testRecordedKeysBecomePreferredTriggers() {
        XCTAssertEqual(PortalShortcutTrigger.preferred(keyCodes: [49], modifiers: .control), "CTRL+space")
        XCTAssertEqual(PortalShortcutTrigger.preferred(keyCodes: [0], modifiers: [.command, .shift, .option, .control]), "CTRL+ALT+SHIFT+LOGO+a")
        XCTAssertEqual(PortalShortcutTrigger.preferred(keyCodes: [105], modifiers: []), "F13")
        XCTAssertEqual(PortalShortcutTrigger.preferred(keyCodes: [76], modifiers: [.option, .numericPad]), "ALT+KP_Enter")
    }

    func testTriggersThePortalCannotExpressAreLeftToTheUser() {
        for (keys, modifiers) in [([], .control), ([0, 1], .control), ([1000], .control), ([49], .function), ([122], PlatformModifierFlags(rawValue: 1 << 16)), ([49], []), ([0], .shift)] as [([UInt16], PlatformModifierFlags)] {
            XCTAssertNil(PortalShortcutTrigger.preferred(keyCodes: keys, modifiers: modifiers))
        }
    }
}
