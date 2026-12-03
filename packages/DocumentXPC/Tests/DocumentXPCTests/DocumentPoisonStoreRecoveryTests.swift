import XCTest
import SQLite3
@testable import DocumentXPC

final class DocumentPoisonStoreRecoveryTests: XCTestCase {
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("document-poison-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison-v1.bin")
    }

    func testCorruptStoreIsRecreatedInsteadOfPoisoningEverything() throws {
        let file = try file()
        try Data(repeating: 0x41, count: 8192).write(to: file.appendingPathExtension("sqlite3"))
        var policy = DocumentFailurePolicy(file: file, build: "1")
        let healthy = Data(repeating: 21, count: 32)
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertFalse(policy.hasAnyPoison)
        let culprit = Data(repeating: 22, count: 32)
        policy.record(culprit)
        XCTAssertTrue(policy.contains(culprit))
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "1").contains(culprit))
        XCTAssertFalse(DocumentFailurePolicy(file: file, build: "1").contains(healthy))
        XCTAssertFalse(DocumentFailurePolicy(file: file, build: "2").contains(culprit), "the build reset runs on the recreated store")
    }

    func testSymlinkedStoreIsReplacedWithoutTouchingItsTarget() throws {
        let file = try file()
        let target = file.deletingLastPathComponent().appendingPathComponent("elsewhere.db")
        let original = Data("not ours".utf8)
        try original.write(to: target)
        try FileManager.default.createSymbolicLink(at: file.appendingPathExtension("sqlite3"), withDestinationURL: target)
        var policy = DocumentFailurePolicy(file: file, build: "1")
        let healthy = Data(repeating: 23, count: 32)
        XCTAssertFalse(policy.contains(healthy))
        let culprit = Data(repeating: 24, count: 32)
        policy.record(culprit)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "1").contains(culprit))
        XCTAssertEqual(try Data(contentsOf: target), original)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.appendingPathExtension("sqlite3").path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeRegular)
    }

    func testBusyStoreRetriesBrieflyThenAllowsUnknownPayloads() throws {
        let file = try file()
        var seed = DocumentFailurePolicy(file: file, build: "1")
        let culprit = Data(repeating: 25, count: 32)
        seed.record(culprit)
        var policy = DocumentFailurePolicy(file: file, build: "1")
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let healthy = Data(repeating: 26, count: 32)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        XCTAssertTrue(policy.contains(culprit), "keys this instance already loaded stay refused")
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertFalse(policy.contains(healthy))
        policy.record(healthy)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "1").contains(healthy))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.appendingPathExtension("sqlite3").path))
    }
}
