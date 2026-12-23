import XCTest
@testable import HiddenSpace

final class HiddenSpaceGateTests: XCTestCase {
    private var root: URL!
    private var store: HiddenSpaceStore!

    private let slowParameters = HiddenSpaceKDFParameters(memoryKiB: 32 * 1024, iterations: 2, lanes: 1)

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenSpaceGateTests-\(UUID().uuidString)", isDirectory: true)
        self.store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try self.store.prepare()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    private final class Recorder {
        private let lock = NSLock()
        private var values: [String: HiddenSpaceGate.Outcome] = [:]
        private var threads: [Bool] = []

        func record(_ query: String, _ outcome: HiddenSpaceGate.Outcome) {
            self.lock.lock()
            self.values[query] = outcome
            self.threads.append(Thread.isMainThread)
            self.lock.unlock()
        }

        subscript(query: String) -> HiddenSpaceGate.Outcome? {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.values[query]
        }

        var allOnMainThread: Bool {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.threads.allSatisfy { $0 }
        }
    }

    private func run(_ gate: HiddenSpaceGate, _ queries: [String], recorder: Recorder, between: ((Int) -> Void)? = nil) {
        let done = expectation(description: "answered")
        done.expectedFulfillmentCount = queries.count
        for (offset, query) in queries.enumerated() {
            gate.evaluate(query) { outcome in
                recorder.record(query, outcome)
                done.fulfill()
            }
            between?(offset)
        }
        wait(for: [done], timeout: 30)
    }

    private func evaluate(_ gate: HiddenSpaceGate, _ query: String) -> HiddenSpaceGate.Outcome {
        let recorder = Recorder()
        run(gate, [query], recorder: recorder)
        return recorder[query]!
    }

