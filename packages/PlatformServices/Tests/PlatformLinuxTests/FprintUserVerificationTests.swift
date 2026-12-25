import PlatformLinux
import PlatformServices
import XCTest

final class FprintUserVerificationTests: XCTestCase {
    private final class FakeBus: FprintBus {
        var device: String? = "reader"
        var fingers = ["right-index-finger"]
        var calls: [String] = []
        var holdsDevice = false
        var deviceReplies: [(String?) -> Void] = []
        var claims: [(Bool) -> Void] = []
        var starts: [(Bool) -> Void] = []
        var stops: [() -> Void] = []
        var releases: [() -> Void] = []
        var statuses: [Int: (String, Bool) -> Void] = [:]
        var losses: [Int: () -> Void] = [:]
        private var lastObserver = 0

        func defaultDevice(reply: @escaping (String?) -> Void) {
            if holdsDevice { deviceReplies.append(reply) } else { reply(device) }
        }

        func enrolledFingers(device: String, reply: @escaping ([String]) -> Void) { reply(fingers) }

        func claim(device: String, reply: @escaping (Bool) -> Void) { calls.append("claim \(device)"); claims.append(reply) }
        func startVerification(device: String, reply: @escaping (Bool) -> Void) { calls.append("start"); starts.append(reply) }
        func stopVerification(device: String, reply: @escaping () -> Void) { calls.append("stop"); stops.append(reply) }
        func release(device: String, reply: @escaping () -> Void) { calls.append("release"); releases.append(reply) }

        func onStatus(device: String, _ handler: @escaping (String, Bool) -> Void) -> PlatformObservation {
            lastObserver += 1; let id = lastObserver; statuses[id] = handler
            return PlatformBlockObservation { [weak self] in self?.statuses[id] = nil }
        }

        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            lastObserver += 1; let id = lastObserver; losses[id] = handler
            return PlatformBlockObservation { [weak self] in self?.losses[id] = nil }
        }

