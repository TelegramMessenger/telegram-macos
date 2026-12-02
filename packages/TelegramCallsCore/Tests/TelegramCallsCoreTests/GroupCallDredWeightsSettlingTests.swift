import XCTest
import SwiftSignalKit
@testable import TelegramCallsCore

final class GroupCallDredWeightsSettlingTests: XCTestCase {
    private var directory: URL!
    private let blob = Data((0 ..< 2048).map { UInt8(truncatingIfNeeded: $0 &* 17 &+ 3) })

    override func setUp() {
        super.setUp()
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("dred-settling-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.directory)
        super.tearDown()
    }

    private func makeLoader() -> OpusDredWeightsLoader {
        let expected = OpusDredWeightsLoader.Expected(size: self.blob.count, sha256: OpusDredWeightsLoader.sha256Hex(self.blob))
        return OpusDredWeightsLoader(directory: self.directory, expected: expected, runInBackground: { $0() })
    }

    private final class Settling {
        private(set) var values: [Data?] = []
        private(set) var events: [GroupCallDredWeightsSettling.Event] = []
        private var disposable: Disposable?

        init(_ loader: OpusDredWeightsLoader, _ fetch: ManualFetch, _ deadline: Deadline) {
            let signal = GroupCallDredWeightsSettling.weights(loader: loader, deadline: deadline.signal, fetch: { fetch.signal() }, event: { [weak self] event in
                self?.events.append(event)
            })
            self.disposable = signal.start(next: { [weak self] value in
                self?.values.append(value)
            })
        }

        func dispose() {
            self.disposable?.dispose()
        }
    }

    private func keepOnDisk(_ loader: OpusDredWeightsLoader) {
        let fetch = ManualFetch()
        let first = Settling(loader, fetch, Deadline())
        fetch.deliver(self.blob)
        XCTAssertEqual(first.values, [self.blob])
    }

    func testWeightsOnDiskSettleAtOnceWithoutADownload() {
        self.keepOnDisk(self.makeLoader())
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        let settling = Settling(loader, fetch, Deadline())
        XCTAssertEqual(settling.values, [self.blob])
        XCTAssertEqual(settling.events, [.readFromDisk])
        XCTAssertEqual(fetch.calls, 0)
    }

    func testAMissWaitsAndSettlesWithTheDownloadedWeights() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        let settling = Settling(loader, fetch, Deadline())
        XCTAssertEqual(settling.values, [])
        XCTAssertEqual(settling.events, [.downloading])
        XCTAssertEqual(fetch.calls, 1)
        fetch.deliver(self.blob)
        XCTAssertEqual(settling.values, [self.blob])
        XCTAssertEqual(settling.events, [.downloading, .downloadedInTime])
    }

    func testAMissPastTheDeadlineSettlesWithoutWeights() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        let deadline = Deadline()
        let settling = Settling(loader, fetch, deadline)
        deadline.fire()
        XCTAssertEqual(settling.values, [nil])
        XCTAssertEqual(settling.events, [.downloading, .startsWithout])

        let next = Settling(loader, fetch, Deadline())
        XCTAssertEqual(next.values, [nil])
        XCTAssertEqual(fetch.calls, 1)
    }

    func testAFailedDownloadSettlesWithoutWeightsBeforeTheDeadline() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        let settling = Settling(loader, fetch, Deadline())
        fetch.deliver(nil)
        XCTAssertEqual(settling.values, [nil])
        XCTAssertEqual(settling.events, [.downloading, .startsWithout])
    }

    func testLeavingDuringTheWaitDoesNotMarkTheSessionAsHavingWaitedInVain() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        let deadline = Deadline()
        let settling = Settling(loader, fetch, deadline)
        settling.dispose()
        deadline.fire()
        XCTAssertEqual(settling.values, [])
        XCTAssertEqual(settling.events, [.downloading])

        let next = Settling(loader, fetch, Deadline())
        XCTAssertEqual(next.values, [])
        XCTAssertEqual(fetch.calls, 1)
        fetch.deliver(self.blob)
        XCTAssertEqual(next.values, [self.blob])
        XCTAssertEqual(settling.values, [])
    }

    func testTheSettledWeightsResumeAHeldJoin() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        var gate = GroupCallDredJoinGate()
        let request = GroupCallDredJoinGate.Request(wantsJoin: true, usesStreamPlayer: false, hasEngine: false, waitsForWeights: loader.inMemoryWeights() == nil)
        XCTAssertEqual(gate.decide(request), .hold(startSettling: true))
        var resumed = false
        let disposable = GroupCallDredWeightsSettling.weights(loader: loader, deadline: Deadline().signal, fetch: { fetch.signal() }, event: { _ in }).start(next: { _ in
            resumed = gate.settle()
        })
        XCTAssertFalse(resumed)
        fetch.deliver(self.blob)
        XCTAssertTrue(resumed)
        XCTAssertEqual(gate.decide(GroupCallDredJoinGate.Request(wantsJoin: false, usesStreamPlayer: false, hasEngine: false, waitsForWeights: loader.inMemoryWeights() == nil)), .join)
        disposable.dispose()
    }

    func testLeavingDuringTheWaitDropsTheHeldJoin() {
        let loader = self.makeLoader()
        let fetch = ManualFetch()
        var gate = GroupCallDredJoinGate()
        XCTAssertEqual(gate.decide(GroupCallDredJoinGate.Request(wantsJoin: true, usesStreamPlayer: false, hasEngine: false, waitsForWeights: true)), .hold(startSettling: true))
        var resumed: Bool?
        let disposable = GroupCallDredWeightsSettling.weights(loader: loader, deadline: Deadline().signal, fetch: { fetch.signal() }, event: { _ in }).start(next: { _ in
            resumed = gate.settle()
        })
        gate.cancel()
        disposable.dispose()
        fetch.deliver(self.blob)
        XCTAssertNil(resumed)
        XCTAssertEqual(loader.inMemoryWeights(), self.blob)
    }
}
