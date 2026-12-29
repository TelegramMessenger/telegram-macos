import Foundation
import PlatformServices
import XCTest
@testable import MediaRecorder

final class FullDisk: FakeCapture {
    var failsAtTheEnd = false

    override func start() { notify(.ready) }
    override func begin(_ path: String) {
        super.begin(path)
        notify(.prepared)
    }
    override func end() { if failsAtTheEnd { fail() } }
    func fail() {
        try? FileManager.default.removeItem(atPath: paths[paths.count - 1])
        notify(.failed(.unavailable))
    }
}

final class VideoRecorderLossTests: VideoRecorderTestCase {
    private var disk: FullDisk { capture as! FullDisk }
    private var notices: [String] = []

    private func onQueue(_ body: @escaping () -> Void = {}) { VideoRecorderPipeline.queue.sync(body) }

    private func close(sent: String? = nil, keeps files: [Bool], line: UInt = #line) {
        pipeline = nil
        onQueue()
        XCTAssertEqual(disk.paths.map(exists), files, line: line)
        if let sent { try? FileManager.default.removeItem(atPath: sent) }
    }

    private func makeRecorder(pauses: Int) -> VideoRecorderPipeline {
        let recorder = makePipeline(at: temporaryPath(), with: FullDisk.self)
        notices = []
        recorder.notStored = { [unowned self] in notices.append("\($0.map { "\($0)" } ?? "nothing") \($1 ? "sent" : "kept")") }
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
        pipeline = makeRecorder(pauses: 1)
        onQueue { self.disk.fail() }
        guard case let .paused(info) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([info.path, "\(info.duration)"], [disk.paths[0], "2.0"])
        XCTAssertEqual(notices, ["2.0 kept"])
        XCTAssertEqual(disk.calls.filter { $0 == "stop" }.count, 1)
        XCTAssertTrue(exists(info.path))
        pipeline?.stop()
        onQueue()
        guard case let .finishRecording(sent, duration, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([sent, "\(duration)"], [info.path, "2"])
        close(sent: sent, keeps: [true, false])
        XCTAssertEqual(notices, ["2.0 kept"])
    }

    func testAPartKeptWhileSendingIsSentWithANotice() {
        pipeline = makeRecorder(pauses: 1)
        pipeline?.stop()
        onQueue { self.disk.fail() }
        guard case let .finishRecording(sent, _, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(notices, ["2.0 sent"])
        close(sent: sent, keeps: [true, false])
    }

    func testAKeptPartIsRemovedWhenItIsDeletedOrTheWindowCloses() {
        for deletes in [false, true] {
            pipeline = makeRecorder(pauses: 1)
            onQueue { self.disk.fail() }
            XCTAssertTrue(exists(disk.paths[0]))
            if deletes { pipeline?.dispose() }
            close(keeps: [false, false])
        }
    }

    func testPartsThatCannotBeJoinedKeepTheLongest() {
        pipeline = makeRecorder(pauses: 2)
        XCTAssertEqual(notices, ["3.0 kept"])
        pipeline?.stop()
        onQueue { self.disk.fail() }
        onQueue()
        guard case let .finishRecording(sent, _, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(sent, disk.paths[1])
        XCTAssertEqual(notices, ["3.0 kept", "3.0 sent"])
        close(sent: sent, keeps: [false, true, false])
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
        pipeline = makeRecorder(pauses: 0)
        onQueue { self.disk.fail() }
        guard case .failed = last else { return XCTFail("\(last)") }
        XCTAssertEqual(notices, ["nothing kept"])
        close(keeps: [false])
    }
}
