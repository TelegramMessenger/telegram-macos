import Foundation
import PlatformServices
import XCTest
@testable import MediaRecorder

final class VideoRecorderPipelineTests: VideoRecorderTestCase {
    private lazy var path = temporaryPath()

    private func onQueue(_ events: [PlatformVideoMessageEvent] = [], after action: () -> Void = {}) {
        action()
        VideoRecorderPipeline.queue.sync { events.forEach(capture.notify) }
    }

    private func record(at path: String? = nil, _ events: PlatformVideoMessageEvent...) {
        pipeline = makePipeline(at: path ?? self.path)
        onQueue { pipeline?.start() }
        onQueue(events)
    }

    private func stop(_ events: PlatformVideoMessageEvent...) {
        onQueue { pipeline?.stop() }
        onQueue(events)
    }

    private func assertFinished(_ path: String, _ duration: String, line: UInt = #line) {
        guard case let .finishRecording(sent, seconds, id, _) = last else { return XCTFail("\(last)", line: line) }
        XCTAssertEqual([sent, "\(seconds)", id.map { "\($0)" }], [path, duration, nil], line: line)
    }

    private func assertPaused(_ duration: Double, line: UInt = #line) {
        guard case let .paused(info) = last else { return XCTFail("\(last)", line: line) }
        XCTAssertEqual(info.duration, duration, line: line)
    }

    private func close(_ path: String, keepsFile: Bool, line: UInt = #line) {
        onQueue { pipeline = nil }
        XCTAssertEqual(exists(path), keepsFile, line: line)
        try? FileManager.default.removeItem(atPath: path)
    }

    func testAFinishedRecordingKeepsItsFileAndReleasesTheCamera() {
        record(.ready, .prepared, .level(0.5, seconds: 1.2))
        stop(.ended(seconds: 1.2))
        assertFinished(path, "2")
        XCTAssertEqual(kinds, ["idle", "startingRecording", "recording", "stoppingRecording", "finishRecording"])
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
        close(path, keepsFile: true)
    }

    func testCancellingOrClosingTheWindowRemovesTheFileAndReleasesTheCamera() {
        for closesWindow in [false, true] {
            record(.ready, .prepared, .level(0.5, seconds: 1))
            XCTAssertTrue(exists(path))
            if !closesWindow { pipeline?.dispose() }
            close(path, keepsFile: false)
            XCTAssertEqual(capture.calls.last, "stop")
        }
    }

    func testRefusedPermissionAndUnpluggedCamera() {
        record(.failed(.permissionDenied))
        guard case .failed = last else { return XCTFail("\(last)") }
        XCTAssertEqual(capture.calls, ["start", "stop"])

        record(.ready, .prepared, .level(0, seconds: 2), .failed(.deviceRemoved), .ended(seconds: 2))
        assertPaused(2)
        XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
    }

    func testHidingTheAppKeepsRecording() {
        record(.ready, .prepared, .level(0, seconds: 1))
        for name in ["NSApplicationDidHideNotification", "NSApplicationDidResignActiveNotification"] { NotificationCenter.default.post(name: Notification.Name(name), object: nil) }
        onQueue()
        XCTAssertEqual(kinds.last, "recording")
        XCTAssertEqual(capture.calls, ["start", "begin"])
    }

    func testStoppingWhileTheCameraStartsReleasesItAndNeverRecords() {
        record()
        stop(.ready, .prepared)
        XCTAssertEqual(kinds, ["idle", "startingRecording", "stoppingRecording", "stopped"])
        XCTAssertEqual(capture.calls, ["start", "stop"])
        XCTAssertFalse(exists(path))
    }

    func testAnythingUnderHalfASecondIsDroppedAndHalfASecondIsKept() {
        for (seconds, kept) in [(0.49, false), (0.5, true)] {
            let file = temporaryPath()
            record(at: file, .ready, .prepared, .level(0.2, seconds: seconds))
            stop(.ended(seconds: seconds))
            if kept { assertFinished(file, "1") } else { XCTAssertEqual(kinds.last, "stopped") }
            XCTAssertEqual(capture.calls, kept ? ["start", "begin", "end", "stop"] : ["start", "begin", "stop"])
            close(file, keepsFile: kept)
        }
    }

    func testTheMinuteLimitPausesTheRecordingAndItCannotBeResumed() {
        record(.ready, .prepared, .level(0.5, seconds: 59.9))
        XCTAssertEqual(kinds.last, "recording")
        XCTAssertEqual(capture.calls, ["start", "begin"])
        onQueue([.level(0.5, seconds: 60), .ended(seconds: 60)])
        assertPaused(60)
        XCTAssertEqual(capture.calls, ["start", "begin", "end"])
        onQueue { pipeline?.resume() }
        XCTAssertEqual(capture.calls, ["start", "begin", "end"])
        XCTAssertEqual(kinds.last, "paused")
        stop()
        assertFinished(path, "60")
        XCTAssertEqual(VideoRecorderPipeline.videoMessageMaxDuration, 60)
        close(path, keepsFile: true)
    }

