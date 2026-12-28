import XCTest
import PlatformServices
import TelegramUtils
import SwiftSignalKit
@testable import StoryCreation

private final class FakeStoryCamera: PlatformStoryCamera {
    let previewLayer: AnyObject = NSObject()
    let captureSession: AnyObject = NSObject()
    var isRunning = true
    var hasVideoInput = true
    var canSwitch = true
    var alternateDeviceID: String? = "alternate"
    var hasActivePhotoConnection = true
    var hasPhotoVideoConnection = true
    var onRuntimeError: (() -> Void)?
    var configured = false
    var switched = false
    var started = false
    var stopped = false
    var photoData: Data?

    func configure(preferredDeviceID: String?, allowsAudio: Bool, recordsVideoNote: Bool, installRecorder: () -> Void) {
        configured = true
        installRecorder()
    }

    func startRunning() -> Bool { started = true; isRunning = true; return true }
    func stopRunning() { stopped = true; isRunning = false }
    func switchInput() { switched = true }
    func ensureAudioInput(allowsAudio: Bool) {}
    func capturePhoto(_ completion: @escaping (Data?) -> Void) { completion(photoData) }
}

final class FakeRecorder: PlatformCameraVideoRecorder {
    var hasVideoConnection = true
    var onStarted: (() -> Void)?
    var onFinished: ((URL?, Double) -> Void)?
    var installed = false
    var recorded = false
    var stopped = false
    var cancelled = false
    var onRecord: ((Double) -> Void)?
    var onStop: (() -> Void)?

    func install(in session: AnyObject, allowsAudio: Bool) { installed = true }
    func record(maximumDuration: Double) { recorded = true; onRecord?(maximumDuration) }
    func stop() { stopped = true; onStop?() }
    func cancel() { cancelled = true }
}

final class StoryCreationCameraTests: XCTestCase {
    @discardableResult
    private func readiness(_ camera: StoryCreationCamera, expected: Bool = true, trigger: (() -> Void)? = nil) throws -> StoryCreationCamera.Capabilities {
        let ready = expectation(description: "camera ready: \(expected)")
        var capabilities: StoryCreationCamera.Capabilities?
        camera.onReady = { value, reported in
            XCTAssertEqual(value, expected)
            capabilities = reported
            ready.fulfill()
        }
        (trigger ?? camera.start)()
        wait(for: [ready], timeout: 2)
        camera.onReady = nil
        return try XCTUnwrap(capabilities)
    }

