import Foundation
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaRecorder

final class VideoRecorderPipelineTests: XCTestCase {
    private final class FakeCapture: PlatformVideoMessageCapture {
        let side = 300
        let preview: AnyObject = NSObject()
        let notify: (PlatformVideoMessageEvent) -> Void
        var calls: [String] = []

        init(_ notify: @escaping (PlatformVideoMessageEvent) -> Void) { self.notify = notify }
        func start() { calls.append("start") }
        func begin(_ path: String) {
            calls.append("begin")
            FileManager.default.createFile(atPath: path, contents: Data([1]))
        }
        func end() { calls.append("end") }
        func stop() { calls.append("stop") }
    }

    private var capture: FakeCapture!
    private var kinds: [String] = []
    private var last: VideoCameraRecordingStatus = .idle
    private let watching = MetaDisposable()
    private lazy var path = NSTemporaryDirectory() + UUID().uuidString + ".mp4"

    private func temporaryPath() -> String { NSTemporaryDirectory() + UUID().uuidString + ".mp4" }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    private func makePipeline(at path: String? = nil) -> VideoRecorderPipeline {
        let pipeline = VideoRecorderPipeline(path: path ?? self.path, liveUploading: nil) { _, notify in
            self.capture = FakeCapture(notify)
            return self.capture
        }
        watching.set(pipeline.statePromise.get().start(next: { [unowned self] status in
            last = status
            kinds.append(String(describing: status).components(separatedBy: "(")[0])
        }))
        return pipeline
    }

    private func send(_ events: PlatformVideoMessageEvent...) { VideoRecorderPipeline.queue.sync { events.forEach(capture.notify) } }
    private func settle() { VideoRecorderPipeline.queue.sync {} }

    override func tearDown() {
        watching.dispose()
        super.tearDown()
    }

