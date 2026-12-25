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
        var policy = ModelPreviewFailurePolicy(file: ledger)
        handle.seek(toFileOffset: 2)
        XCTAssertFalse(policy.contains(handle, format: "obj"))
        policy.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger).contains(handle, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle, format: "stl"))
        let link = directory.appendingPathComponent("ledger-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: link, build: "").contains(handle, format: "obj"))
        let build = directory.appendingPathComponent("build")
        try Data("new".utf8).write(to: build)
        try FileManager.default.createSymbolicLink(at: link.appendingPathExtension("build"), withDestinationURL: build)
        Platform.current.regularFiles.resetFailureLedger(link, build: "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path))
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
        var policy = ModelPreviewFailurePolicy(file: ledger, build: "283550")
        policy.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283550").contains(handle, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle, format: "obj"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
        var again = ModelPreviewFailurePolicy(file: ledger, build: "283551")
        again.record(handle, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle, format: "obj"))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle, format: "obj"))
    }
}
