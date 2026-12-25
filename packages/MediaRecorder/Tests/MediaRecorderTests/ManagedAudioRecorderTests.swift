#if !canImport(OpusBinding)
import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaRecorder
@testable import VoiceRecording

private struct PlainPackets: OpusPacketCodec {
    let version = "libopus 1.6.1"

    func makeEncoder() -> OpusPacketEncoder? { PlainPacketEncoder([Int16](repeating: 0, count: 312)) }
    func makeDecoder() -> OpusPacketDecoder? { PlainPacketDecoder() }
}

private final class PlainPacketEncoder: OpusPacketEncoder {
    let lookahead = 312
    private var held: [Int16]

    init(_ held: [Int16]) { self.held = held }

    func encode(_ samples: [Int16]) -> [UInt8]? {
        let all = held + samples
        held = Array(all.suffix(lookahead))
        return [UInt8](recorderPCM16Data(Array(all.prefix(samples.count))))
    }

    func copy() -> OpusPacketEncoder? { PlainPacketEncoder(held) }
}

private final class PlainPacketDecoder: OpusPacketDecoder {
    func decode(_ packet: [UInt8]) -> [Int16]? { packet.count == voiceFrameSamples * 2 ? pcm16Samples(packet) : nil }
}

final class ManagedAudioRecorderTests: XCTestCase {
    private var devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
    private var paths: [String] = []

    override func setUp() {
        super.setUp()
        VoicePackets.codec = PlainPackets()
        devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
        Platform.install(Platform.headless(captureDevices: devices))
    }

    override func tearDown() {
        VoicePackets.codec = nil
        Platform.install(Platform.headless())
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        paths = []
        super.tearDown()
    }

    private func temporaryPath(_ name: String) -> String {
        let path = NSTemporaryDirectory() + "\(name)-\(UUID().uuidString).ogg"
        paths.append(path)
        return path
    }

    private func first<T>(_ signal: Signal<T, NoError>) -> T {
        var result: T?
        let done = expectation(description: "signal")
        let disposable = signal.start(next: { result = $0 }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        disposable.dispose()
        return result!
    }

    private func started(_ path: String) -> ManagedAudioRecorder {
        let recorder = ManagedAudioRecorder(liveUploading: nil, path: path)
        recorder.start()
        _ = first(recorder.previewData())
        return recorder
    }

    private func samples(in path: String) -> Int? {
        guard let reader = RecordedOpusReader(path: path) else { return nil }
        var buffer = [Int16](repeating: 0, count: voiceFrameSamples * 8), total = 0
        while true {
            let count = reader.read(&buffer)
            if count <= 0 { return total }
            total += count
        }
    }

    private func source(seconds: Double) -> String {
        let path = temporaryPath("source")
        let file = VoiceFile(path: path)
        let encoder = OpusVoiceCodec().encoder(into: file)!
        for index in 0 ..< Int(seconds * 50) { XCTAssertTrue(encoder.write([UInt8](recorderPCM16Data((0 ..< voiceFrameSamples).map { Int16(truncatingIfNeeded: index * voiceFrameSamples + $0) })))) }
        XCTAssertTrue(encoder.finish())
        XCTAssertTrue(file.store())
        return path
    }

    func testWhatWasSaidIsHandedOverAndReadsBackSampleForSample() {
        let path = temporaryPath("voice")
        let recorder = started(path)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        let voice = first(recorder.takenRecordedData(notStored: { _, _ in XCTFail("stored") }))
        XCTAssertEqual(voice?.path, path)
        XCTAssertEqual(try XCTUnwrap(voice?.duration), 1, accuracy: 0.001)
        XCTAssertEqual(samples(in: path), 48000)
        XCTAssertNotNil(voice?.waveform)
    }

    func testTwoRecordingsOneAfterTheOtherKeepTheirOwnFiles() {
        let firstPath = temporaryPath("voice-a"), secondPath = temporaryPath("voice-b")
        let one = started(firstPath)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        XCTAssertNotNil(first(one.takenRecordedData(notStored: { _, _ in })))
        let two = started(secondPath)
        devices.opened[1].playTone(seconds: 0.5, amplitude: 8000)
        let voice = first(two.takenRecordedData(notStored: { _, _ in }))
        XCTAssertEqual(try XCTUnwrap(voice?.duration), 0.5, accuracy: 0.001)
        XCTAssertEqual(samples(in: firstPath), 48000)
        XCTAssertEqual(samples(in: secondPath), 24000)
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, true])
    }

    func testATrimKeepsTheChosenPartAndTheWaveformFollowsIt() {
        let path = temporaryPath("voice")
        let recorder = started(path)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        recorder.pause()
        XCTAssertFalse(first(recorder.applyTrim(0 ..< 2)))
        XCTAssertFalse(first(recorder.applyTrim(0.5 ..< 0.5)))
        XCTAssertTrue(first(recorder.applyTrim(0.25 ..< 0.75)))
        let preview = first(recorder.previewData())
        XCTAssertEqual(try XCTUnwrap(preview?.duration), 0.5, accuracy: 0.001)
        let voice = first(recorder.takenRecordedData(notStored: { _, _ in }))
        XCTAssertEqual(try XCTUnwrap(voice?.duration), 0.5, accuracy: 0.001)
        XCTAssertEqual(samples(in: path), 24000)
    }

    func testWithoutACodecNothingIsRecordedOrSent() {
        VoicePackets.codec = nil
        let path = temporaryPath("voice")
        let recorder = started(path)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        XCTAssertNil(first(recorder.takenRecordedData(notStored: { _, _ in })))
        XCTAssertNil(RecordedOpusReader(path: path))
        XCTAssertFalse(trimOpusFile(path, to: temporaryPath("out"), start: 0, end: 0.5))
    }

    func testTrimKeepsOnlyTheSelectedRange() {
        let output = temporaryPath("trim-output")
        XCTAssertTrue(trimOpusFile(source(seconds: 1), to: output, start: 0.2, end: 0.7))
        XCTAssertEqual(samples(in: output), 24000)
    }

    func testTrimRejectsEmptyReversedAndOutOfFileRanges() {
        let file = source(seconds: 0.5)
        for (start, end) in [(0.3, 0.3), (0.4, 0.1), (-0.1, 0.2), (0.1, 5.0), (Double.nan, 0.2)] {
            let output = temporaryPath("trim-rejected")
            XCTAssertFalse(trimOpusFile(file, to: output, start: start, end: end), "\(start)-\(end)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: output))
        }
    }

    func testTrimDoesNotOverwriteAnExistingFileAndFailsForAMissingSource() throws {
        let file = source(seconds: 0.5), existing = temporaryPath("trim-existing")
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: existing))
        XCTAssertFalse(trimOpusFile(file, to: existing, start: 0.1, end: 0.2))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: existing)), Data([1, 2, 3]))
        XCTAssertFalse(trimOpusFile(temporaryPath("missing"), to: temporaryPath("out"), start: 0, end: 0.1))
    }
}
#endif
