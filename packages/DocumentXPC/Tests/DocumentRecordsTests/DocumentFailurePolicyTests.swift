import DocumentRecords
import XCTest

final class DocumentFailurePolicyTests: XCTestCase {
    private final class Ledger: DocumentFailurePolicy.Store {
        var keys: [Data] = []
        var available = true
        var crashOfAnotherWriter: Data?
        var lookups: [Data] = []
        var currentGeneration: UInt64? { available ? UInt64(keys.count) : nil }

        func recentKeys() -> (keys: [Data], generation: UInt64)? {
            guard let currentGeneration else { return nil }
            return (Array(keys.suffix(DocumentFailurePolicy.maximumEntries).reversed()), currentGeneration)
        }

        func contains(_ key: Data) -> Bool? {
            lookups.append(key)
            return available ? keys.contains(key) : nil
        }

        func hasAnyPoison() -> Bool? { available ? !keys.isEmpty : nil }

        func record(_ key: Data) -> Bool {
            guard available else { return false }
            if let other = crashOfAnotherWriter { keys.append(other) }
            crashOfAnotherWriter = nil
            if !keys.contains(key) { keys.append(key) }
            return true
        }
    }

    private func key(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]) + Data(count: 30)
    }

    func testVolatileKeysSurviveCacheEvictionWithoutAStore() {
        var policy = DocumentFailurePolicy(store: nil)
        for size in [0, 31, 33] {
            policy.record(Data(count: size))
            XCTAssertFalse(policy.contains(Data(count: size)))
        }
        XCTAssertFalse(policy.hasAnyPoison)
        for value in 0 ... DocumentFailurePolicy.maximumEntries { policy.record(key(value)) }
        XCTAssertTrue(policy.contains(key(0)))
        XCTAssertTrue(policy.contains(key(DocumentFailurePolicy.maximumEntries)))
        XCTAssertTrue(policy.hasAnyPoison)
    }

    func testCompleteSnapshotSkipsMissesUntilAnotherWriterCommits() {
        let ledger = Ledger()
        var policy = DocumentFailurePolicy(store: ledger)
        policy.record(key(1))
        ledger.lookups.removeAll()
        XCTAssertTrue(policy.contains(key(1)))
        XCTAssertFalse(policy.contains(key(2)))
        XCTAssertTrue(ledger.lookups.isEmpty)
        var writer = DocumentFailurePolicy(store: ledger)
        writer.record(key(2))
        ledger.lookups.removeAll()
        XCTAssertTrue(policy.contains(key(2)))
        XCTAssertEqual(ledger.lookups, [key(2)])
    }

    func testACrashThatAnotherWriterAddsDuringARecordIsFound() {
        let ledger = Ledger()
        var policy = DocumentFailurePolicy(store: ledger)
        ledger.crashOfAnotherWriter = key(2)
        policy.record(key(1))
        XCTAssertTrue(policy.contains(key(2)))
        XCTAssertFalse(policy.contains(key(3)))
    }

    func testFullSnapshotConsultsStoreForOlderAndEvictedKeys() {
        let ledger = Ledger()
        let limit = DocumentFailurePolicy.maximumEntries
        ledger.keys = (0 ... limit).map(key)
        var policy = DocumentFailurePolicy(store: ledger)
        XCTAssertTrue(policy.contains(key(0)))
        XCTAssertTrue(policy.contains(key(1)))
        XCTAssertEqual(ledger.lookups, [key(0)])
        policy.record(key(limit + 1))
        ledger.lookups.removeAll()
        XCTAssertTrue(policy.contains(key(1)))
        XCTAssertTrue(policy.contains(key(2)))
        XCTAssertTrue(policy.contains(key(limit + 1)))
        XCTAssertEqual(ledger.lookups, [key(1)])
    }

    func testUnavailableLedgerRecoversAndRetriesPendingKeysInBatches() {
        let ledger = Ledger()
        ledger.available = false
        var policy = DocumentFailurePolicy(store: ledger)
        XCTAssertTrue(policy.hasAnyPoison)
        XCTAssertFalse(policy.contains(key(0)))
        for value in 0 ... 9 { policy.record(key(value)) }
        XCTAssertTrue(policy.contains(key(0)))
        ledger.available = true
        policy.record(key(10))
        XCTAssertEqual(ledger.keys.count, 9)
        policy.record(key(11))
        XCTAssertEqual(Set(ledger.keys), Set((0 ... 11).map(key)))
    }

    func testLegacyImportRejectsMalformedRecordsAndWaitsForPersistence() {
        let ledger = Ledger()
        var policy = DocumentFailurePolicy(store: ledger)
        let bytes = Array(key(1) + key(2))
        let maximum = Int64(DocumentFailurePolicy.maximumEntries * 32 + 1)
        XCTAssertTrue(DocumentFailurePolicy.acceptsLegacySize(maximum))
        XCTAssertFalse(DocumentFailurePolicy.acceptsLegacySize(maximum + 32))
        XCTAssertFalse(policy.importLegacy([]))
        XCTAssertFalse(policy.importLegacy([2] + bytes))
        XCTAssertFalse(policy.importLegacy([0] + bytes.dropLast()))
        XCTAssertTrue(ledger.keys.isEmpty)
        ledger.available = false
        XCTAssertFalse(policy.importLegacy([0] + bytes))
        XCTAssertTrue(policy.contains(key(1)))
        ledger.available = true
        XCTAssertTrue(policy.contains(key(2)))
        XCTAssertEqual(ledger.keys, [key(2)])
        XCTAssertTrue(policy.importLegacy([1] + bytes))
        XCTAssertEqual(Set(ledger.keys), [key(1), key(2)])
        XCTAssertTrue(DocumentFailurePolicy(store: ledger).contains(key(1)))
    }
}
