import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaRecorder

final class VideoRecorderLossTests: XCTestCase {
    private final class FullDisk: PlatformVideoMessageCapture {
        let side = 300
        let preview: AnyObject = NSObject()
        let notify: (PlatformVideoMessageEvent) -> Void
        var paths: [String] = [], stops = 0, failsAtTheEnd = false

        init(_ notify: @escaping (PlatformVideoMessageEvent) -> Void) { self.notify = notify }
        func start() { notify(.ready) }
        func begin(_ path: String) {
            paths.append(path)
            FileManager.default.createFile(atPath: path, contents: Data([1]))
            notify(.prepared)
        }
        func end() { if failsAtTheEnd { fail() } }
        func stop() { stops += 1 }
        func fail() {
            try? FileManager.default.removeItem(atPath: paths[paths.count - 1])
            notify(.failed(.unavailable))
        }
    }

    private var disk: FullDisk!
    private var last: VideoCameraRecordingStatus = .idle
    private var notices: [String] = []
    private let watching = MetaDisposable()

    override func tearDown() {
        watching.dispose()
        super.tearDown()
    }

    private func onQueue(_ body: @escaping () -> Void = {}) { VideoRecorderPipeline.queue.sync(body) }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    private func makeRecorder(pauses: Int) -> VideoRecorderPipeline {
        let recorder = VideoRecorderPipeline(path: NSTemporaryDirectory() + UUID().uuidString + ".mp4", liveUploading: nil) { _, notify in
            self.disk = FullDisk(notify)
            return self.disk
        }
        notices = []
        recorder.notStored = { [unowned self] in notices.append("\($0.map { "\($0)" } ?? "nothing") \($1 ? "sent" : "kept")") }
        watching.set(recorder.statePromise.get().start(next: { [unowned self] in last = $0 }))
        recorder.start()
        for index in 0 ..< pauses {
            onQueue { self.disk.notify(.level(0, seconds: Double(index + 2))) }
            recorder.pause()
            onQueue { self.disk.notify(.ended(seconds: Double(index + 2))) }
            onQueue()
            recorder.resume()
        }
        onQueue { self.disk.notify(.level(0, seconds: 5)) }
        return recorder
    }

    func testAKeptPartIsPausedThenSentAndNothingElseStays() {
        var recorder: VideoRecorderPipeline? = makeRecorder(pauses: 1)
        onQueue { self.disk.fail() }
        guard case let .paused(info) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([info.path, "\(info.duration)"], [disk.paths[0], "2.0"])
        XCTAssertEqual(notices, ["2.0 kept"])
        XCTAssertEqual(disk.stops, 1)
        XCTAssertTrue(exists(info.path))
        recorder?.stop()
        onQueue()
        guard case let .finishRecording(sent, duration, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([sent, "\(duration)"], [info.path, "2"])
        recorder = nil
        onQueue()
        XCTAssertEqual(disk.paths.map(exists), [true, false])
        XCTAssertEqual(notices, ["2.0 kept"])
        try? FileManager.default.removeItem(atPath: sent)
    }

    func testAPartKeptWhileSendingIsSentWithANotice() {
        var recorder: VideoRecorderPipeline? = makeRecorder(pauses: 1)
        recorder?.stop()
        onQueue { self.disk.fail() }
        guard case let .finishRecording(sent, _, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(notices, ["2.0 sent"])
        recorder = nil
        onQueue()
        XCTAssertEqual(disk.paths.map(exists), [true, false])
        try? FileManager.default.removeItem(atPath: sent)
    }

    func testAKeptPartIsRemovedWhenItIsDeletedOrTheWindowCloses() {
        for deletes in [false, true] {
            var recorder: VideoRecorderPipeline? = makeRecorder(pauses: 1)
            onQueue { self.disk.fail() }
            XCTAssertTrue(exists(disk.paths[0]))
            if deletes { recorder?.dispose() }
            recorder = nil
            onQueue()
            XCTAssertEqual(disk.paths.map(exists), [false, false])
        }
    }

    func testPartsThatCannotBeJoinedKeepTheLongest() {
        var recorder: VideoRecorderPipeline? = makeRecorder(pauses: 2)
        XCTAssertEqual(notices, ["3.0 kept"])
        recorder?.stop()
        onQueue { self.disk.fail() }
        onQueue()
        guard case let .finishRecording(sent, _, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(sent, disk.paths[1])
        XCTAssertEqual(notices, ["3.0 kept", "3.0 sent"])
        recorder = nil
        onQueue()
        XCTAssertEqual(disk.paths.map(exists), [false, true, false])
        try? FileManager.default.removeItem(atPath: sent)
    }

    func testADeletedRecordingGivesNoNoticeWhenItsFileFails() {
        for deletes in [true, false] {
            let recorder = makeRecorder(pauses: 1)
            disk.failsAtTheEnd = true
            let state = ChatRecordingVideoState(pipeline: recorder, autohold: false)
            if deletes { state.cancel() } else { state.stop() }
            onQueue()
            XCTAssertEqual(notices, deletes ? [] : ["2.0 sent"])
            if !deletes { try? FileManager.default.removeItem(atPath: disk.paths[0]) }
        }
    }

    func testARecordingWithoutAFinishedPartIsLostAloud() {
        var recorder: VideoRecorderPipeline? = makeRecorder(pauses: 0)
        onQueue { self.disk.fail() }
        guard case .failed = last else { return XCTFail("\(last)") }
        XCTAssertEqual(notices, ["nothing kept"])
        recorder = nil
        onQueue()
        XCTAssertEqual(disk.paths.map(exists), [false])
    }
}
