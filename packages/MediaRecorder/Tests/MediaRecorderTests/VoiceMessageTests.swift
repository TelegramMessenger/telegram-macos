#if canImport(OpusBinding) || MEDIA_RECORDER_OPUS_PACKETS
import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaRecorder
@testable import VoiceRecording

final class VoiceMessageTests: XCTestCase {
    private var devices = HeadlessCaptureDevices()
    private var paths: [String] = []

    override func setUp() {
        super.setUp()
        devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
        Platform.install(Platform.headless(captureDevices: devices))
    }

    override func tearDown() {
        Platform.install(Platform.headless())
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
        paths = []
        super.tearDown()
    }

    private func temporaryPath() -> String {
        let path = NSTemporaryDirectory() + "voice-message-\(UUID().uuidString).ogg"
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

    private func samples(in path: String) throws -> [Int16] {
        let reader = try XCTUnwrap(RecordedOpusReader(path: path))
        var buffer = [Int16](repeating: 0, count: voiceFrameSamples * 8), samples: [Int16] = []
        while case let count = reader.read(&buffer), count > 0 { samples += buffer.prefix(count) }
        return samples
    }

    private func strength(_ samples: ArraySlice<Int16>, _ frequency: Double) -> Double {
        var real = 0.0, imaginary = 0.0
        for (index, sample) in samples.enumerated() {
            let angle = 2 * .pi * frequency * Double(index) / Double(voiceSampleRate)
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(1, samples.count))
    }

    func testASecondOfSpeechBecomesAnOpusMessageThatPlaysBack() throws {
        for sampleRate in [44100, 48000] {
            devices.sampleRate = sampleRate
            let path = temporaryPath(), recorder = started(path)
            try XCTUnwrap(devices.opened.last).playTone(seconds: 1, amplitude: 8000)
            let voice = try XCTUnwrap(first(recorder.takenRecordedData(notStored: { _, _ in XCTFail("stored") })), "\(sampleRate)")
            XCTAssertEqual(voice.path, path)
            XCTAssertEqual(voice.duration, 1, accuracy: 0.001)
            XCTAssertGreaterThan(try XCTUnwrap(voice.waveform).count, 0)
            let file = try Data(contentsOf: URL(fileURLWithPath: path))
            XCTAssertEqual(file.prefix(4), Data("OggS".utf8))
            XCTAssertNotNil(file.range(of: Data("OpusHead".utf8), in: 0 ..< 64))
            XCTAssertLessThan(file.count, 8000, "30 kbit/s, not raw sound")
            let played = try samples(in: path)
            XCTAssertEqual(Double(played.count) / 48000, 1, accuracy: 0.001)
            XCTAssertGreaterThan(strength(played[4800 ..< 43200], 440), 7000)
            XCTAssertLessThan(strength(played[4800 ..< 43200], 1000), 100)
        }
    }

    func testPauseTrimAndGoingOnGiveOneMessage() throws {
        let path = temporaryPath(), recorder = started(path)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        recorder.pause()
        XCTAssertEqual(try XCTUnwrap(first(recorder.previewData())).duration, 1, accuracy: 0.001)
        XCTAssertTrue(first(recorder.applyTrim(0.25 ..< 0.75)))
        recorder.resume()
        _ = first(recorder.previewData())
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
        devices.opened[1].playTone(seconds: 0.5, amplitude: 8000)
        let voice = try XCTUnwrap(first(recorder.takenRecordedData(notStored: { _, _ in XCTFail("stored") })))
        XCTAssertEqual(voice.duration, 1, accuracy: 0.001)
        XCTAssertEqual(try samples(in: path).count, 48000)
        XCTAssertNotNil(voice.waveform)
    }

    func testLiveDictationHearsWhatIsRecorded() throws {
        let recorder = started(temporaryPath()), id = UUID()
        devices.opened[0].playTone(seconds: 0.2, amplitude: 8000)
        var heard = Data()
        XCTAssertFalse(try XCTUnwrap(first(recorder.beginPCMTap(id: id) { heard.append($0) })).isEmpty)
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        heard.append(first(recorder.finishPCMTap(id: id)))
        XCTAssertEqual(Double(heard.count) / 96000, 1, accuracy: 0.021)
    }

    func testAMicrophoneThatGoesAwayLeavesAMessageOfWhatWasSaid() throws {
        let path = temporaryPath(), recorder = started(path)
        var states: [AudioRecordingState] = []
        devices.opened[0].playTone(seconds: 1, amplitude: 8000)
        devices.unplug("a")
        recorder.recordingState.start(next: { states.append($0) }).dispose()
        guard case let .interrupted(problem, duration)? = states.last else { return XCTFail("\(states)") }
        XCTAssertEqual(problem, .microphone)
        XCTAssertEqual(duration, 1, accuracy: 0.021)
        recorder.resume()
        XCTAssertEqual(try XCTUnwrap(first(recorder.previewData())).duration, 1, accuracy: 0.021)
        XCTAssertTrue(first(recorder.applyTrim(0.25 ..< 0.75)))
        let voice = try XCTUnwrap(first(recorder.takenRecordedData(notStored: { _, _ in XCTFail("stored") })))
        XCTAssertGreaterThan(voice.duration, 0.499)
        XCTAssertEqual(Double(try samples(in: path).count) / 48000, voice.duration, accuracy: 0.001)
    }
}
#endif