    func testUnavailableCameraAndUnsupportedRecorderDoNotStart() throws {
        let idle = FakeRecorder()
        idle.hasVideoConnection = false
        let cases: [(FakeStoryCamera?, FakeRecorder?, Bool)] = [
            (nil, nil, false),
            (FakeStoryCamera(), nil, true),
            (FakeStoryCamera(), idle, true),
            (FakeStoryCamera(), idle, false)
        ]
        for (platform, recorder, recordsVideoNote) in cases {
            let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, recordsVideoNote: recordsVideoNote)
            let capabilities = try readiness(camera, expected: false)
            XCTAssertFalse(platform?.started == true)
            XCTAssertEqual(capabilities.canSwitch, platform?.canSwitch ?? false)
        }
    }

    func testPhotoCaptureWithAndWithoutARecorder() throws {
        for (recorder, bytes) in [(FakeRecorder?.none, Data([4, 5])), (FakeRecorder(), Data([1, 2, 3]))] {
            let platform = FakeStoryCamera()
            platform.photoData = bytes
            let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder)
            let photo = expectation(description: "photo")
            camera.onCapture = { result in
                guard case let .photo(file) = result else { return XCTFail("no photo") }
                XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
                XCTAssertEqual(try? Data(contentsOf: file.url), bytes)
                try? FileManager.default.removeItem(at: file.url)
                photo.fulfill()
            }
            try readiness(camera)
            camera.photo()
            wait(for: [photo], timeout: 2)

            let rejected = expectation(description: recorder == nil ? "no recorder" : "no photo data")
            camera.onCapture = { XCTAssertNil($0); rejected.fulfill() }
            if recorder != nil { platform.photoData = nil }
            if recorder == nil { camera.record() } else { camera.photo() }
            wait(for: [rejected], timeout: 2)
            camera.stop()
        }
    }

    func testStartCapabilitiesAndSwitch() throws {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder)
        let switched = expectation(description: "switched")
        camera.onSwitchCompleted = { switched.fulfill() }
        let capabilities = try readiness(camera)
        XCTAssertTrue(capabilities.canSwitch)
        XCTAssertEqual(capabilities.alternateDeviceID, "alternate")
        camera.setPreviewPaused(true)
        camera.setPreviewPaused(false)
        camera.switchDevice()
        wait(for: [switched], timeout: 2)
        XCTAssertTrue(platform.configured)
        XCTAssertTrue(platform.started)
        XCTAssertTrue(platform.switched)
        XCTAssertTrue(recorder.installed)
    }

    func testRuntimeErrorReportsNotReady() throws {
        let platform = FakeStoryCamera()
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: FakeRecorder())
        platform.isRunning = false
        try readiness(camera, expected: false) { platform.onRuntimeError?() }
    }

    func testHeadlessOperationsDoNotCapture() {
        let camera = StoryCreationCamera(platformCamera: nil, videoRecorder: nil)
        let captured = expectation(description: "captured")
        captured.expectedFulfillmentCount = 2
        let switched = expectation(description: "switched")
        camera.onCapture = { XCTAssertNil($0); captured.fulfill() }
        camera.onSwitchCompleted = { switched.fulfill() }
        camera.start()
        camera.switchDevice()
        camera.photo()
        camera.record()
        wait(for: [captured], timeout: 2)
        wait(for: [switched], timeout: 2)
        camera.stop()
    }

    func testRecordingSwitchAccumulatesSegmentsAndZoom() throws {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let queue = Queue(name: "StoryCreationCameraTests")
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, queue: queue)
        let started1 = expectation(description: "started1")
        let started2 = expectation(description: "started2")
        let captured = expectation(description: "captured")
        var startedElapsed: [Double] = []
        camera.onRecordingStarted = { _, elapsed in
            startedElapsed.append(elapsed)
            if startedElapsed.count == 1 { XCTAssertEqual(elapsed, 0, accuracy: 0.01); started1.fulfill() }
            if startedElapsed.count == 2 { XCTAssertEqual(elapsed, 0.3, accuracy: 0.01); started2.fulfill() }
        }
        camera.onCapture = { result in
            guard case let .video(segments) = result else { return }
            XCTAssertEqual(segments.count, 2)
            XCTAssertTrue(segments[0].zoom.needsRendering)
            XCTAssertEqual(startedElapsed.count, 2)
            XCTAssertEqual(startedElapsed[1], 0.3, accuracy: 0.01)
            captured.fulfill()
        }
        try readiness(camera)
        var segment = 0
        recorder.onRecord = { _ in recorder.onStarted?() }
        recorder.onStop = {
            segment += 1
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            FileManager.default.createFile(atPath: url.path, contents: Data())
            recorder.onFinished?(url, segment == 1 ? 0.3 : 0.4)
        }
        camera.record(zoom: 1)
        wait(for: [started1], timeout: 2)
        camera.updateRecordingZoom(2, at: ProcessInfo.processInfo.systemUptime + 0.5)
        camera.switchDevice()
        wait(for: [started2], timeout: 2)
        camera.stopRecording()
        wait(for: [captured], timeout: 2)
        XCTAssertTrue(platform.switched)
    }

    func testStopRecordingAndStopCancel() throws {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let queue = Queue(name: "StoryCreationCameraStopTests")
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, queue: queue)
        try readiness(camera)
        camera.record()
        camera.stopRecording()
        camera.stop()
        queue.sync {}
        XCTAssertTrue(recorder.stopped)
        XCTAssertTrue(recorder.cancelled)
        XCTAssertTrue(platform.stopped)
    }
}
