import AudioToolbox
import SwiftSignalKit
@testable import MediaRecorderUI
import TelegramMedia
import XCTest

final class AudioRecorderStartFailureTests: XCTestCase {
    private func startRecorder(with audioUnit: AudioUnit?) -> [AudioRecordingState] {
        XCTAssertTrue(Thread.isMainThread)
        let recordingState = ValuePromise<AudioRecordingState>(.paused(duration: 0.0), ignoreRepeated: false)
        var states: [AudioRecordingState] = []
        let disposable = recordingState.get().start(next: { states.append($0) })
        defer { disposable.dispose() }
        let path = NSTemporaryDirectory() + "start-failure-\(UUID().uuidString).ogg"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let context = ManagedAudioRecorderContext(queue: Queue.mainQueue(), micLevel: ValuePromise<Float>(0.0), recordingState: recordingState, liveUploading: nil, dataItem: DataItem(path: path))
        context.start(with: audioUnit)
        return states
    }

    private func isRecording(_ state: AudioRecordingState) -> Bool {
        if case .recording = state {
            return true
        }
        return false
    }

    func testFailedSetupReportsPausedInsteadOfRecording() {
        let states = startRecorder(with: nil)
        XCTAssertFalse(states.contains(where: isRecording))
        XCTAssertEqual(states.last, .paused(duration: 0))
    }

    func testFailedAudioUnitStartReportsPausedInsteadOfRecording() {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            return XCTFail()
        }
        var audioUnit: AudioUnit?
        XCTAssertEqual(AudioComponentInstanceNew(component, &audioUnit), noErr)
        let states = startRecorder(with: audioUnit)
        XCTAssertFalse(states.contains(where: isRecording))
        XCTAssertEqual(states.last, .paused(duration: 0))
    }
}
