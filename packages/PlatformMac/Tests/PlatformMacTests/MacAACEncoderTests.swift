import AVFoundation
import Foundation
import PlatformMac
import PlatformServices
import XCTest

final class MacAACEncoderTests: XCTestCase {
    static func readSampleBuffers(url: URL, int16: Bool) throws -> [CMSampleBuffer] {
        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: int16 ? 16 : 32,
            AVLinearPCMIsFloatKey: !int16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var buffers: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() { buffers.append(sample) }
        return buffers
    }

    func testHeadlessAndInvalidConfigurationsReturnNil() throws {
        let config = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)
        XCTAssertNil(Platform.headless().makeAACEncoder(config))
        XCTAssertNil(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: 0, outputChannels: 2, bitRate: 128000)))
        XCTAssertNil(MacPlatform().makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: 0, bitRate: 128000)))
        let encoder = try XCTUnwrap(MacPlatform().makeAACEncoder(config))
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
        XCTAssertEqual(encoder.finish(), [])
    }

    func testMacAACEncoderEncodesFloatAndInt16SampleBuffersDirectly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mac-aac-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let config = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: 2, bitRate: 128000)
        for int16 in [false, true] {
            let encoder = try XCTUnwrap(MacPlatform().makeAACEncoder(config))
            var packets: [Data] = []
            for sample in try Self.readSampleBuffers(url: url, int16: int16) {
                let prepared = try XCTUnwrap(encoder.prepareBuffer(from: sample))
                XCTAssertEqual(prepared.sampleRate, 48000)
                XCTAssertGreaterThan(prepared.frameCount, 0)
                XCTAssertEqual(prepared.endTime, (CMSampleBufferGetPresentationTimeStamp(sample) + CMSampleBufferGetDuration(sample)).seconds)
                XCTAssertGreaterThan(prepared.endTime, 0)
                packets.append(contentsOf: try XCTUnwrap(encoder.encode(prepared)))
            }
            packets.append(contentsOf: try XCTUnwrap(encoder.finish()))
            XCTAssertGreaterThan(encoder.primingFrames, 0)
            XCTAssertFalse(packets.isEmpty)
            XCTAssertTrue(packets.allSatisfy { !$0.isEmpty })
        }
    }
}
