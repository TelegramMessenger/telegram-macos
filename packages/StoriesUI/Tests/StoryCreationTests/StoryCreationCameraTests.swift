import XCTest
import PlatformServices
import TelegramUtils
import SwiftSignalKit
@testable import StoryCreation

private final class FakeObject {}

private final class FakeStoryCamera: PlatformStoryCamera {
    let previewLayer: AnyObject = FakeObject()
    let captureSession: AnyObject = FakeObject()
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
    var previewPaused = false

    func configure(preferredDeviceID: String?, allowsAudio: Bool, recordsVideoNote: Bool, installRecorder: () -> Void) {
        configured = true
        installRecorder()
    }

    func startRunning() -> Bool { started = true; isRunning = true; return true }
    func stopRunning() { stopped = true; isRunning = false; previewPaused = true }
    func switchInput() { switched = true }
    func ensureAudioInput(allowsAudio: Bool) {}
    func capturePhoto(_ completion: @escaping (Data?) -> Void) { completion(photoData) }
}

private final class FakeRecorder: PlatformCameraVideoRecorder {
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
    func testHeadlessFallbackReportsUnavailable() {
        let camera = StoryCreationCamera(platformCamera: nil, videoRecorder: nil)
        let ready = expectation(description: "ready")
        var readyDelivered = false
        camera.onReady = { value, capabilities in
            guard !readyDelivered else { return }
            readyDelivered = true
            XCTAssertFalse(value)
            XCTAssertFalse(capabilities.canSwitch)
            ready.fulfill()
        }
        camera.start()
        wait(for: [ready], timeout: 2)
        camera.onReady = nil
    }

    func testCameraWithoutARecorderOpensForPhotosAndRefusesVideo() {
        let platform = FakeStoryCamera()
        platform.photoData = Data([4, 5])
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: nil)
        let ready = expectation(description: "ready")
        let photo = expectation(description: "photo")
        let video = expectation(description: "video")
        camera.onReady = { value, _ in XCTAssertTrue(value); ready.fulfill() }
        camera.start()
        wait(for: [ready], timeout: 2)
        camera.onCapture = { result in
            guard case let .photo(file) = result else { return XCTFail("no photo") }
            XCTAssertEqual(try? Data(contentsOf: file.url), Data([4, 5]))
            photo.fulfill()
        }
        camera.photo()
        wait(for: [photo], timeout: 2)
        camera.onCapture = { XCTAssertNil($0); video.fulfill() }
        camera.record()
        wait(for: [video], timeout: 2)
        camera.stop()
    }

    func testCameraStaysClosedWhenAVideoNoteCannotBeRecorded() {
        let idle = FakeRecorder()
        idle.hasVideoConnection = false
        for (recorder, recordsVideoNote) in [(nil, true), (idle, true), (idle, false)] as [(FakeRecorder?, Bool)] {
            let platform = FakeStoryCamera()
            let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, recordsVideoNote: recordsVideoNote)
            let answered = expectation(description: "answered")
            camera.onReady = { value, _ in XCTAssertFalse(value); answered.fulfill() }
            camera.start()
            wait(for: [answered], timeout: 2)
            XCTAssertFalse(platform.started)
        }
    }

    func testStartCapabilitiesAndSwitch() {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder)
        let ready = expectation(description: "ready")
        let switched = expectation(description: "switched")
        camera.onReady = { value, capabilities in
            XCTAssertTrue(value)
            XCTAssertTrue(capabilities.canSwitch)
            XCTAssertEqual(capabilities.alternateDeviceID, "alternate")
            ready.fulfill()
        }
        camera.onSwitchCompleted = { switched.fulfill() }
        camera.start()
        wait(for: [ready], timeout: 2)
        camera.onReady = nil
        camera.setPreviewPaused(true)
        camera.setPreviewPaused(false)
        camera.switchDevice()
        wait(for: [switched], timeout: 2)
        XCTAssertTrue(platform.configured)
        XCTAssertTrue(platform.started)
        XCTAssertTrue(platform.switched)
        XCTAssertTrue(recorder.installed)
    }

    func testRuntimeErrorReportsNotReady() {
        let platform = FakeStoryCamera()
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: FakeRecorder())
        let ready = expectation(description: "ready")
        camera.onReady = { value, _ in
            if !value { ready.fulfill() }
        }
        platform.isRunning = false
        platform.onRuntimeError?()
        wait(for: [ready], timeout: 2)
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

    func testPhotoWritesJpeg() {
        let platform = FakeStoryCamera()
        platform.photoData = Data([1, 2, 3])
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: FakeRecorder())
        let ready = expectation(description: "ready")
        let captured = expectation(description: "captured")
        camera.onReady = { value, _ in if value { ready.fulfill() } }
        camera.onCapture = { result in
            guard case let .photo(file) = result else { return }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
            XCTAssertEqual(try? Data(contentsOf: file.url), Data([1, 2, 3]))
            try? FileManager.default.removeItem(at: file.url)
            captured.fulfill()
        }
        camera.start()
        wait(for: [ready], timeout: 2)
        camera.photo()
        wait(for: [captured], timeout: 2)
        platform.photoData = nil
        let rejected = expectation(description: "rejected")
        camera.onCapture = { XCTAssertNil($0); rejected.fulfill() }
        camera.photo()
        wait(for: [rejected], timeout: 2)
    }

    func testRecordingSwitchAccumulatesSegmentsAndZoom() {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let queue = Queue(name: "StoryCreationCameraTests")
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, queue: queue)
        let ready = expectation(description: "ready")
        let started1 = expectation(description: "started1")
        let started2 = expectation(description: "started2")
        let captured = expectation(description: "captured")
        var startedElapsed: [Double] = []
        camera.onReady = { value, _ in if value { ready.fulfill() } }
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
        camera.start()
        wait(for: [ready], timeout: 2)
        var segment = 0
        camera.onReady = nil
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

    func testStopRecordingAndStopCancel() {
        let platform = FakeStoryCamera()
        let recorder = FakeRecorder()
        let queue = Queue(name: "StoryCreationCameraStopTests")
        let camera = StoryCreationCamera(platformCamera: platform, videoRecorder: recorder, queue: queue)
        let ready = expectation(description: "ready")
        camera.onReady = { value, _ in if value { ready.fulfill() } }
        camera.start()
        wait(for: [ready], timeout: 2)
        camera.record()
        camera.stopRecording()
        camera.stop()
        queue.sync {}
        XCTAssertTrue(recorder.stopped)
        XCTAssertTrue(recorder.cancelled)
        XCTAssertTrue(platform.stopped)
    }
}
