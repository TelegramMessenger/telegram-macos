import Foundation
import PlatformServices
import VoiceFixtures
@testable import VoiceRecording
import XCTest

final class SwitchablePackets: OpusPacketCodec {
    var accepts = true
    private let base = PlainPackets()
    var version: String { base.version }
    func makeEncoder() -> OpusPacketEncoder? { accepts ? base.makeEncoder() : nil }
    func makeDecoder() -> OpusPacketDecoder? { base.makeDecoder() }
}

class VoiceRecordingTestCase: XCTestCase {
    let packets = SwitchablePackets()
    lazy var codec = OggOpusVoiceCodec(packets: packets)
    var states: [AudioRecordingState] = []
    var levels: [Float] = []
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func recorder(_ name: String, codec: OggOpusVoiceCodec? = nil, devices: HeadlessCaptureDevices = HeadlessCaptureDevices(), upload: VoiceUpload? = nil) -> VoiceRecorder {
        VoiceRecorder(path: path(name), queue: .main, codec: codec ?? self.codec, devices: devices, upload: upload, reportLevel: { self.levels.append($0) }, reportState: { self.states.append($0) })
    }

    func decodedSamples(_ path: String) -> [Int16]? {
        guard let data = FileManager.default.contents(atPath: path), let decoder = OggOpusVoiceDecoder(data, packets: PlainPackets()) else { return nil }
        var out: [Int16] = []
        while let next = decoder.next() { out += next }
        return decoder.isAtEnd ? out : nil
    }

    func ramp(_ count: Int) -> [Int16] { (0 ..< count).map { Int16(truncatingIfNeeded: $0) } }
    func bytes(_ samples: [Int16]) -> [UInt8] { [UInt8](recorderPCM16Data(samples)) }
    func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
}
