import XCTest
import CoreMedia
import AVFoundation
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeValidationTests: XCTestCase {
    private func timingWire(audio: Bool = true, video: Bool = true, start: Double = 100, duration: Double = 2, codec: Int64 = 2) -> Data {
        MediaDecodeWire.encode([audio ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), video ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), codec])
    }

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

    func testMetadataCacheValidationAndTagPrecedence() throws {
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

        let basic = MediaDecodeMetadataProbe.tags([[metadataItem(.iTunesMetadataAlbumArtist, "Album"), metadataItem(.iTunesMetadataArtist, "Artist"), metadataItem(.iTunesMetadataSongName, "Title")]])
        XCTAssertEqual(basic.0, "Title"); XCTAssertEqual(basic.1, "Artist")
        let fallback = MediaDecodeMetadataProbe.tags([[metadataItem(.iTunesMetadataArtist, ""), metadataItem(.iTunesMetadataAlbumArtist, "Album")]])
        XCTAssertEqual(fallback.0, ""); XCTAssertEqual(fallback.1, "Album")
        XCTAssertEqual(MediaDecodeMetadataProbe.tags([]).0, ""); XCTAssertEqual(MediaDecodeMetadataProbe.tags([]).1, "")
        let id3 = MediaDecodeMetadataProbe.tags([[metadataItem(.iTunesMetadataArtist, "First"), metadataItem(.id3MetadataLeadPerformer, "Lead"), metadataItem(.commonIdentifierTitle, "Title")], [metadataItem(.commonIdentifierTitle, "Later")]])
        XCTAssertEqual(id3.0, "Title"); XCTAssertEqual(id3.1, "Lead")
    }

    func testTimingWireValidationAndUnreadableDescriptor() {
        let value = MediaDecodeTiming(wire: timingWire())
        XCTAssertEqual(value?.audio?.start, 100)
        XCTAssertEqual(value?.video?.duration, 2)
        XCTAssertEqual(value?.videoCodecName, "h264")
        XCTAssertNil(MediaDecodeTiming(wire: timingWire(audio: false))?.audio)
        XCTAssertNil(MediaDecodeTiming(wire: timingWire(video: false, codec: 0))?.video)
        for bad in [timingWire(start: .nan), timingWire(duration: .infinity), timingWire(duration: -1), Data(), timingWire(audio: false, video: false, codec: 0), timingWire(codec: 99)] {
            XCTAssertNil(MediaDecodeTiming(wire: bad))
        }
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
