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
        let decoded = try XCTUnwrap(MediaDecodeAudioBatch.decode(slice, count: 1, sampleRate: 44_100, channels: 1))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.data, packet.data)
        XCTAssertEqual(decoded.first?.sampleCount, packet.sampleCount)
        XCTAssertEqual(decoded.first?.pts.value, packet.ptsValue)
        XCTAssertEqual(decoded.first?.pts.timescale, packet.ptsTimescale)
        XCTAssertNil(MediaDecodeAudioBatch.decode(slice.dropLast(), count: 1, sampleRate: 44_100, channels: 1))
    }

    func testOnlyCachedReadsAdvancePosition() {
        let start = Int64(1) << 54
        let buffer = MediaDecodeAudioReadBuffer()
        buffer.resumeTime = MediaTime(value: start, timescale: 48_000)
        buffer.append([start, start + 1].map {
            MediaDecodeAudioFrame(data: Data([7, 9]), sampleCount: 1, sampleRate: 48_000, channels: 1,
                                  pts: MediaTime(value: $0, timescale: 48_000), duration: MediaTime(value: 1, timescale: 48_000))
        })
        XCTAssertNil(buffer.takeCached())
        XCTAssertEqual(buffer.take()?.pts.value, start)
        XCTAssertEqual(buffer.resumeTime.value, start)
        buffer.enableCachedReads()
        XCTAssertEqual(buffer.takeCached()?.pts.value, start + 1)
        XCTAssertEqual(buffer.resumeTime.value, start + 2)
        buffer.markEnded()
        XCTAssertTrue(buffer.isAtEnd)
        buffer.reset()
        XCTAssertFalse(buffer.isAtEnd)
    }
}
