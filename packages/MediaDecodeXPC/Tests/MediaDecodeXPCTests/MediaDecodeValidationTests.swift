import XCTest
import CoreMedia
import AVFoundation
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeValidationTests: XCTestCase {
    private func metadataItem(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
        let value = AVMutableMetadataItem()
        value.identifier = id; value.value = text as NSString
        return value
    }

    private func sampleMetadata() throws -> MediaDecodeMetadata {
        let values: [Double] = [2, 2, 0, 640, 360, 30, 0]
        return try XCTUnwrap(MediaDecodeMetadata(wire: MediaDecodeWire.encode(values.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: "Song", performer: "Artist"))
    }

    func testInfoFrameRateAudioBootstrapAndMalformedRejection() {
        let base: [Int64] = [1920, 1080, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 7)
        for rate in [7.5, 29.97, 24.0, 30.0] {
            XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + [Int64(bitPattern: rate.bitPattern)]))?.frameRate, rate)
        }
        for rate in [Double.nan, .infinity, -.infinity, -1, 1001] {
            XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + [Int64(bitPattern: rate.bitPattern)])))
        }

        let audioInfo = MediaDecodeInfo(wire: audioInfoWire(bootstrapBytes: 32768))
        XCTAssertEqual(audioInfo?.frameRate, 0)
        XCTAssertEqual(audioInfo?.sampleRate, 44100)
        XCTAssertEqual(audioInfo?.channels, 2)

        XCTAssertNil(MediaDecodeInfo(wire: Data()))
        for bad: [Int64] in [[16385, 1080, 0, 0, 1, 1, 0, 1], [1920, 1080, 0, 0, 1, 0, 0, 1], [0, 0, 192001, 2, 1, 1, 0, 1], [0, 0, 48000, 3, 1, 1, 0, 1]] {
            XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(bad)))
        }

        for value in [Int64.max, Int64(Int32.max) + 1] {
            for dimensions: [Int64] in [[1920, 1080, 0, 0], [0, 0, 48000, 2]] {
                XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(dimensions + [value, 1, 0, 1])))
            }
        }
        let maxValue = Int64(Int32.max) * 1000
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, maxValue, 1000, 0, 1]))?.duration, CMTime(value: maxValue, timescale: 1000))
        XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, 9009, 30000, 0, 1]))?.duration, CMTime(value: 9009, timescale: 30000))
        XCTAssertEqual(MediaDecodeWire.decode(MediaDecodeWire.encode([Int64.min, Int64.max]), count: 2), [Int64.min, Int64.max])
        XCTAssertNil(MediaDecodeWire.decode(Data(repeating: 0, count: 17), count: 2))
    }

    func testPoisonJournalAttributionBoundsAndExactContentMatching() throws {
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "b", count: 64)
        let c = String(repeating: "c", count: 64)
        try withTempFile(data: Data((a + "\n").utf8)) { file in
            XCTAssertFalse(MediaDecodeFailurePolicy(poisonFile: file).contains(a))
        }
        try withTempFile(data: Data()) { file in
            var policy = MediaDecodeFailurePolicy(poisonFile: file)
            policy.record(key: a, marker: 1); XCTAssertFalse(policy.contains(a))
            policy.record(key: a, marker: 0); XCTAssertFalse(policy.contains(a))
            policy.record(key: a, marker: 2); XCTAssertTrue(policy.contains(a)); XCTAssertFalse(policy.contains(b))
            policy = MediaDecodeFailurePolicy(poisonFile: file)
            XCTAssertTrue(policy.contains(a)); XCTAssertFalse(policy.contains(b))
        }
        var bounded = MediaDecodeFailurePolicy(maximumCount: 2)
        bounded.record(key: "path/to/private/file", marker: 2)
        XCTAssertFalse(bounded.contains("path/to/private/file"))
        for key in [a, b, c] { bounded.record(key: key, marker: 2) }
        XCTAssertFalse(bounded.contains(a)); XCTAssertTrue(bounded.contains(c))

        try withTempFile(data: Data(repeating: 1, count: 16384)) { url in
            let file = try FileHandle(forUpdating: url)
            let originalFingerprint = try XCTUnwrap(MediaDecodeInput.fingerprint(file: file.fileDescriptor, size: 16384))
            let originalDigest = try XCTUnwrap(MediaDecodeInput.contentKey(file: file.fileDescriptor, size: 16384))
            XCTAssertEqual(originalFingerprint, "5e3f61252e345a791ac947efd4a426dae789eabb17afc6681ae30c012de5a1fc")
            XCTAssertEqual(originalDigest, "111ce3c2a38d83a2e4706bde4abddd509d7f8248116c6832b06745bdc349e09f")
            var policy = MediaDecodeFailurePolicy()
            policy.record(fingerprint: originalFingerprint, digest: originalDigest)
            XCTAssertTrue(policy.contains(fingerprint: originalFingerprint))
            var byte: UInt8 = 2
            XCTAssertEqual(pwrite(file.fileDescriptor, &byte, 1, 8192), 1)
            let changedFingerprint = try XCTUnwrap(MediaDecodeInput.fingerprint(file: file.fileDescriptor, size: 16384))
            let changedDigest = try XCTUnwrap(MediaDecodeInput.contentKey(file: file.fileDescriptor, size: 16384))
            XCTAssertEqual(changedFingerprint, originalFingerprint)
            XCTAssertNotEqual(changedDigest, originalDigest)
            XCTAssertFalse(policy.contains(fingerprint: changedFingerprint, digest: changedDigest))
            XCTAssertTrue(policy.contains(fingerprint: originalFingerprint, digest: originalDigest))
        }
        try withTempFile(data: Data()) { url in
            var policy = MediaDecodeFailurePolicy(poisonFile: url)
            policy.record(fingerprint: a, digest: b)
            policy = MediaDecodeFailurePolicy(poisonFile: url)
            XCTAssertTrue(policy.contains(fingerprint: a))
            XCTAssertTrue(policy.contains(fingerprint: a, digest: b))
            XCTAssertFalse(policy.contains(fingerprint: a, digest: c))
        }
    }

    func testMetadataCacheValidation() throws {
        try withTempDirectory { folder in
            let cache = MediaDecodeMetadataCache(maximumCount: 2)
            let paths = (0 ..< 3).map { folder.appendingPathComponent("\($0).mp4").path }
            for path in paths {
                try Data([1]).write(to: URL(fileURLWithPath: path))
                cache.store(try sampleMetadata(), key: try XCTUnwrap(cache.key(path)))
                XCTAssertEqual(cache.lookup(path).value?.duration, 2)
            }
            XCTAssertNil(cache.lookup(paths[0]).value)
            chmod(paths[1], 0o600)
            XCTAssertNil(cache.lookup(paths[1]).value)
            try Data([2, 3]).write(to: URL(fileURLWithPath: paths[2]), options: .atomic)
            XCTAssertNil(cache.lookup(paths[2]).value)
        }
        let valid: [Double] = [2, 2, 0, 640, 360, 30, 0]
        for index in 0 ..< 7 {
            var values = valid
            values[index] = .infinity
            XCTAssertNil(MediaDecodeMetadata(wire: MediaDecodeWire.encode(values.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: nil, performer: nil))
        }
        XCTAssertNil(MediaDecodeMetadata(wire: MediaDecodeWire.encode(valid.map { Int64(bitPattern: $0.bitPattern) } + [1, 1]), title: String(repeating: "x", count: 4097), performer: nil))
        XCTAssertEqual(try sampleMetadata().duration, 2)
    }

    func testMetadataTagPrecedence() {
        let artist = metadataItem(.iTunesMetadataArtist, "Artist")
        let album = metadataItem(.iTunesMetadataAlbumArtist, "Album")
        let composer = metadataItem(.iTunesMetadataComposer, "Composer")
        let title = metadataItem(.iTunesMetadataSongName, "Title")
        let empty = metadataItem(.iTunesMetadataArtist, "")
        func check(_ formats: [[AVMetadataItem]], _ title: String, _ performer: String, line: UInt = #line) {
            let tags = MediaDecodeMetadataProbe.tags(formats)
            XCTAssertEqual(tags.0, title, line: line)
            XCTAssertEqual(tags.1, performer, line: line)
        }

        for items in [[artist, album, composer], [artist, composer, album], [album, artist, composer],
                      [album, composer, artist], [composer, artist, album], [composer, album, artist]] {
            check([items + [title]], "Title", "Artist")
        }
        check([[artist, title]], "Title", "Artist")
        check([[album, empty], [title]], "Title", "Album")
        check([[empty, album]], "", "Album")
        check([[composer, title]], "Title", "Composer")
        check([[album, title], [metadataItem(.quickTimeUserDataArtist, "Track")]], "Title", "Track")
        check([[metadataItem(.quickTimeUserDataArtist, "Movie"), metadataItem(.quickTimeUserDataTrackName, "Name")]], "Name", "Movie")
        check([[artist, metadataItem(.id3MetadataLeadPerformer, "Lead"), metadataItem(.id3MetadataTitleDescription, "MP3")],
               [metadataItem(.commonIdentifierTitle, "Later")]], "MP3", "Lead")
        check([[metadataItem(.commonIdentifierArtist, "Artist"), metadataItem(.commonIdentifierTitle, "Song")]], "Song", "Artist")
        check([[title]], "Title", "")
        check([[metadataItem(.iTunesMetadataAlbum, "Album"), metadataItem(.commonIdentifierDescription, "Info")]], "", "")
        check([], "", "")
    }

    func testTimingProbeRejectsUnreadableDescriptor() {
        XCTAssertNil(MediaDecodeTimingProbe.read(file: FileHandle(fileDescriptor: -1, closeOnDealloc: false), fragment: true))
    }

    func testTimingProbePreservesH264AndHEVCTrackTiming() throws {
        for codec in ["h264", "hevc"] {
            let file = try FileHandle(forReadingFrom: fixtureURL("tools/tests/video-playback/fixtures/\(codec).mp4"))
            defer { file.closeFile() }
            let timing = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: false).flatMap(MediaDecodeTiming.init(wire:)))
            XCTAssertEqual(timing.videoCodecName, codec)
            XCTAssertEqual(timing.video?.start ?? -1, 0, accuracy: 0.000001)
            XCTAssertEqual(timing.video?.duration ?? -1, 3, accuracy: 0.000001)
            XCTAssertEqual(timing.audio?.duration ?? -1, 3, accuracy: 0.000001)
        }
    }
}
