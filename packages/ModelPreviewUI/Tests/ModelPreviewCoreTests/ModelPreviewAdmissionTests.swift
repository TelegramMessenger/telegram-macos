import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewImport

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
        XCTAssertTrue(ModelPreviewFileDescriptor.acceptable(readOnly.fileDescriptor, maximumSize: 64))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(readOnly.fileDescriptor, maximumSize: 2))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(writable.fileDescriptor, maximumSize: 64))
        var descriptors: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&descriptors), 0)
        defer { close(descriptors[0]); close(descriptors[1]) }
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(descriptors[0], maximumSize: 64))
        let directory = open(NSTemporaryDirectory(), O_RDONLY)
        defer { close(directory) }
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(directory, maximumSize: 64))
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
        XCTAssertFalse(policy.contains(handle.fileDescriptor, format: "obj"))
        policy.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "stl"))
        let link = directory.appendingPathComponent("ledger-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: link, build: "").contains(handle.fileDescriptor, format: "obj"))
        let build = directory.appendingPathComponent("build")
        try Data("new".utf8).write(to: build)
        try FileManager.default.createSymbolicLink(at: link.appendingPathExtension("build"), withDestinationURL: build)
        ModelPreviewFailurePolicy.resetForBuild(link, build: "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertEqual(handle.offsetInFile, 2)
        try Data(count: 65537).write(to: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "obj"))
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
        policy.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283550").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
        var again = ModelPreviewFailurePolicy(file: ledger, build: "283551")
        again.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle.fileDescriptor, format: "obj"))
    }
}
