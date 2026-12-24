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

    private func makePipeline() -> VideoRecorderPipeline {
        let pipeline = VideoRecorderPipeline(path: path, liveUploading: nil) { _, notify in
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
}
