import Foundation
import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeFileTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ImageDecodeFileTests-" + UUID().uuidString, isDirectory: true)
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ bytes: [UInt8], _ name: String, at date: Date) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data(bytes).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        return file
    }

    func testAnUnchangedFileKeepsItsIdentity() throws {
        let file = try write([1, 2, 3], "picture-\u{e9}", at: date)
        let identity = try XCTUnwrap(isolatedFileIdentity(file, count: 3))
        XCTAssertTrue(identity.hasPrefix("file:\(file.path):3:"), identity)
        XCTAssertEqual(isolatedFileIdentity(file, count: 3), identity)
    }

    func testADifferentLengthOrPlaceHasNoIdentity() throws {
        let file = try write([1, 2, 3], "picture", at: date)
        XCTAssertNil(isolatedFileIdentity(file, count: 2))
        XCTAssertNil(isolatedFileIdentity(folder.appendingPathComponent("missing"), count: 0))
        XCTAssertNil(isolatedFileIdentity(try XCTUnwrap(URL(string: "https://telegram.org/picture")), count: 3))
    }

    func testAFileWrittenLaterHasANewIdentity() throws {
        let first = isolatedFileIdentity(try write([1, 2, 3], "picture", at: date), count: 3)
        let handle = try FileHandle(forWritingTo: folder.appendingPathComponent("picture"))
        try handle.write(contentsOf: Data([4, 5, 6]))
        try handle.close()
        let second = isolatedFileIdentity(folder.appendingPathComponent("picture"), count: 3)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first, second)
    }

    func testAnotherFileAtTheSamePathHasANewIdentity() throws {
        let file = try write([1, 2, 3], "picture", at: date), other = try write([4, 5, 6], "other", at: date)
        let first = isolatedFileIdentity(file, count: 3)
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("old"))
        try FileManager.default.moveItem(at: other, to: file)
        let second = isolatedFileIdentity(file, count: 3)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first, second)
    }

    func testBoundedFileReadOwnsItsBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("image")
        let expected = Data((0 ..< 128 * 1024).map { UInt8(truncatingIfNeeded: $0) })
        try expected.write(to: url)
        let result = try XCTUnwrap(isolatedImageData(contentsOf: url))
        let file = try FileHandle(forWritingTo: url)
        file.truncateFile(atOffset: 0)
        file.closeFile()
        XCTAssertEqual(result, expected)
        XCTAssertNil(isolatedImageData(contentsOf: url))
        XCTAssertNil(isolatedImageData(contentsOf: directory))
        for count in [1, 13, 14, 15, 4097] {
            let small = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
            try small.write(to: url)
            XCTAssertEqual(isolatedImageData(contentsOf: url), small)
        }
        let named = directory.appendingPathComponent("caf\u{00e9} image")
        try expected.write(to: named)
        XCTAssertEqual(isolatedImageData(contentsOf: named), expected)
        XCTAssertNil(isolatedImageData(contentsOf: URL(string: "https://example.invalid/image")!))
    }

    func testOversizedFileIsRejectedBeforeReading() throws {
        try withTempFile(data: Data()) { url in
            let file = try FileHandle(forWritingTo: url)
            file.truncateFile(atOffset: UInt64(ImageDecodeLimits.maximumInputBytes) + 1)
            file.closeFile()
            XCTAssertNil(isolatedImageData(contentsOf: url))
        }
    }
}
