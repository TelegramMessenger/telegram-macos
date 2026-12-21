import XCTest
import Foundation
@testable import ImageDecodeXPC

final class RemoteImageSourceTests: ImageDecodeLiveTestCase {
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

    func testRemoteImageSourceReusesMetadataFromDecodeAndPreservesOnNoOpUpdate() throws {
        let data = try makeEncodedImage(width: 32, height: 24)
        let client = self.client!
        onBackground(timeout: 5) {
            guard let source = remoteImageSourceCreateWithData(data as CFData, nil, client: client) else { return XCTFail("failed to create source") }
            let sentBefore = ImageDecodeClient.sentCount
            XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
            let sentAfterDecode = ImageDecodeClient.sentCount
            XCTAssertGreaterThan(sentAfterDecode, sentBefore)
            XCTAssertEqual(remoteImageSourceGetCount(source), 1)
            XCTAssertEqual(remoteImageSourceGetType(source) as String?, "public.png")
            let props = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
            XCTAssertEqual(props?["PixelWidth"] as? Int, 32)
            XCTAssertEqual(props?["PixelHeight"] as? Int, 24)
            XCTAssertEqual(ImageDecodeClient.sentCount, sentAfterDecode)

            let incremental = RemoteImageSource(data: Data(), incremental: true, client: client)
            remoteImageSourceUpdateData(incremental, data as CFData, true)
            XCTAssertEqual(remoteImageSourceGetCount(incremental), 1)
            let sentAfterFirst = ImageDecodeClient.sentCount
            remoteImageSourceUpdateData(incremental, data as CFData, true)
            XCTAssertEqual(remoteImageSourceGetCount(incremental), 1)
            XCTAssertEqual(ImageDecodeClient.sentCount, sentAfterFirst)
        }
    }
}
