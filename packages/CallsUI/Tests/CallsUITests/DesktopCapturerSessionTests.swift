import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import XCTest
@testable import CallsUI

private final class TestCamera: PlatformCaptureInput {
    let uniqueID = "test-camera", localizedName = "Test Camera"
    let isConnected = true, isSuspended = false, capturesVideo = true, capturesMuxedMedia = false
}

final class DesktopCapturerSessionTests: XCTestCase {
    func testSettingsPreviewNeedsAKnownCamera() {
        XCTAssertNil(DesktopCaptureCameraLayer(settingsDeviceID: "missing-\(UUID().uuidString)"))
    }

    func testTheMicrophoneSourceNamesItsStickerAndPlayback() {
        XCTAssertEqual(DesktopCapturerMicrophoneLayer.request("desktopCapturer:microphone:voice_chat_mute:play")?.sticker, "voice_chat_mute")
        XCTAssertEqual(DesktopCapturerMicrophoneLayer.request("desktopCapturer:microphone:voice_chat_mute:play")?.policy, .toEnd(from: 0))
        XCTAssertEqual(DesktopCapturerMicrophoneLayer.request("desktopCapturer:microphone:voice_chat_unmute:still")?.policy, .toEnd(from: .max))
        for source in ["desktopCapturer:microphone:star:play", "desktopCapturer:microphone:voice_chat_mute", "desktopCapturer:preview:voice_chat_mute:play"] {
            XCTAssertNil(DesktopCapturerMicrophoneLayer.request(source))
        }
    }

    func testTheCallCameraWaitsUntilThePickerPreviewHasStopped() {
        let folder = NSTemporaryDirectory() + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let accounts = AccountManager<TelegramAccountManagerTypes>(
            basePath: folder, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {})
        )
        let opened = expectation(description: "temporary databases opened")
        opened.expectedFulfillmentCount = 2
        for box in [accounts.mediaBox.storageBox, accounts.mediaBox.cacheStorageBox] {
            _ = (box.totalSize() |> take(1)).start(completed: { opened.fulfill() })
        }
        wait(for: [opened], timeout: 20)
        let session = DesktopCaptureSession(devices: DevicesContext(accounts), mode: .video)
        session.cameras = [CameraCaptureDevice(TestCamera())]

        var previewStopped = false
        Platform.current.captureDevices.afterCameraPreviewChanges { previewStopped = true }

        let delivered = expectation(description: "camera delivered")
        var selection: (camera: String, microphone: Bool, previewStopped: Bool)?
        session.complete(.record(["id": .string("camera:test-camera"), "microphone": .bool(true)])) { source, microphone in
            selection = (source.uniqueKey(), microphone, previewStopped)
            delivered.fulfill()
        }
        XCTAssertNil(selection, "The call camera started while the preview was still stopping")

        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(selection?.camera, "test-camera")
        XCTAssertEqual(selection?.microphone, true)
        XCTAssertEqual(selection?.previewStopped, true)
    }
}
