import XCTest
import Foundation
@testable import ImageDecodeXPC

final class RemoteImageSourceTests: XCTestCase {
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
        XCTAssertNil(isolatedImageData(contentsOf: URL(string: "https://example.invalid/image")!))
    }

    func testOversizedFileIsRejectedBeforeReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: url.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try FileHandle(forWritingTo: url)
        file.truncateFile(atOffset: UInt64(ImageDecodeLimits.maximumInputBytes) + 1)
        file.closeFile()
        XCTAssertNil(isolatedImageData(contentsOf: url))
    }
}
