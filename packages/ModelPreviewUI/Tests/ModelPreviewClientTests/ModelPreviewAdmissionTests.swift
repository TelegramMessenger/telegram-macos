import XCTest
@testable import ModelPreviewCore
import PlatformServices

final class ModelPreviewAdmissionTests: XCTestCase {
    func testEightFailedConnectionsStopRestartsUntilTheWindowExpires() {
        var policy = ModelPreviewFailurePolicy(file: nil)
        for _ in 0 ..< 8 {
            XCTAssertTrue(policy.allowsConnection(now: 100))
            policy.recordFailure(now: 100)
        }
        XCTAssertFalse(policy.allowsConnection(now: 100))
        XCTAssertTrue(policy.allowsConnection(now: 161))

        policy = ModelPreviewFailurePolicy(file: nil)
        for i in 0 ..< 8 {
            XCTAssertTrue(policy.allowsConnection(now: Double(i)))
            policy.recordFailure(now: Double(i))
        }
        XCTAssertFalse(policy.allowsConnection(now: 59.99))
        XCTAssertTrue(policy.allowsConnection(now: 60))
        policy.recordFailure(now: 60)
        XCTAssertFalse(policy.allowsConnection(now: 60))
        XCTAssertTrue(policy.allowsConnection(now: 61))
    }

    func testDigestIsOnlyReadForAMatchingSizeAndFormat() {
        let policy = ModelPreviewFailurePolicy(file: nil), digest = Data(repeating: 42, count: 32)
        policy.record(size: 12, format: "glb", digest: digest)
        var reads = 0
        func read() -> Data? { reads += 1; return Data(repeating: 0, count: 32) }
        XCTAssertFalse(policy.contains(size: 11, format: "glb", digest: read))
        XCTAssertFalse(policy.contains(size: 12, format: "obj", digest: read))
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(policy.contains(size: 12, format: "glb", digest: read))
        XCTAssertEqual(reads, 1)
        for size in 13 ... 268 { policy.record(size: Int64(size), format: "glb", digest: digest) }
        XCTAssertFalse(policy.contains(size: 12, format: "glb") { digest })
        XCTAssertTrue(policy.contains(size: 13, format: "glb") { digest })
        XCTAssertTrue(policy.contains(size: 268, format: "glb") { digest })
    }

    func testOnlyReadOnlyRegularDescriptorsAreAccepted() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data("model".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let readOnly = try FileHandle(forReadingFrom: url)
        let writable = try FileHandle(forUpdating: url)
        defer { readOnly.closeFile(); writable.closeFile() }
        XCTAssertTrue(ModelPreviewFileDescriptor.acceptable(readOnly, maximumSize: 64))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(readOnly, maximumSize: 2))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(writable, maximumSize: 64))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(Pipe().fileHandleForReading, maximumSize: 64))
        #if !os(Windows)
        let directory = FileHandle(fileDescriptor: open(NSTemporaryDirectory(), O_RDONLY), closeOnDealloc: true)
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(directory, maximumSize: 64))
        #endif
    }

    func testQuarantinePersistsContentAndRejectsAnOversizedLedger() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input")
        let ledger = directory.appendingPathComponent("quarantine")
        try Data("model".utf8).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let policy = ModelPreviewFailurePolicy(file: ledger)
        handle.seek(toFileOffset: 2)
        XCTAssertFalse(policy.contains(handle, format: "obj"))
        policy.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger).contains(handle, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle, format: "stl"))
        let link = directory.appendingPathComponent("ledger-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: link, build: "").contains(handle, format: "obj"))
        XCTAssertThrowsError(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle, format: "obj"))
        XCTAssertEqual(handle.offsetInFile, 2)
        try Data(count: 65537).write(to: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle, format: "obj"))
    }

    func testQuarantineResetsWhenTheBuildChanges() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input")
        let ledger = directory.appendingPathComponent("quarantine")
        try Data("model".utf8).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        let policy = ModelPreviewFailurePolicy(file: ledger, build: "283550")
        policy.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283550").contains(handle, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle, format: "obj"))
        XCTAssertEqual(try Data(contentsOf: ledger).count, 32)
        let again = ModelPreviewFailurePolicy(file: ledger, build: "283551")
        again.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle, format: "obj"))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle, format: "obj"))
    }
}
