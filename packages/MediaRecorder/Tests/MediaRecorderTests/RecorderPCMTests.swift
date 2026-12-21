import CoreAudio
import Foundation
@testable import MediaRecorder
import XCTest

final class RecorderPCMTests: XCTestCase {
    private func bytes(_ samples: [Int16]) -> [UInt8] {
        return samples.flatMap { sample -> [UInt8] in
            let value = UInt16(bitPattern: sample)
            return [UInt8(value & 0xff), UInt8(value >> 8)]
        }
    }

    private func samples(_ bytes: [UInt8]) -> [Int16] {
        return stride(from: 0, to: bytes.count - 1, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
    }

    func testUpsamplingFrom16kMatchesTheBaseRecorderOutput() {
        let output = recorderUpsampledPCM16(self.bytes([1000, -2000, 32767, -32768, 7]), sampleRate: 16000)
        XCTAssertEqual(self.samples(output), [1000, -999, 0, -2000, 21178, 9590, 32767, -10922, 10922, -32768, -10918, -21842, 7, 6, 6])
    }

    func testUpsamplingFrom24kMatchesTheBaseRecorderOutput() {
        let output = recorderUpsampledPCM16(self.bytes([1000, -2000, 32767, -32768, 7]), sampleRate: 24000)
        XCTAssertEqual(self.samples(output), [1000, -500, -2000, 15383, 32767, -1, -32768, -16381, 7, 6])
    }

    func testUpsamplingHandlesEmptyOddAndUnchangedRates() {
        XCTAssertEqual(recorderUpsampledPCM16([], sampleRate: 16000), [])
        XCTAssertEqual(recorderUpsampledPCM16([0x10], sampleRate: 24000), [])
        XCTAssertEqual(self.samples(recorderUpsampledPCM16(self.bytes([5]) + [0x7f], sampleRate: 24000)), [5, 4])
        XCTAssertEqual(recorderUpsampledPCM16([1, 2, 3], sampleRate: 48000), [1, 2, 3])
        let large = self.bytes((0 ..< 100_000).map { Int16(truncatingIfNeeded: $0 &* 37) })
        XCTAssertEqual(recorderUpsampledPCM16(large, sampleRate: 16000).count, large.count * 3)
    }

    func testPCMBytesAreCopiedOnlyForAValidBuffer() {
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 64, mData: nil)), [])
        let memory = malloc(4)!
        defer { free(memory) }
        memcpy(memory, [UInt8]([1, 2, 3, 4]), 4)
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: memory)), [])
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 3, mData: memory)), [1, 2, 3])
        XCTAssertEqual(recorderPCMBytes(in: AudioBuffer(mNumberChannels: 1, mDataByteSize: 4, mData: memory)), [1, 2, 3, 4])
    }

    func testEncoderPacketsSplitOversizedInputAndKeepTheRemainder() {
        let input = [UInt8](repeating: 3, count: 5000)
        var packet: [UInt8] = []
        var offset = 0
        var fullPackets = 0
        while recorderFillEncoderPacket(&packet, from: input, offset: &offset) {
            XCTAssertEqual(packet.count, recorderEncoderPacketByteCount)
            fullPackets += 1
            packet.removeAll()
        }
        XCTAssertEqual(fullPackets, 2)
        XCTAssertEqual(packet.count, 5000 - 2 * 1920)
        XCTAssertEqual(offset, 5000)
    }

    func testEncoderPacketIgnoresEmptyInputAndAnOffsetPastTheEnd() {
        var packet: [UInt8] = [9]
        var offset = 0
        XCTAssertFalse(recorderFillEncoderPacket(&packet, from: [], offset: &offset))
        offset = 10
        XCTAssertFalse(recorderFillEncoderPacket(&packet, from: [1, 2, 3, 4], offset: &offset))
        XCTAssertEqual(packet, [9])
        XCTAssertEqual(offset, 10)
    }

    func testWaveformMeterMatchesTheBaseRecorderOutput() {
        let pattern: [Int16] = (0 ..< 1920).map { Int16(truncatingIfNeeded: ($0 * 7919) % 30000 - 15000) }
        var meter = RecorderWaveformMeter()
        var levels: [Float] = []
        meter.consume(self.bytes(Array(pattern[0 ..< 960])), reportMicLevel: { levels.append($0) })
        meter.consume(self.bytes(Array(pattern[960 ..< 1920])), reportMicLevel: { levels.append($0) })
        XCTAssertEqual(meter.samples, [15000, 14957, 14789, 14918, 14793, 14961, 14836, 14996, 14879, 14953, 14922, 14910, 14965, 14867, 14992, 14883, 14949, 14926, 14906])
        XCTAssertEqual(levels, [3.75])
        XCTAssertEqual(meter.peakCount, 20)
    }

    func testWaveformMeterMapsTheMinimumSampleToTheMaximumAndIgnoresAnOddByte() {
        var meter = RecorderWaveformMeter()
        meter.consume(self.bytes([Int16](repeating: Int16.min, count: 100)) + [0xff], reportMicLevel: { _ in })
        XCTAssertEqual(meter.samples, [Int16.max])
        meter.consume([], reportMicLevel: { _ in })
        XCTAssertEqual(meter.samples, [Int16.max])
    }

    func testDisplayWaveformMatchesTheBaseRecorderOutput() throws {
        let source: [Int16] = (0 ..< 37).map { Int16(($0 * 977) % 9000) }
        let ten = try XCTUnwrap(recorderDisplayWaveform(source, buckets: 10))
        XCTAssertEqual(self.samples([UInt8](ten.samples)), [1954, 5862, 8793, 3701, 7609, 8586, 5448, 8379, 4264, 8172])
        XCTAssertEqual(ten.peak, 11298)
        let all = try XCTUnwrap(recorderDisplayWaveform(source, buckets: 400))
        XCTAssertEqual(all.samples.count, 37 * 2)
        XCTAssertEqual(all.peak, 8011)
        XCTAssertEqual(Array(self.samples([UInt8](all.samples)).prefix(5)), [0, 977, 1954, 2931, 3908])
    }

    func testDisplayWaveformRejectsEmptySilentAndBucketlessInput() {
        XCTAssertNil(recorderDisplayWaveform([], buckets: 10))
        XCTAssertNil(recorderDisplayWaveform([0, 0], buckets: 10))
        XCTAssertNil(recorderDisplayWaveform([100], buckets: 0))
    }

    func testWaveformSamplesRoundTripThroughData() {
        let samples: [Int16] = [1, -1, Int16.min, Int16.max]
        XCTAssertEqual(recorderPCM16Samples(recorderPCM16Data(samples)), samples)
        XCTAssertEqual(recorderPCM16Samples(Data([1, 0, 2])), [1])
        XCTAssertEqual(recorderPCM16Data([]), Data())
    }
}
