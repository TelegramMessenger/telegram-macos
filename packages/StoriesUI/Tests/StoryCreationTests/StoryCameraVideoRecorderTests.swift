import Foundation
import XCTest
import PlatformServices
@testable import StoryCreation

private final class DummySession {}

private final class FakeCameraVideoRecorder: PlatformCameraVideoRecorder {
    var hasVideoConnection: Bool
    var onStarted: (() -> Void)?
    var onFinished: ((URL?, Double) -> Void)?
    var installed = false
    var recorded = false
    var stopped = false
    var cancelled = false

    init(hasVideoConnection: Bool) { self.hasVideoConnection = hasVideoConnection }
    func install(in session: AnyObject, allowsAudio: Bool) { installed = true }
    func record(maximumDuration: Double) { recorded = true }
    func stop() { stopped = true }
    func cancel() { cancelled = true }
}

final class StoryCameraVideoRecorderTests: XCTestCase {
    func testHeadlessRecorderFinishesWithoutAFile() {
        let recorder = StoryCameraVideoRecorder(queue: .main, recorder: nil)
        var finishedCount = 0
        var result: StoryDraftFile? = StoryDraftFile.temporary("mov")
        var finishedDuration = 0.0
        recorder.onFinished = { file, duration in finishedCount += 1; result = file; finishedDuration = duration }
        XCTAssertFalse(recorder.hasVideoConnection)
        recorder.record(maximumDuration: 1)
        XCTAssertEqual(finishedCount, 1)
        XCTAssertNil(result)
        XCTAssertEqual(finishedDuration, 0)
        recorder.install(in: DummySession(), allowsAudio: true)
        recorder.stop()
        recorder.cancel()
    }

    func testRecorderForwardsOperationsAndCallbacks() {
        let fake = FakeCameraVideoRecorder(hasVideoConnection: true)
        let recorder = StoryCameraVideoRecorder(queue: .main, recorder: fake)
        var started = false
        var finishedCount = 0
        var finishedFile: StoryDraftFile? = StoryDraftFile.temporary("mov")
        recorder.onStarted = { started = true }
        var finishedDuration = 0.0
        recorder.onFinished = { file, duration in finishedCount += 1; finishedFile = file; finishedDuration = duration }
        XCTAssertTrue(recorder.hasVideoConnection)
        recorder.install(in: DummySession(), allowsAudio: true)
        recorder.record(maximumDuration: 1)
        fake.onStarted?()
        fake.onFinished?(nil, 1.25)
        recorder.stop()
        recorder.cancel()
        XCTAssertTrue(fake.installed)
        XCTAssertTrue(fake.recorded)
        XCTAssertTrue(fake.stopped)
        XCTAssertTrue(fake.cancelled)
        XCTAssertTrue(started)
        XCTAssertEqual(finishedCount, 1)
        XCTAssertNil(finishedFile)
        XCTAssertEqual(finishedDuration, 1.25)
    }

    func testRecorderOwnsFinishedFile() throws {
        let fake = FakeCameraVideoRecorder(hasVideoConnection: true)
        let recorder = StoryCameraVideoRecorder(queue: .main, recorder: fake)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: url.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: url) }
        weak var weakFile: StoryDraftFile?
        do {
            var file: StoryDraftFile?
            var duration = 0.0
            recorder.onFinished = { value, result in file = value; duration = result; weakFile = file }
            fake.onFinished?(url, 1)
            XCTAssertEqual(file?.url, url)
            XCTAssertEqual(duration, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            file = nil
        }
        XCTAssertNil(weakFile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
