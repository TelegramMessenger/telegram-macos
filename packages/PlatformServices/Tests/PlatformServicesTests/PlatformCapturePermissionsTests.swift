import PlatformServices
import XCTest

final class PlatformCapturePermissionsTests: XCTestCase {
    func testARefusedRecordingLeadsToThePageOfWhatWasRefused() {
        let permissions = HeadlessCapturePermissions()
        let expected: [(video: PlatformPermissionStatus, audio: PlatformPermissionStatus, page: PlatformSettingsPage)] = [
            (.denied, .granted, .camera), (.undetermined, .granted, .camera), (.denied, .denied, .camera), (.granted, .denied, .microphone),
        ]
        for (video, audio, page) in expected {
            permissions.statuses = [.video: video, .audio: audio]
            XCTAssertEqual(permissions.settingsPage(refused: [.video, .audio]), page)
            XCTAssertEqual(permissions.settingsPage(refused: [.audio]), .microphone)
        }
    }

    func testWithoutAProviderNothingIsAllowed() {
        let permissions = HeadlessCapturePermissions(), answered = expectation(description: "answered")
        answered.expectedFulfillmentCount = 2
        for device in [PlatformCaptureDevice.audio, .video] {
            XCTAssertEqual(permissions.status(of: device), .denied)
            permissions.request(device) { granted in
                XCTAssertFalse(granted)
                answered.fulfill()
            }
        }
        wait(for: [answered], timeout: 5)
    }

    func testEachDeviceHasItsOwnAnswer() {
        let permissions = HeadlessCapturePermissions(statuses: [.audio: .granted, .video: .undetermined]), answered = expectation(description: "answered")
        var answers: [Bool] = []
        permissions.request(.audio) { answers.append($0) }
        permissions.request(.video) {
            answers.append($0)
            answered.fulfill()
        }
        XCTAssertEqual(answers, [])
        wait(for: [answered], timeout: 5)
        XCTAssertEqual(answers, [true, false])
    }
}
