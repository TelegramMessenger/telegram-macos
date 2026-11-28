import XCTest
import CoreMedia
import AVFoundation
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeMetadataTests: XCTestCase {
    private func metadata() throws -> MediaDecodeMetadata {
        let values: [Double] = [2, 2, 0, 640, 360, 30, 0]
        return try XCTUnwrap(MediaDecodeMetadata(wire: MediaDecodeWire.encode(values.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: "Song", performer: "Artist", artwork: nil))
    }

    func testMetadataCacheRejectsAReplacedFileAndStaysBounded() throws {
        let cache = MediaDecodeMetadataCache(maximumCount: 2)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = (0 ..< 3).map { folder.appendingPathComponent("\($0).mp4").path }
        for path in paths {
            try Data([1]).write(to: URL(fileURLWithPath: path))
            let key = try XCTUnwrap(cache.key(path))
            cache.store(try metadata(), key: key)
            XCTAssertEqual(cache.value(path)?.title, "Song")
        }
        XCTAssertNil(cache.value(paths[0]))
        try Data([2, 3]).write(to: URL(fileURLWithPath: paths[2]), options: .atomic)
        XCTAssertNil(cache.value(paths[2]))
    }

    func testMetadataRejectsExtremeNumbersAndUnboundedTags() throws {
        let valid: [Double] = [2, 2, 0, 640, 360, 30, 0]
        for index in 0 ..< 7 {
            var values = valid
            values[index] = .infinity
            XCTAssertNil(MediaDecodeMetadata(wire: MediaDecodeWire.encode(values.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: nil, performer: nil, artwork: nil))
        }
        XCTAssertNil(MediaDecodeMetadata(wire: MediaDecodeWire.encode(valid.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: String(repeating: "x", count: 4097), performer: nil, artwork: nil))
        XCTAssertEqual(try metadata().displaySize, CGSize(width: 640, height: 360))
    }
}

final class MediaDecodeMetadataTagTests: XCTestCase {
    private func item(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
        let value = AVMutableMetadataItem()
        value.identifier = id; value.value = text as NSString
        return value
    }

    func testTrackArtistAndTitleMatchUnchangedTagPrecedence() {
        let tags = MediaDecodeMetadataProbe.tags([[item(.iTunesMetadataAlbumArtist, "Album"), item(.iTunesMetadataArtist, "Artist"), item(.iTunesMetadataSongName, "Title")]])
        XCTAssertEqual(tags.0, "Title"); XCTAssertEqual(tags.1, "Artist")
    }

    func testEmptyArtistKeepsFallbackAndMissingTagsStayEmpty() {
        let tags = MediaDecodeMetadataProbe.tags([[item(.iTunesMetadataArtist, ""), item(.iTunesMetadataAlbumArtist, "Album")]])
        XCTAssertEqual(tags.0, ""); XCTAssertEqual(tags.1, "Album")
        XCTAssertEqual(MediaDecodeMetadataProbe.tags([]).0, "")
        XCTAssertEqual(MediaDecodeMetadataProbe.tags([]).1, "")
    }

    func testID3OverridesEarlierArtistWithinFormatAndCompleteFormatWins() {
        let tags = MediaDecodeMetadataProbe.tags([[item(.iTunesMetadataArtist, "First"), item(.id3MetadataLeadPerformer, "Lead"), item(.commonIdentifierTitle, "Title")], [item(.commonIdentifierTitle, "Later")]])
        XCTAssertEqual(tags.0, "Title"); XCTAssertEqual(tags.1, "Lead")
    }
}
