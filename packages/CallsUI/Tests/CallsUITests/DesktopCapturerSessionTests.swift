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

private final class PictureLayer: SimpleLayer, PlatformVideoSurface {
    func setAspectFill(_ fill: Bool) { contentsGravity = fill ? .resizeAspectFill : .resizeAspect }
    func show(_ frame: PlatformVideoFrame) { contents = "picture" }
    func clear() { contents = nil }
}

private final class TestPreview: PlatformSharePreview {
    let content: AnyObject = LoomHostView(frame: .zero)

    func setRunning(_ running: Bool) {}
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

        let preview = try XCTUnwrap(lists.windows[0].preview(size: CGSize(width: 270, height: 180), framesPerSecond: 0.5, showsCursor: false))
        XCTAssertTrue(preview === sharing.shown)
        XCTAssertEqual(sharing.asked["window-7"], PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: false))
        XCTAssertNil(lists.windows[1].preview(size: CGSize(width: 270, height: 180), framesPerSecond: 24, showsCursor: true))
    }

    func testSettingsPreviewNeedsAKnownCamera() {
        XCTAssertNil(DesktopCaptureCameraLayer(settingsDeviceID: "missing-\(UUID().uuidString)"))
    }

    func testThePickerShowsTheCameraWhileItsWindowIsVisible() throws {
        let previous = Platform.current, devices = HeadlessCaptureDevices(), camera = try XCTUnwrap(HeadlessCameraSession(width: 4, height: 2))
        devices.cameras = [TestCamera()]
        Platform.install(Platform.headless(captureDevices: devices, cameraSession: { _, _ in camera }))
        Platform.makeCameraSurface = { PictureLayer() }
        defer {
            Platform.makeCameraSurface = nil
            Platform.install(previous)
        }
        let window = ValuePromise<Bool>(false, ignoreRepeated: true)
        let picker = try XCTUnwrap(DesktopCaptureCameraLayer(cameraID: "test-camera", fills: false, visibility: window.get(), startDelay: 0))
        let layer = try XCTUnwrap(picker.nativeContent as? SimpleLayer)
        XCTAssertEqual(layer.contentsGravity, .resizeAspect)
        picker.setPlayable(true)

        for (time, isVisible) in [false, true, false].enumerated() {
            window.set(isVisible)
            camera.tick(timestampNanoseconds: Int64(time))
            XCTAssertEqual(layer.contents != nil, isVisible)
        }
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
        var selection: (camera: String, previewStopped: Bool)?, microphone: Bool?
        session.complete(.record(["id": .string("camera:test-camera"), "microphone": .bool(true)])) { source, isOn in
            microphone = isOn
            source.deliver { source in
                if case let .camera(camera) = source { selection = (camera.uniqueKey(), previewStopped) }
                delivered.fulfill()
            }
        }
        XCTAssertEqual(microphone, true)
        XCTAssertNil(selection, "The call camera started while the preview was still stopping")

        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(selection?.camera, "test-camera")
        XCTAssertEqual(selection?.previewStopped, true)
    }
}
