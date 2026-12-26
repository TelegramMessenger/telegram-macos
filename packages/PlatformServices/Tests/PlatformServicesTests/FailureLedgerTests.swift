import Foundation
@testable import PlatformServices
import XCTest

final class FailureLedgerTests: XCTestCase {
    private func key(_ value: Int) -> Data { Data(repeating: 0, count: 28) + Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }) }

    private func makeFile(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }

    private func reopened(_ file: URL, build: String) throws -> FailureLedger {
        let copy = try makeFile(prefix: "poison-copy")
        try FileManager.default.copyItem(at: file, to: copy)
        return FailureLedger(at: copy, build: build)
    }

    func testKeepsPoisonForTheBuildAndSharesItBetweenClients() throws {
        let file = try makeFile(prefix: "poison-file")
        let store = FailureLedger(at: file, build: "1"), other = FailureLedger(at: file, build: "1")
        XCTAssertTrue(store.isEmpty)
        XCTAssertFalse(store.record(Data([1])))
        XCTAssertTrue(store.record(key(1)))
        XCTAssertTrue(store.record(key(2)))
        XCTAssertTrue(store.record(key(1)))
        XCTAssertEqual(try Data(contentsOf: file).count, 3 * 32)
        XCTAssertTrue(other.contains(key(2)))
        XCTAssertEqual(try reopened(file, build: "1").savedKeys, [key(1), key(2)])
        XCTAssertEqual(try reopened(file, build: "").savedKeys, [key(1), key(2)])
        XCTAssertTrue(try reopened(file, build: "2").isEmpty)
    }

    func testIgnoresDamageAndKeepsTheOldestKeys() throws {
        let file = try makeFile(prefix: "poison-damage")
        try Data(repeating: 9, count: 77).write(to: file)
        let store = FailureLedger(at: file, build: "1")
        XCTAssertEqual(store.savedKeys, [])
        XCTAssertTrue(store.record(key(0)))
        let full = try makeFile(prefix: "poison-full"), limit = 4096
        try (Data(contentsOf: file) + (1 ..< limit).flatMap(key)).write(to: full)
        XCTAssertTrue(FailureLedger(at: full, build: "1").record(key(limit)))
        let kept = try reopened(full, build: "1")
        XCTAssertEqual(kept.savedKeys, (0 ... limit).map(key))
        XCTAssertTrue(kept.contains(key(0)))
    }

    func testAListOfOneMegabyteLosesItsOldestKey() throws {
        let file = try makeFile(prefix: "poison-limit"), limit = 32_767
        XCTAssertTrue(FailureLedger(at: file, build: "1").record(key(0)))
        let list = try Data(contentsOf: file) + (1 ..< limit).flatMap(key), full = try makeFile(prefix: "poison-limit")
        try list.write(to: full)
        XCTAssertTrue(FailureLedger(at: full, build: "1").record(key(limit)))
        let kept = try reopened(full, build: "1")
        XCTAssertEqual(kept.savedKeys?.count, limit)
        XCTAssertEqual([0, 1, limit].map { kept.contains(key($0)) }, [false, true, true])
        try (list + key(limit)).write(to: full)
        XCTAssertEqual(try reopened(full, build: "1").savedKeys, [])
    }

    func testCrashesOfAnotherCopyOfTheAppStayInTheList() throws {
        let file = try makeFile(prefix: "poison-copies")
        let store = FailureLedger(at: file, build: "1")
        XCTAssertTrue(store.record(key(1)))
        try (Data(contentsOf: file) + key(2)).write(to: file)
        XCTAssertTrue(store.record(key(3)))
        XCTAssertEqual(try reopened(file, build: "1").savedKeys, [key(1), key(2), key(3)])
        XCTAssertEqual((1 ... 4).map { store.contains(key($0)) }, [true, true, true, false])
        XCTAssertTrue(FailureLedger(at: file, build: "2").isEmpty)
        XCTAssertTrue(store.record(key(4)))
        XCTAssertEqual(try reopened(file, build: "2").savedKeys, [key(4)])
    }

    func testConcurrentClientsKeepEveryCrash() throws {
        let file = try makeFile(prefix: "poison-writers")
        let writers = (0 ..< 4).map { _ in FailureLedger(at: file, build: "1") }
        DispatchQueue.concurrentPerform(iterations: writers.count) { index in
            for crash in stride(from: index, to: 64, by: writers.count) {
                XCTAssertTrue(writers[index].record(key(crash)))
                XCTAssertTrue(writers[index].contains(key(crash)))
            }
        }
        XCTAssertEqual(Set(try reopened(file, build: "1").savedKeys ?? []), Set((0 ..< 64).map(key)))
    }

    func testACutEmptyOrMissingListIsWrittenAgain() throws {
        let file = try makeFile(prefix: "poison-cut")
        let store = FailureLedger(at: file, build: "1")
        XCTAssertTrue(store.record(key(0)))
        let damages: [() throws -> Void] = [{ try Data(contentsOf: file).dropLast(5).write(to: file) }, { try Data().write(to: file) }, { try FileManager.default.removeItem(at: file) }]
        for (index, damage) in damages.enumerated() {
            try damage()
            XCTAssertTrue(store.record(key(index + 1)))
            XCTAssertEqual(try reopened(file, build: "1").savedKeys, (0 ... index + 1).map(key), "\(index)")
        }
        for tail in 0 ..< 32 {
            let cut = try makeFile(prefix: "poison-tail")
            try (Data(contentsOf: file) + Data(count: tail)).write(to: cut)
            XCTAssertEqual(FailureLedger(at: cut, build: "1").savedKeys, (0 ... damages.count).map(key), "\(tail)")
            XCTAssertEqual(try Data(contentsOf: cut), try Data(contentsOf: file), "\(tail)")
        }
    }

    func testAListThatCannotBeReadIsLeftAlone() throws {
        let file = try makeFile(prefix: "poison-unreadable"), manager = FileManager.default
        XCTAssertTrue(FailureLedger(at: file, build: "1").record(key(1)))
        let list = try makeFile(prefix: "poison-unreadable")
        try manager.copyItem(at: file, to: list)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        try XCTSkipIf((try? Data(contentsOf: list)) != nil, "this user can read every file")
        let store = FailureLedger(at: list, build: "1")
        XCTAssertNil(store.savedKeys)
        XCTAssertFalse(store.contains(key(1)))
        XCTAssertFalse(store.isEmpty)
        XCTAssertFalse(store.record(key(2)))
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        XCTAssertTrue(store.contains(key(1)))
        try (Data(contentsOf: list) + key(2)).write(to: list)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        XCTAssertFalse(store.record(key(3)))
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        XCTAssertTrue(store.record(key(3)))
        XCTAssertEqual(try reopened(list, build: "1").savedKeys, [key(1), key(2), key(3)])
    }

    func testReportsAFileItCannotWrite() throws {
        let file = try makeFile(prefix: "poison-blocked")
        try Data([1]).write(to: file)
        XCTAssertFalse(FailureLedger(at: file.appendingPathComponent("inside"), build: "1").record(key(1)))
    }

    func testAListWithoutAFileKeepsTheNewestKeysAndRefusesOtherSizes() {
        let ledger = FailureLedger(at: nil, maximumCount: 4)
        for size in [0, 31, 33] {
            XCTAssertFalse(ledger.record(Data(count: size)))
            XCTAssertFalse(ledger.contains(Data(count: size)))
        }
        XCTAssertTrue(ledger.isEmpty)
        for value in 0 ... 4 { XCTAssertTrue(ledger.record(key(value))) }
        XCTAssertEqual((0 ... 4).map { ledger.contains(key($0)) }, [false, true, true, true, true])
        XCTAssertFalse(ledger.isEmpty)
    }

    func testKeysThatCouldNotBeWrittenStayKnownAndAreWrittenTogetherLater() throws {
        let file = try makeFile(prefix: "poison-pending")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let ledger = FailureLedger(at: file, build: "1")
        XCTAssertFalse(ledger.isEmpty)
        XCTAssertFalse(ledger.contains(key(0)))
        for value in 0 ... 9 { XCTAssertFalse(ledger.record(key(value))) }
        XCTAssertTrue(ledger.contains(key(0)))
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(ledger.record(key(10)))
        XCTAssertEqual(try reopened(file, build: "1").savedKeys, (0 ... 10).map(key))
    }

    func testAListKeepsTheFileOfAnotherWriterAndFilesOfOldVersionsGo() throws {
        let file = try makeFile(prefix: "poison-old"), old = file.deletingLastPathComponent().appendingPathComponent("poison-v1.txt")
        for data in [Data(), Data("media-decode-thread-crash-v2\n".utf8), Data(repeating: 255, count: 1 << 20)] {
            try data.write(to: old)
            let ledger = FailureLedger(at: file, build: "1", replacing: ["poison-v1.txt"]), other = FailureLedger(at: file, build: "1")
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
            XCTAssertTrue(ledger.record([key(data.count), key(1)]))
            XCTAssertTrue(other.record(key(2)))
            XCTAssertTrue(ledger.contains(key(2)))
        }
    }
}