        func send(_ status: String, done: Bool = true) { Array(statuses.values).forEach { $0(status, done) } }
    }

    private let bus = FakeBus()
    private var timers: [Int: () -> Void] = [:]
    private var lastTimer = 0
    private var results: [String] = []
    private lazy var verification = FprintUserVerification(bus: bus, schedule: { [unowned self] delay, action in
        XCTAssertEqual(delay, FprintUserVerification.timeout)
        self.lastTimer += 1
        let id = self.lastTimer
        self.timers[id] = action
        return PlatformBlockObservation { [weak self] in self?.timers[id] = nil }
    }, deliver: { $0() })

    private func verify(_ name: String = "", _ method: PlatformUserVerificationMethod = .biometrics) -> PlatformObservation {
        verification.verify(method, reason: "unlock") { [unowned self] result in
            switch result {
            case .success: self.results.append(name + "verified")
            case let .failure(error): self.results.append(name + "\(error)")
            }
        }
    }

    private func beginVerifying() -> PlatformObservation {
        let request = verify()
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        return request
    }

    private func finishCleanup() {
        while !bus.stops.isEmpty { bus.stops.removeFirst()() }
        while !bus.releases.isEmpty { bus.releases.removeFirst()() }
    }

    private func assertIdle(_ expected: [String], calls: [String], file: StaticString = #filePath, line: UInt = #line) {
        finishCleanup()
        XCTAssertEqual(results, expected, file: file, line: line)
        XCTAssertEqual(bus.calls, calls, file: file, line: line)
        XCTAssertTrue(bus.statuses.isEmpty && bus.losses.isEmpty && timers.isEmpty, file: file, line: line)
    }

    func testAMatchVerifiesOnceAndFreesTheReader() {
        let request = beginVerifying()
        bus.send("verify-retry-scan", done: false)
        bus.send("verify-something-new", done: false)
        XCTAssertEqual(results, [])
        bus.send("verify-match")
        bus.send("verify-match")
        assertIdle(["verified"], calls: ["claim reader", "start", "stop", "release"])
        request.cancel()
    }

    func testAMatchOnlyCountsWhileTheReaderIsVerifying() {
        let request = verify()
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        bus.send("verify-no-match")
        bus.send("verify-match")
        XCTAssertEqual(results, [])
        bus.stops.removeFirst()()
        XCTAssertEqual(bus.calls, ["claim reader", "start", "stop", "start"])
        bus.starts.removeFirst()(true)
        bus.send("verify-match")
        XCTAssertEqual(results, ["verified"])
        request.cancel()
    }

    func testThreeWrongFingersFail() {
        let request = beginVerifying()
        for attempt in 1 ... FprintUserVerification.attempts {
            bus.send("verify-no-match")
            if attempt < FprintUserVerification.attempts {
                bus.stops.removeFirst()()
                bus.starts.removeFirst()(true)
            }
        }
        assertIdle(["failed"], calls: ["claim reader", "start", "stop", "start", "stop", "start", "stop", "release"])
        request.cancel()
    }

    func testAStatusMayArriveBeforeTheStartReply() {
        let request = verify()
        bus.claims.removeFirst()(true)
        bus.send("verify-no-match")
        XCTAssertEqual(bus.calls, ["claim reader", "start"])
        bus.starts.removeFirst()(true)
        bus.stops.removeFirst()()
        bus.send("verify-match")
        XCTAssertEqual(results, ["verified"])
        bus.starts.removeFirst()(true)
        assertIdle(["verified"], calls: ["claim reader", "start", "stop", "start", "stop", "release"])
        request.cancel()
    }

    func testEveryRefusalIsReportedAndCleanedUp() {
        bus.device = nil
        var request = verify()
        assertIdle(["unavailable"], calls: [])
        bus.device = "reader"
        request = verify()
        bus.claims.removeFirst()(false)
        assertIdle(["unavailable", "unavailable"], calls: ["claim reader"])
        (results, bus.calls) = ([], [])
        request = verify()
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(false)
        assertIdle(["unavailable"], calls: ["claim reader", "start", "release"])
        for (status, result, calls) in [("verify-unknown-error", "failed", ["stop", "release"]), ("verify-something-new", "failed", ["stop", "release"]), ("verify-disconnected", "unavailable", ["stop", "release"])] {
            (results, bus.calls) = ([], [])
            request = beginVerifying()
            bus.send(status)
            assertIdle([result], calls: ["claim reader", "start"] + calls)
        }
        (results, bus.calls) = ([], [])
        request = beginVerifying()
        bus.losses.values.first?()
        assertIdle(["unavailable"], calls: ["claim reader", "start"])
        (results, bus.calls) = ([], [])
        request = beginVerifying()
        timers.values.first?()
        assertIdle(["failed"], calls: ["claim reader", "start", "stop", "release"])
        request.cancel()
    }

    func testADisconnectBeforeTheStartReplyFreesTheReader() {
        let request = verify()
        bus.claims.removeFirst()(true)
        bus.send("verify-disconnected")
        XCTAssertEqual(results, ["unavailable"])
        bus.starts.removeFirst()(true)
        assertIdle(["unavailable"], calls: ["claim reader", "start", "stop", "release"])
        request.cancel()
    }

    func testCancellingFreesTheReaderAtEveryStep() {
        _ = verification.biometry
        bus.holdsDevice = true
        var request = verify()
        request.cancel()
        bus.deviceReplies.removeFirst()("reader")
        assertIdle([], calls: [])
        bus.holdsDevice = false
        request = verify()
        request.cancel()
        bus.claims.removeFirst()(true)
        assertIdle([], calls: ["claim reader", "release"])
        bus.calls = []
        request = verify()
        bus.claims.removeFirst()(true)
        request.cancel()
        bus.send("verify-match")
        bus.starts.removeFirst()(true)
        assertIdle([], calls: ["claim reader", "start", "stop", "release"])
        bus.calls = []
        request = beginVerifying()
        bus.send("verify-no-match")
        request.cancel()
        assertIdle([], calls: ["claim reader", "start", "stop", "release"])
        bus.calls = []
        request = beginVerifying()
        request = PlatformBlockObservation {}
        assertIdle([], calls: ["claim reader", "start", "stop", "release"])
    }

    func testANewRequestWaitsUntilTheReaderIsReleased() {
        let first = beginVerifying(), second = verify("second "), third = verify("third ")
        second.cancel()
        first.cancel()
        bus.stops.removeFirst()()
        XCTAssertEqual(bus.calls, ["claim reader", "start", "stop", "release"])
        bus.releases.removeFirst()()
        XCTAssertEqual(bus.calls.suffix(1), ["claim reader"])
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        bus.send("verify-match")
        XCTAssertEqual(results, ["third verified"])
        third.cancel()
    }

    func testDroppingTheObservationDuringAScanFreesTheReaderForTheNextRequest() {
        var first: PlatformObservation? = beginVerifying()
        let second = verify("second ")
        XCTAssertNotNil(first)
        first = nil
        XCTAssertEqual(bus.calls, ["claim reader", "start", "stop"])
        finishCleanup()
        XCTAssertEqual(bus.calls, ["claim reader", "start", "stop", "release", "claim reader"])
        second.cancel()
    }

    func testACancelledQueuedRequestWaitsForDeviceLookupToFinish() {
        _ = verification.biometry
        bus.holdsDevice = true
        let first = verify("first "), second = verify("second "), third = verify("third ")
        second.cancel()
        XCTAssertEqual(bus.deviceReplies.count, 1)
        XCTAssertEqual(bus.calls, [])
        bus.holdsDevice = false
        first.cancel()
        XCTAssertEqual(bus.calls, ["claim reader"])
        bus.deviceReplies.removeFirst()("old-reader")
        XCTAssertEqual(bus.calls, ["claim reader"])
        guard !bus.claims.isEmpty else { return third.cancel() }
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        bus.send("verify-match")
        assertIdle(["third verified"], calls: ["claim reader", "start", "stop", "release"])
        third.cancel()
    }

    func testAStuckServiceStillAnswersEveryRequest() {
        let first = verify("first "), second = verify("second ")
        XCTAssertEqual(bus.calls, ["claim reader"])
        XCTAssertEqual(timers.count, 2)
        timers.sorted { $0.key < $1.key }.forEach { $0.value() }
        XCTAssertEqual(results, ["first failed", "second failed"])
        bus.claims.removeFirst()(true)
        assertIdle(["first failed", "second failed"], calls: ["claim reader", "release"])
        let third = verify("third ")
        XCTAssertEqual(bus.calls.suffix(1), ["claim reader"])
        third.cancel()
        first.cancel()
        second.cancel()
    }

    func testCancellingDuringDeviceLookupLetsTheNextRequestStart() {
        _ = verification.biometry
        bus.holdsDevice = true
        let first = verify("first ")
        XCTAssertEqual(bus.deviceReplies.count, 1)
        first.cancel()
        bus.holdsDevice = false
        let second = verify("second ")
        XCTAssertEqual(bus.calls, ["claim reader"])
        bus.deviceReplies.removeFirst()("old-reader")
        XCTAssertEqual(bus.calls, ["claim reader"])
        guard !bus.claims.isEmpty else { return second.cancel() }
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        bus.send("verify-match")
        assertIdle(["second verified"], calls: ["claim reader", "start", "stop", "release"])
        second.cancel()
    }

    func testADeviceLookupTimeoutLetsTheNextRequestStart() {
        _ = verification.biometry
        bus.holdsDevice = true
        let first = verify("first ")
        timers.values.first?()
        XCTAssertEqual(results, ["first failed"])
        bus.holdsDevice = false
        let second = verify("second ")
        XCTAssertEqual(bus.calls, ["claim reader"])
        bus.deviceReplies.removeFirst()(nil)
        guard !bus.claims.isEmpty else { return second.cancel() }
        bus.claims.removeFirst()(true)
        bus.starts.removeFirst()(true)
        bus.send("verify-match")
        assertIdle(["first failed", "second verified"], calls: ["claim reader", "start", "stop", "release"])
        first.cancel()
        second.cancel()
    }

    func testThePasswordIsNotOffered() {
        let request = verify("", .deviceOwner)
        assertIdle(["unavailable"], calls: [])
        request.cancel()
    }

    func testBiometryFollowsTheReaderAndEnrolledFingers() {
        XCTAssertEqual(verification.biometry, PlatformBiometry(kind: .fingerprint, isAvailable: true))
        XCTAssertTrue(verification.isAvailable)
        bus.fingers = []
        XCTAssertEqual(verification.biometry, PlatformBiometry(kind: .fingerprint, isAvailable: false))
        XCTAssertFalse(verification.isAvailable)
        bus.device = nil
        XCTAssertEqual(verification.biometry, .none)
        bus.holdsDevice = true
        XCTAssertEqual(verification.biometry, .none)
        _ = verification.biometry
        XCTAssertEqual(bus.deviceReplies.count, 1)
    }

    func testCancellingReleasesCompletionOutsideTheLock() {
        final class Reentrant {
            let onDeinit: () -> Void
            init(_ onDeinit: @escaping () -> Void) { self.onDeinit = onDeinit }
            deinit { onDeinit() }
        }
        var request: PlatformObservation?, reentered = false
        do {
            let token = Reentrant { reentered = true; request?.cancel() }
            request = verification.verify(.biometrics, reason: "unlock") { _ in _ = token }
        }
        request?.cancel()
        XCTAssertTrue(reentered)
        bus.claims.removeFirst()(true)
        assertIdle([], calls: ["claim reader", "release"])
    }
}
