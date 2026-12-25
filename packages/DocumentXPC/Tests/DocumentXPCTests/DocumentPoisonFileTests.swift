import DocumentRecords
@testable import DocumentXPC
import XCTest

final class DocumentPoisonFileTests: XCTestCase {
    private func key(_ value: Int) -> Data { Data(repeating: 0, count: 28) + Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }) }

    private func reopened(_ file: URL, build: String) throws -> DocumentPoisonFile {
        let copy = try makeTempPoisonFile(prefix: "poison-copy")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: file, to: copy)
        return DocumentPoisonFile(file: copy, build: build)
    }

    func testKeepsPoisonForTheBuildAndSharesItBetweenClients() throws {
        let file = try makeTempPoisonFile(prefix: "poison-file")
        let store = DocumentPoisonFile(file: file, build: "1"), other = DocumentPoisonFile(file: file, build: "1")
        XCTAssertEqual(store.hasAnyPoison(), false)
        XCTAssertFalse(store.record(Data([1])))
        let generation = other.currentGeneration
        XCTAssertTrue(store.record(key(1)))
        XCTAssertTrue(store.record(key(2)))
        XCTAssertTrue(store.record(key(1)))
        XCTAssertEqual(other.contains(key(2)), true)
        XCTAssertNotEqual(other.currentGeneration, generation)
        XCTAssertEqual(try reopened(file, build: "1").recentKeys()?.keys, [key(2), key(1)])
        XCTAssertEqual(try reopened(file, build: "2").hasAnyPoison(), false)
    }

    func testIgnoresDamageAndDropsTheOldestKeys() throws {
        let file = try makeTempPoisonFile(prefix: "poison-damage")
        try Data(repeating: 9, count: 77).write(to: file)
        let store = DocumentPoisonFile(file: file, build: "1")
        XCTAssertEqual(store.recentKeys()?.keys, [])
        XCTAssertTrue(store.record(key(0)))
        let full = try makeTempPoisonFile(prefix: "poison-full")
        try (1 ..< DocumentFailurePolicy.maximumEntries).reduce(Data(contentsOf: file)) { $0 + key($1) }.write(to: full)
        XCTAssertEqual(try reopened(full, build: "1").contains(key(0)), true)
        XCTAssertTrue(DocumentPoisonFile(file: full, build: "1").record(key(DocumentFailurePolicy.maximumEntries)))
        let kept = try reopened(full, build: "1")
        XCTAssertEqual(kept.recentKeys()?.keys.count, DocumentFailurePolicy.maximumEntries)
        XCTAssertEqual(kept.contains(key(0)), false)
        XCTAssertEqual(kept.contains(key(DocumentFailurePolicy.maximumEntries)), true)
    }

    func testReportsAFileItCannotWrite() throws {
        let file = try makeTempPoisonFile(prefix: "poison-blocked")
        try Data([1]).write(to: file)
        XCTAssertFalse(DocumentPoisonFile(file: file.appendingPathComponent("inside"), build: "1").record(key(1)))
    }
}

extension XCTestCase {
    func makeTempPoisonFile(prefix: String = "document-test") throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }
}
