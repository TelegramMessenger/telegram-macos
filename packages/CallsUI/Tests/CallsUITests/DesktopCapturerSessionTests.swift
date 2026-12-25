import LoomCore
import LoomUI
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

private final class TestPreview: PlatformSharePreview {
    let content: AnyObject = LoomHostView(frame: .zero)
    var running: [Bool] = []

    func setRunning(_ running: Bool) { self.running.append(running) }
}

private final class TestSharing: PlatformScreenSharing {
    let shown = TestPreview()
    var asked: [String: PlatformSharePreviewSettings] = [:]

    func sources() -> [PlatformShareSource] {
        [("window-7", .window, "Notes"), ("screen-0", .screen, "Screen 1"), ("window-9", .window, "Music")].map { id, kind, title in
            PlatformShareSource(id: id, kind: kind, title: title, pixelWidth: 640, pixelHeight: 480)
        }
    }

    func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation { PlatformBlockObservation {} }

    func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? {
        asked[id] = settings
        return id == "window-7" ? shown : nil
    }
}

final class DesktopCapturerSessionTests: XCTestCase {
    func testThePickerListsAndPreviewsTheSourcesOfThePlatform() throws {
        let sharing = TestSharing()
        let lists = DesktopCaptureSources(sharing: sharing).lists()
        XCTAssertEqual(lists.screens.map(\.title), ["Screen 1"])
        XCTAssertEqual(lists.windows.map(\.title), ["Notes", "Music"])
        XCTAssertEqual(lists.windows.map(\.deviceId), ["window-7", "window-9"])
        XCTAssertTrue(DesktopCaptureSelection.desktop(lists.screens[0]).isScreencast)

        let preview = try XCTUnwrap(lists.windows[0].preview(CGSize(width: 270, height: 180), 0.5, false))
        XCTAssertTrue(preview.host === sharing.shown.content)
        XCTAssertEqual(sharing.asked["window-7"], PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false))
        preview.start()
        preview.stop()
        XCTAssertEqual(sharing.shown.running, [true, false])
        XCTAssertNil(lists.windows[1].preview(CGSize(width: 270, height: 180), 24, true))
    }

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
            if case let .camera(camera) = source { selection = (camera.uniqueKey(), microphone, previewStopped) }
            delivered.fulfill()
        }
        XCTAssertNil(selection, "The call camera started while the preview was still stopping")

        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(selection?.camera, "test-camera")
        XCTAssertEqual(selection?.microphone, true)
        XCTAssertEqual(selection?.previewStopped, true)
    }
}
