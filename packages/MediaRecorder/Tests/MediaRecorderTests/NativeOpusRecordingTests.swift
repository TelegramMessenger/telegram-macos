#if MEDIA_RECORDER_OPUS_PACKETS
import Foundation
import OpusPackets
import PlatformServices
import VoiceFixtures
import XCTest
@testable import MediaRecorder
@testable import VoiceRecording

final class NativeOpusRecordingTests: MediaRecorderTestCase {
    private let frame = [UInt8](repeating: 3, count: voiceFrameSamples * 2)

    func testDefaultNativeCodecUsesRealOpusWithoutAnInstalledOverride() throws {
        XCTAssertTrue(VoicePackets.codec is LibOpus)
        XCTAssertEqual(VoicePackets.codec?.version, LibOpus().version)
        XCTAssertEqual(samples(in: stored([frame])).count, voiceFrameSamples)
    }

    func testDefaultNativeCodecRecordsAndTrimsRealOpus() throws {
        let path = temporaryPath("native-voice")
        let recorder = VoiceRecorder(path: path, queue: .main, codec: OggOpusVoiceCodec(packets: VoicePackets.codec), devices: HeadlessCaptureDevices(), reportLevel: { _ in }, reportState: { _ in })
        let samples = 24000 + 17
        recorder.consumePCM([UInt8](repeating: 3, count: samples * 2))
        let finished = try XCTUnwrap(recorder.takeData())
        XCTAssertEqual(finished.path, path)
        XCTAssertEqual(finished.duration, Double(samples) / 48000, accuracy: 1e-8)
        XCTAssertEqual(self.samples(in: path).count, samples)

        let trimmed = temporaryPath("native-voice-trimmed")
        XCTAssertTrue(trimOpusFile(path, to: trimmed, start: 0.1, end: 0.4))
        XCTAssertEqual(self.samples(in: trimmed).count, 14400)
        XCTAssertEqual(self.samples(in: path).count, samples)
    }

    func testExplicitCodecOverrideAndNilPreserveTheExistingCodecSnapshot() throws {
        let original = VoicePackets.codec
        defer { VoicePackets.codec = original }
        VoicePackets.codec = PlainPackets()
        let snapshot = OggOpusVoiceCodec(packets: VoicePackets.codec)
        VoicePackets.codec = nil
        XCTAssertNil(OggOpusVoiceCodec(packets: VoicePackets.codec).encoder(into: VoiceFile(path: temporaryPath("disabled"))))

        let decoder = try XCTUnwrap(snapshot.decoder(path: stored([frame], by: snapshot)))
        var buffer = [Int16](repeating: 0, count: voiceFrameSamples)
        var decoded = [Int16]()
        while true {
            let count = decoder.read(&buffer)
            guard count >= 0 else { XCTFail("decode failed"); return }
            if count == 0 { break }
            decoded.append(contentsOf: buffer.prefix(count))
            guard decoded.count <= voiceFrameSamples else { XCTFail("extra samples"); return }
        }
        XCTAssertEqual(recorderPCM16Data(decoded), Data(frame))
    }
}
#endif
