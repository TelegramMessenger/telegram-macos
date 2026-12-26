import Foundation
import PlatformServices
@testable import VoiceRecording
import XCTest

final class VoiceRecorderStartFailureTests: VoiceRecordingTestCase {
    private func recorder(_ devices: HeadlessCaptureDevices) -> VoiceRecorder {
        VoiceRecorder(path: path("voice"), queue: .main, codec: codec, devices: devices, reportLevel: { self.levels.append($0) }, reportState: { self.states.append($0) })
    }

    func testAMissingMicrophoneIsNamedInsteadOfRecording() {
        recorder(HeadlessCaptureDevices()).start()
        XCTAssertEqual(states, [.interrupted(.microphone, duration: 0)])
    }

    func testADeniedPermissionIsNamedInsteadOfRecording() {
        let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")])
        devices.isMicrophoneDenied = true
        recorder(devices).start()
        XCTAssertEqual(states, [.interrupted(.microphoneDenied, duration: 0)])
    }

    func testSoundThatArrivesWhilePausedIsDropped() {
        let voice = recorder(HeadlessCaptureDevices())
        voice.receive(.sound([UInt8](repeating: 1, count: 3840)))
        XCTAssertEqual(states, [])
        XCTAssertEqual(voice.takeData()?.duration, 0)
    }
}
