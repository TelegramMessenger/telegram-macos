import DocumentRecords
#if canImport(IsolatedBulk)
import IsolatedBulk
#endif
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

    func testAReplyOutsideTheRulesOfItsRequestIsRefusedAndRemembered() throws {
        let helper = HeadlessIsolatedHelpers(), name = IsolatedHelper.document.name, service = IsolatedTransport(helper: .document, backend: helper)
        let client = DocumentClient { service }, labels = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "{host}")
        var reply = IsolatedMessage(Data())
        helper.handle(name) { _, answer in answer(.message(reply)) }
        func check<Value: Encodable>(_ value: Value, _ isAccepted: Bool, _ start: (@escaping (Value?) -> Void) -> DocumentCancellation) throws {
            let sent = helper.receivedPayloads(of: name).count
            reply = try XCTUnwrap(DocumentWire.encode(value).flatMap { IsolatedMessage(bulk: $0) })
            for _ in 0 ..< 2 {
                let done = expectation(description: "\(value)")
                _ = start {
                    XCTAssertEqual($0 != nil, isAccepted, "\(value)")
                    done.fulfill()
                }
                wait(for: [done], timeout: 5)
            }
            XCTAssertEqual(helper.receivedPayloads(of: name).count - sent, isAccepted ? 2 : 1, "\(value)")
        }
        for (link, isSafe) in [("https://example.org", true), ("file:///etc/passwd", false)] {
            try check(DocumentAttributedText(text: "a", runs: [.init(location: 0, length: 1, link: link)]), isSafe) { client.importSanitizedText(data: Data(link.utf8), format: .html, completion: $0) }
        }
        let bold = DocumentInlineMarkdown(text: "a", entities: [.init(range: 0 ..< 1, type: .Bold)], wantsPage: false)
        let link = DocumentInlineMarkdown(text: "a", entities: [.init(range: 0 ..< 1, type: .TextUrl(url: "https://example.org"))], wantsPage: false)
        for (index, (value, isLocked)) in [(bold, true), (link, false), (DocumentInlineMarkdown(text: "a", entities: [], wantsPage: true), false)].enumerated() {
            try check(value, true) { client.importInlineMarkdown(data: Data("an open message \(index)".utf8), completion: $0) }
            try check(value, isLocked) { client.importInlineMarkdown(data: Data("a locked message \(index)".utf8), lockdown: labels, completion: $0) }
        }
    }

    func testLockedInitFailedDirAndBuildUpdatesPreserveSafePoisonBehavior() throws {
        let seed = try makeTempPoisonFile(prefix: "poison-init-lock")
        let poisoned = Data(repeating: 12, count: 32), healthy = Data(repeating: 13, count: 32), pending = Data(repeating: 14, count: 32)
        let initial = FailureLedger(file: seed)
        initial.record(poisoned)
        let locked = try restarted(seed)
        try withBlockedPoisonList(locked) { release in
            let policy = FailureLedger(file: locked)
            XCTAssertFalse(policy.contains(poisoned))
            XCTAssertFalse(policy.contains(healthy))
            policy.record(pending)
            XCTAssertTrue(policy.contains(pending))
            try release()
            XCTAssertTrue(policy.contains(poisoned))
            XCTAssertTrue(policy.contains(pending))
            XCTAssertFalse(policy.contains(healthy))
            XCTAssertTrue(FailureLedger(file: try restarted(locked)).contains(pending))
            XCTAssertFalse(FailureLedger(file: try restarted(locked)).contains(healthy))
        }

        let obstructed = try makeTempPoisonFile(prefix: "poison-obstructed")
        try Data([1]).write(to: obstructed)
        let obsPolicy = FailureLedger(file: obstructed.appendingPathComponent("poison.bin"))
        XCTAssertFalse(obsPolicy.contains(healthy))
        obsPolicy.record(poisoned)
        XCTAssertTrue(obsPolicy.contains(poisoned))
        try FileManager.default.removeItem(at: obstructed)
        XCTAssertFalse(obsPolicy.contains(healthy))
        XCTAssertTrue(obsPolicy.contains(poisoned))
        XCTAssertTrue(FailureLedger(file: try restarted(obstructed.appendingPathComponent("poison.bin"))).contains(poisoned))

        let buildFile = try makeTempPoisonFile(prefix: "poison-build")
        let key = Data(repeating: 7, count: 32)
        let sameBuild = FailureLedger(file: buildFile, build: "283549")
        sameBuild.record(key)
        XCTAssertTrue(FailureLedger(file: try restarted(buildFile), build: "283549").contains(key))
        let updated = FailureLedger(file: buildFile, build: "283550")
        XCTAssertFalse(updated.contains(key)); XCTAssertTrue(updated.isEmpty)
        let again = FailureLedger(file: buildFile, build: "283550")
        again.record(key)
        XCTAssertTrue(FailureLedger(file: try restarted(buildFile), build: "283550").contains(key))

        let legacyFile = try makeTempPoisonFile(prefix: "poison-legacy")
        try (Data([0]) + key).write(to: legacyFile)
        XCTAssertTrue(FailureLedger(file: legacyFile, build: "283550").contains(key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFile.path))
        XCTAssertTrue(FailureLedger(file: legacyFile, build: "283551").isEmpty)

        let stuckLegacy = try makeTempPoisonFile(prefix: "poison-legacy-stuck")
        try (Data([0]) + key).write(to: stuckLegacy)
        try FileManager.default.createDirectory(at: stuckLegacy.appendingPathExtension("keys"), withIntermediateDirectories: true)
        XCTAssertTrue(FailureLedger(file: stuckLegacy, build: "283550").contains(key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stuckLegacy.path))

        let overflowFile = try makeTempPoisonFile(prefix: "poison-overflow"), list = overflowFile.appendingPathExtension("keys")
        func numbered(_ value: Int) -> Data { Data((0 ..< 32).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let first = FailureLedger(file: overflowFile)
        first.record(numbered(0))
        try (Data(contentsOf: list) + (1 ..< 4096).flatMap(numbered)).write(to: list)
        let fullFile = try restarted(overflowFile)
        let overflow = FailureLedger(file: fullFile)
        overflow.record(numbered(4096))
        XCTAssertTrue(overflow.contains(numbered(0)))
        let reloaded = FailureLedger(file: try restarted(fullFile))
        XCTAssertTrue(reloaded.contains(numbered(0)))
        XCTAssertFalse(reloaded.contains(Data(repeating: 255, count: 32)))
    }

    func testAListOfAnOlderVersionIsReadOnlyWhenItIsWhole() throws {
        let keys = (1 ... 4097).map { Data(String(format: "%032d", $0).utf8) }, two = keys[0] + keys[1]
        func list(_ first: UInt8, _ entries: Data) -> Data { Data([first]) + entries }
        let most = keys.dropLast().reduce(Data(), +), cases: [(Data, Int)] = [(Data(), 0), (list(2, two), 0), (list(0, two.dropLast()), 0), (list(0, most + keys[4096]), 0), (list(1, two), 2), (list(1, most), 4096)]
        for (bytes, count) in cases {
            let file = try makeTempPoisonFile(prefix: "poison-legacy-size")
            try bytes.write(to: file)
            let ledger = FailureLedger(file: file, build: "1")
            XCTAssertEqual(keys.filter(ledger.contains).count, count)
            XCTAssertEqual(ledger.isEmpty, count == 0)
            XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), count == 0)
        }
    }

    func testTheDatabaseOfAnOlderVersionIsRemovedAtTheFirstStart() throws {
        let file = try makeTempPoisonFile(prefix: "poison-database"), other = file.appendingPathExtension("other")
        let database = ["", "-journal", "-wal", "-shm"].map { URL(fileURLWithPath: file.path + ".sqlite3" + $0) }
        for url in database + [other] { try Data([1]).write(to: url) }
        XCTAssertTrue(FailureLedger(file: file).isEmpty)
        XCTAssertEqual((database + [other]).filter { FileManager.default.fileExists(atPath: $0.path) }, [other])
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
