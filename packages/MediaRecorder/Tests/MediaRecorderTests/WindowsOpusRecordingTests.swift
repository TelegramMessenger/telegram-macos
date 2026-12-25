#if os(Windows) && MEDIA_RECORDER_OPUS_PACKETS
import Foundation
import OpusPackets
import PlatformServices
import VoiceFixtures
import XCTest
@testable import MediaRecorder
@testable import VoiceRecording

final class WindowsOpusRecordingTests: XCTestCase {
    private var paths: [String] = []

    override func tearDown() {
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        paths = []
        super.tearDown()
    }

    private func temporaryPath(_ name: String) -> String {
        let path = NSTemporaryDirectory() + "\(name)-\(UUID().uuidString).ogg"
        paths.append(path)
        return path
    }

    private func encodedSource() throws -> String {
        let path = temporaryPath("native-opus")
        let file = VoiceFile(path: path)
        let encoder = try XCTUnwrap(OpusVoiceCodec().encoder(into: file))
        XCTAssertTrue(encoder.write([UInt8](repeating: 3, count: voiceFrameSamples * 2)))
        XCTAssertTrue(encoder.finish())
        XCTAssertTrue(file.store())
        return path
    }

    private func decodedSampleCount(_ path: String) -> Int? {
        guard let reader = RecordedOpusReader(path: path) else { return nil }
        var buffer = [Int16](repeating: 0, count: voiceFrameSamples * 8)
        var total = 0
        while true {
            let count = reader.read(&buffer)
            guard count >= 0 else { return nil }
            if count == 0 { return total }
            total += Int(count)
        }
    }

    func testDefaultNativeCodecUsesRealOpusWithoutAnInstalledOverride() throws {
        XCTAssertTrue(VoicePackets.codec is LibOpus)
        XCTAssertEqual(VoicePackets.codec?.version, LibOpus().version)
        XCTAssertEqual(try decodedSampleCount(encodedSource()), voiceFrameSamples)
    }

    func testDefaultNativeCodecRecordsAndTrimsRealOpus() throws {
        let path = temporaryPath("native-voice")
        let recorder = VoiceRecorder(path: path, queue: .main, codec: OpusVoiceCodec(), devices: HeadlessCaptureDevices(), reportLevel: { _ in }, reportState: { _ in })
        let samples = 24000 + 17
        recorder.consumePCM([UInt8](repeating: 3, count: samples * 2))
        let finished = try XCTUnwrap(recorder.takeData())
        XCTAssertEqual(finished.path, path)
        XCTAssertEqual(finished.duration, Double(samples) / 48000, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), samples)

        let trimmed = temporaryPath("native-voice-trimmed")
        XCTAssertTrue(trimOpusFile(path, to: trimmed, start: 0.1, end: 0.4))
        XCTAssertEqual(try XCTUnwrap(decodedSampleCount(trimmed)), 14400)
        XCTAssertEqual(try XCTUnwrap(decodedSampleCount(path)), samples)
    }

    func testExplicitCodecOverrideAndNilPreserveTheExistingCodecSnapshot() throws {
        let original = VoicePackets.codec
        defer { VoicePackets.codec = original }
        VoicePackets.codec = PlainPackets()
        let snapshot = OpusVoiceCodec()
        VoicePackets.codec = nil
        XCTAssertNil(OpusVoiceCodec().encoder(into: VoiceFile(path: temporaryPath("disabled"))))

        let path = temporaryPath("plain-override")
        let file = VoiceFile(path: path)
        let encoder = try XCTUnwrap(snapshot.encoder(into: file))
        XCTAssertTrue(encoder.write([UInt8](repeating: 3, count: voiceFrameSamples * 2)))
        XCTAssertTrue(encoder.finish())
        XCTAssertTrue(file.store())
        let decoder = try XCTUnwrap(snapshot.decoder(path: path))
        var buffer = [UInt8](repeating: 0, count: voiceFrameSamples * 2)
        var decoded = [UInt8]()
        while true {
            let count = decoder.read(into: &buffer, samples: voiceFrameSamples)
            guard count >= 0 else { XCTFail("decode failed"); return }
            if count == 0 { break }
            decoded.append(contentsOf: buffer.prefix(count * 2))
            guard decoded.count <= voiceFrameSamples * 2 else { XCTFail("extra samples"); return }
        }
        XCTAssertEqual(decoded, [UInt8](repeating: 3, count: voiceFrameSamples * 2))
    }
}
#endif
