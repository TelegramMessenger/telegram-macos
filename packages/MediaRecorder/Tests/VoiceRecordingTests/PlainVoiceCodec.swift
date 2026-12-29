import Foundation
import PlatformServices
@testable import VoiceRecording
import XCTest

final class PlainVoiceCodec: VoiceCodec {
    var accepts = true

    func encoder(into file: VoiceFile) -> VoiceEncoder? {
        guard accepts else { return nil }
        file.append(Data("V".utf8))
        return PlainVoiceEncoder(file, samples: 0)
    }

    func encoder(continuing file: VoiceFile) -> VoiceEncoder? {
        accepts ? PlainVoiceEncoder(file, samples: (file.data.count - 1) / 2) : nil
    }

    func decoder(path: String) -> VoiceDecoder? {
        guard let data = FileManager.default.contents(atPath: path), data.first == UInt8(ascii: "V") else { return nil }
        return PlainVoiceDecoder([UInt8](data.dropFirst()))
    }

    func samples(_ path: String) -> [Int16]? {
        guard let data = FileManager.default.contents(atPath: path), data.first == UInt8(ascii: "V") else { return nil }
        return pcm16Samples([UInt8](data.dropFirst()))
    }
}

private final class PlainVoiceEncoder: VoiceEncoder {
    private let file: VoiceFile
    private var held: [UInt8] = []
    private var (samples, isFinished, isPaused) = (0, false, false)

    init(_ file: VoiceFile, samples: Int) { (self.file, self.samples) = (file, samples) }

    var duration: Double { Double(samples) / Double(voiceSampleRate) }

    func write(_ packet: [UInt8]) -> Bool {
        guard !isFinished else { return false }
        held += packet
        samples += packet.count / 2
        return true
    }

    func finish() -> Bool {
        flush()
        isFinished = true
        return true
    }

    func flush() {
        if !held.isEmpty { file.append(Data(held)) }
        held = []
    }

    func pause() -> Bool {
        flush()
        isPaused = true
        return true
    }

    func resume() -> Bool {
        guard !isPaused || !isFinished else { return false }
        isPaused = false
        return true
    }

    func finishedCopy(at path: String) -> Bool { FileManager.default.createFile(atPath: path, contents: file.data) }
}

private final class PlainVoiceDecoder: VoiceDecoder {
    private var bytes: ArraySlice<UInt8>

    init(_ bytes: [UInt8]) { self.bytes = bytes[...] }

    func read(into buffer: inout [UInt8], samples: Int) -> Int {
        let part = bytes.prefix(min(samples, 700) * 2)
        buffer.replaceSubrange(0 ..< part.count, with: part)
        bytes = bytes.dropFirst(part.count)
        return part.count / 2
    }
}

class VoiceRecordingTestCase: XCTestCase {
    let codec = PlainVoiceCodec()
    var states: [AudioRecordingState] = []
    var levels: [Float] = []
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func recorder(_ name: String, codec: VoiceCodec? = nil, devices: HeadlessCaptureDevices = HeadlessCaptureDevices(), upload: VoiceUpload? = nil) -> VoiceRecorder {
        VoiceRecorder(path: path(name), queue: .main, codec: codec ?? self.codec, devices: devices, upload: upload, reportLevel: { self.levels.append($0) }, reportState: { self.states.append($0) })
    }

    func ramp(_ count: Int) -> [Int16] { (0 ..< count).map { Int16(truncatingIfNeeded: $0) } }
    func bytes(_ samples: [Int16]) -> [UInt8] { [UInt8](recorderPCM16Data(samples)) }
    func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
}
