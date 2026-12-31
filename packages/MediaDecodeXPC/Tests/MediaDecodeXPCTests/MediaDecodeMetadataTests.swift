import XCTest
import MediaDecodeValidation
import PlatformServices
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
        let empty = folder.appendingPathComponent("empty.mp4").path
        try Data().write(to: URL(fileURLWithPath: empty))
        XCTAssertNil(cache.key(empty))
        XCTAssertNil(cache.key(folder.path))
        XCTAssertNil(cache.key(paths[2] + "\0"))
    }

    func testChunkInputAndFileReadChunkEnforceBounds() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("sample.bin")
        let payload = Data([10, 20, 30, 40, 50])
        try payload.write(to: url)
        let file = try MediaDecodeFile(path: url.path)
        XCTAssertEqual(file.readChunk(at: 1, count: 3), Data([20, 30, 40]))
        XCTAssertEqual(file.readChunk(at: 5, count: 2, allowEmpty: true), Data())
        XCTAssertNil(file.readChunk(at: 5, count: 2, allowEmpty: false))

        func read(_ input: MediaDecodeChunkInput, offset: Int64, count: Int32) -> Data? {
            MediaDecodeWait.wait { reply in input.read(offset, count: count) { reply($0) } } ?? nil
        }
        let fileInput = MediaDecodeChunkInput(file)
        XCTAssertEqual(read(fileInput, offset: 2, count: 10), Data([30, 40, 50]))
        XCTAssertEqual(read(fileInput, offset: 5, count: 4), Data())
        XCTAssertNil(read(fileInput, offset: -1, count: 2))
        XCTAssertNil(read(fileInput, offset: 6, count: 2))
        XCTAssertNil(read(fileInput, offset: 0, count: 0))
        XCTAssertNil(read(fileInput, offset: 0, count: Int32(MediaDecodeNeed.maximumBytes) + 1))

        let oversized = MediaDecodeChunkInput(size: 4, label: "test.oversized") { _, length in Data(count: length + 1) }
        XCTAssertNil(read(oversized, offset: 0, count: 2))
        XCTAssertEqual([fileInput.hasFailed, oversized.hasFailed], [false, true])
    }

    func testVideoEncoderUsesPlatformProviderWhenInstalled() throws {
        final class StubEncoder: PlatformVideoEncoder {
            func start(on _: DispatchQueue, cancelled _: @escaping () -> Bool, next _: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) { completed(true) }
            func cancel() {}
        }
        let installed = Platform.current
        let stub = StubEncoder()
        Platform.install(Platform.headless(videoEncoder: { _ in stub }))
        defer { Platform.install(installed) }
        let config = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: FileManager.default.temporaryDirectory.appendingPathComponent("stub.mp4"), width: 64, height: 64, codec: .h264, bitRate: 100_000, keyFrameInterval: 30))
        XCTAssertTrue((MediaEncoders.video(config) as AnyObject?) === stub)
    }
}
