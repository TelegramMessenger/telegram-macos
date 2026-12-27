import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeFailurePolicyTests: XCTestCase {
    func testBoundedJournalAcrossRestarts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("journal")
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "b", count: 64)
        let c = String(repeating: "c", count: 64)
        var policy = MediaDecodeFailurePolicy(poisonFile: file, maximumCount: 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        policy.record(key: a)
        policy.record(fingerprint: b, digest: c)
        policy = MediaDecodeFailurePolicy(poisonFile: file, maximumCount: 3)
        XCTAssertTrue(policy.contains(a))
        XCTAssertTrue(policy.contains(fingerprint: b))
        XCTAssertFalse(policy.contains(fingerprint: b, digest: a))
        policy.record(key: c)
        let restored = MediaDecodeFailurePolicy(poisonFile: file)
        XCTAssertFalse(restored.contains(a))
        XCTAssertTrue(restored.contains(fingerprint: b, digest: c))
        XCTAssertTrue(restored.contains(c))
        #if !os(Windows)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertFalse(MediaDecodeFailurePolicy(poisonFile: link).contains(c))
        #endif
        var data = try Data(contentsOf: file)
        data.append(Data(repeating: 10, count: 8193 * 32 + 1 - data.count))
        try data.write(to: file)
        XCTAssertFalse(MediaDecodeFailurePolicy(poisonFile: file).contains(c))
    }

    func testANewBuildOfTheAppPlaysAFileAgainThatCrashedTheOldOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("journal"), old = MediaDecodeFailurePolicy(poisonFile: file, build: "1")
        old.record(key: "video")
        old.record(fingerprint: "start", digest: "whole")
        let same = MediaDecodeFailurePolicy(poisonFile: file, build: "1")
        XCTAssertTrue(same.contains("video") && same.contains(fingerprint: "start") && same.contains(fingerprint: "start", digest: "whole"))
        XCTAssertFalse(same.contains(fingerprint: "video"))
        XCTAssertEqual(try Data(contentsOf: file).count, 4 * 32)
        let new = MediaDecodeFailurePolicy(poisonFile: file, build: "2")
        XCTAssertFalse(new.contains("video") || new.contains(fingerprint: "start") || new.contains(fingerprint: "start", digest: "whole"))
        new.record(key: "other")
        XCTAssertTrue(MediaDecodeFailurePolicy(poisonFile: file, build: "2").contains("other"))
    }

    func testAFileThatWasLateIsTriedAgainAfterARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("journal"), policy = MediaDecodeFailurePolicy(poisonFile: file)
        policy.record(key: "late", isLate: true)
        policy.record(fingerprint: "start", digest: "whole", isLate: true)
        policy.record(key: "crashed")
        XCTAssertTrue(policy.refuses(["late", "late copy"]) && policy.refuses(["crashed", "crashed copy"]))
        XCTAssertFalse(policy.refuses(["fine", "fine copy"]))
        for key in ["late", "late copy", "crashed", "crashed copy"] { XCTAssertTrue(policy.contains(key), key) }
        XCTAssertTrue(policy.contains(fingerprint: "start") && policy.contains(fingerprint: "start", digest: "whole"))
        let restarted = MediaDecodeFailurePolicy(poisonFile: file)
        XCTAssertTrue(restarted.contains("crashed") && restarted.contains("crashed copy"))
        for key in ["late", "late copy", "fine", "fine copy"] { XCTAssertFalse(restarted.contains(key), key) }
        XCTAssertFalse(restarted.contains(fingerprint: "start") || restarted.contains(fingerprint: "start", digest: "whole"))
    }

    func testASharedFingerprintStaysUntilItsLastFileLeaves() {
        let policy = MediaDecodeFailurePolicy(maximumCount: 4)
        for digest in ["b", "c", "b"] { policy.record(fingerprint: "a", digest: digest) }
        policy.record(key: "a")
        XCTAssertTrue(policy.contains(fingerprint: "a"))
        XCTAssertFalse(policy.contains(fingerprint: "a", digest: "b"))
        XCTAssertTrue(policy.contains(fingerprint: "a", digest: "c"))
        policy.record(key: "d")
        policy.record(key: "e")
        policy.record(key: "f")
        XCTAssertFalse(policy.contains(fingerprint: "a"))
        XCTAssertTrue(policy.contains("a"))
    }
}
