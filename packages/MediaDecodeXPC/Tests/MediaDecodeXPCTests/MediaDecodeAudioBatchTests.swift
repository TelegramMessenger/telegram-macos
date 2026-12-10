import XCTest
import CoreMedia
@testable import MediaDecodeXPC

final class MediaDecodeAudioBatchTests: XCTestCase {
    func testPausedBatchHeap() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let packets = environment["MEDIA_PAUSED_BATCH_PACKETS"].flatMap(Int.init) else {
            throw XCTSkip("Set MEDIA_PAUSED_BATCH_PACKETS to measure the playback buffer")
        }
        let streamCount = environment["MEDIA_PAUSED_BATCH_STREAMS"].flatMap(Int.init) ?? 1
        let repetitions = environment["MEDIA_PAUSED_BATCH_REPEATS"].flatMap(Int.init) ?? 1000
        guard (1 ... MediaDecodeAudioBatch.maximumCount).contains(packets), (1 ... 4).contains(streamCount),
              repetitions >= 0 else { XCTFail("Invalid playback benchmark configuration"); return }
        let samples = 882
        let records = (0 ..< packets).map { index in
            MediaDecodeAudioRecord(data: Data(repeating: UInt8(index), count: samples * 4), pts: CMTime(value: Int64(index * samples - 312), timescale: 44100), sampleCount: samples)
        }
        let wire = try XCTUnwrap(MediaDecodeAudioBatch.encode(records, channels: 2))
        let buffers = (0 ..< streamCount).map { _ in MediaDecodeAudioReadBuffer() }
        func bytesInUse() -> Int {
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            return stats.size_in_use
        }
        func fill(_ buffer: MediaDecodeAudioReadBuffer) throws {
            buffer.append(try XCTUnwrap(MediaDecodeAudioBatch.decode(wire, count: packets, sampleRate: 44100, channels: 2)))
            buffer.enableCachedReads()
        }
        func consume(_ buffer: MediaDecodeAudioReadBuffer, _ indices: Range<Int>) {
            for index in indices {
                guard let frame = buffer.takeCached(), frame.sampleCount == samples,
                      frame.pts == records[index].pts, frame.data == records[index].data else {
                    XCTFail("Unexpected audio packet at index \(index)")
                    return
                }
            }
        }
        try fill(buffers[0])
        consume(buffers[0], 0 ..< packets)
        let before = bytesInUse()
        for buffer in buffers { try fill(buffer) }
        let open = bytesInUse()
        for buffer in buffers { consume(buffer, 0 ..< packets - 1) }
        let paused = bytesInUse()
        for buffer in buffers {
            XCTAssertEqual(buffer.count, 1)
            consume(buffer, packets - 1 ..< packets)
            XCTAssertEqual(buffer.count, 0)
        }
        let drained = bytesInUse()
        for _ in 0 ..< repetitions {
            try fill(buffers[0])
            consume(buffers[0], 0 ..< packets)
        }
        for buffer in buffers { buffer.close() }
        print("AUDIO_BATCH before=\(before) open=\(open) paused=\(paused) drained=\(drained) closed=\(bytesInUse())")
    }

    func testOpeningAudioDeliversTheFirstPacketWithoutAReadRoundTrip() throws {
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)])))
        let first = MediaDecodeAudioRecord(data: Data(repeating: 7, count: 40), pts: CMTime(value: -312, timescale: 48000), sampleCount: 10)
        let data = try XCTUnwrap(MediaDecodeAudioBatch.encode([first], channels: 2))
        var metadata = [Int64](repeating: 0, count: 16)
        metadata[15] = Int64(data.count)
        var reads = 0
        let frames = try XCTUnwrap(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { count in
            reads += 1
            XCTAssertEqual(count, data.count)
            return data
        })
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.data, first.data)
        XCTAssertEqual(frames.first?.pts, first.pts)
        for bytes in [-1, Int64(MediaDecodeLimits.audioCapacity) + 1] {
            metadata[15] = bytes
            XCTAssertNil(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in XCTFail("invalid length was read"); return nil })
        }
        metadata[15] = 0
        XCTAssertEqual(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in XCTFail("empty stream was read"); return nil }?.count, 0)
        metadata[15] = Int64(data.count)
        XCTAssertNil(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in data.dropLast() })
    }


    func testVoiceTailFitsOneBoundedBatch() throws {
        let packets = (0 ..< 50).map { index in
            MediaDecodeAudioRecord(data: Data(repeating: UInt8(index), count: 3528), pts: CMTime(value: Int64(index * 960), timescale: 48000), sampleCount: 882)
        }
        let wire = try XCTUnwrap(MediaDecodeAudioBatch.encode(packets, channels: 2))
        XCTAssertEqual(MediaDecodeAudioBatch.decode(wire, count: packets.count, sampleRate: 44100, channels: 2)?.count, packets.count)
    }

    func testCachedPacketDeliveryDoesNotScheduleAnotherClientRoundTrip() throws {
        let buffer = MediaDecodeAudioReadBuffer()
        let frame = MediaDecodeAudioFrame(data: Data(repeating: 1, count: 40), sampleCount: 10, sampleRate: 44100, channels: 2, pts: .zero, duration: CMTime(value: 10, timescale: 44100))
        buffer.append([frame])
        buffer.enableCachedReads()
        let client = MediaDecodeClient(makeConnection: { XCTFail("Cached audio must not connect"); return nil })
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)])))
        let stream = MediaDecodeStream(client: client, token: UUID(), info: info, audioBuffer: buffer)
        var delivered = false
        stream.read { result in
            guard case let .success(.audio(value)) = result else { XCTFail("Missing cached audio"); return }
            delivered = true
            XCTAssertEqual(value.data, frame.data)
        }
        XCTAssertTrue(delivered)
        XCTAssertEqual(buffer.resumeTime, CMTimeAdd(frame.pts, frame.duration))
    }

    func testFinalBatchEOFDoesNotNeedAnotherRoundTripAndSeekClearsIt() throws {
        let buffer = MediaDecodeAudioReadBuffer()
        buffer.markEnded()
        buffer.enableCachedReads()
        let client = MediaDecodeClient(makeConnection: { XCTFail("EOF must not connect"); return nil })
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)])))
        let stream = MediaDecodeStream(client: client, token: UUID(), info: info, audioBuffer: buffer)
        var delivered = false
        stream.read { result in
            if case .success(nil) = result { delivered = true } else { XCTFail("Expected cached EOF") }
        }
        XCTAssertTrue(delivered)
        buffer.reset()
        XCTAssertFalse(buffer.isAtEnd)
    }

    func testResetImmediatelyDisablesFastCachedReads() {
        let buffer = MediaDecodeAudioReadBuffer()
        let frame = MediaDecodeAudioFrame(data: Data(repeating: 1, count: 40), sampleCount: 10, sampleRate: 44100, channels: 2, pts: .zero, duration: CMTime(value: 10, timescale: 44100))
        buffer.append([frame])
        XCTAssertNil(buffer.takeCached())
        buffer.enableCachedReads()
        buffer.reset()
        XCTAssertNil(buffer.takeCached())
    }

    func testBatchPreservesEveryPacketAndItsExactTimebase() throws {
        let packets = (0 ..< 32).map { index in
            MediaDecodeAudioRecord(data: Data(repeating: UInt8(index), count: 3528), pts: CMTime(value: Int64(index * 960 - 312), timescale: 48000), sampleCount: 882)
        }
        let wire = try XCTUnwrap(MediaDecodeAudioBatch.encode(packets, channels: 2))
        let frames = try XCTUnwrap(MediaDecodeAudioBatch.decode(wire, count: 32, sampleRate: 44100, channels: 2))
        XCTAssertEqual(frames.count, 32)
        for (frame, packet) in zip(frames, packets) {
            XCTAssertEqual(frame.data, packet.data)
            XCTAssertEqual(frame.pts, packet.pts)
            XCTAssertEqual(frame.sampleCount, packet.sampleCount)
            XCTAssertEqual(frame.duration, CMTime(value: 882, timescale: 44100))
        }
    }

    func testMalformedOrUnboundedBatchesAreRejected() throws {
        let packet = MediaDecodeAudioRecord(data: Data(repeating: 1, count: 40), pts: .zero, sampleCount: 10)
        let wire = try XCTUnwrap(MediaDecodeAudioBatch.encode([packet], channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire.dropLast(), count: 1, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire + Data([0]), count: 1, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire, count: 2, sampleRate: 44100, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.decode(wire, count: 1, sampleRate: 0, channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode(Array(repeating: packet, count: MediaDecodeAudioBatch.maximumCount + 1), channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode([MediaDecodeAudioRecord(data: packet.data, pts: .invalid, sampleCount: 10)], channels: 2))
        XCTAssertNil(MediaDecodeAudioBatch.encode([MediaDecodeAudioRecord(data: packet.data, pts: .zero, sampleCount: Int.max)], channels: 2))
    }

    func testExtremePresentationTimesAreRejected() {
        for value in [Int64.max, Int64.min] {
            let data = MediaDecodeWire.encode([value, 1, 1, 4]) + Data(repeating: 0, count: 4)
            XCTAssertNil(MediaDecodeAudioBatch.decode(data, count: 1, sampleRate: 44100, channels: 2))
        }
    }

    func testSeekAndRecoveryDiscardBufferedAudio() {
        let buffer = MediaDecodeAudioReadBuffer()
        let frame = MediaDecodeAudioFrame(data: Data(repeating: 1, count: 40), sampleCount: 10, sampleRate: 44100, channels: 2, pts: CMTime(value: 100, timescale: 1), duration: CMTime(value: 10, timescale: 44100))
        buffer.append([frame, frame])
        XCTAssertEqual(buffer.take()?.pts, frame.pts)
        buffer.reset()
        XCTAssertNil(buffer.take())
        XCTAssertEqual(buffer.count, 0)
    }
}
