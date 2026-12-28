import Foundation
import XCTest
import PlatformServices
@testable import StoryCreation

final class StoryCameraVideoRecorderTests: XCTestCase {
    func testRecorderOperationsAndCompletionWithAndWithoutHardware() {
        for fake: FakeRecorder? in [nil, FakeRecorder()] {
            let recorder = StoryCameraVideoRecorder(queue: .main, recorder: fake)
            var started = false
            var durations: [Double] = []
            recorder.onStarted = { started = true }
            recorder.onFinished = { file, duration in
                XCTAssertNil(file)
                durations.append(duration)
            }
            XCTAssertEqual(recorder.hasVideoConnection, fake != nil)
            if fake != nil { recorder.install(in: self, allowsAudio: true) }
            recorder.record(maximumDuration: 1)
            fake?.onStarted?()
            fake?.onFinished?(nil, 1.25)
            XCTAssertEqual(durations, fake == nil ? [0] : [1.25])
            if fake == nil { recorder.install(in: self, allowsAudio: true) }
            recorder.stop()
            recorder.cancel()
            if let fake {
                XCTAssertTrue(fake.installed)
                XCTAssertTrue(fake.recorded)
                XCTAssertTrue(fake.stopped)
                XCTAssertTrue(fake.cancelled)
            }
            XCTAssertEqual(started, fake != nil)
            XCTAssertEqual(durations.count, 1)
        }
    }

    func testRecorderOwnsFinishedFile() throws {
        let fake = FakeRecorder()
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
