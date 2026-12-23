import XCTest
@testable import DocumentXPC

final class DocumentPoisonRecoveryTests: XCTestCase {
    func testLockedInitFailedDirAndBuildUpdatesPreserveSafePoisonBehavior() throws {
        let locked = try makeTempPoisonFile(prefix: "poison-init-lock")
        let poisoned = Data(repeating: 12, count: 32), healthy = Data(repeating: 13, count: 32), pending = Data(repeating: 14, count: 32)
        var initial = DocumentFailurePolicy(file: locked)
        initial.record(poisoned)
        try withExclusiveSQLiteLock(file: locked, mode: "EXCLUSIVE") { release in
            var policy = DocumentFailurePolicy(file: locked)
            XCTAssertFalse(policy.contains(poisoned))
            XCTAssertFalse(policy.contains(healthy))
            policy.record(pending)
            XCTAssertTrue(policy.contains(pending))
            release()
            XCTAssertTrue(policy.contains(poisoned))
            XCTAssertTrue(policy.contains(pending))
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertTrue(DocumentFailurePolicy(file: locked).contains(pending))
            XCTAssertFalse(DocumentFailurePolicy(file: locked).contains(healthy))
        }

        let obstructed = try makeTempPoisonFile(prefix: "poison-obstructed")
        try Data([1]).write(to: obstructed)
        var obsPolicy = DocumentFailurePolicy(file: obstructed.appendingPathComponent("poison.bin"))
        XCTAssertFalse(obsPolicy.contains(healthy))
        obsPolicy.record(poisoned)
        XCTAssertTrue(obsPolicy.contains(poisoned))
        try FileManager.default.removeItem(at: obstructed)
        XCTAssertFalse(obsPolicy.contains(healthy))

        let buildFile = try makeTempPoisonFile(prefix: "poison-build")
        let key = Data(repeating: 7, count: 32)
        var sameBuild = DocumentFailurePolicy(file: buildFile, build: "283549")
        sameBuild.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: buildFile, build: "283549").contains(key))
        let updated = DocumentFailurePolicy(file: buildFile, build: "283550")
        XCTAssertFalse(updated.contains(key)); XCTAssertFalse(updated.hasAnyPoison)
        var again = DocumentFailurePolicy(file: buildFile, build: "283550")
        again.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: buildFile, build: "283550").contains(key))

        let legacyFile = try makeTempPoisonFile(prefix: "poison-legacy")
        try (Data([0]) + key).write(to: legacyFile)
        XCTAssertTrue(DocumentFailurePolicy(file: legacyFile, build: "283550").contains(key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFile.path))
        XCTAssertFalse(DocumentFailurePolicy(file: legacyFile, build: "283551").hasAnyPoison)

        let stuckLegacy = try makeTempPoisonFile(prefix: "poison-legacy-stuck")
        try (Data([0]) + key).write(to: stuckLegacy)
        try FileManager.default.createDirectory(at: stuckLegacy.appendingPathExtension("sqlite3"), withIntermediateDirectories: true)
        XCTAssertTrue(DocumentFailurePolicy(file: stuckLegacy, build: "283550").contains(key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stuckLegacy.path))

        let overflowFile = try makeTempPoisonFile(prefix: "poison-overflow")
        var overflow = DocumentFailurePolicy(file: overflowFile)
        let first = Data(repeating: 0, count: 32)
        for value in 0 ... DocumentFailurePolicy.maximumEntries {
            var k = Data(repeating: 0, count: 32)
            for i in 0 ..< 8 { k[i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
            overflow.record(k)
        }
        XCTAssertTrue(overflow.contains(first))
        let reloaded = DocumentFailurePolicy(file: overflowFile)
        XCTAssertTrue(reloaded.contains(first))
        XCTAssertFalse(reloaded.contains(Data(repeating: 255, count: 32)))
    }
}
