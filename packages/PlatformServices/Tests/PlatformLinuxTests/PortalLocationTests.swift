import PlatformLinux
import PlatformServices
import XCTest

final class PortalLocationTests: XCTestCase {
    private final class FakeBus: PortalLocationBus {
        let uniqueName = ":1.42"
        var calls: [String] = []
        var sessionReplies: [(String?) -> Void] = []
        var startReplies: [(String?) -> Void] = []
        var startToken = ""
        var onListen: (((UInt32) -> Void) -> Void)?
        var responses: [String: (UInt32) -> Void] = [:]
        var locations: [String: (PortalLocationUpdate) -> Void] = [:]
        var closures: [String: () -> Void] = [:]
        var losses: [Int: () -> Void] = [:]
        var listenerCount: Int { responses.count + locations.count + closures.count + losses.count }

        func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) {
            calls.append("create \(accuracy)")
            sessionReplies.append(reply)
        }

        func start(session: String, token: String, reply: @escaping (String?) -> Void) {
            calls.append("start \(session)")
            startToken = token
            startReplies.append(reply)
        }

        func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
            responses[handle] = handler
            onListen?(handler)
            return PlatformBlockObservation { [weak self] in self?.responses[handle] = nil }
        }

        func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation {
            locations[session] = handler
            return PlatformBlockObservation { [weak self] in self?.locations[session] = nil }
        }

        func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation {
            closures[session] = handler
            return PlatformBlockObservation { [weak self] in self?.closures[session] = nil }
        }

        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            let id = losses.count
            losses[id] = handler
            return PlatformBlockObservation { [weak self] in self?.losses[id] = nil }
        }

        func close(session: String) { calls.append("close \(session)") }
    }

    private let bus = FakeBus()
    private var timers: [Int: (delay: Double, action: () -> Void)] = [:]
    private var lastTimer = 0
    private var results: [Result<PlatformLocationFix, PlatformLocationError>] = []
    private var request: PlatformObservation?
    private lazy var location = PortalLocation(bus: bus, schedule: { [unowned self] delay, action in
        self.lastTimer += 1
        let id = self.lastTimer
        self.timers[id] = (delay, action)
        return PlatformBlockObservation { [weak self] in self?.timers[id] = nil }
    }, deliver: { $0() })
    private let place = PortalLocationUpdate(latitude: 50.45, longitude: 30.52, altitude: 120, accuracy: 25, speed: 1.5, heading: 90, seconds: 1_000, microseconds: 500_000)
    private var expectedHandle: String { "/org/freedesktop/portal/desktop/request/1_42/\(bus.startToken)" }

    private func begin(_ accuracy: PlatformLocationAccuracy = .neighborhood) {
        request = location.requestFix(accuracy: accuracy) { [unowned self] in self.results.append($0) }
    }

    private func openSession() {
        begin()
        bus.sessionReplies.removeFirst()("s")
    }

    private func beginAndStart() {
        openSession()
        bus.startReplies.removeFirst()(expectedHandle)
    }

    private func assertFinished(_ expected: [Result<PlatformLocationFix, PlatformLocationError>], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(results, expected, file: file, line: line)
        XCTAssertEqual(bus.listenerCount, 0, file: file, line: line)
        XCTAssertTrue(timers.isEmpty, file: file, line: line)
    }

    func testAnAllowedRequestReturnsOnePlaceAndClosesTheSession() throws {
        beginAndStart()
        XCTAssertTrue(timers.isEmpty)
        try XCTUnwrap(bus.responses[expectedHandle])(0)
        XCTAssertEqual(timers.values.map(\.delay), [PortalLocation.timeout])
        let send = try XCTUnwrap(bus.locations["s"])
        send(place)
        send(place)
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 50.45, longitude: 30.52, accuracy: 25, altitude: 120, course: 90, speed: 1.5, date: Date(timeIntervalSince1970: 1_000.5)))
        assertFinished([.success(fix)])
        XCTAssertEqual(bus.calls, ["create 3", "start s", "close s"])
    }

    func testStreetAccuracyIsAskedFor() {
        begin(.street)
        XCTAssertEqual(bus.calls, ["create 4"])
    }

    func testUnknownValuesAreLeftOutAndBrokenPlacesAreSkipped() throws {
        beginAndStart()
        let send = try XCTUnwrap(bus.locations["s"])
        for update in [PortalLocationUpdate(latitude: 91, longitude: 0, accuracy: 1), .init(latitude: 1, longitude: nil, accuracy: 1), .init(latitude: 1, longitude: 1, accuracy: nil), .init(latitude: 1, longitude: 1, accuracy: -1)] { send(update) }
        XCTAssertEqual(results, [])
        let before = Date()
        send(PortalLocationUpdate(latitude: 1, longitude: 2, altitude: -.greatestFiniteMagnitude, accuracy: 3, speed: -1, heading: -1, seconds: .max, microseconds: .max))
        guard case let .success(fix)? = results.first else { return XCTFail("no place") }
        XCTAssertEqual([fix.altitude, fix.speed, fix.course], [nil, nil, nil])
        XCTAssertTrue((before ... Date()).contains(fix.date))
    }

    func testEveryRefusalHasItsReason() throws {
        begin()
        bus.sessionReplies.removeFirst()(nil)
        assertFinished([.failure(.disabled)])
        for (code, error) in [(1, .denied), (2, .unavailable), (7, .unavailable)] as [(UInt32, PlatformLocationError)] {
            results = []
            beginAndStart()
            try XCTUnwrap(bus.responses[expectedHandle])(code)
            assertFinished([.failure(error)])
        }
        results = []
        openSession()
        bus.startReplies.removeFirst()(nil)
        assertFinished([.failure(.unavailable)])
        XCTAssertEqual(bus.calls.filter { $0 == "close s" }.count, 4)
    }

    func testAnOlderPortalMayAnswerOnAnotherHandle() throws {
        openSession()
        XCTAssertEqual(Array(bus.responses.keys), [expectedHandle])
        let stale = try XCTUnwrap(bus.responses[expectedHandle])
        bus.startReplies.removeFirst()("/other")
        XCTAssertEqual(Array(bus.responses.keys), ["/other"])
        stale(0)
        XCTAssertTrue(timers.isEmpty)
        stale(1)
        XCTAssertTrue(results.isEmpty)
        try XCTUnwrap(bus.responses["/other"])(2)
        assertFinished([.failure(.unavailable)])
    }

    func testOnlyTheNewHandleCanAnswerDuringTheSwitch() throws {
        openSession()
        let stale = try XCTUnwrap(bus.responses[expectedHandle])
        bus.onListen = { answer in
            stale(2)
            answer(1)
        }
        bus.startReplies.removeFirst()("/other")
        assertFinished([.failure(.denied)])
    }

    func testPermissionDuringSubscriptionStartsOnlyTheFixTimer() throws {
        bus.onListen = { $0(0) }
        openSession()
        XCTAssertEqual(timers.count, 1)
        try XCTUnwrap(timers.values.first).action()
        assertFinished([.failure(.unavailable)])
    }

    func testAnAnswerBeforeTheStartReplyIsEnough() throws {
        openSession()
        try XCTUnwrap(bus.responses[expectedHandle])(1)
        bus.startReplies.removeFirst()(expectedHandle)
        assertFinished([.failure(.denied)])
    }

    func testMissingCreateSessionReplyTimesOutAndClosesALateSession() throws {
        begin()
        XCTAssertEqual(timers.values.map(\.delay), [PortalLocation.timeout])
        try XCTUnwrap(timers.values.first).action()
        assertFinished([.failure(.unavailable)])
        request = nil
        bus.sessionReplies.removeFirst()("late")
        XCTAssertEqual(bus.calls, ["create 3", "close late"])
        assertFinished([.failure(.unavailable)])
    }

    func testMissingStartReplyTimesOutAndClosesTheSession() throws {
        openSession()
        XCTAssertEqual(timers.values.map(\.delay), [PortalLocation.timeout])
        try XCTUnwrap(timers.values.first).action()
        assertFinished([.failure(.unavailable)])
        bus.startReplies.removeFirst()(expectedHandle)
        XCTAssertEqual(bus.calls, ["create 3", "start s", "close s"])
        assertFinished([.failure(.unavailable)])
    }

    func testTransportTimersDoNotEndThePermissionDialogOrAnAllowedRequest() throws {
        begin()
        let createTimeout = try XCTUnwrap(timers.values.first).action
        bus.sessionReplies.removeFirst()("s")
        let startTimeout = try XCTUnwrap(timers.values.first).action
        createTimeout()
        XCTAssertTrue(results.isEmpty)
        let started = bus.startReplies.removeFirst()
        started(expectedHandle)
        started("/late")
        startTimeout()
        XCTAssertTrue(timers.isEmpty)
        XCTAssertTrue(results.isEmpty)
        try XCTUnwrap(bus.responses[expectedHandle])(0)
        XCTAssertEqual(timers.values.map(\.delay), [PortalLocation.timeout])
        try XCTUnwrap(bus.locations["s"])(place)
        let fix = try XCTUnwrap(results.first).get()
        assertFinished([.success(fix)])
        XCTAssertEqual(bus.calls.last, "close s")
    }

    func testPermissionBeforeTheStartReplyEndsTheTransportTimer() throws {
        openSession()
        let startTimeout = try XCTUnwrap(timers.values.first).action
        let answer = try XCTUnwrap(bus.responses[expectedHandle])
        answer(0)
        answer(0)
        answer(1)
        bus.startReplies.removeFirst()(nil)
        startTimeout()
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(timers.values.map(\.delay), [PortalLocation.timeout])
        try XCTUnwrap(timers.values.first).action()
        assertFinished([.failure(.unavailable)])
    }

    func testAPlaceThatNeverComesEndsWithTheTimeout() throws {
        beginAndStart()
        try XCTUnwrap(bus.responses[expectedHandle])(0)
        try XCTUnwrap(timers.values.first).action()
        assertFinished([.failure(.unavailable)])
        XCTAssertEqual(bus.calls.last, "close s")
    }

    func testAClosedSessionOrALostServiceEndsTheRequest() throws {
        beginAndStart()
        try XCTUnwrap(bus.closures["s"])()
        assertFinished([.failure(.unavailable)])
        results = []
        begin()
        try XCTUnwrap(bus.losses.values.first)()
        bus.sessionReplies.removeFirst()("late")
        assertFinished([.failure(.unavailable)])
        XCTAssertEqual(bus.calls.last, "close late")
    }

    func testCancellingCanReleaseAPendingSessionReply() {
        let cancelled = expectation(description: "Cancellation returned")
        let reply = { [bus] in bus.sessionReplies.removeFirst()("/late") }
        let token = location.requestFix(accuracy: .street) { [pending = PlatformBlockObservation(reply)] _ in
            pending.cancel()
            XCTFail("Cancelled")
        }
        DispatchQueue.global().async { [bus] in
            token.cancel()
            XCTAssertEqual(bus.calls.dropFirst(), ["close /late"])
            XCTAssertEqual(bus.listenerCount, 0)
            cancelled.fulfill()
        }
        wait(for: [cancelled], timeout: 3)
    }

    func testCancellingStopsAtEveryStage() throws {
        begin()
        let createTimeout = try XCTUnwrap(timers.values.first).action
        request?.cancel()
        createTimeout()
        bus.sessionReplies.removeFirst()("early")
        XCTAssertEqual(bus.calls, ["create 3", "close early"])
        assertFinished([])
        beginAndStart()
        let send = try XCTUnwrap(bus.locations["s"])
        request = nil
        send(place)
        assertFinished([])
        XCTAssertEqual(bus.calls.last, "close s")
    }

    func testACancelledRequestIsNotDeliveredLater() throws {
        var pending: [() -> Void] = []
        let location = PortalLocation(bus: bus, deliver: { pending.append($0) })
        let request = location.requestFix(accuracy: .street) { [unowned self] in self.results.append($0) }
        bus.sessionReplies.removeFirst()(nil)
        XCTAssertEqual(pending.count, 1)
        request.cancel()
        pending.forEach { $0() }
        assertFinished([])
    }
}
