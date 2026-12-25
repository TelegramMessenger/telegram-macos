import XCTest
import MediaDecodeValidation
@testable import MediaDecodeXPC

final class MediaDecodeMetadataTests: XCTestCase {
    private let words = [2.0, 1, -0.5, 640, 360, 30, 0].map(MediaDecodeWire.word) + [1, 1]

    func testMetadataReply() throws {
        let tagged = try XCTUnwrap(MediaDecodeMetadata(values: words, title: "Song", performer: "Artist"))
        XCTAssertEqual(tagged, MediaDecodeMetadata(duration: 2, audioDuration: 1, hasVideo: true, title: "Song", performer: "Artist", hasAudio: true, size: (640, 360)))
        let audio = try XCTUnwrap(MediaDecodeMetadata(values: Array(words.prefix(7)) + [0, 1], title: "", performer: ""))
        XCTAssertEqual(audio, MediaDecodeMetadata(duration: 2, audioDuration: 1, hasAudio: true, size: (640, 360)))
        XCTAssertNil(MediaDecodeMetadata(values: Array(words.dropLast())))
        XCTAssertNil(MediaDecodeMetadata(values: words + [0]))
        for index in 0 ..< 7 {
            var invalid = words
            invalid[index] = MediaDecodeWire.word(.infinity)
            XCTAssertNil(MediaDecodeMetadata(values: invalid))
        }
        for index in 7 ... 8 {
            var invalid = words
            invalid[index] = 2
            XCTAssertNil(MediaDecodeMetadata(values: invalid))
        }
    }

    func testMetadataTagByteLimit() throws {
        XCTAssertNil(MediaDecodeMetadataProbe.boundedText(nil))
        XCTAssertNil(MediaDecodeMetadataProbe.boundedText(""))
        let limit = MediaDecodeLimits.maximumMetadataStringBytes
        let exact = String(repeating: "a", count: limit)
        XCTAssertEqual(MediaDecodeMetadataProbe.boundedText(exact), exact)
        let multibyte = String(repeating: "я", count: limit)
        let truncated = try XCTUnwrap(MediaDecodeMetadataProbe.boundedText(multibyte))
        XCTAssertEqual(truncated.utf8.count, limit)
        XCTAssertNotNil(MediaDecodeMetadata(values: words, title: exact, performer: truncated))
        XCTAssertNil(MediaDecodeMetadata(values: words, title: truncated + "a"))
        XCTAssertNil(MediaDecodeMetadata(values: words, performer: exact + "a"))
    }

    func testMetadataCacheEvictionAndFileChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = MediaDecodeMetadataCache(maximumCount: 2)
        let paths = (0 ..< 3).map { folder.appendingPathComponent("\($0).mp4").path }
        let metadata = try XCTUnwrap(MediaDecodeMetadata(values: words))
        for path in paths {
            try Data([1]).write(to: URL(fileURLWithPath: path))
            cache.store(metadata, key: try XCTUnwrap(cache.key(path)))
            XCTAssertEqual(cache.lookup(path).value, metadata)
        }
        XCTAssertNil(cache.lookup(paths[0]).value)
        #if os(macOS)
        XCTAssertEqual(chmod(paths[1], 0o600), 0)
        #else
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: paths[1])
        #endif
        XCTAssertNil(cache.lookup(paths[1]).value)
        try Data([2]).write(to: URL(fileURLWithPath: paths[2]), options: .atomic)
        XCTAssertNil(cache.lookup(paths[2]).value)
        #if !os(Windows)
        let link = folder.appendingPathComponent("link").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: paths[2])
        XCTAssertNil(cache.key(link))
        #endif
    }
}