    func testALostCameraKeepsTheTakeAndCannotBeResumed() {
        record(.ready, .prepared, .level(0, seconds: 2))
        onQueue { pipeline?.stopCapture() }
        onQueue([.ended(seconds: 2)])
        for _ in 0 ..< 2 {
            assertPaused(2)
            XCTAssertEqual(capture.calls, ["start", "begin", "end", "stop"])
            onQueue { pipeline?.resume() }
        }
        stop()
        assertFinished(path, "2")
        close(path, keepsFile: true)
    }

    func testTwoRecordingsOneAfterTheOtherShareNeitherFilesNorCameras() {
        let secondPath = temporaryPath()
        record(.ready, .prepared, .level(0.5, seconds: 1.2))
        stop(.ended(seconds: 1.2))
        var first = pipeline
        let firstCapture: FakeCapture = capture
        XCTAssertEqual(firstCapture.calls, ["start", "begin", "end", "stop"])

        kinds = []
        record(at: secondPath, .ready, .prepared, .level(0.5, seconds: 1))
        XCTAssertFalse(capture === firstCapture)
        XCTAssertTrue(exists(secondPath))
        XCTAssertEqual(kinds, ["idle", "startingRecording", "recording"])
        pipeline?.dispose()
        close(secondPath, keepsFile: false)
        XCTAssertEqual(capture.calls.last, "stop")
        XCTAssertTrue(exists(path))
        XCTAssertEqual(firstCapture.calls, ["start", "begin", "end", "stop"])
        pipeline = first
        first = nil
        close(path, keepsFile: true)
    }

    func testIncompleteDraftKeepsItsStoredCopyAndRemovesPartialFiles() {
        pipeline = makePipeline(at: path)
        onQueue { pipeline?.restore([Data([1]), Data()], seconds: [1, 2]) { XCTFail("Consumed incomplete draft") } }
        XCTAssertEqual(kinds, ["idle", "failed"])
        XCTAssertFalse(exists(path))
    }

    func testATakenRecordingComesBackAlsoWhenItIsBeingSent() {
        var takes: [[Double]] = [], movie: Data?, restored = false
        record(.ready, .prepared, .level(0, seconds: 2))
        onQueue {
            pipeline?.take {
                takes.append($0.map(\.seconds))
                movie = $0.first.flatMap { FileManager.default.contents(atPath: $0.path) }
            }
        }
        XCTAssertTrue(takes.isEmpty)
        onQueue([.ended(seconds: 2)])
        XCTAssertEqual(movie, Data([1]))
        XCTAssertFalse(exists(path))

        pipeline = makePipeline(at: path)
        onQueue { pipeline?.restore([movie ?? Data()], seconds: [2]) { restored = true } }
        assertPaused(2)
        XCTAssertEqual([FileManager.default.contents(atPath: path), restored ? movie : nil], [movie, movie])
        XCTAssertEqual(capture.calls, [])
        stop()
        onQueue { pipeline?.take { takes.append($0.map(\.seconds)) } }
        XCTAssertEqual(takes, [[2], [2]])
        close(path, keepsFile: false)

        record(.ready, .prepared, .level(0, seconds: 3))
        stop()
        onQueue { pipeline?.take { takes.append($0.map(\.seconds)) } }
        XCTAssertEqual(takes, [[2], [2]])
        onQueue([.ended(seconds: 3)])
        XCTAssertEqual(takes, [[2], [2], [3]])
        close(path, keepsFile: false)

        pipeline = makePipeline(at: path)
        onQueue { pipeline?.restore([Data([1])], seconds: [2]) {} }
        assertPaused(2)
        pipeline?.dispose()
        onQueue { pipeline?.take { takes.append($0.map(\.seconds)) } }
        XCTAssertEqual(takes, [[2], [2], [3], []])
        close(path, keepsFile: false)

        takes = []
        pipeline = makePipeline(at: path)
        onQueue { pipeline?.restore([Data([1])], seconds: [2]) {} }
        assertPaused(2)
        onQueue { pipeline?.resume() }
        onQueue([.ready, .prepared, .level(0, seconds: 1)])
        stop()
        onQueue { pipeline?.take { takes.append($0.map(\.seconds)) } }
        XCTAssertEqual(takes, [])
        onQueue([.ended(seconds: 1)])
        XCTAssertEqual(takes, [[2, 1]])
        close(path, keepsFile: false)
    }
}
