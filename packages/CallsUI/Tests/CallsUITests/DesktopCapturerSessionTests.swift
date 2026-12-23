import AVFoundation
import LoomCore
import ObjectiveC
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import XCTest
@testable import CallsUI

private final class TestCamera: AVCaptureDevice {
    static let shared = class_createInstance(TestCamera.self, 0) as! TestCamera
    override var uniqueID: String { "test-camera" }
    override var localizedName: String { "Test Camera" }
}

final class DesktopCapturerSessionTests: XCTestCase {
    func testSettingsPreviewNeedsAKnownCamera() {
        XCTAssertNil(DesktopCaptureCameraLayer(settingsDeviceID: "missing-\(UUID().uuidString)"))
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
        session.cameras = [CameraCaptureDevice(TestCamera.shared)]

        let queueBlocked = DispatchSemaphore(value: 0)
        let releaseQueue = DispatchSemaphore(value: 0)
        let preview = DesktopCaptureCameraPreview(input: nil, isMirrored: false, gravity: .resizeAspect)
        preview.setRunning(true)
        DesktopCaptureCameraPreview.queue.async {
            queueBlocked.signal()
            releaseQueue.wait()
        }
        XCTAssertEqual(queueBlocked.wait(timeout: .now() + 5), .success)
        preview.setRunning(false)
        let previewStopped = Atomic(value: false)
        DesktopCaptureCameraPreview.queue.async { _ = previewStopped.swap(true) }

        let delivered = expectation(description: "camera delivered")
        var selection: (camera: String, microphone: Bool, previewStopped: Bool)?
        session.complete(.record(["id": .string("camera:test-camera"), "microphone": .bool(true)])) { source, microphone in
            selection = (source.uniqueKey(), microphone, previewStopped.with { $0 })
            delivered.fulfill()
        }
        XCTAssertNil(selection, "The call camera started while the preview was still stopping")

        releaseQueue.signal()
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(selection?.camera, "test-camera")
        XCTAssertEqual(selection?.microphone, true)
        XCTAssertEqual(selection?.previewStopped, true)
    }
}
