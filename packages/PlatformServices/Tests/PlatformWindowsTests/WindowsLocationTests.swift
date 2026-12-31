import PlatformServices
import PlatformTestSupport
import PlatformWindows
import XCTest

final class WindowsLocationTests: XCTestCase {
    private final class FakeHost: WindowsLocationHost {
        var accessReplies: [(Int32) -> Void] = []
        var capability: Int32? = WindowsCapabilityAccess.deniedByUser.rawValue
        var queries: [WindowsLocationQuery] = []
        var replies: [Int: (WindowsLocationReply) -> Void] = [:]
        var stopped: [Int] = []
        var immediateReply: WindowsLocationReply?

        func requestAccess(reply: @escaping (Int32) -> Void) { accessReplies.append(reply) }
        func capabilityAccess() -> Int32? { capability }

        func requestReading(_ query: WindowsLocationQuery, reply: @escaping (WindowsLocationReply) -> Void) -> PlatformObservation {
            let id = queries.count
            queries.append(query)
            replies[id] = reply
            if let immediate = immediateReply { reply(immediate) }
            return PlatformBlockObservation { [weak self] in self?.stopped.append(id) }
        }
    }

    private let host = FakeHost()
    private let clock = StandInClock()
    private var results: [Result<PlatformLocationFix, PlatformLocationError>] = []
    private var request: PlatformObservation?
    private lazy var location = WindowsLocation(host: host, schedule: { [clock] in clock.schedule($0, $1) }, onMain: { $0() })

    private static let ticks: Int64 = 116_444_736_000_000_000 + 10_005_000_000
    private let place = WindowsLocationReading(latitude: 50.45, longitude: 30.52, accuracy: 25, altitude: 120, altitudeAccuracy: 8, heading: 90, speed: 1.5, universalTime: ticks)

    private func begin(_ accuracy: PlatformLocationAccuracy = .neighborhood) {
        results = []
        request = location.requestFix(accuracy: accuracy) { [unowned self] in self.results.append($0) }
    }

    private func answer(_ access: WindowsLocationAccess) { host.accessReplies.removeFirst()(access.rawValue) }

    private func assertFinished(_ expected: [Result<PlatformLocationFix, PlatformLocationError>], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(results, expected, file: file, line: line)
        XCTAssertTrue(clock.timers.isEmpty, file: file, line: line)
        XCTAssertEqual(host.stopped, Array(host.queries.indices), file: file, line: line)
    }

    func testValuesMatchWindows() {
        XCTAssertEqual([WindowsLocationAccess.unspecified, .allowed, .denied].map(\.rawValue), [0, 1, 2])
        XCTAssertEqual([WindowsCapabilityAccess.deniedBySystem, .notDeclaredByApp, .deniedByUser, .userPromptRequired, .allowed].map(\.rawValue), [0, 1, 2, 3, 4])
    }