    func testAFinishedRecordingKeepsItsFileAndReleasesTheCamera() {
        var pipeline: VideoRecorderPipeline? = makePipeline()
        pipeline?.start()
        settle()
        send(.ready, .prepared, .level(0.5, seconds: 1.2))
        pipeline?.stop()
        settle()
        send(.ended(seconds: 1.2))
        guard case let .finishRecording(sent, duration, id, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([sent, "\(duration)"], [path, "2"])
        XCTAssertNil(id)
        XCTAssertEqual(kinds, ["idle", "startingRecording", "recording", "stoppingRecording", "finishRecording"])
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
        pipeline = nil
        settle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        try? FileManager.default.removeItem(atPath: path)
    }

    func testCancellingOrClosingTheWindowRemovesTheFileAndReleasesTheCamera() {
        for closesWindow in [false, true] {
            var pipeline: VideoRecorderPipeline? = makePipeline()
            pipeline?.start()
            settle()
            send(.ready, .prepared, .level(0.5, seconds: 1))
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
            if !closesWindow { pipeline?.dispose() }
            pipeline = nil
            settle()
            XCTAssertEqual(capture.calls.last, "stop")
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
    }

    func testRefusedPermissionAndUnpluggedCamera() {
        let refused = makePipeline()
        refused.start()
        settle()
        send(.failed(.permissionDenied))
        guard case .failed = last else { return XCTFail("\(last)") }
        XCTAssertEqual(capture.calls, ["start", "stop"])

        let unplugged = makePipeline()
        unplugged.start()
        settle()
        send(.ready, .prepared, .level(0, seconds: 2), .failed(.deviceRemoved), .ended(seconds: 2))
        guard case let .paused(info) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(info.duration, 2)
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
    }

    func testHidingTheAppKeepsRecording() {
        let pipeline = makePipeline()
        pipeline.start()
        settle()
        send(.ready, .prepared, .level(0, seconds: 1))
        for name in ["NSApplicationDidHideNotification", "NSApplicationDidResignActiveNotification"] { NotificationCenter.default.post(name: Notification.Name(name), object: nil) }
        settle()
        XCTAssertEqual(kinds.last, "recording")
        XCTAssertEqual(capture.calls, ["start", "begin"])
    }

    func testStoppingWhileTheCameraStartsReleasesItAndNeverRecords() {
        let pipeline = makePipeline()
        pipeline.start()
        settle()
        pipeline.stop()
        settle()
        send(.ready, .prepared)
        XCTAssertEqual(kinds, ["idle", "startingRecording", "stoppingRecording", "stopped"])
        XCTAssertEqual(capture.calls, ["start", "stop"])
        XCTAssertFalse(exists(path))
        withExtendedLifetime(pipeline) {}
    }

    func testAnythingUnderHalfASecondIsDroppedAndHalfASecondIsKept() {
        for (seconds, kept) in [(0.49, false), (0.5, true)] {
            let file = temporaryPath()
            var pipeline: VideoRecorderPipeline? = makePipeline(at: file)
            pipeline?.start()
            settle()
            send(.ready, .prepared, .level(0.2, seconds: seconds))
            pipeline?.stop()
            settle()
            send(.ended(seconds: seconds))
            if kept {
                guard case let .finishRecording(sent, duration, _, _) = last else { return XCTFail("\(last)") }
                XCTAssertEqual([sent, "\(duration)"], [file, "1"])
                XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
            } else {
                guard case .stopped = last else { return XCTFail("\(last)") }
                XCTAssertEqual(capture.calls, ["start", "begin", "stop"])
            }
            pipeline = nil
            settle()
            XCTAssertEqual(exists(file), kept, "\(seconds)")
            try? FileManager.default.removeItem(atPath: file)
        }
    }

    func testTheMinuteLimitPausesTheRecordingAndItCannotBeResumed() {
        var pipeline: VideoRecorderPipeline? = makePipeline()
        pipeline?.start()
        settle()
        send(.ready, .prepared, .level(0.5, seconds: 59.9))
        XCTAssertEqual(kinds.last, "recording")
        XCTAssertEqual(capture.calls, ["start", "begin"])
        send(.level(0.5, seconds: 60))
        send(.ended(seconds: 60))
        guard case let .paused(info) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(info.duration, 60)
        XCTAssertEqual(capture.calls, ["start", "begin", "end"])
        pipeline?.resume()
        settle()
        XCTAssertEqual(capture.calls, ["start", "begin", "end"])
        XCTAssertEqual(kinds.last, "paused")
        pipeline?.stop()
        settle()
        guard case let .finishRecording(sent, duration, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([sent, "\(duration)"], [path, "60"])
        XCTAssertEqual(VideoRecorderPipeline.videoMessageMaxDuration, 60)
        pipeline = nil
        settle()
        try? FileManager.default.removeItem(atPath: path)
    }

    func testALostCameraKeepsTheTakeAndCannotBeResumed() {
        var pipeline: VideoRecorderPipeline? = makePipeline()
        pipeline?.start()
        settle()
        send(.ready, .prepared, .level(0, seconds: 2))
        pipeline?.stopCapture()
        settle()
        send(.ended(seconds: 2))
        guard case let .paused(info) = last else { return XCTFail("\(last)") }
        XCTAssertEqual(info.duration, 2)
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
        pipeline?.resume()
        settle()
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
        XCTAssertEqual(kinds.last, "paused")
        pipeline?.stop()
        settle()
        guard case let .finishRecording(sent, duration, _, _) = last else { return XCTFail("\(last)") }
        XCTAssertEqual([sent, "\(duration)"], [path, "2"])
        pipeline = nil
        settle()
        try? FileManager.default.removeItem(atPath: path)
    }

    func testTwoRecordingsOneAfterTheOtherShareNeitherFilesNorCameras() {
        let secondPath = temporaryPath()
        var first: VideoRecorderPipeline? = makePipeline()
        first?.start()
        settle()
        send(.ready, .prepared, .level(0.5, seconds: 1.2))
        first?.stop()
        settle()
        send(.ended(seconds: 1.2))
        let firstCapture: FakeCapture = capture
        XCTAssertEqual(firstCapture.calls, ["start", "begin", "end", "stop"])

        kinds = []
        var second: VideoRecorderPipeline? = makePipeline(at: secondPath)
        second?.start()
        settle()
        XCTAssertFalse(capture === firstCapture)
        send(.ready, .prepared, .level(0.5, seconds: 1))
        XCTAssertTrue(exists(secondPath))
        XCTAssertEqual(kinds, ["idle", "startingRecording", "recording"])
        second?.dispose()
        second = nil
        settle()
        XCTAssertEqual(capture.calls.last, "stop")
        XCTAssertFalse(exists(secondPath))
        XCTAssertTrue(exists(path))
        XCTAssertEqual(firstCapture.calls, ["start", "begin", "end", "stop"])
        first = nil
        settle()
        XCTAssertTrue(exists(path))
        try? FileManager.default.removeItem(atPath: path)
    }
}
