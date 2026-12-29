import Foundation
import PlatformServices
@testable import VoiceRecording
import XCTest

final class VoiceRecorderMicrophoneTests: VoiceRecordingTestCase {
    private var devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])

    private func makeRecorder() -> VoiceRecorder {
        try? FileManager.default.removeItem(atPath: path("voice"))
        return recorder("voice", devices: devices)
    }

    private var duration: Double {
        switch states.last {
        case let .paused(duration), let .recording(duration, _), let .interrupted(_, duration): return duration
        case nil: return -1
        }
    }

    private var isRecording: Bool {
        if case .recording = states.last { return true }
        return false
    }

    func testASecondOfSoundLastsASecondAtEveryMicrophoneRate() {
        for sampleRate in [16000, 24000, 44100, 48000, 96000] {
            devices = HeadlessCaptureDevices(microphones: devices.microphones)
            devices.sampleRate = sampleRate
            let recorder = makeRecorder()
            recorder.start()
            XCTAssertTrue(isRecording)
            devices.opened[0].playTone(seconds: 1, amplitude: 8000)
            recorder.pause()
            XCTAssertEqual(duration, 1, accuracy: 0.061, "\(sampleRate)")
            XCTAssertEqual(levels.max() ?? 0, 2, accuracy: 0.01, "\(sampleRate)")
        }
    }

    func testPausingStopsTheMicrophoneAndResumingOpensAnotherOne() {
        let recorder = makeRecorder()
        recorder.start()
        XCTAssertEqual(devices.opened.map(\.isStopped), [false])
        recorder.pause()
        XCTAssertFalse(isRecording)
        XCTAssertEqual(devices.opened.map(\.isStopped), [true])
        recorder.resume()
        XCTAssertTrue(isRecording)
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, false])
        devices.opened[1].playTone(seconds: 1)
        XCTAssertNotNil(recorder.takeData())
        XCTAssertEqual(devices.opened.map(\.isStopped), [true, true])
    }

    func testAnUnpluggedMicrophonePausesAndKeepsWhatWasSaid() {
        let recorder = makeRecorder()
        recorder.start()
        devices.opened[0].playTone(seconds: 0.5)
        devices.unplug("a")
        XCTAssertFalse(isRecording)
        XCTAssertEqual(duration, 0.5, accuracy: 0.061)
        XCTAssertEqual(states.last, .interrupted(.microphone, duration: duration))
        states = []
        recorder.resume()
        XCTAssertEqual(states, [.interrupted(.microphone, duration: duration)])
        devices.microphones = [HeadlessMicrophoneInput(uniqueID: "b")]
        recorder.resume()
        XCTAssertTrue(isRecording)
        devices.opened[1].playTone(seconds: 0.5)
        XCTAssertEqual(recorder.takeData()?.duration ?? 0, 1, accuracy: 0.121)
    }

    func testANewDefaultMicrophoneDoesNotInterruptTheRecording() {
        devices.microphones.append(HeadlessMicrophoneInput(uniqueID: "b"))
        let recorder = makeRecorder()
        recorder.start()
        devices.makeDefault("b")
        devices.opened[0].playTone(seconds: 0.5)
        XCTAssertTrue(isRecording)
        XCTAssertEqual(devices.opened.count, 1)
        XCTAssertEqual(recorder.takeData()?.duration ?? 0, 0.5, accuracy: 0.061)
    }

    func testDiscardingStopsTheMicrophoneAndRemovesTheFile() {
        let recorder = makeRecorder()
        recorder.start()
        devices.opened[0].playTone(seconds: 0.5)
        recorder.discard()
        XCTAssertEqual(devices.opened.map(\.isStopped), [true])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("voice")))
    }

    func testDictationHearsTheMicrophone() {
        let recorder = makeRecorder()
        recorder.start()
        devices.opened[0].playTone(seconds: 0.3)
        var heard = Data()
        let id = UUID()
        XCTAssertFalse(recorder.beginPCMTap(id: id) { heard.append($0) }.isEmpty)
        devices.opened[0].playTone(seconds: 0.6)
        heard.append(recorder.endPCMTap(id: id))
        XCTAssertEqual(Double(heard.count) / 96000, 0.6, accuracy: 0.061)
    }

    func testTheRecorderDoesNotKeepItselfAliveThroughTheMicrophone() {
        var recorder: VoiceRecorder? = makeRecorder()
        weak var released = recorder
        recorder?.start()
        recorder = nil
        XCTAssertNil(released)
        XCTAssertEqual(devices.opened.map(\.isStopped), [true])
    }

    func testAMissingMicrophoneIsNamedInsteadOfRecording() {
        devices = HeadlessCaptureDevices()
        makeRecorder().start()
        XCTAssertEqual(states, [.interrupted(.microphone, duration: 0)])
    }

    func testADeniedPermissionIsNamedInsteadOfRecording() {
        devices.isMicrophoneDenied = true
        makeRecorder().start()
        XCTAssertEqual(states, [.interrupted(.microphoneDenied, duration: 0)])
    }

    func testSoundThatArrivesWhilePausedIsDropped() {
        let voice = makeRecorder()
        voice.receive(.sound([UInt8](repeating: 1, count: 3840)))
        XCTAssertEqual(states, [])
        XCTAssertEqual(voice.takeData()?.duration, 0)
    }
}
