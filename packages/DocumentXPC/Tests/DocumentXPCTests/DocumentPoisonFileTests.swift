import DocumentRecords
@testable import DocumentXPC
import XCTest

final class DocumentPoisonFileTests: XCTestCase {
    private func key(_ value: Int) -> Data { Data(repeating: 0, count: 28) + Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }) }

    private func reopened(_ file: URL, build: String) throws -> DocumentPoisonFile {
        let copy = try makeTempPoisonFile(prefix: "poison-copy")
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
        XCTAssertEqual(try Data(contentsOf: file).count, 3 * 32)
        XCTAssertEqual(other.contains(key(2)), true)
        XCTAssertNotEqual(other.currentGeneration, generation)
        XCTAssertEqual(try reopened(file, build: "1").recentKeys()?.keys, [key(2), key(1)])
        XCTAssertEqual(try reopened(file, build: "").recentKeys()?.keys, [key(2), key(1)])
        XCTAssertEqual(try reopened(file, build: "2").hasAnyPoison(), false)
    }

    func testIgnoresDamageAndKeepsTheOldestKeys() throws {
        let file = try makeTempPoisonFile(prefix: "poison-damage")
        try Data(repeating: 9, count: 77).write(to: file)
        let store = DocumentPoisonFile(file: file, build: "1")
        XCTAssertEqual(store.recentKeys()?.keys, [])
        XCTAssertTrue(store.record(key(0)))
        let full = try makeTempPoisonFile(prefix: "poison-full"), limit = DocumentFailurePolicy.maximumEntries
        try (Data(contentsOf: file) + (1 ..< limit).flatMap(key)).write(to: full)
        XCTAssertTrue(DocumentPoisonFile(file: full, build: "1").record(key(limit)))
        let kept = try reopened(full, build: "1")
        XCTAssertEqual(kept.recentKeys()?.keys, (0 ... limit).reversed().map(key))
        XCTAssertEqual(kept.contains(key(0)), true)
    }

    func testAListOfOneMegabyteLosesItsOldestKey() throws {
        let file = try makeTempPoisonFile(prefix: "poison-limit"), limit = 32_767
        XCTAssertTrue(DocumentPoisonFile(file: file, build: "1").record(key(0)))
        let list = try Data(contentsOf: file) + (1 ..< limit).flatMap(key), full = try makeTempPoisonFile(prefix: "poison-limit")
        try list.write(to: full)
        XCTAssertTrue(DocumentPoisonFile(file: full, build: "1").record(key(limit)))
        let kept = try reopened(full, build: "1")
        XCTAssertEqual(kept.recentKeys()?.keys.count, limit)
        XCTAssertEqual([0, 1, limit].map { kept.contains(key($0)) }, [false, true, true])
        try (list + key(limit)).write(to: full)
        XCTAssertEqual(try reopened(full, build: "1").recentKeys()?.keys, [])
    }

    func testCrashesOfAnotherCopyOfTheAppStayInTheList() throws {
        let file = try makeTempPoisonFile(prefix: "poison-copies")
        let store = DocumentPoisonFile(file: file, build: "1")
        XCTAssertTrue(store.record(key(1)))
        try (Data(contentsOf: file) + key(2)).write(to: file)
        XCTAssertTrue(store.record(key(3)))
        XCTAssertEqual(try reopened(file, build: "1").recentKeys()?.keys, [key(3), key(2), key(1)])
        XCTAssertEqual((1 ... 4).map { store.contains(key($0)) }, [true, true, true, false])
        XCTAssertEqual(DocumentPoisonFile(file: file, build: "2").hasAnyPoison(), false)
        XCTAssertTrue(store.record(key(4)))
        XCTAssertEqual(try reopened(file, build: "2").recentKeys()?.keys, [key(4)])
    }

    func testConcurrentClientsKeepEveryCrash() throws {
        let file = try makeTempPoisonFile(prefix: "poison-writers")
        let writers = (0 ..< 4).map { _ in DocumentPoisonFile(file: file, build: "1") }
        DispatchQueue.concurrentPerform(iterations: writers.count) { index in
            for crash in stride(from: index, to: 64, by: writers.count) {
                XCTAssertTrue(writers[index].record(key(crash)))
                XCTAssertEqual(writers[index].contains(key(crash)), true)
            }
        }
        XCTAssertEqual(Set(try reopened(file, build: "1").recentKeys()?.keys ?? []), Set((0 ..< 64).map(key)))
    }

    func testACutEmptyOrMissingListIsWrittenAgain() throws {
        let file = try makeTempPoisonFile(prefix: "poison-cut")
        let store = DocumentPoisonFile(file: file, build: "1")
        XCTAssertTrue(store.record(key(0)))
        let damages: [() throws -> Void] = [{ try Data(contentsOf: file).dropLast(5).write(to: file) }, { try Data().write(to: file) }, { try FileManager.default.removeItem(at: file) }]
        for (index, damage) in damages.enumerated() {
            try damage()
            XCTAssertTrue(store.record(key(index + 1)))
            XCTAssertEqual(try reopened(file, build: "1").recentKeys()?.keys, (0 ... index + 1).reversed().map(key), "\(index)")
        }
    }

    func testAListThatCannotBeReadIsLeftAlone() throws {
        let file = try makeTempPoisonFile(prefix: "poison-unreadable"), manager = FileManager.default
        XCTAssertTrue(DocumentPoisonFile(file: file, build: "1").record(key(1)))
        let list = try makeTempPoisonFile(prefix: "poison-unreadable")
        try manager.copyItem(at: file, to: list)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        try XCTSkipIf((try? Data(contentsOf: list)) != nil, "this user can read every file")
        let store = DocumentPoisonFile(file: list, build: "1")
        XCTAssertNil(store.recentKeys())
        XCTAssertNil(store.contains(key(1)))
        XCTAssertNil(store.hasAnyPoison())
        XCTAssertFalse(store.record(key(2)))
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        XCTAssertEqual(store.contains(key(1)), true)
        try (Data(contentsOf: list) + key(2)).write(to: list)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        XCTAssertFalse(store.record(key(3)))
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        XCTAssertTrue(store.record(key(3)))
        XCTAssertEqual(try reopened(list, build: "1").recentKeys()?.keys, [key(3), key(2), key(1)])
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

    func restarted(_ file: URL) throws -> URL {
        let copy = try makeTempPoisonFile(prefix: "poison-restart")
        try FileManager.default.copyItem(at: file.appendingPathExtension("keys"), to: copy.appendingPathExtension("keys"))
        return copy
    }

    func withBlockedPoisonList(_ file: URL, _ body: (_ release: () throws -> Void) throws -> Void) throws {
        let manager = FileManager.default, list = file.appendingPathExtension("keys"), aside = file.appendingPathExtension("aside")
        if manager.fileExists(atPath: list.path) { try manager.moveItem(at: list, to: aside) }
        try manager.createDirectory(at: list, withIntermediateDirectories: false)
        try body {
            try manager.removeItem(at: list)
            if manager.fileExists(atPath: aside.path) { try manager.moveItem(at: aside, to: list) }
        }
    }
}
