import XCTest
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeValidationTests: XCTestCase {
    private func sampleMetadata() throws -> MediaDecodeMetadata {
        let values: [Double] = [2, 2, 0, 640, 360, 30, 0]
        return try XCTUnwrap(MediaDecodeMetadata(values: values.map(MediaDecodeWire.word) + [1, 1]))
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

    func testMetadataCacheAndValidation() throws {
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
            XCTAssertNil(MediaDecodeMetadata(values: values.map(MediaDecodeWire.word) + [1, 1]))
        }
        XCTAssertEqual(try sampleMetadata().duration, 2)
        let tagged = try XCTUnwrap(MediaDecodeMetadata(values: valid.map(MediaDecodeWire.word) + [0, 1], title: "Song", performer: "Artist"))
        XCTAssertEqual(tagged.title, "Song")
        XCTAssertEqual(tagged.performer, "Artist")
        let emptyTags = try XCTUnwrap(MediaDecodeMetadata(values: valid.map(MediaDecodeWire.word) + [0, 1], title: "", performer: ""))
        XCTAssertNil(emptyTags.title)
        XCTAssertNil(emptyTags.performer)
        let tooLong = String(repeating: "a", count: MediaDecodeLimits.maximumMetadataStringBytes + 1)
        XCTAssertNil(MediaDecodeMetadata(values: valid.map(MediaDecodeWire.word) + [0, 1], title: tooLong, performer: nil))
        XCTAssertNil(MediaDecodeMetadata(values: valid.map(MediaDecodeWire.word) + [0, 1], title: nil, performer: tooLong))
        XCTAssertNil(MediaDecodeMetadataProbe.boundedText(nil))
        XCTAssertNil(MediaDecodeMetadataProbe.boundedText(""))
        let exact = String(repeating: "a", count: MediaDecodeLimits.maximumMetadataStringBytes)
        XCTAssertEqual(MediaDecodeMetadataProbe.boundedText(exact), exact)
        let multibyte = String(repeating: "я", count: MediaDecodeLimits.maximumMetadataStringBytes)
        let truncated = try XCTUnwrap(MediaDecodeMetadataProbe.boundedText(multibyte))
        XCTAssertLessThanOrEqual(truncated.utf8.count, MediaDecodeLimits.maximumMetadataStringBytes)
        XCTAssertEqual(truncated.utf8.count, MediaDecodeLimits.maximumMetadataStringBytes)
    }

    func testTimingProbeRejectsUnreadableDescriptor() {
        XCTAssertNil(MediaDecodeTimingProbe.read(file: FileHandle(fileDescriptor: -1, closeOnDealloc: false), fragment: true))
    }

    func testTimingProbePreservesH264AndHEVCTrackTiming() throws {
        for codec in ["h264", "hevc"] {
            let file = try FileHandle(forReadingFrom: fixtureURL("tools/tests/video-playback/fixtures/\(codec).mp4"))
            defer { file.closeFile() }
            let timing = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: false).flatMap(MediaDecodeTiming.init(values:)))
            XCTAssertEqual(timing.videoCodecName, codec)
            XCTAssertEqual(timing.video?.start ?? -1, 0, accuracy: 0.000001)
            XCTAssertEqual(timing.video?.duration ?? -1, 3, accuracy: 0.000001)
            XCTAssertEqual(timing.audio?.duration ?? -1, 3, accuracy: 0.000001)
        }
    }
}
