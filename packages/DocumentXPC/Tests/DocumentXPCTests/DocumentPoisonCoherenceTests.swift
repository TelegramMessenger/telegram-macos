import XCTest
import SQLite3
@testable import DocumentXPC

final class DocumentPoisonCoherenceTests: XCTestCase {
    func testUnreadableJournalAllowsUnknownTransientlyWithoutPoisoningHealthyPayload() throws {
        let file = try makeTempPoisonFile(prefix: "poison-coherence")
        var initial = DocumentFailurePolicy(file: file)
        let poisoned = Data(repeating: 8, count: 32), healthy = Data(repeating: 9, count: 32), concurrentCulprit = Data(repeating: 7, count: 32)
        initial.record(poisoned)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "WITH RECURSIVE keys(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM keys WHERE n < 4096) INSERT INTO poisoned(digest) SELECT CAST(printf('%032d', n) AS BLOB) FROM keys", nil, nil, nil), SQLITE_OK)
        var policy = DocumentFailurePolicy(file: file)
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        XCTAssertFalse(policy.contains(poisoned))
        XCTAssertFalse(policy.contains(healthy))
        policy.record(concurrentCulprit)
        XCTAssertTrue(policy.contains(concurrentCulprit))
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(policy.contains(poisoned))
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertTrue(policy.contains(concurrentCulprit))
        XCTAssertTrue(DocumentFailurePolicy(file: file).contains(concurrentCulprit))
        XCTAssertFalse(DocumentFailurePolicy(file: file).contains(healthy))
    }

    func testLivePoliciesSeeEachOthersAttributedPayloadsBeforeOverflow() throws {
        let file = try makeTempPoisonFile(prefix: "poison-coherence")
        var first = DocumentFailurePolicy(file: file), second = DocumentFailurePolicy(file: file)
        let firstKey = Data(repeating: 1, count: 32), secondKey = Data(repeating: 2, count: 32)
        first.record(firstKey)
        XCTAssertTrue(second.contains(firstKey))
        second.record(secondKey)
        XCTAssertTrue(first.contains(secondKey))
    }

    func testBusyJournalWriteFlushesOnRepeatRecordOpenOrLaterAttribution() throws {
        for mode in 0 ..< 3 {
            let file = try makeTempPoisonFile(prefix: "poison-busy")
            var policy = DocumentFailurePolicy(file: file)
            let key = Data(repeating: UInt8(3 + mode), count: 32)
            let extra = Data(repeating: 99, count: 32)
            try withExclusiveSQLiteLock(file: file) { release in
                policy.record(key)
                XCTAssertTrue(policy.contains(key))
                release()
                if mode == 0 { policy.record(key) }
                else if mode == 1 { XCTAssertTrue(policy.contains(key)) }
                else { policy.record(extra) }
            }
            let restarted = DocumentFailurePolicy(file: file)
            XCTAssertTrue(restarted.contains(key))
            if mode == 2 { XCTAssertTrue(restarted.contains(extra)) }
        }
    }

    func testCorruptAndSymlinkedStoresAreRecreatedSafely() throws {
        let corrupt = try makeTempPoisonFile(prefix: "poison-corrupt")
        try Data(repeating: 0x41, count: 8192).write(to: corrupt.appendingPathExtension("sqlite3"))
        var policy = DocumentFailurePolicy(file: corrupt, build: "1")
        let healthy = Data(repeating: 21, count: 32), culprit = Data(repeating: 22, count: 32)
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertFalse(policy.hasAnyPoison)
        policy.record(culprit)
        XCTAssertTrue(DocumentFailurePolicy(file: corrupt, build: "1").contains(culprit))
        XCTAssertFalse(DocumentFailurePolicy(file: corrupt, build: "1").contains(healthy))
        XCTAssertFalse(DocumentFailurePolicy(file: corrupt, build: "2").contains(culprit))

        let linked = try makeTempPoisonFile(prefix: "poison-symlink")
        let target = linked.deletingLastPathComponent().appendingPathComponent("elsewhere.db")
        let original = Data("not ours".utf8)
        try original.write(to: target)
        try FileManager.default.createSymbolicLink(at: linked.appendingPathExtension("sqlite3"), withDestinationURL: target)
        var linkedPolicy = DocumentFailurePolicy(file: linked, build: "1")
        XCTAssertFalse(linkedPolicy.contains(healthy))
        linkedPolicy.record(culprit)
        XCTAssertTrue(DocumentFailurePolicy(file: linked, build: "1").contains(culprit))
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: linked.appendingPathExtension("sqlite3").path)[.type] as? FileAttributeType, .typeRegular)
    }

    func testBusyStoreRetriesBrieflyThenAllowsUnknownPayloads() throws {
        let file = try makeTempPoisonFile(prefix: "poison-busy-open")
        var seed = DocumentFailurePolicy(file: file, build: "1")
        let culprit = Data(repeating: 25, count: 32), healthy = Data(repeating: 26, count: 32)
        seed.record(culprit)
        var policy = DocumentFailurePolicy(file: file, build: "1")
        try withExclusiveSQLiteLock(file: file, mode: "EXCLUSIVE") { release in
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
            XCTAssertTrue(policy.contains(culprit))
            release()
            XCTAssertFalse(policy.contains(healthy))
            policy.record(healthy)
            XCTAssertTrue(DocumentFailurePolicy(file: file, build: "1").contains(healthy))
        }
    }
}
