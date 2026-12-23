import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeAudioBatchTests: XCTestCase {
    func testPacketBytesPreserveSignedTimestampAndScale() throws {
        let packet = MediaDecodeAudioBatch.Packet(data: Data([7, 9]), sampleCount: 1, ptsValue: -312, ptsTimescale: 48_000)
        let bytes = Data([
            0xc8, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
            0x80, 0xbb, 0, 0, 0, 0, 0, 0,
            1, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 7, 9
        ])
        XCTAssertEqual(MediaDecodeAudioBatch.encodePackets([packet], channels: 1), bytes)
        let slice = (Data([0]) + bytes).dropFirst()
        let decoded = MediaDecodeAudioBatch.decode(slice, count: 1, sampleRate: 44_100, channels: 1) { $0 }
        XCTAssertEqual(try XCTUnwrap(decoded), [packet])
        XCTAssertNil(MediaDecodeAudioBatch.decode(slice.dropLast(), count: 1, sampleRate: 44_100, channels: 1) { $0 })
    }

    func testOnlyCachedReadsAdvancePosition() {
        let start = Int64(1) << 54
        let buffer = MediaDecodeAudioReadBuffer(position: start) { (frame: Int64) in frame + 1 }
        buffer.append([start, start + 1])
        XCTAssertNil(buffer.takeCached())
        XCTAssertEqual(buffer.take(), start)
        XCTAssertEqual(buffer.resumeTime, start)
        buffer.enableCachedReads()
        XCTAssertEqual(buffer.takeCached(), start + 1)
        XCTAssertEqual(buffer.resumeTime, start + 2)
        buffer.markEnded()
        XCTAssertTrue(buffer.isAtEnd)
        buffer.reset()
        XCTAssertFalse(buffer.isAtEnd)
    }
}
