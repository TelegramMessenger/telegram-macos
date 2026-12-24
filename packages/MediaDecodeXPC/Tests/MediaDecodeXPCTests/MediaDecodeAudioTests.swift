import XCTest
import CoreMedia
@testable import MediaDecodeXPC

final class MediaDecodeAudioTests: XCTestCase {
    private func makeFrame(pts: MediaTime = .zero) -> MediaDecodeAudioFrame {
        MediaDecodeAudioFrame(data: Data(repeating: 1, count: 40), sampleCount: 10, sampleRate: 44100, channels: 2, pts: pts, duration: MediaTime(value: 10, timescale: 44100))
    }

    private func makeCachedStream(buffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, MediaTime>) throws -> MediaDecodeStream {
        MediaDecodeStream(client: MediaDecodeClient { XCTFail("Cached audio must not connect"); return FakeMediaHelper().transport }, token: UUID(), info: try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(infoWords(audio: true)))), audioBuffer: buffer)
    }

    func testCachedPacketDeliveryEOFAvoidRoundTripsAndResetClearsCache() throws {
        let buffer = MediaDecodeAudioReadBuffer(), frame = makeFrame()
        buffer.append([frame]); XCTAssertNil(buffer.takeCached()); buffer.enableCachedReads()
        var delivered = false
        try makeCachedStream(buffer: buffer).read { result in
            guard case let .success(.audio(value)) = result else { XCTFail("Missing cached audio"); return }
            delivered = true; XCTAssertEqual(value.data, frame.data)
        }
        XCTAssertTrue(delivered); XCTAssertEqual(buffer.resumeTime, frame.pts + frame.duration)

        let eofBuffer = MediaDecodeAudioReadBuffer()
        eofBuffer.markEnded(); eofBuffer.enableCachedReads()
        var ended = false
        try makeCachedStream(buffer: eofBuffer).read { if case .success(nil) = $0 { ended = true } else { XCTFail("Expected cached EOF") } }
        XCTAssertTrue(ended); eofBuffer.reset(); XCTAssertFalse(eofBuffer.isAtEnd)

        let resetBuffer = MediaDecodeAudioReadBuffer(), positioned = makeFrame(pts: MediaTime(value: 100, timescale: 1))
        resetBuffer.append([positioned, positioned]); XCTAssertEqual(resetBuffer.take()?.pts, positioned.pts)
        resetBuffer.enableCachedReads(); resetBuffer.reset()
        XCTAssertNil(resetBuffer.takeCached()); XCTAssertNil(resetBuffer.take())
    }

    func testBatchPreservesVoiceTailTimebaseAndSlicedInput() throws {
        let tail = (0 ..< 50).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0), count: 3528), pts: MediaTime(value: Int64($0 * 960), timescale: 48000), sampleCount: 882) }
        XCTAssertEqual(MediaDecodeAudioBatch.decode(try XCTUnwrap(MediaDecodeAudioBatch.encode(tail, channels: 2)), count: tail.count, sampleRate: 44100, channels: 2)?.count, tail.count)

        let packets = (0 ..< 32).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0), count: 3528), pts: MediaTime(value: Int64($0 * 960 - 312), timescale: 48000), sampleCount: 882) }
        let frames = try XCTUnwrap(MediaDecodeAudioBatch.decode(try XCTUnwrap(MediaDecodeAudioBatch.encode(packets, channels: 2)), count: 32, sampleRate: 44100, channels: 2))
        XCTAssertEqual(frames.count, 32)
        for (frame, packet) in zip(frames, packets) {
            XCTAssertEqual(frame.data, packet.data); XCTAssertEqual(frame.pts, packet.pts)
            XCTAssertEqual(frame.sampleCount, packet.sampleCount); XCTAssertEqual(frame.duration, MediaTime(value: 882, timescale: 44100))
        }
        let small = (0 ..< 4).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0 + 1), count: 40), pts: MediaTime(value: Int64($0 * 100 - 50), timescale: 48000), sampleCount: 10) }
        let sliced = (Data([0xAA, 0xBB, 0xCC]) + (try XCTUnwrap(MediaDecodeAudioBatch.encode(small, channels: 2)))).dropFirst(3)
        let decoded = try XCTUnwrap(MediaDecodeAudioBatch.decode(sliced, count: 4, sampleRate: 44100, channels: 2))
        XCTAssertEqual(decoded.count, 4)
        for (frame, packet) in zip(decoded, small) {
            XCTAssertEqual(frame.data, packet.data); XCTAssertEqual(frame.pts, packet.pts); XCTAssertEqual(frame.sampleCount, packet.sampleCount)
        }
    }

    func testMalformedUnboundedAndExtremeTimeBatches() throws {
        let packet = MediaDecodeAudioRecord(data: Data(repeating: 1, count: 40), pts: .zero, sampleCount: 10)
        let wire = try XCTUnwrap(MediaDecodeAudioBatch.encode([packet], channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire.dropLast(), count: 1, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire + Data([0]), count: 1, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire, count: 2, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire, count: 1, sampleRate: 0, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode(Array(repeating: packet, count: MediaDecodeAudioBatch.maximumCount + 1), channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode([MediaDecodeAudioRecord(data: packet.data, pts: .invalid, sampleCount: 10)], channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode([MediaDecodeAudioRecord(data: packet.data, pts: .zero, sampleCount: Int.max)], channels: 2))
        for value in [Int64.max, Int64.min] {
            XCTAssertNil(MediaDecodeAudioBatch.decode(MediaDecodeWire.encode([value, 1, 1, 4]) + Data(repeating: 0, count: 4), count: 1, sampleRate: 44100, channels: 2))
        }
    }

    func testBatchReadsUseOneRequestAndSeekAndRecoveryDropTheRemainingPackets() throws {
        let start = Locked<Int64>(0)
        let helper = FakeMediaHelper { command, _, reply in
            if case let .seek(_, value, timescale, _) = command { start.withLock { $0 = CMTimeConvertScale(CMTime(value: value, timescale: timescale), timescale: 48000, method: .default).value } }
            guard case .read = command, let batch = try? audioReply((0 ..< 4).map { packet(UInt8($0), pts: start.current + Int64($0 * 480)) }) else { return false }
            reply(FakeMediaHelper.message(batch))
            return true
        }
        let stream = try openStream(helper.client(), size: 1 << 20, audio: true)
        defer { stream.close() }
        for index in 0 ..< 2 {
            let frame = try XCTUnwrap(readAudio(stream))
            XCTAssertEqual(frame.pts, MediaTime(value: Int64(index * 480), timescale: 48000)); XCTAssertEqual(frame.data, packet(UInt8(index)).data)
        }
        XCTAssertEqual(helper.count(.read), 1)
        XCTAssertTrue(try seekStream(stream, to: MediaTime(value: 1, timescale: 1)))
        XCTAssertEqual(try readAudio(stream)?.pts, MediaTime(value: 48000, timescale: 48000)); XCTAssertEqual(helper.count(.read), 2)
        helper.crash()
        awaitTrue("recovered at the delivered position") { helper.sought.last == MediaTime(value: 101, timescale: 100) }
        let resumed = try XCTUnwrap(readAudio(stream))
        XCTAssertEqual(resumed.pts, MediaTime(value: 48480, timescale: 48000)); XCTAssertEqual(resumed.data, packet(0).data)
        XCTAssertEqual(helper.count(.read), 3)
    }

    func testResampledAudioAndSeekTrimPreserveSampleDurationAndRecoveryPosition() throws {
        let record = Locked(packet(samples: 579, pts: -312))
        let helper = FakeMediaHelper { command, _, reply in
            guard case .read = command, let answer = try? audioReply([record.current]) else { return false }
            reply(FakeMediaHelper.message(answer))
            return true
        }
        let client = helper.client()
        let first = try openStream(client, size: 1 << 20, audio: true)
        defer { first.close() }
        let resampled = try XCTUnwrap(readAudio(first))
        XCTAssertEqual(resampled.sampleRate, 44100); XCTAssertEqual(resampled.sampleCount, 579)
        XCTAssertEqual(resampled.pts, MediaTime(value: -312, timescale: 48000)); XCTAssertEqual(resampled.duration, MediaTime(value: 579, timescale: 44100))
        helper.crash()
        awaitTrue("sample precise recovery") { helper.sought == [MediaTime(value: -312, timescale: 48000) + MediaTime(value: 579, timescale: 44100)] }

        record.withLock { $0 = packet(samples: 882, pts: 48000) }
        let second = try openStream(client, size: 1 << 20, audio: true)
        defer { second.close() }
        XCTAssertTrue(try seekStream(second, to: MediaTime(value: 101, timescale: 100)))
        let trimmed = try XCTUnwrap(readAudio(second))
        XCTAssertEqual(trimmed.sampleCount, 441); XCTAssertEqual(trimmed.data, Data(repeating: 1, count: 441 * 4))
        XCTAssertEqual(trimmed.pts, MediaTime(value: 101, timescale: 100)); XCTAssertEqual(trimmed.duration, MediaTime(value: 441, timescale: 44100))
    }
}
