import DocumentRecords
import PlatformServices
import XCTest
@testable import DocumentXPC

final class DocumentPoisonRecoveryTests: XCTestCase {
    func testRestartRefusesTheSourceThatCrashedTheHelper() throws {
        let file = try makeTempPoisonFile(), helper = HeadlessIsolatedHelpers(), name = IsolatedHelper.document.name
        helper.handle(name) { _, reply in reply(.blamedCrash) }
        func open(_ file: URL, _ text: String) {
            let service = IsolatedTransport(helper: .document, backend: helper)
            let client = DocumentClient(poisonFile: file) { service }
            let done = expectation(description: text)
            _ = client.importSanitizedText(data: Data(text.utf8), format: .html) { value in
                XCTAssertNil(value)
                done.fulfill()
            }
            withExtendedLifetime(client) { wait(for: [done], timeout: 5) }
        }
        open(file, "first")
        XCTAssertEqual(helper.receivedPayloads(of: name).count, 1)
        let next = try restarted(file)
        open(next, "first")
        XCTAssertEqual(helper.receivedPayloads(of: name).count, 1)
        open(next, "second")
        XCTAssertEqual(helper.receivedPayloads(of: name).count, 2)
    }

    func testLockedInitFailedDirAndBuildUpdatesPreserveSafePoisonBehavior() throws {
        let seed = try makeTempPoisonFile(prefix: "poison-init-lock")
        let poisoned = Data(repeating: 12, count: 32), healthy = Data(repeating: 13, count: 32), pending = Data(repeating: 14, count: 32)
        var initial = DocumentFailurePolicy(file: seed)
        initial.record(poisoned)
        let locked = try restarted(seed)
        try withBlockedPoisonList(locked) { release in
            var policy = DocumentFailurePolicy(file: locked)
            XCTAssertFalse(policy.contains(poisoned))
            XCTAssertFalse(policy.contains(healthy))
            policy.record(pending)
            XCTAssertTrue(policy.contains(pending))
            try release()
            XCTAssertTrue(policy.contains(poisoned))
            XCTAssertTrue(policy.contains(pending))
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertTrue(DocumentFailurePolicy(file: try restarted(locked)).contains(pending))
            XCTAssertFalse(DocumentFailurePolicy(file: try restarted(locked)).contains(healthy))
        }

        let obstructed = try makeTempPoisonFile(prefix: "poison-obstructed")
        try Data([1]).write(to: obstructed)
        var obsPolicy = DocumentFailurePolicy(file: obstructed.appendingPathComponent("poison.bin"))
        XCTAssertFalse(obsPolicy.contains(healthy))
        obsPolicy.record(poisoned)
        XCTAssertTrue(obsPolicy.contains(poisoned))
        try FileManager.default.removeItem(at: obstructed)
        XCTAssertFalse(obsPolicy.contains(healthy))
        XCTAssertTrue(obsPolicy.contains(poisoned))
        XCTAssertTrue(DocumentFailurePolicy(file: try restarted(obstructed.appendingPathComponent("poison.bin"))).contains(poisoned))

        let buildFile = try makeTempPoisonFile(prefix: "poison-build")
        let key = Data(repeating: 7, count: 32)
        var sameBuild = DocumentFailurePolicy(file: buildFile, build: "283549")
        sameBuild.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: try restarted(buildFile), build: "283549").contains(key))
        let updated = DocumentFailurePolicy(file: buildFile, build: "283550")
        XCTAssertFalse(updated.contains(key)); XCTAssertFalse(updated.hasAnyPoison)
        var again = DocumentFailurePolicy(file: buildFile, build: "283550")
        again.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: try restarted(buildFile), build: "283550").contains(key))

        let legacyFile = try makeTempPoisonFile(prefix: "poison-legacy")
        try (Data([0]) + key).write(to: legacyFile)
        XCTAssertTrue(DocumentFailurePolicy(file: legacyFile, build: "283550").contains(key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFile.path))
        XCTAssertFalse(DocumentFailurePolicy(file: legacyFile, build: "283551").hasAnyPoison)

        let stuckLegacy = try makeTempPoisonFile(prefix: "poison-legacy-stuck")
        try (Data([0]) + key).write(to: stuckLegacy)
        try FileManager.default.createDirectory(at: stuckLegacy.appendingPathExtension("keys"), withIntermediateDirectories: true)
        XCTAssertTrue(DocumentFailurePolicy(file: stuckLegacy, build: "283550").contains(key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stuckLegacy.path))

        let overflowFile = try makeTempPoisonFile(prefix: "poison-overflow"), list = overflowFile.appendingPathExtension("keys")
        func numbered(_ value: Int) -> Data { Data((0 ..< 32).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        var first = DocumentFailurePolicy(file: overflowFile)
        first.record(numbered(0))
        try (Data(contentsOf: list) + (1 ..< DocumentFailurePolicy.maximumEntries).flatMap(numbered)).write(to: list)
        let fullFile = try restarted(overflowFile)
        var overflow = DocumentFailurePolicy(file: fullFile)
        overflow.record(numbered(DocumentFailurePolicy.maximumEntries))
        XCTAssertTrue(overflow.contains(numbered(0)))
        let reloaded = DocumentFailurePolicy(file: try restarted(fullFile))
        XCTAssertTrue(reloaded.contains(numbered(0)))
        XCTAssertFalse(reloaded.contains(Data(repeating: 255, count: 32)))
    }

    func testTheDatabaseOfAnOlderVersionIsRemovedAtTheFirstStart() throws {
        let file = try makeTempPoisonFile(prefix: "poison-database"), other = file.appendingPathExtension("other")
        let database = ["", "-journal", "-wal", "-shm"].map { URL(fileURLWithPath: file.path + ".sqlite3" + $0) }
        for url in database + [other] { try Data([1]).write(to: url) }
        XCTAssertFalse(DocumentFailurePolicy(file: file).hasAnyPoison)
        XCTAssertEqual((database + [other]).filter { FileManager.default.fileExists(atPath: $0.path) }, [other])
    }
}