    private func waitUntilDerivationStarts(_ store: HiddenSpaceStore, count: Int = 1) {
        let deadline = Date().addingTimeInterval(10)
        while store.derivationCount < count && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.0005)
        }
    }

    private func isMatched(_ outcome: HiddenSpaceGate.Outcome?) -> Bool {
        if case .matched? = outcome { return true }
        return false
    }

    private func isSuperseded(_ outcome: HiddenSpaceGate.Outcome?) -> Bool {
        if case .superseded? = outcome { return true }
        return false
    }

    private func isNotMatched(_ outcome: HiddenSpaceGate.Outcome?) -> Bool {
        if case .notMatched? = outcome { return true }
        return false
    }

    func testShortQueriesAnswerWithoutWorkOnTheDeliveryQueue() {
        let gate = HiddenSpaceGate(store: self.store)
        let recorder = Recorder()
        run(gate, ["hello"], recorder: recorder)
        XCTAssertTrue(isNotMatched(recorder["hello"]))
        XCTAssertEqual(self.store.derivationCount, 0)
        XCTAssertTrue(recorder.allOnMainThread)
    }

    func testMatchingPhraseOpensTheSlot() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        let gate = HiddenSpaceGate(store: self.store)
        guard case let .matched(opened) = evaluate(gate, "blue cat jumps") else {
            return XCTFail("expected a match")
        }
        XCTAssertEqual(opened.index, slot.index)
        XCTAssertTrue(isMatched(evaluate(gate, "blue cat jumps")))
        XCTAssertEqual(self.store.derivationCount, 3)
    }

    func testRejectedQueriesAreRememberedUntilTheHeaderChanges() throws {
        let gate = HiddenSpaceGate(store: self.store)
        XCTAssertTrue(isNotMatched(evaluate(gate, "blue cat jumps")))
        XCTAssertEqual(self.store.derivationCount, 1)
        XCTAssertTrue(isNotMatched(evaluate(gate, " blue cat  jumps")))
        XCTAssertEqual(self.store.derivationCount, 1)

        _ = try self.store.create(phrase: "blue cat jumps", avoiding: [])
        XCTAssertTrue(isMatched(evaluate(gate, "blue cat jumps")))
    }

    func testASpaceCreatedByAnotherStoreIsNotRememberedAsRejected() throws {
        let gate = HiddenSpaceGate(store: self.store)
        XCTAssertTrue(isNotMatched(evaluate(gate, "blue cat jumps")))
        let other = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        _ = try other.create(phrase: "blue cat jumps", avoiding: [])
        XCTAssertTrue(isMatched(evaluate(gate, "blue cat jumps")))
    }

    func testOnlyTheLatestQueryIsAnswered() throws {
        let slowStore = HiddenSpaceStore(directory: self.root, parameters: self.slowParameters)
        _ = try slowStore.create(phrase: "blue cat jumps", avoiding: [])
        let gate = HiddenSpaceGate(store: slowStore)
        let queries = ["blue cat", "blue cat j", "blue cat ju", "blue cat jum", "blue cat jump", "blue cat jumps"]
        let recorder = Recorder()
        run(gate, queries, recorder: recorder, between: { offset in
            if offset == 0 {
                self.waitUntilDerivationStarts(slowStore, count: 2)
            }
        })
        XCTAssertLessThanOrEqual(slowStore.derivationCount, 3)
        XCTAssertTrue(isMatched(recorder["blue cat jumps"]))
        for query in queries.dropLast() {
            XCTAssertTrue(isSuperseded(recorder[query]), query)
        }
        XCTAssertTrue(recorder.allOnMainThread)
    }

    func testAShortQueryTypedDuringAMatchSupersedesIt() throws {
        let slowStore = HiddenSpaceStore(directory: self.root, parameters: self.slowParameters)
        _ = try slowStore.create(phrase: "blue cat jumps", avoiding: [])
        let gate = HiddenSpaceGate(store: slowStore)
        let recorder = Recorder()
        run(gate, ["blue cat jumps", "abc"], recorder: recorder, between: { offset in
            if offset == 0 {
                self.waitUntilDerivationStarts(slowStore, count: 2)
            }
        })
        XCTAssertTrue(isSuperseded(recorder["blue cat jumps"]))
        XCTAssertTrue(isNotMatched(recorder["abc"]))
    }

    func testCancelDuringAMatchSupersedesIt() throws {
        let slowStore = HiddenSpaceStore(directory: self.root, parameters: self.slowParameters)
        _ = try slowStore.create(phrase: "blue cat jumps", avoiding: [])
        let gate = HiddenSpaceGate(store: slowStore)
        let recorder = Recorder()
        run(gate, ["blue cat jumps"], recorder: recorder, between: { _ in
            self.waitUntilDerivationStarts(slowStore, count: 2)
            gate.cancel()
        })
        XCTAssertTrue(isSuperseded(recorder["blue cat jumps"]))
    }

    func testARememberedRejectionTypedDuringAMatchSupersedesIt() throws {
        let slowStore = HiddenSpaceStore(directory: self.root, parameters: self.slowParameters)
        _ = try slowStore.create(phrase: "blue cat jumps", avoiding: [])
        let gate = HiddenSpaceGate(store: slowStore)
        XCTAssertTrue(isNotMatched(evaluate(gate, "wrong phrase here")))
        let recorder = Recorder()
        run(gate, ["blue cat jumps", "wrong phrase here"], recorder: recorder, between: { offset in
            if offset == 0 {
                self.waitUntilDerivationStarts(slowStore, count: 3)
            }
        })
        XCTAssertTrue(isSuperseded(recorder["blue cat jumps"]))
        XCTAssertTrue(isNotMatched(recorder["wrong phrase here"]))
        XCTAssertEqual(slowStore.derivationCount, 3)
    }

    func testAnUnusedGateStillAnswersPendingQueries() throws {
        _ = try self.store.create(phrase: "blue cat jumps", avoiding: [])
        let done = expectation(description: "answered")
        var outcome: HiddenSpaceGate.Outcome?
        do {
            let gate = HiddenSpaceGate(store: self.store)
            gate.evaluate("blue cat jumps") { result in
                outcome = result
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 10)
        XCTAssertTrue(isMatched(outcome))
    }
}
