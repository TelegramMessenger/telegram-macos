import Foundation
import PlatformServices
import SwiftSignalKit
@testable import MediaRecorder
import OnDeviceSpeech
import XCTest

final class AudioRecorderStartFailureTests: XCTestCase {
    private func states(_ devices: HeadlessCaptureDevices) -> [AudioRecordingState] {
        XCTAssertTrue(Thread.isMainThread)
        let recordingState = ValuePromise<AudioRecordingState>(.paused(duration: 0.0), ignoreRepeated: false)
        var states: [AudioRecordingState] = []
        let disposable = recordingState.get().start(next: { states.append($0) })
        defer { disposable.dispose() }
        let path = NSTemporaryDirectory() + "start-failure-\(UUID().uuidString).ogg"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let context = ManagedAudioRecorderContext(queue: Queue.mainQueue(), micLevel: ValuePromise<Float>(0.0), recordingState: recordingState, liveUploading: nil, dataItem: DataItem(path: path), devices: devices)
        context.start()
        return states
    }

    func testAMissingMicrophoneReportsPausedInsteadOfRecording() {
        XCTAssertEqual(states(HeadlessCaptureDevices()), [.paused(duration: 0), .paused(duration: 0)])
    }

    func testADeniedPermissionReportsPausedInsteadOfRecording() {
        let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
        devices.isMicrophoneDenied = true
        XCTAssertEqual(states(devices), [.paused(duration: 0), .paused(duration: 0)])
    }
}
