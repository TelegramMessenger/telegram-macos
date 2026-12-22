import PlatformServices
import XCTest

final class PlatformCapturePermissionsTests: XCTestCase {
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
