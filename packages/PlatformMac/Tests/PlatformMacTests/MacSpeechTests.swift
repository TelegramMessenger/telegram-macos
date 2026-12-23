import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacSpeechTests: XCTestCase {
    func testThePlatformOffersTheSystemRecognizer() {
        XCTAssertTrue((MacPlatform() as PlatformServicing).speech is MacSpeech)
    }

    func testRecognitionErrorsTellSilenceAndCancellationFromFailure() {
        XCTAssertEqual([1110, 203, 216, 301, 1, 209].map(MacSpeech.end), [.silence, .stopped, .stopped, .stopped, .failed, .failed])
    }

    func testSamplesFillAMonoFloatBuffer() throws {
        let buffer = try XCTUnwrap(AVAudioFormat.mono(sampleRate: 16_000).buffer([0, 0.5, -1]))
        XCTAssertEqual(buffer.frameLength, 3)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual((0 ..< 3).compactMap { buffer.floatChannelData?[0][$0] }, [0, 0.5, -1])
    }

    private func float32LEData(_ samples: [Float]) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(samples.count * 4)
        for sample in samples {
            let bits = sample.bitPattern.littleEndian
            bytes.append(UInt8(bits & 0xff))
            bytes.append(UInt8((bits >> 8) & 0xff))
            bytes.append(UInt8((bits >> 16) & 0xff))
            bytes.append(UInt8((bits >> 24) & 0xff))
        }
        return Data(bytes)
    }

    func testHeadlessPlatformHasNoAACEncoder() {
        let config = PlatformAACEncoderConfiguration(inputSampleRate: 48000, inputChannels: 2, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)
        XCTAssertNil(Platform.headless().makeAACEncoder(config))
        XCTAssertNil(Platform.headless().extractAudioPCM(from: NSObject()))
    }

    func testMacAACEncoderEncodesAndResamplesInterleavedPCM() throws {
        let config = PlatformAACEncoderConfiguration(inputSampleRate: 48000, inputChannels: 2, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)
        let encoder = try XCTUnwrap(MacPlatform().makeAACEncoder(config))
        XCTAssertGreaterThan(encoder.primingFrames, 0)
        var interleaved = [Float](repeating: 0, count: 4096 * 2)
        for frame in 0 ..< 4096 {
            let sample = Float(sin(2.0 * Double.pi * 440.0 * Double(frame) / 48000.0)) * 0.25
            interleaved[frame * 2] = sample
            interleaved[frame * 2 + 1] = sample
        }
        let encoded = try XCTUnwrap(encoder.encode(interleavedFloat32PCM: float32LEData(interleaved)))
        let flushed = try XCTUnwrap(encoder.finish())
        let packets = encoded + flushed
        XCTAssertFalse(packets.isEmpty)
        XCTAssertTrue(packets.allSatisfy { !$0.isEmpty })
    }

    func testMacAACEncoderRejectsInvalidConfigurationAndMalformedInput() throws {
        XCTAssertNil(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(inputSampleRate: 0, inputChannels: 2, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)))
        XCTAssertNil(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(inputSampleRate: .nan, inputChannels: 2, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)))
        XCTAssertNil(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(inputSampleRate: 48000, inputChannels: 0, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)))
        let encoder = try XCTUnwrap(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(inputSampleRate: 48000, inputChannels: 2, outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)))
        XCTAssertNil(encoder.encode(interleavedFloat32PCM: Data()))
        XCTAssertNil(encoder.encode(interleavedFloat32PCM: Data([1, 2, 3, 4])))
        XCTAssertNil(MacPlatform().extractAudioPCM(from: NSObject()))
    }
}
