import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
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

private final class TestSharing: PlatformScreenSharing, PlatformScreens {
    let shown = TestPreview(), ticks = ValuePipe<Void>()
    var asked: [String: PlatformSharePreviewSettings] = [:], queries: [String] = []
    let main: PlatformScreen? = nil, all: [PlatformScreen] = []
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func requestCaptureAccess() -> Bool { true }
    var captureAvailable: Bool {
        queries.append("access")
        return true
    }
    func advance(_ seconds: Int) { for _ in 0 ..< seconds { ticks.putNext(()) } }

    func sources() -> [PlatformShareSource] {
        queries.append("list")
        return [("window-7", .window, "Notes"), ("screen-0", .screen, "Screen 1"), ("window-9", .window, "Music")].map { id, kind, title in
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
        let size = CGSize(width: 108, height: 72)
        let tile = try XCTUnwrap(DesktopCapturerNativePreview(source: lists.windows[0], size: size, tile: true, visibility: .never()))
        XCTAssertTrue(tile.clipsToScrollViewport && !tile.followsAncestorOpacity)
        XCTAssertEqual(sharing.asked["window-7"], PlatformSharePreviewSettings(maximumWidth: 108, maximumHeight: 72, framesPerSecond: 0.5, showsCursor: false))
        let full = try XCTUnwrap(DesktopCapturerNativePreview(source: lists.windows[0], size: size, tile: false, visibility: .never()))
        XCTAssertTrue(full.followsAncestorOpacity && !full.clipsToScrollViewport)
        XCTAssertEqual(sharing.asked["window-7"], PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 24, showsCursor: true))
        XCTAssertNil(lists.windows[1].preview(size: CGSize(width: 270, height: 180), framesPerSecond: 24, showsCursor: true))
    }

    func testThePickerShowsTheCameraWhileItsWindowIsVisible() throws {
        XCTAssertNil(DesktopCaptureCameraLayer(cameraID: "missing-\(UUID().uuidString)", mirrored: true))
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

        var settings: DesktopCaptureCameraLayer? = try XCTUnwrap(DesktopCaptureCameraLayer(cameraID: "test-camera", mirrored: true))
        let preview = try XCTUnwrap(settings?.nativeContent as? SimpleLayer)
        XCTAssertTrue(settings?.playsMedia == true && settings?.playsInBackgroundWindow == true && preview.contentsGravity == .resizeAspectFill)
        for (step, playable) in ([nil, true, false, true, nil] as [Bool?]).enumerated() {
            if step == 4 { settings = nil } else if let playable { settings?.setPlayable(playable) }
            camera.tick(timestampNanoseconds: Int64(step + 3))
            XCTAssertEqual(preview.contents != nil, playable == true)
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
        let session = DesktopCaptureSession(mode: .video)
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

    func testPickerPollsOnlyWhileExposed() {
        let usual = Platform.current, sharing = TestSharing(), visible = ValuePromise(false)
        Platform.install(Platform.headless(screens: sharing, screenSharing: sharing))
        defer { Platform.install(usual) }
        weak var released: DesktopCaptureSession?
        withExtendedLifetime(DesktopCaptureSession(mode: .screencast)) { session in
            released = session
            var ready: Value?
            session.start(devices: .never(), exposure: visible.get(), wait: { sharing.ticks.signal() |> take(Int($0)) |> ignoreValues }) {
                if case let .record(data) = $0 { ready = data["ready"] }
            }
            XCTAssertEqual(ready, false)
            XCTAssertTrue(sharing.queries.isEmpty)
            for _ in 0 ..< 20 {
                visible.set(true)
                XCTAssertEqual(ready, true)
                XCTAssertEqual(sharing.queries, ["list", "access"])
                sharing.advance(5)
                XCTAssertEqual(sharing.queries, ["list", "access", "list", "list", "access"])
                visible.set(false)
                sharing.queries.removeAll()
                sharing.advance(60)
                XCTAssertTrue(sharing.queries.isEmpty)
            }
        }
        sharing.advance(60)
        XCTAssertTrue(released == nil && sharing.queries.isEmpty)
    }
}
