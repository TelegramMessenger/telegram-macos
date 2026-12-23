import PlatformServices
import XCTest

final class PlatformCaptureDevicesTests: XCTestCase {
    func testWithoutAProviderThereAreNoDevices() {
        let platform = Platform.headless(), devices = platform.captureDevices
        XCTAssertTrue(devices.cameras(includingMuxed: true).isEmpty)
        XCTAssertTrue(devices.microphones.isEmpty)
        XCTAssertNil(devices.defaultCamera)
        XCTAssertNil(devices.defaultMicrophone)
        XCTAssertEqual(devices.audioOutputs, [])
        XCTAssertEqual(devices.defaultAudioOutputID, "")
        XCTAssertNil(devices.cameraPreview(uniqueID: "camera", mirrored: true, fills: true))
        XCTAssertThrowsError(try devices.startMicrophone(uniqueID: nil, on: .main) { _ in XCTFail() }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .unavailable) }
        let reported = expectation(description: "preview changes reported")
        devices.afterCameraPreviewChanges { reported.fulfill() }
        wait(for: [reported], timeout: 5)
        XCTAssertNil(platform.sounds.repeatingSound(contentsOf: URL(fileURLWithPath: "/ring.m4a"), repeats: -1))
    }

    func testWithoutAProviderThePhotoPickerAnswersWithNothing() {
        var answers: [Int] = []
        XCTAssertNil(Platform.headless().filePanels.choosePhotos(limit: 10, in: self) { answers.append($0.count) })
        XCTAssertEqual(answers, [0])
    }
}
