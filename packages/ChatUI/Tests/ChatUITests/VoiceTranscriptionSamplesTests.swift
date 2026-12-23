import CoreMedia
import MediaDecodeXPC
import XCTest
@testable import ChatUI

final class VoiceTranscriptionSamplesTests: XCTestCase {
    private func frame(_ channels: [[Int16]], sampleRate: Int, format: MediaDecodePCMFormat = .int16) -> MediaDecodeAudioFrame {
        var data = Data()
        for index in 0 ..< channels[0].count {
            for channel in channels {
                let raw = UInt16(bitPattern: channel[index])
                data.append(UInt8(raw & 0xff))
                data.append(UInt8(raw >> 8))
            }
        }
        return MediaDecodeAudioFrame(data: data, sampleCount: channels[0].count, sampleRate: sampleRate, channels: channels.count, pts: .zero, duration: .zero, format: format)
    }

    private func tone(frequency: Double, rate: Double, count: Int) -> [Float] {
        (0 ..< count).map { Float(0.8 * sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    private func crossings(_ samples: [Float]) -> Int {
        zip(samples, samples.dropFirst()).count { ($0.0 <= 0 && $0.1 > 0) || ($0.0 >= 0 && $0.1 < 0) }
    }

    func testMonoAtSixteenKilohertzPassesThrough() {
        var samples = VoiceTranscriptionSamples()
        let produced = samples.append(frame([[0, 16_384, -32_768, 32_767]], sampleRate: 16_000))
        XCTAssertEqual(produced ?? [], [0, 0.5, -1, Float(32_767) / 32_768], accuracy: 0.00005)
        XCTAssertTrue(samples.receivedAudio)
        XCTAssertEqual(samples.inputRate, 16_000)
    }

    func testStereoDownmixAveragesChannels() {
        var samples = VoiceTranscriptionSamples()
        let produced = samples.append(frame([[16_384, -16_384], [-16_384, 16_384]], sampleRate: 16_000))
        XCTAssertEqual(produced ?? [], [0, 0], accuracy: 0.00005)
    }

    func testFortyEightKilohertzStereoKeepsTheTone() {
        var samples = VoiceTranscriptionSamples()
        let channel = tone(frequency: 440, rate: 48_000, count: 4_800).map { Int16(($0 * 32_767).rounded()) }
        let produced = samples.append(frame([channel, channel], sampleRate: 48_000)) ?? []
        XCTAssertTrue(abs(produced.count - 1_584) <= 16)
        XCTAssertTrue((76 ... 92).contains(crossings(produced)))
        let peak = produced.dropFirst(64).map { abs($0) }.max() ?? 0
        XCTAssertTrue(peak > 0.6 && peak <= 0.9)
    }

    func testRateChangeFailsTheStream() {
        var samples = VoiceTranscriptionSamples()
        XCTAssertNotNil(samples.append(frame([[0, 0]], sampleRate: 48_000)))
        XCTAssertNil(samples.append(frame([[0, 0]], sampleRate: 44_100)))
    }

    func testInvalidFramesFail() {
        var samples = VoiceTranscriptionSamples()
        XCTAssertNil(samples.append(frame([[0, 0]], sampleRate: 48_000, format: .float32)))
        XCTAssertNil(samples.append(frame([[0]], sampleRate: 4_000)))
        XCTAssertNil(samples.append(MediaDecodeAudioFrame(data: Data([0, 0, 0]), sampleCount: 2, sampleRate: 48_000, channels: 1, pts: .zero, duration: .zero)))
        XCTAssertNil(samples.append(frame([[]], sampleRate: 48_000)))
        XCTAssertFalse(samples.receivedAudio)
    }
}