    func testAnAllowedRequestReturnsOnePlaceAndStops() throws {
        begin()
        XCTAssertTrue(host.queries.isEmpty)
        XCTAssertTrue(clock.timers.isEmpty)
        answer(.allowed)
        XCTAssertEqual(host.queries.map(\.desiredAccuracyInMeters), [3_000])
        XCTAssertEqual(host.queries.map(\.maximumAge), [60])
        XCTAssertEqual(host.queries.map(\.timeout), [30])
        XCTAssertEqual(clock.delays, [WindowsLocation.timeout])
        let send = try XCTUnwrap(host.replies[0])
        send(.reading(place))
        send(.reading(place))
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 50.45, longitude: 30.52, accuracy: 25, altitude: 120, altitudeAccuracy: 8, course: 90, speed: 1.5, date: Date(timeIntervalSince1970: 1_000.5)))
        assertFinished([.success(fix)])
    }

    func testStreetAccuracyIsAskedFor() {
        begin(.street)
        answer(.allowed)
        XCTAssertEqual(host.queries.map(\.desiredAccuracyInMeters), [100])
    }

    func testUnknownValuesAreLeftOut() throws {
        for altitudeAccuracy in [nil, .nan, -1] as [Double?] {
            begin()
            answer(.allowed)
            let before = Date()
            host.replies[host.queries.count - 1]?(.reading(WindowsLocationReading(latitude: 1, longitude: 2, accuracy: 3, altitude: 0, altitudeAccuracy: altitudeAccuracy, heading: .nan, speed: .nan, universalTime: 0)))
            guard case let .success(fix)? = results.first else { return XCTFail("no place") }
            XCTAssertEqual([fix.altitude, fix.altitudeAccuracy, fix.course, fix.speed], [nil, nil, nil, nil])
            XCTAssertTrue((before ... Date()).contains(fix.date))
        }
    }

    func testATimeInTheFutureBecomesTheTimeOfArrival() {
        begin()
        answer(.allowed)
        host.replies[0]?(.reading(WindowsLocationReading(latitude: 1, longitude: 2, accuracy: 3, universalTime: .max)))
        guard case let .success(fix)? = results.first else { return XCTFail("no place") }
        XCTAssertLessThanOrEqual(fix.date, Date())
    }

    func testABrokenPlaceIsNotReturned() {
        begin()
        answer(.allowed)
        host.replies[0]?(.reading(WindowsLocationReading(latitude: 91, longitude: 2, accuracy: 3, universalTime: Self.ticks)))
        assertFinished([.failure(.unavailable)])
    }

    func testARefusalNamesThePolicyOrTheUser() {
        for (capability, error) in [(0, .restricted), (1, .denied), (2, .denied), (nil, .denied)] as [(Int32?, PlatformLocationError)] {
            host.capability = capability
            begin()
            answer(.denied)
            assertFinished([.failure(error)])
            begin()
            answer(.allowed)
            host.replies[host.queries.count - 1]?(.failed(code: 0x8007_0005))
            assertFinished([.failure(error)])
        }
    }

    func testOtherFailuresAreUnavailable() {
        for status in [0, 7] as [Int32] {
            begin()
            host.accessReplies.removeFirst()(status)
            assertFinished([.failure(.unavailable)])
        }
        begin()
        answer(.allowed)
        host.replies[0]?(.failed(code: 0x8007_05B4))
        assertFinished([.failure(.unavailable)])
    }

    func testAPlaceThatNeverComesEndsWithTheTimeout() throws {
        begin()
        answer(.allowed)
        try XCTUnwrap(clock.timers.first).action()
        host.replies[0]?(.reading(place))
        assertFinished([.failure(.unavailable)])
    }

    func testAnAnswerBeforeTheCallReturnsStillStops() {
        host.immediateReply = .failed(code: 1)
        begin()
        answer(.allowed)
        assertFinished([.failure(.unavailable)])
    }

    func testARepeatedAccessAnswerStartsOnce() {
        begin()
        let reply = host.accessReplies.removeFirst()
        reply(1)
        reply(1)
        XCTAssertEqual(host.queries.count, 1)
        XCTAssertEqual(clock.timers.count, 1)
    }

    func testCancellingWhileWaitingForAccessReleasesTheHost() {
        weak var waiting: FakeHost?
        do {
            let host = FakeHost()
            waiting = host
            let provider = WindowsLocation(host: host, onMain: { $0() })
            let token = provider.requestFix(accuracy: .street) { _ in XCTFail("Cancelled") }
            XCTAssertEqual(host.accessReplies.count, 1)
            token.cancel()
        }
        XCTAssertNil(waiting)
    }

    func testLaterAccessAnswersCannotStopTheLocator() throws {
        begin()
        let reply = host.accessReplies.removeFirst()
        reply(WindowsLocationAccess.allowed.rawValue)
        reply(WindowsLocationAccess.denied.rawValue)
        reply(WindowsLocationAccess.unspecified.rawValue)
        try XCTUnwrap(host.replies[0])(.reading(place))
        XCTAssertEqual(results.count, 1)
        guard case .success? = results.first else { return XCTFail("Missing location") }
        XCTAssertTrue(clock.timers.isEmpty)
        XCTAssertEqual(host.stopped, [0])
    }

    func testCancellingCanReleaseACaptureThatAnswersAccess() {
        let cancelled = expectation(description: "Cancellation returned")
        let host = FakeHost()
        let provider = WindowsLocation(host: host, onMain: { $0() })
        let token = provider.requestFix(accuracy: .street) { [pending = PlatformBlockObservation {
            host.accessReplies.removeFirst()(WindowsLocationAccess.unspecified.rawValue)
        }] _ in
            pending.cancel()
            XCTFail("Cancelled")
        }
        DispatchQueue.global().async {
            token.cancel()
            cancelled.fulfill()
        }
        wait(for: [cancelled], timeout: 2)
    }

    func testCancellingStopsAtEveryStage() {
        begin()
        request?.cancel()
        answer(.allowed)
        assertFinished([])
        begin()
        answer(.allowed)
        request = nil
        host.replies[0]?(.reading(place))
        assertFinished([])
    }

    func testAccessIsAskedForAndTheResultDeliveredOnTheMainQueue() {
        var pending: [() -> Void] = []
        let location = WindowsLocation(host: host, onMain: { pending.append($0) })
        let request = location.requestFix(accuracy: .street) { [unowned self] in self.results.append($0) }
        XCTAssertTrue(host.accessReplies.isEmpty)
        pending.removeFirst()()
        answer(.denied)
        XCTAssertEqual(results, [])
        XCTAssertEqual(pending.count, 1)
        request.cancel()
        pending.removeFirst()()
        assertFinished([])
        let early = location.requestFix(accuracy: .street) { [unowned self] in self.results.append($0) }
        early.cancel()
        pending.removeFirst()()
        XCTAssertTrue(host.accessReplies.isEmpty)
    }

    func testTheDefaultScheduleRunsAndCancels() {
        let ran = expectation(description: "ran")
        let kept = WindowsLocation.scheduleOnBackgroundQueue(0.01) { ran.fulfill() }
        WindowsLocation.scheduleOnBackgroundQueue(0.05) { XCTFail("cancelled") }.cancel()
        wait(for: [ran], timeout: 5)
        Thread.sleep(forTimeInterval: 0.1)
        kept.cancel()
    }
}
