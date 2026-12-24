import CodeHighlightCore
import XCTest

final class HighlightRecoveryTests: XCTestCase {
    func testLanguageWindowCountsOnlyDistinctCrashes() {
        var state = HighlightRecovery()
        for (key, time) in [("a", 0), ("b", 100), ("c", 600)] {
            XCTAssertTrue(state.record(key: key, language: "swift", now: Double(time)))
        }
        XCTAssertFalse(state.record(key: "b", language: "swift", now: 601))
        XCTAssertFalse(state.contains(key: "other", language: "swift", now: 601))
        XCTAssertTrue(state.record(key: "d", language: "swift", now: 602))
        XCTAssertTrue(state.contains(key: "other", language: "swift", now: 901))
        XCTAssertFalse(state.contains(key: "other", language: "c", now: 901))
        XCTAssertFalse(state.contains(key: "other", language: "swift", now: 902))
        XCTAssertTrue(state.contains(key: "a", language: "c", now: 902))
    }

    func testBackoffCapSuccessAndInactivity() {
        var state = HighlightRecovery()
        for delay in [0.25, 0.5, 1, 2, 4, 8, 16, 30, 30] {
            state.recordTransient(key: "a", now: 10)
            XCTAssertTrue(state.contains(key: "a", language: "c", now: 10 + delay - 0.01))
            XCTAssertFalse(state.contains(key: "a", language: "c", now: 10 + delay))
        }
        state.recordTransient(key: "a", now: 310)
        XCTAssertFalse(state.contains(key: "a", language: "c", now: 310.25))
        state.succeeded(key: "a")
        XCTAssertFalse(state.contains(key: "a", language: "c", now: 310))
        XCTAssertTrue(state.snapshot.isEmpty)
    }

    func testRestoreDeduplicatesAndDropsIncompleteTail() {
        let record = Array(UInt8(0)...31)
        for tail in 0..<32 {
            var state = HighlightRecovery()
            let bytes = record + record + Array(record.prefix(tail))
            XCTAssertEqual(state.restore(bytes: Array(bytes), length: UInt64(bytes.count)), tail != 0)
            XCTAssertEqual(state.snapshot, Data(record))
            XCTAssertTrue(state.contains(key: "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", language: "c", now: 0))
        }
        XCTAssertNil(HighlightRecovery.bytes(String(repeating: "é", count: 32)))
    }

    func testReadBudgetAndCompactionAccounting() {
        let limit = UInt64(HighlightRecovery.maximumBytes)
        XCTAssertEqual(HighlightRecovery.readRange(length: 31), 0..<0)
        XCTAssertEqual(HighlightRecovery.readRange(length: limit + 63), 32..<(limit + 32))
        var state = HighlightRecovery()
        XCTAssertFalse(state.restore(bytes: [], length: limit - 32))
        XCTAssertFalse(state.needsCompaction)
        state.didAppend()
        XCTAssertTrue(state.needsCompaction)
        state.didCompact(byteCount: 32)
        XCTAssertFalse(state.needsCompaction)
    }

    func testEvictionOrderSurvivesRestart() {
        var state = HighlightRecovery()
        for i in 0...HighlightRecovery.maximumFailures {
            XCTAssertTrue(state.record(key: String(format: "%064d", i), language: "c", now: 1))
        }
        let snapshot = state.snapshot
        XCTAssertEqual(snapshot.count, 4096 * 32)
        var restored = HighlightRecovery()
        XCTAssertFalse(restored.restore(bytes: Array(snapshot), length: UInt64(snapshot.count)))
        XCTAssertFalse(restored.contains(key: String(format: "%064d", 0), language: "c", now: 2))
        XCTAssertTrue(restored.contains(key: String(format: "%064d", 1), language: "c", now: 2))
        XCTAssertEqual(restored.snapshot, snapshot)
    }
}
