import XCTest
import IOSurface
@testable import DocumentXPC

private final class FatalTextService: FakeDocumentService {
    var calls = 0
    var healthyReply: Data?

    @objc func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void) {
        importText(data, request: request, format: DocumentTextFormat.inlineMarkdown.rawValue, reply: reply)
    }

    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        calls += 1
        if calls == 1 { markCulpritAndInvalidate() }
        else { reply(healthyReply ?? DocumentWire.encode(DocumentAttributedText(text: "healthy", runs: []))) }
    }
}

final class DocumentPoisonRecoveryTests: XCTestCase {
    private func client(_ service: FatalTextService, file: URL) throws -> DocumentClient {
        let client = try makeTestClient(service: service, poisonFile: file)
        client.backoff = 0.001
        return client
    }

    func testLockdownAndStrictCrashesRemainTerminalAcrossModesFormatsAndRestarts() throws {
        let lockdownJournal = try makeTempPoisonFile(prefix: "poison-lockdown")
        let lockdownSvc = FatalTextService()
        lockdownSvc.healthyReply = DocumentWire.encode(DocumentInlineMarkdown(text: "healthy", entities: [], wantsPage: false))
        let data = Data("[culprit](https://example.org)".utf8)
        XCTAssertNil(awaitCallback { try! client(lockdownSvc, file: lockdownJournal).importInlineMarkdown(data: data, lockdown: .init(imageWithAlt: "{alt}", image: "{host}"), completion: $0) })
        let restarted = try client(lockdownSvc, file: lockdownJournal)
        let denied = expectation(description: "same source denied"); denied.expectedFulfillmentCount = 3
        restarted.importInlineMarkdown(data: data, arriving: true, lockdown: .init(imageWithAlt: "different", image: "labels")) { XCTAssertNil($0); denied.fulfill() }
        restarted.importInlineMarkdown(data: data) { XCTAssertNil($0); denied.fulfill() }
        restarted.importSanitizedText(data: data, format: .rtf) { XCTAssertNil($0); denied.fulfill() }
        wait(for: [denied], timeout: 2)
        XCTAssertEqual(lockdownSvc.calls, 1)
        XCTAssertEqual(awaitCallback { restarted.importInlineMarkdown(data: Data("healthy".utf8), lockdown: .init(imageWithAlt: "{alt}", image: "{host}"), completion: $0) }?.text, "healthy")
        XCTAssertEqual(lockdownSvc.calls, 2)

        if #available(macOS 12.0, *) {
            let strictJournal = try makeTempPoisonFile(prefix: "poison-strict")
            let strictSvc = FatalTextService()
            let strictData = Data("strict fatal".utf8)
            XCTAssertNil(awaitCallback { try! client(strictSvc, file: strictJournal).importSanitizedText(data: strictData, format: .rtf, completion: $0) })
            let strictRestarted = try client(strictSvc, file: strictJournal)
            let strictDenied = expectation(description: "terminal across formats"); strictDenied.expectedFulfillmentCount = 2
            strictRestarted.importSanitizedText(data: strictData, format: .rtfd) { XCTAssertNil($0); strictDenied.fulfill() }
            strictRestarted.importSanitizedText(data: strictData, format: .html) { XCTAssertNil($0); strictDenied.fulfill() }
            wait(for: [strictDenied], timeout: 2)
            XCTAssertEqual(strictSvc.calls, 1)
            XCTAssertEqual(awaitCallback { strictRestarted.importSanitizedText(data: Data("healthy".utf8), format: .rtf, completion: $0) }?.text, "healthy")
            XCTAssertEqual(strictSvc.calls, 2)
        }
    }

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
