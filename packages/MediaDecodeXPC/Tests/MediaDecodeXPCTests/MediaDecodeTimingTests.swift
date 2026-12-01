import XCTest
@testable import MediaDecodeXPC
import MediaDecodeServer

final class MediaDecodeTimingTests: XCTestCase {
    private func wire(audio: Bool = true, video: Bool = true, start: Double = 100, duration: Double = 2, codec: Int64 = 2) -> Data {
        MediaDecodeWire.encode([audio ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), video ? 1 : 0, Int64(bitPattern: start.bitPattern), Int64(bitPattern: duration.bitPattern), codec])
    }

    func testPreservesNonzeroTrackTimingAndCodec() {
        let value = MediaDecodeTiming(wire: wire())
        XCTAssertEqual(value?.audio?.start, 100)
        XCTAssertEqual(value?.video?.duration, 2)
        XCTAssertEqual(value?.videoCodecName, "h264")
    }

    func testAudioOnlyAndVideoOnlyRemainDistinct() {
        XCTAssertNil(MediaDecodeTiming(wire: wire(audio: false))?.audio)
        XCTAssertNil(MediaDecodeTiming(wire: wire(video: false, codec: 0))?.video)
    }

    func testRejectsNonfiniteOrNegativeDuration() {
        XCTAssertNil(MediaDecodeTiming(wire: wire(start: .nan)))
        XCTAssertNil(MediaDecodeTiming(wire: wire(duration: .infinity)))
        XCTAssertNil(MediaDecodeTiming(wire: wire(duration: -1)))
    }

    func testRejectsMalformedOrEmptyReply() {
        XCTAssertNil(MediaDecodeTiming(wire: Data()))
        XCTAssertNil(MediaDecodeTiming(wire: wire(audio: false, video: false, codec: 0)))
        XCTAssertNil(MediaDecodeTiming(wire: wire(codec: 99)))
    }
    func testProbePreservesH264AndHEVCTrackTiming() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        for codec in ["h264", "hevc"] {
            let file = try FileHandle(forReadingFrom: root.appendingPathComponent("tools/tests/video-playback/fixtures/\(codec).mp4"))
            defer { file.closeFile() }
            let timing = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: false).flatMap(MediaDecodeTiming.init(wire:)))
            XCTAssertEqual(timing.videoCodecName, codec)
            XCTAssertEqual(timing.video?.start ?? -1, 0, accuracy: 0.000001)
            XCTAssertEqual(timing.video?.duration ?? -1, 3, accuracy: 0.000001)
            XCTAssertEqual(timing.audio?.duration ?? -1, 3, accuracy: 0.000001)
        }
    }

    func testProbeRejectsUnreadableDescriptor() {
        XCTAssertNil(MediaDecodeTimingProbe.read(file: FileHandle(fileDescriptor: -1, closeOnDealloc: false), fragment: true))
    }

}
