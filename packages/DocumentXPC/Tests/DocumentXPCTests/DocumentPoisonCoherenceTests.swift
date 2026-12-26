import PlatformServices
import XCTest
@testable import DocumentXPC

final class DocumentPoisonCoherenceTests: XCTestCase {
    func testUnreadableJournalAllowsUnknownTransientlyWithoutPoisoningHealthyPayload() throws {
        let seed = try makeTempPoisonFile(prefix: "poison-coherence"), list = seed.appendingPathExtension("keys")
        let initial = FailureLedger(file: seed)
        let poisoned = Data(repeating: 8, count: 32), healthy = Data(repeating: 9, count: 32), concurrentCulprit = Data(repeating: 7, count: 32)
        initial.record(poisoned)
        try (Data(contentsOf: list) + (1 ... 4096).flatMap { Data(String(format: "%032d", $0).utf8) }).write(to: list)
        let file = try restarted(seed)
        try withBlockedPoisonList(file) { release in
            let policy = FailureLedger(file: file)
            XCTAssertFalse(policy.contains(poisoned))
            XCTAssertFalse(policy.contains(healthy))
            policy.record(concurrentCulprit)
            XCTAssertTrue(policy.contains(concurrentCulprit))
            try release()
            XCTAssertTrue(policy.contains(poisoned))
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertTrue(policy.contains(concurrentCulprit))
        }
        let next = FailureLedger(file: try restarted(file))
        XCTAssertTrue(next.contains(concurrentCulprit))
        XCTAssertTrue(next.contains(poisoned))
        XCTAssertFalse(next.contains(healthy))
    }

    func testLivePoliciesSeeEachOthersAttributedPayloadsBeforeOverflow() throws {
        let file = try makeTempPoisonFile(prefix: "poison-coherence")
        let first = FailureLedger(file: file), second = FailureLedger(file: file)
        let firstKey = Data(repeating: 1, count: 32), secondKey = Data(repeating: 2, count: 32)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.appendingPathExtension("keys").path))
        first.record(firstKey)
        XCTAssertFalse(second.isEmpty)
        XCTAssertTrue(second.contains(firstKey))
        second.record(secondKey)
        XCTAssertTrue(first.contains(secondKey))
    }

    func testBlockedJournalWriteFlushesOnRepeatRecordOpenOrLaterAttribution() throws {
        for mode in 0 ..< 3 {
            let file = try makeTempPoisonFile(prefix: "poison-busy")
            let policy = FailureLedger(file: file)
            let key = Data(repeating: UInt8(3 + mode), count: 32)
            let extra = Data(repeating: 99, count: 32)
            try withBlockedPoisonList(file) { release in
                policy.record(key)
                XCTAssertTrue(policy.contains(key))
                try release()
                if mode == 0 { policy.record(key) }
                else if mode == 1 { XCTAssertTrue(policy.contains(key)) }
                else { policy.record(extra) }
            }
            let next = FailureLedger(file: try restarted(file))
            XCTAssertTrue(next.contains(key))
            if mode == 2 { XCTAssertTrue(next.contains(extra)) }
        }
    }

    func testCorruptAndSymlinkedStoresAreRecreatedSafely() throws {
        let corrupt = try makeTempPoisonFile(prefix: "poison-corrupt")
        try Data(repeating: 0x41, count: 8192).write(to: corrupt.appendingPathExtension("keys"))
        let policy = FailureLedger(file: corrupt, build: "1")
        let healthy = Data(repeating: 21, count: 32), culprit = Data(repeating: 22, count: 32)
        XCTAssertFalse(policy.contains(healthy))
        XCTAssertTrue(policy.isEmpty)
        policy.record(culprit)
        XCTAssertTrue(FailureLedger(file: try restarted(corrupt), build: "1").contains(culprit))
        XCTAssertFalse(FailureLedger(file: try restarted(corrupt), build: "1").contains(healthy))
        XCTAssertFalse(FailureLedger(file: try restarted(corrupt), build: "2").contains(culprit))

        let linked = try makeTempPoisonFile(prefix: "poison-symlink")
        let target = linked.deletingLastPathComponent().appendingPathComponent("elsewhere.db")
        let original = Data("not ours".utf8)
        try original.write(to: target)
        do {
            try FileManager.default.createSymbolicLink(at: linked.appendingPathExtension("keys"), withDestinationURL: target)
        } catch {
            #if os(Windows)
            throw XCTSkip("Creating symbolic links is unavailable on this host")
            #else
            throw error
            #endif
        }
        let linkedPolicy = FailureLedger(file: linked, build: "1")
        XCTAssertFalse(linkedPolicy.contains(healthy))
        linkedPolicy.record(culprit)
        XCTAssertTrue(FailureLedger(file: try restarted(linked), build: "1").contains(culprit))
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: linked.appendingPathExtension("keys").path)[.type] as? FileAttributeType, .typeRegular)
    }

    func testBlockedStoreAnswersAtOnceAndAllowsUnknownPayloads() throws {
        let file = try makeTempPoisonFile(prefix: "poison-busy-open")
        let seed = FailureLedger(file: file, build: "1")
        let culprit = Data(repeating: 25, count: 32), healthy = Data(repeating: 26, count: 32)
        seed.record(culprit)
        let policy = FailureLedger(file: file, build: "1")
        try withBlockedPoisonList(file) { release in
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertTrue(policy.contains(culprit))
            try release()
            XCTAssertFalse(policy.contains(healthy))
            policy.record(healthy)
            XCTAssertTrue(FailureLedger(file: try restarted(file), build: "1").contains(healthy))
        }
    }
}
