#if canImport(Darwin) || canImport(Glibc)
import Foundation
import ModelPreviewPolicy
import XCTest
#if canImport(Glibc)
import Glibc
#endif

final class ModelInputFileTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testReadOnlyFileAndBoundedLedger() throws {
        let directory = try directory()
        let input = directory.appendingPathComponent("model")
        let link = directory.appendingPathComponent("link")
        try Data().write(to: input)
        XCTAssertNil(ModelInputFile.openReadOnly(input.path, maximumSize: 5))
        XCTAssertNil(ModelInputFile.openReadOnly(directory.path, maximumSize: 65536))
        let data = Data("model".utf8)
        try data.write(to: input)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: input)
        XCTAssertNil(ModelInputFile.openReadOnly(input.path + "\0other", maximumSize: 5))
        XCTAssertNil(ModelInputFile.openReadOnly(input.path, maximumSize: 4))
        XCTAssertNotNil(ModelInputFile.openReadOnly(link.path, maximumSize: 5))
        XCTAssertNil(ModelInputFile.readLedger(link.path, limit: 5))
        XCTAssertNil(ModelInputFile.readLedger(input.path, limit: 4))
        XCTAssertEqual(ModelInputFile.readLedger(input.path, limit: 5), data)
        let writable = try FileHandle(forUpdating: input)
        defer { writable.closeFile() }
        XCTAssertNil(ModelInputFile.size(writable.fileDescriptor, maximumSize: 5))
        ModelInputFile.unlinkLedger(link.path)
        XCTAssertEqual(try Data(contentsOf: input), data)
    }

    func testReadingChunksPreservesTheServiceOffsetAndRejectsShortReads() throws {
        let url = try directory().appendingPathComponent("model")
        let bytes = Data(repeating: 42, count: 65537)
        try bytes.write(to: url)
        let file = try XCTUnwrap(ModelInputFile.openReadOnly(url.path, maximumSize: Int64(bytes.count)))
        defer { file.closeFile() }
        file.seek(toFileOffset: 12)
        var read = Data()
        XCTAssertTrue(ModelInputFile.visit(file.fileDescriptor, size: Int64(bytes.count)) { read.append(contentsOf: $0) })
        XCTAssertEqual(read, bytes)
        XCTAssertEqual(file.offsetInFile, 12)
        XCTAssertFalse(ModelInputFile.visit(file.fileDescriptor, size: Int64(bytes.count + 1)) { _ in })
    }

    #if canImport(Glibc)
    func testNonblockingAndCloseOnExec() throws {
        let url = try directory().appendingPathComponent("input")
        try Data([1]).write(to: url)
        let file = try XCTUnwrap(ModelInputFile.openReadOnly(url.path, maximumSize: 1))
        defer { file.closeFile() }
        XCTAssertNotEqual(fcntl(file.fileDescriptor, F_GETFD) & FD_CLOEXEC, 0)
        XCTAssertNotEqual(fcntl(file.fileDescriptor, F_GETFL) & O_NONBLOCK, 0)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(mkfifo(url.path, 0o600), 0)
        XCTAssertNil(ModelInputFile.openReadOnly(url.path, maximumSize: 1))
    }
    #endif
}
#endif
