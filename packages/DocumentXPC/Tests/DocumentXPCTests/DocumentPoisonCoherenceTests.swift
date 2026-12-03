import XCTest
import SQLite3
@testable import DocumentXPC

final class DocumentPoisonCoherenceTests: XCTestCase {
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("document-poison-coherence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }

    func testUnreadableJournalAllowsUnknownTransientlyWithoutPoisoningHealthyPayload() throws {
        let file = try file()
        var initial = DocumentFailurePolicy(file: file)
        let poisoned = Data(repeating: 8, count: 32)
        initial.record(poisoned)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "WITH RECURSIVE keys(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM keys WHERE n < 4096) INSERT INTO poisoned(digest) SELECT CAST(printf('%032d', n) AS BLOB) FROM keys", nil, nil, nil), SQLITE_OK)
        var policy = DocumentFailurePolicy(file: file)
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let healthy = Data(repeating: 9, count: 32)
        XCTAssertFalse(policy.contains(poisoned))
        XCTAssertFalse(policy.contains(healthy))
        let concurrentCulprit = Data(repeating: 7, count: 32)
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
        let file = try file()
        var first = DocumentFailurePolicy(file: file)
        var second = DocumentFailurePolicy(file: file)
        let firstKey = Data(repeating: 1, count: 32)
        let secondKey = Data(repeating: 2, count: 32)
        first.record(firstKey)
        XCTAssertTrue(second.contains(firstKey))
        second.record(secondKey)
        XCTAssertTrue(first.contains(secondKey))
    }

    func testRepeatedAttributionRetriesBusyJournalWrite() throws {
        let file = try file()
        var policy = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let key = Data(repeating: 3, count: 32)
        policy.record(key)
        XCTAssertTrue(policy.contains(key))
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        policy.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: file).contains(key))
    }

    func testRepeatedOpenRetriesBusyJournalWrite() throws {
        let file = try file()
        var policy = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let key = Data(repeating: 6, count: 32)
        policy.record(key)
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(policy.contains(key))
        XCTAssertTrue(DocumentFailurePolicy(file: file).contains(key))
    }

    func testLaterAttributionFlushesEarlierTransientWriteFailure() throws {
        let file = try file()
        var policy = DocumentFailurePolicy(file: file)
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let firstKey = Data(repeating: 4, count: 32)
        policy.record(firstKey)
        XCTAssertTrue(policy.contains(firstKey))
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        let secondKey = Data(repeating: 5, count: 32)
        policy.record(secondKey)
        let restarted = DocumentFailurePolicy(file: file)
        XCTAssertTrue(restarted.contains(firstKey))
        XCTAssertTrue(restarted.contains(secondKey))
    }
}
