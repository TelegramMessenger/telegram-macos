import Foundation
import PlatformServices
import SwiftSignalKit
@testable import MediaRecorder
import OnDeviceSpeech
import XCTest

private final class TestMicrophone: PlatformMicrophone {
    let sampleRate: Int
    let receive: ([UInt8]) -> Void
    private(set) var stops = 0

    init(sampleRate: Int, receive: @escaping ([UInt8]) -> Void) {
        (self.sampleRate, self.receive) = (sampleRate, receive)
    }

    func stop() { stops += 1 }
}

final class AudioRecorderMicrophoneTests: XCTestCase {
    private var microphones: [TestMicrophone] = []
    private var states: [AudioRecordingState] = []
    private var levels: [Float] = []
    private var disposables: [Disposable] = []
    private let path = NSTemporaryDirectory() + "microphone-\(UUID().uuidString).ogg"

    override func tearDown() {
        disposables.forEach { $0.dispose() }
        try? FileManager.default.removeItem(atPath: path)
    }

    private func makeRecorder(sampleRate: Int = 48000) -> ManagedAudioRecorderContext {
        XCTAssertTrue(Thread.isMainThread)
        let recordingState = ValuePromise<AudioRecordingState>(.paused(duration: 0.0), ignoreRepeated: false)
        let micLevel = ValuePromise<Float>(0.0, ignoreRepeated: false)
        disposables = [recordingState.get().start(next: { self.states.append($0) }), micLevel.get().start(next: { self.levels.append($0) })]
        return ManagedAudioRecorderContext(queue: Queue.mainQueue(), micLevel: micLevel, recordingState: recordingState, liveUploading: nil, dataItem: DataItem(path: path)) { queue, receive in
            XCTAssertTrue(queue === DispatchQueue.main)
            let microphone = TestMicrophone(sampleRate: sampleRate, receive: receive)
            self.microphones.append(microphone)
            return microphone
        }
    }

    private func tone(samples: Int, amplitude: Int16 = 8000) -> [UInt8] {
        (0 ..< samples).flatMap { index -> [UInt8] in
            let value = UInt16(bitPattern: index % 40 < 20 ? amplitude : -amplitude)
            return [UInt8(truncatingIfNeeded: value), UInt8(value >> 8)]
        }
    }

    private var duration: Double {
        switch states.last {
        case let .paused(duration), let .recording(duration, _): return duration
        case nil: return -1
        }
    }

    private var isRecording: Bool {
        if case .recording = states.last { return true }
        return false
    }

    func testASecondOfSoundLastsASecondAtEveryMicrophoneRate() throws {
        for sampleRate in [16000, 24000, 44100, 48000, 96000] {
            microphones = []
            let recorder = makeRecorder(sampleRate: sampleRate)
            recorder.start()
            XCTAssertTrue(isRecording)
            let second = tone(samples: sampleRate)
            for start in stride(from: 0, to: second.count, by: 1024) {
                try XCTUnwrap(microphones.first).receive(Array(second[start ..< min(start + 1024, second.count)]))
            }
            recorder.pause()
            XCTAssertEqual(duration, 1, accuracy: 0.061, "\(sampleRate)")
            XCTAssertEqual(levels.max() ?? 0, 2, accuracy: 0.01, "\(sampleRate)")
        }
    }

    func testPausingStopsTheMicrophoneAndResumingOpensAnotherOne() throws {
        let recorder = makeRecorder()
        recorder.start()
        XCTAssertEqual(microphones.map(\.stops), [0])
        recorder.pause()
        XCTAssertFalse(isRecording)
        XCTAssertEqual(microphones.map(\.stops), [1])
        recorder.resume()
        XCTAssertTrue(isRecording)
        XCTAssertEqual(microphones.map(\.stops), [1, 0])
        microphones[1].receive(tone(samples: 48000))
        XCTAssertNotNil(recorder.takeData())
        XCTAssertEqual(microphones.map(\.stops), [1, 1])
    }

    func testSoundThatArrivesAfterAPauseIsDropped() throws {
        let recorder = makeRecorder()
        recorder.start()
        microphones[0].receive(tone(samples: 24000))
        recorder.pause()
        let (paused, count) = (duration, states.count)
        XCTAssertGreaterThan(paused, 0.4)
        microphones[0].receive(tone(samples: 24000))
        XCTAssertEqual(states.count, count)
        XCTAssertEqual(try XCTUnwrap(recorder.takeData()).duration, paused, accuracy: 0.061)
    }

    func testDiscardingStopsTheMicrophoneAndRemovesTheFile() {
        let recorder = makeRecorder()
        recorder.start()
        microphones[0].receive(tone(samples: 24000))
        recorder.discard()
        XCTAssertEqual(microphones.map(\.stops), [1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testTheRecorderDoesNotKeepItselfAliveThroughTheMicrophone() {
        var recorder: ManagedAudioRecorderContext? = makeRecorder()
        weak var released = recorder
        recorder?.start()
        recorder = nil
        XCTAssertNil(released)
        XCTAssertEqual(microphones.map(\.stops), [1])
    }
}
