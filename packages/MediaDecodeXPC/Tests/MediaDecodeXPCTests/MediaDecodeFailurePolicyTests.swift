import XCTest
import MediaDecodeValidation
@testable import MediaDecodeXPC

final class MediaDecodeFailurePolicyTests: XCTestCase {
    func testBoundedJournalAcrossRestarts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("journal")
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "b", count: 64)
        let c = String(repeating: "c", count: 64)
        var policy = MediaDecodeFailurePolicy(poisonFile: file, maximumCount: 2)
        policy.record(key: a, marker: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        policy.record(key: a, marker: 2)
        policy.record(fingerprint: b, digest: c)
        policy = MediaDecodeFailurePolicy(poisonFile: file, maximumCount: 2)
        XCTAssertTrue(policy.contains(a))
        XCTAssertTrue(policy.contains(fingerprint: b))
        XCTAssertFalse(policy.contains(fingerprint: b, digest: a))
        policy.record(key: c, marker: 3)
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
        data.append(Data(repeating: 10, count: MediaCrashJournal.maximumBytes + 1 - data.count))
        try data.write(to: file)
        XCTAssertFalse(MediaDecodeFailurePolicy(poisonFile: file).contains(c))
    }
}
