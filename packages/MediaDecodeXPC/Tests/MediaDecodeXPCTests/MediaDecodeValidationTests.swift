import XCTest
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeValidationTests: XCTestCase {
    func testPoisonJournalExactContentMatching() throws {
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
