import AVFoundation
import Foundation
import PlatformServices
import XCTest
@testable import PlatformMac

private final class MetadataAsset: AVURLAsset {
    private let metadataFormats: [AVMetadataFormat]
    private let metadataItems: [AVMetadataFormat: [AVMetadataItem]]

    init(_ formats: [(AVMetadataFormat, [AVMetadataItem])]) {
        self.metadataFormats = formats.map { $0.0 }
        self.metadataItems = Dictionary(uniqueKeysWithValues: formats)
        super.init(url: URL(fileURLWithPath: "/audio-tags-fixture.m4a"), options: nil)
    }

    override var availableMetadataFormats: [AVMetadataFormat] {
        return metadataFormats
    }

    override func metadata(forFormat format: AVMetadataFormat) -> [AVMetadataItem] {
        return metadataItems[format] ?? []
    }
}

final class MacMediaFilesTests: XCTestCase {
    private func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        return item
    }

    private func audioTags(_ asset: AVAsset) -> [String: String] {
        let tags = MacMediaFiles.tags(of: asset)
        return ["performer": tags.performer, "title": tags.title]
    }

    private func tags(_ items: [AVMetadataItem]) -> [String: String] {
        return audioTags(MetadataAsset([(.iTunesMetadata, items)]))
    }

    private func fixture(_ name: String) throws -> AVURLAsset {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "m4a", subdirectory: "AudioFixtures"))
        return AVURLAsset(url: url)
    }

    func testM4AArtistWithoutAlbumArtist() throws {
        let asset = try fixture("artist-only")
        let identifiers = asset.metadata(forFormat: .iTunesMetadata).compactMap { $0.identifier }
        XCTAssertTrue(identifiers.contains(.iTunesMetadataArtist))
        XCTAssertFalse(identifiers.contains(.iTunesMetadataAlbumArtist))
        XCTAssertEqual(audioTags(asset), ["performer": "Test Artist", "title": "Metadata Test"])
    }

    func testM4AArtistWithAlbumArtist() throws {
        let asset = try fixture("artist-and-album-artist")
        let identifiers = asset.metadata(forFormat: .iTunesMetadata).compactMap { $0.identifier }
        XCTAssertTrue(identifiers.contains(.iTunesMetadataArtist))
        XCTAssertTrue(identifiers.contains(.iTunesMetadataAlbumArtist))
        XCTAssertEqual(audioTags(asset), ["performer": "Test Artist", "title": "Metadata Test"])
    }

    func testITunesTrackArtistAndTitle() {
        XCTAssertEqual(tags([
            item(.iTunesMetadataArtist, "Track Artist"),
            item(.iTunesMetadataSongName, "Track Title")
        ]), ["performer": "Track Artist", "title": "Track Title"])
    }

    func testTrackArtistWinsRegardlessOfFallbackOrder() {
        let artist = item(.iTunesMetadataArtist, "Track Artist")
        let albumArtist = item(.iTunesMetadataAlbumArtist, "Album Artist")
        let composer = item(.iTunesMetadataComposer, "Composer")
        let permutations = [
            [artist, albumArtist, composer],
            [artist, composer, albumArtist],
            [albumArtist, artist, composer],
            [albumArtist, composer, artist],
            [composer, artist, albumArtist],
            [composer, albumArtist, artist]
        ]
        for items in permutations {
            XCTAssertEqual(tags(items)["performer"], "Track Artist")
        }
    }

    func testAlbumArtistFallbackRemainsAvailable() {
        XCTAssertEqual(tags([
            item(.iTunesMetadataAlbumArtist, "Album Artist"),
            item(.iTunesMetadataSongName, "Track Title")
        ]), ["performer": "Album Artist", "title": "Track Title"])
    }

    func testComposerFallbackRemainsAvailable() {
        XCTAssertEqual(tags([
            item(.iTunesMetadataComposer, "Composer"),
            item(.iTunesMetadataSongName, "Track Title")
        ]), ["performer": "Composer", "title": "Track Title"])
    }

    func testEmptyTrackArtistDoesNotEraseFallback() {
        for items in [
            [item(.iTunesMetadataAlbumArtist, "Album Artist"), item(.iTunesMetadataArtist, "")],
            [item(.iTunesMetadataArtist, ""), item(.iTunesMetadataAlbumArtist, "Album Artist")]
        ] {
            XCTAssertEqual(tags(items)["performer"], "Album Artist")
        }
    }

    func testFallbackInEarlierFormatDoesNotHideTrackArtist() {
        let asset = MetadataAsset([
            (.iTunesMetadata, [item(.iTunesMetadataAlbumArtist, "Album Artist"), item(.iTunesMetadataSongName, "Track Title")]),
            (.quickTimeUserData, [item(.quickTimeUserDataArtist, "Track Artist")])
        ])
        XCTAssertEqual(audioTags(asset), ["performer": "Track Artist", "title": "Track Title"])
    }

    func testQuickTimeArtistAndTrackName() {
        let asset = MetadataAsset([
            (.quickTimeUserData, [item(.quickTimeUserDataArtist, "Movie Artist"), item(.quickTimeUserDataTrackName, "Movie Track")])
        ])
        XCTAssertEqual(audioTags(asset), ["performer": "Movie Artist", "title": "Movie Track"])
    }

    func testID3LeadPerformerAndTitleRemainSupported() {
        let asset = MetadataAsset([
            (.id3Metadata, [item(.id3MetadataLeadPerformer, "MP3 Artist"), item(.id3MetadataTitleDescription, "MP3 Title")])
        ])
        XCTAssertEqual(audioTags(asset), ["performer": "MP3 Artist", "title": "MP3 Title"])
    }

    func testID3LeadPerformerReplacesAnEarlierArtist() {
        let asset = MetadataAsset([
            (.id3Metadata, [item(.commonIdentifierArtist, "Other Artist"), item(.id3MetadataLeadPerformer, "Lead Performer"), item(.id3MetadataTitleDescription, "MP3 Title")])
        ])
        XCTAssertEqual(audioTags(asset), ["performer": "Lead Performer", "title": "MP3 Title"])
    }

    func testCommonArtistAndTitleRemainSupported() {
        XCTAssertEqual(tags([
            item(.commonIdentifierArtist, "Common Artist"),
            item(.commonIdentifierTitle, "Common Title")
        ]), ["performer": "Common Artist", "title": "Common Title"])
    }

    func testMissingTagsReturnEmptyStrings() {
        XCTAssertEqual(tags([]), ["performer": "", "title": ""])
    }

    func testTitleOnlyDoesNotInventPerformer() {
        XCTAssertEqual(tags([item(.iTunesMetadataSongName, "Track Title")]), ["performer": "", "title": "Track Title"])
    }

    func testUnrelatedMetadataIsIgnored() {
        XCTAssertEqual(tags([
            item(.iTunesMetadataAlbum, "Album"),
            item(.commonIdentifierDescription, "Description")
        ]), ["performer": "", "title": ""])
    }

    func testAFileOnDiskAnswersWithItsTagsAndLength() throws {
        let path = try fixture("artist-only").url.path, files = MacMediaFiles()
        let audio = files.audio(path: path)
        XCTAssertEqual([audio.title, audio.performer], ["Metadata Test", "Test Artist"])
        XCTAssertGreaterThan(audio.duration, 0)
        XCTAssertNil(files.video(path: path))
        XCTAssertNil(files.artwork(path: path))
        XCTAssertNil(files.firstFrame(path: path, maximumSize: CGSize(width: 320, height: 320)))
        XCTAssertEqual(files.audio(path: "/missing.m4a"), PlatformAudioFile())
    }

    private func video(_ name: String, renaming atom: String? = nil, to replacement: String = "") throws -> PlatformVideoFile? {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        var data = try Data(contentsOf: root.appendingPathComponent("tools/tests/video-playback/fixtures/\(name)"))
        if let atom {
            data.replaceSubrange(try XCTUnwrap(data.range(of: Data(atom.utf8), options: .backwards)), with: Data(replacement.utf8))
        }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try data.write(to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        return MacMediaFiles().video(path: copy.path)
    }

    func testVideoSizeFollowsTheTrackRotationAndSoundIsReported() throws {
        for (name, size) in [("h264.mp4", CGSize(width: 128, height: 96)), ("h264-rotated.mp4", CGSize(width: 96, height: 128))] {
            let file = try XCTUnwrap(try video(name), name)
            XCTAssertEqual(file.size, size, name)
            XCTAssertEqual(file.duration, 3, accuracy: 0.1, name)
            XCTAssertTrue(file.hasAudio, name)
        }
        XCTAssertEqual(try video("h264.mp4", renaming: "trak", to: "free")?.hasAudio, false)
    }

    func testADamagedVideoIsNotAVideo() throws {
        XCTAssertNil(try video("h264.mp4", renaming: "moov", to: "xxxx"))
    }
}
