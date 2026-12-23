import XCTest
import CoreMedia
import IOSurface
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodeAudioTests: XCTestCase {
    private func makeFrame(pts: CMTime = .zero) -> MediaDecodeAudioFrame {
        MediaDecodeAudioFrame(data: Data(repeating: 1, count: 40), sampleCount: 10, sampleRate: 44100, channels: 2, pts: pts, duration: CMTime(value: 10, timescale: 44100))
    }

    private func makeCachedStream(buffer: MediaDecodeAudioReadBuffer<MediaDecodeAudioFrame, CMTime>) throws -> MediaDecodeStream {
        MediaDecodeStream(client: MediaDecodeClient(makeConnection: { XCTFail("Cached audio must not connect"); return nil }), token: UUID(), info: try XCTUnwrap(MediaDecodeInfo(wire: audioInfoWire())), audioBuffer: buffer)
    }

    func testOpeningAudioDeliversTheFirstPacketWithoutAReadRoundTrip() throws {
        let info = try XCTUnwrap(MediaDecodeInfo(wire: audioInfoWire()))
        let first = MediaDecodeAudioRecord(data: Data(repeating: 7, count: 40), pts: CMTime(value: -312, timescale: 48000), sampleCount: 10)
        let data = try XCTUnwrap(MediaDecodeAudioBatch.encode([first], channels: 2))
        var metadata = [Int64](repeating: 0, count: 16)
        metadata[15] = Int64(data.count)
        var reads = 0
        let frames = try XCTUnwrap(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { reads += 1; XCTAssertEqual($0, data.count); return data })
        XCTAssertEqual(reads, 1); XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.data, first.data); XCTAssertEqual(frames.first?.pts, first.pts)
        for bytes in [-1, Int64(MediaDecodeLimits.audioCapacity) + 1] {
            metadata[15] = bytes
            XCTAssertNil(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in XCTFail("invalid length was read"); return nil })
        }
        metadata[15] = 0
        XCTAssertEqual(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in XCTFail("empty stream was read"); return nil }?.count, 0)
        metadata[15] = Int64(data.count)
        XCTAssertNil(MediaDecodeOpenReply.audio(wire: MediaDecodeWire.encode(metadata), info: info) { _ in data.dropLast() })
    }

    func testCachedPacketDeliveryEOFAvoidRoundTripsAndResetClearsCache() throws {
        let buffer = MediaDecodeAudioReadBuffer(), frame = makeFrame()
        buffer.append([frame]); XCTAssertNil(buffer.takeCached()); buffer.enableCachedReads()
        var delivered = false
        try makeCachedStream(buffer: buffer).read { result in
            guard case let .success(.audio(value)) = result else { XCTFail("Missing cached audio"); return }
            delivered = true; XCTAssertEqual(value.data, frame.data)
        }
        XCTAssertTrue(delivered); XCTAssertEqual(buffer.resumeTime, CMTimeAdd(frame.pts, frame.duration))

        let eofBuffer = MediaDecodeAudioReadBuffer()
        eofBuffer.markEnded(); eofBuffer.enableCachedReads()
        var ended = false
        try makeCachedStream(buffer: eofBuffer).read { if case .success(nil) = $0 { ended = true } else { XCTFail("Expected cached EOF") } }
        XCTAssertTrue(ended); eofBuffer.reset(); XCTAssertFalse(eofBuffer.isAtEnd)

        let resetBuffer = MediaDecodeAudioReadBuffer(), positioned = makeFrame(pts: CMTime(value: 100, timescale: 1))
        resetBuffer.append([positioned, positioned]); XCTAssertEqual(resetBuffer.take()?.pts, positioned.pts)
        resetBuffer.enableCachedReads(); resetBuffer.reset()
        XCTAssertNil(resetBuffer.takeCached()); XCTAssertNil(resetBuffer.take())
    }

    func testBatchPreservesVoiceTailTimebaseAndSlicedInput() throws {
        let tail = (0 ..< 50).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0), count: 3528), pts: CMTime(value: Int64($0 * 960), timescale: 48000), sampleCount: 882) }
        XCTAssertEqual(MediaDecodeAudioBatch.decode(try XCTUnwrap(MediaDecodeAudioBatch.encode(tail, channels: 2)), count: tail.count, sampleRate: 44100, channels: 2)?.count, tail.count)

        let packets = (0 ..< 32).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0), count: 3528), pts: CMTime(value: Int64($0 * 960 - 312), timescale: 48000), sampleCount: 882) }
        let frames = try XCTUnwrap(MediaDecodeAudioBatch.decode(try XCTUnwrap(MediaDecodeAudioBatch.encode(packets, channels: 2)), count: 32, sampleRate: 44100, channels: 2))
        XCTAssertEqual(frames.count, 32)
        for (frame, packet) in zip(frames, packets) {
            XCTAssertEqual(frame.data, packet.data); XCTAssertEqual(frame.pts, packet.pts)
            XCTAssertEqual(frame.sampleCount, packet.sampleCount); XCTAssertEqual(frame.duration, CMTime(value: 882, timescale: 44100))
        }
        let small = (0 ..< 4).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0 + 1), count: 40), pts: CMTime(value: Int64($0 * 100 - 50), timescale: 48000), sampleCount: 10) }
        let sliced = (Data([0xAA, 0xBB, 0xCC]) + (try XCTUnwrap(MediaDecodeAudioBatch.encode(small, channels: 2)))).dropFirst(3)
        let decoded = try XCTUnwrap(MediaDecodeAudioBatch.decode(sliced, count: 4, sampleRate: 44100, channels: 2))
        XCTAssertEqual(decoded.count, 4)
        for (frame, packet) in zip(decoded, small) {
            XCTAssertEqual(frame.data, packet.data); XCTAssertEqual(frame.pts, packet.pts); XCTAssertEqual(frame.sampleCount, packet.sampleCount)
        }
    }

    func testMalformedUnboundedExtremeTimeBatchesAndPCMFormats() throws {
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
        let cases: [(MediaDecodePCMFormat?, UInt32, UInt32, UInt32)] = [
            (.int16, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 16),
            (.float32, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 32),
            (.planarInt16, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, 2, 16),
            (.planarFloat32, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, 4, 32),
            (nil, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagIsBigEndian, 4, 16),
            (nil, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 64)
        ]
        for (format, flags, stride, bits) in cases {
            let desc = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags, mBytesPerPacket: stride, mFramesPerPacket: 1, mBytesPerFrame: stride, mChannelsPerFrame: 2, mBitsPerChannel: bits, mReserved: 0)
            XCTAssertEqual(MediaDecodePCMFormat(description: desc), format)
        }
    }

    func testBatchReadsUseOneIPCAndSeekDropsTheRemainingPackets() throws {
        try withFileHostClient { url, host, client in
            var batchStart: Int64 = 0
            host.didSeek = { _, time in batchStart = CMTimeConvertScale(time, timescale: 48000, method: .default).value }
            host.readOutput = { _ in
                guard let ring = host.lastRing, let board = host.lastBoard else { return (-1, nil) }
                let records = (0 ..< 4).map { MediaDecodeAudioRecord(data: Data(repeating: UInt8($0), count: 1764), pts: CMTime(value: batchStart + Int64($0 * 480), timescale: 48000), sampleCount: 441) }
                guard let data = MediaDecodeAudioBatch.encode(records, channels: 2) else { return (-1, nil) }
                XCTAssertEqual(MDRingWrite(ring, MediaDecodeLimits.audioCapacity, data as CFData, 0, data.count), data.count)
                XCTAssertTrue(MediaDecodeLimits.writeMetadata([4, Int64(data.count)], board: board, slot: host.lastSlot))
                return (2, nil)
            }
            let stream = try openStream(client, path: url.path, audio: true)
            defer { stream.close() }
            for index in 0 ..< 2 {
                guard case let .success(.audio(frame)) = try readStream(stream) else { return XCTFail("missing packet") }
                XCTAssertEqual(frame.pts, CMTime(value: Int64(index * 480), timescale: 48000))
                XCTAssertEqual(frame.data, Data(repeating: UInt8(index), count: 1764))
            }
            XCTAssertEqual(host.readCount, 1)
            XCTAssertTrue(seekStream(stream, to: CMTime(value: 1, timescale: 1)))
            guard case let .success(.audio(afterSeek)) = try readStream(stream) else { return XCTFail("seek did not read new batch") }
            XCTAssertEqual(afterSeek.pts, CMTime(value: 48000, timescale: 48000)); XCTAssertEqual(host.readCount, 2)
            let recovered = expectation(description: "recovery follows delivered packet")
            host.didSeek = { _, time in batchStart = CMTimeConvertScale(time, timescale: 48000, method: .default).value; XCTAssertEqual(time, CMTime(value: 101, timescale: 100)); recovered.fulfill() }
            host.disconnect()
            wait(for: [recovered], timeout: 2)
            guard case let .success(.audio(resumed)) = try readStream(stream) else { return XCTFail("recovery did not read fresh batch") }
            XCTAssertEqual(resumed.pts, CMTime(value: 48480, timescale: 48000))
            XCTAssertEqual(resumed.data, Data(repeating: 0, count: 1764)); XCTAssertEqual(host.readCount, 3)
        }
    }

    func testResampledAudioAndSeekTrimPreserveSampleDurationAndRecoveryPosition() throws {
        try withFileHostClient { url, host, client in
            var pts: Int64 = -312, sampleCount: Int64 = 579, containerDuration: Int64 = 648
            host.readOutput = { _ in
                guard let ring = host.lastRing, let board = host.lastBoard else { return (-1, nil) }
                let bytes = Data(repeating: 1, count: Int(sampleCount) * 4)
                XCTAssertEqual(MDRingWrite(ring, MediaDecodeLimits.audioCapacity, bytes as CFData, 0, bytes.count), bytes.count)
                XCTAssertTrue(MediaDecodeLimits.writeMetadata([pts, containerDuration, 48000, sampleCount, sampleCount * 4, 0, 0, 0, 0, 0], board: board, slot: host.lastSlot))
                return (1, nil)
            }
            let first = try openStream(client, path: url.path, audio: true)
            defer { first.close() }
            guard case let .success(.audio(resampled)) = try readStream(first) else { return XCTFail("audio read failed") }
            XCTAssertEqual(resampled.sampleRate, 44100); XCTAssertEqual(resampled.sampleCount, 579)
            XCTAssertEqual(resampled.data, Data(repeating: 1, count: 579 * 4))
            XCTAssertEqual(resampled.pts, CMTime(value: -312, timescale: 48000)); XCTAssertEqual(resampled.duration, CMTime(value: 579, timescale: 44100))
            let resumed = expectation(description: "sample precise recovery")
            host.didSeek = { _, time in XCTAssertEqual(time, CMTimeAdd(CMTime(value: -312, timescale: 48000), CMTime(value: 579, timescale: 44100))); resumed.fulfill() }
            host.disconnect()
            wait(for: [resumed], timeout: 2)

            host.didSeek = nil; pts = 48000; sampleCount = 882; containerDuration = 1920
            let second = try openStream(client, path: url.path, audio: true)
            defer { second.close() }
            XCTAssertTrue(seekStream(second, to: CMTime(value: 101, timescale: 100)))
            guard case let .success(.audio(trimmed)) = try readStream(second) else { return XCTFail("trimmed audio read failed") }
            XCTAssertEqual(trimmed.sampleCount, 441); XCTAssertEqual(trimmed.data, Data(repeating: 1, count: 441 * 4))
            XCTAssertEqual(trimmed.pts, CMTime(value: 101, timescale: 100)); XCTAssertEqual(trimmed.duration, CMTime(value: 441, timescale: 44100))
        }
    }
}
