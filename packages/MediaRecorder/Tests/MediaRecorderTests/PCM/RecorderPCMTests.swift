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

    private func upsample(_ chunks: [[UInt8]], sampleRate: Int32) throws -> [UInt8] {
        var upsampler = try XCTUnwrap(RecorderPCM16Upsampler(sampleRate: sampleRate))
        let output = chunks.flatMap { upsampler.resample($0) }
        return output + upsampler.finish()
    }

    func testFinalPacketIsWrittenAtItsTrueLengthBeforeEnd() {
        for samples in [0, 1, 959, 960, 961, 1919, 1920, 1921] {
            let input = (0..<(samples * 2)).map { UInt8(truncatingIfNeeded: $0) }
            var packet: [UInt8] = [], written: [UInt8] = [], offset = 0, ended = false
            while recorderFillEncoderPacket(&packet, from: input, offset: &offset) {
                written += packet
                packet.removeAll()
            }
            XCTAssertTrue(recorderFinishEncoderPacket(&packet, write: {
                XCTAssertFalse(ended)
                XCTAssertEqual($0.count, input.count % recorderEncoderPacketByteCount)
                written += $0
                return true
            }, end: { ended = true; return true }))
            XCTAssertEqual(written, input)
            XCTAssertTrue(ended)
            XCTAssertTrue(packet.isEmpty)
        }
    }

    func testRejectedTailIsRetainedButAcceptedTailIsNotReplayedAfterEndFailure() {
        var tail: [UInt8] = [3, 5]
        XCTAssertFalse(recorderFinishEncoderPacket(&tail, write: { _ in false }, end: { XCTFail(); return true }))
        XCTAssertEqual(tail, [3, 5])
        XCTAssertFalse(recorderFinishEncoderPacket(&tail, write: { _ in true }, end: { false }))
        XCTAssertTrue(recorderFinishEncoderPacket(&tail, write: { _ in XCTFail(); return false }, end: { true }))
    }

    func testUpsamplingFrom16kInterpolatesInSampleOrder() throws {
        let output = try self.upsample([self.bytes([1000, -2000, 32767, -32768, 7])], sampleRate: 16000)
        XCTAssertEqual(self.samples(output), [1000, 0, -1000, -2000, 9589, 21178, 32767, 10922, -10923, -32768, -21843, -10918, 7, 7, 7])
    }

    func testUpsamplingFrom24kInterpolatesTheMidpoint() throws {
        let output = try self.upsample([self.bytes([1000, -2000, 32767, -32768, 7])], sampleRate: 24000)
        XCTAssertEqual(self.samples(output), [1000, -500, -2000, 15383, 32767, 0, -32768, -16380, 7, 7])
    }

    func testUpsamplingInterpolatesAcrossCallbackBoundaries() throws {
        let chunks = [self.bytes([0]), self.bytes([1000])]
        let output24k = try self.upsample(chunks, sampleRate: 24000)
        XCTAssertEqual(self.samples(output24k), [0, 500, 1000, 1000])
        let output16k = try self.upsample(chunks, sampleRate: 16000)
        XCTAssertEqual(self.samples(output16k), [0, 333, 666, 1000, 1000, 1000])
    }

    func testUpsamplingIsIndependentOfHowTheSamplesAreSplit() throws {
        let input: [Int16] = [1000, -2000, .max, .min, -7, 31]
        for sampleRate: Int32 in [16000, 24000] {
            let whole = try self.upsample([self.bytes(input)], sampleRate: sampleRate)
            for split in 0 ... input.count {
                let chunks = [self.bytes(Array(input.prefix(split))), [], self.bytes(Array(input.dropFirst(split)))]
                XCTAssertEqual(try self.upsample(chunks, sampleRate: sampleRate), whole)
            }
            XCTAssertEqual(try self.upsample(input.map { self.bytes([$0]) }, sampleRate: sampleRate), whole)
        }
    }

    func testUpsamplingHandlesEmptyOddAndUnchangedRates() throws {
        XCTAssertEqual(try self.upsample([[]], sampleRate: 16000), [])
        XCTAssertEqual(try self.upsample([[0x10]], sampleRate: 24000), [])
        XCTAssertEqual(try self.upsample([self.bytes([5]) + [0x7f]], sampleRate: 24000), self.bytes([5, 5]))
        XCTAssertNil(RecorderPCM16Upsampler(sampleRate: 48000))
        let large = self.bytes((0 ..< 100_000).map { Int16(truncatingIfNeeded: $0 &* 37) })
        XCTAssertEqual(try self.upsample([large], sampleRate: 16000).count, large.count * 3)
    }

    func testUpsamplingFinishesExactlyOnePacketAndResetsBetweenCaptureSegments() throws {
        for sampleRate: Int32 in [16000, 24000] {
            let ratio = Int(48000 / sampleRate)
            let inputCount = recorderEncoderPacketByteCount / (ratio * 2)
            let input = self.bytes([Int16](repeating: -800, count: inputCount - 1) + [1000])
            var upsampler = try XCTUnwrap(RecorderPCM16Upsampler(sampleRate: sampleRate))
            let output = upsampler.resample(input)
            var packet: [UInt8] = []
            var offset = 0
            XCTAssertFalse(recorderFillEncoderPacket(&packet, from: output, offset: &offset))
            XCTAssertEqual(packet.count, recorderEncoderPacketByteCount - ratio * 2)

            let tail = upsampler.finish()
            offset = 0
            XCTAssertTrue(recorderFillEncoderPacket(&packet, from: tail, offset: &offset))
            XCTAssertEqual(offset, tail.count)
            XCTAssertEqual(packet.count, recorderEncoderPacketByteCount)
            XCTAssertEqual(packet, try self.upsample([input], sampleRate: sampleRate))
            XCTAssertEqual(upsampler.finish(), [])

            XCTAssertEqual(upsampler.resample(self.bytes([3000])), [])
            XCTAssertEqual(upsampler.finish(), self.bytes([Int16](repeating: 3000, count: ratio)))
        }
    }

    func testUpsamplingCanFinishATapWithoutEndingCapture() throws {
        for sampleRate: Int32 in [16000, 24000] {
            var upsampler = try XCTUnwrap(RecorderPCM16Upsampler(sampleRate: sampleRate))
            let first = self.bytes([0, -1000])
            let second = self.bytes([1000])
            var output = upsampler.resample(first)
            var snapshot = upsampler
            XCTAssertEqual(output + snapshot.finish(), try self.upsample([first], sampleRate: sampleRate))
            output += upsampler.resample(second)
            output += upsampler.finish()
            XCTAssertEqual(output, try self.upsample([first + second], sampleRate: sampleRate))
        }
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
        XCTAssertEqual(recorderPCM16Data(samples), Data([1, 0, 0xff, 0xff, 0, 0x80, 0xff, 0x7f]))
        XCTAssertEqual(recorderPCM16Samples(recorderPCM16Data(samples)), samples)
        XCTAssertEqual(recorderPCM16Samples(Data([1, 0, 2])), [1])
        XCTAssertEqual(recorderPCM16Data([]), Data())
    }
}
