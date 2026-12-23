import PlatformServices
import XCTest

private final class VirtualCamera: PlatformCaptureInput {
    let uniqueID = "virtual", localizedName = "Virtual camera"
    let isConnected = true, isSuspended = false, capturesVideo = true, capturesMuxedMedia = false
}

final class PlatformCaptureDevicesTests: XCTestCase {
    func testAPreviewIsNotMirroredUnlessThePlatformAsksForIt() {
        XCTAssertFalse(VirtualCamera().mirrorsPreview)
    }

    func testWithoutAProviderThereAreNoDevices() {
        let platform = Platform.headless(), devices = platform.captureDevices
        XCTAssertTrue(devices.cameras(includingMuxed: true).isEmpty)
        XCTAssertTrue(devices.microphones.isEmpty)
        XCTAssertNil(devices.defaultCamera)
        XCTAssertNil(devices.defaultMicrophone)
        XCTAssertEqual(devices.audioOutputs, [])
        XCTAssertEqual(devices.defaultAudioOutputID, "")
        XCTAssertNil(platform.sounds.repeatingSound(contentsOf: URL(fileURLWithPath: "/ring.m4a"), repeats: -1))
    }

    func testWithoutAProviderThePhotoPickerAnswersWithNothing() {
        var answers: [Int] = []
        XCTAssertNil(Platform.headless().filePanels.choosePhotos(limit: 10, in: self) { answers.append($0.count) })
        XCTAssertEqual(answers, [0])
    }
}
