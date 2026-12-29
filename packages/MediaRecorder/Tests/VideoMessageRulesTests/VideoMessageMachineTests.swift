import XCTest
import VideoMessageRules

final class VideoMessageMachineTests: XCTestCase {
    private typealias Machine = VideoMessageMachine

    private func recording(seconds: Double = 3) -> Machine {
        var machine = Machine(path: "a")
        run(&machine, [.start, .ready, .prepared, .elapsed(seconds)])
        return machine
    }

    func testARecordingIsSentAsItsOriginalFile() {
        var machine = Machine(path: "a")
        XCTAssertEqual(machine.handle(.start), [.publish(.starting), .openCapture])
        XCTAssertEqual(machine.handle(.start), [])
        XCTAssertEqual(machine.handle(.ready), [.publish(.recording), .begin("a")])
        XCTAssertEqual(run(&machine, [.prepared, .elapsed(1.5)]), [])
        XCTAssertEqual(machine.handle(.stop), [.publish(.stopping), .end])
        XCTAssertEqual(machine.handle(.ended(seconds: 1.6)), [.publish(.finished), .closeCapture])
        XCTAssertEqual(machine.result, .init(path: "a", seconds: 1.6))
        XCTAssertTrue(machine.isOriginalTake)
    }

    func testPauseAndResumeJoinEverySegment() {
        var machine = recording()
        XCTAssertEqual(machine.handle(.pause), [.end])
        XCTAssertEqual(machine.handle(.resume(path: "b")), [])
        XCTAssertEqual(machine.handle(.ended(seconds: 3)), [.publish(.paused)])
        XCTAssertEqual(machine.handle(.resume(path: "b")), [.abandonJoin, .publish(.recording), .begin("b")])
        XCTAssertFalse(machine.isOriginalTake)
        run(&machine, [.prepared, .elapsed(2)])
        XCTAssertEqual(machine.total, 5)
        XCTAssertEqual(run(&machine, [.pause, .ended(seconds: 2)]), [.join(1, ["a", "b"], range: nil, path: "a.joined0.mp4")])
        XCTAssertEqual(machine.handle(.joined(1, .init(path: "j", seconds: 5))), [.publish(.paused)])
        XCTAssertEqual(machine.handle(.stop), [.publish(.stopping), .abandonJoin, .publish(.finished), .closeCapture])
        XCTAssertEqual(machine.result?.seconds, 5)
    }

    func testResumeAfterAJoinRemovesOnlyTheJoinedFile() {
        var machine = recording()
        run(&machine, [.pause, .ended(seconds: 3), .resume(path: "b"), .prepared, .elapsed(1), .pause, .ended(seconds: 1), .joined(1, .init(path: "a.joined0.mp4", seconds: 4))])
        XCTAssertEqual(machine.handle(.resume(path: "c")), [.abandonJoin, .remove(["a.joined0.mp4"]), .publish(.recording), .begin("c")])
        XCTAssertEqual(machine.files, ["a", "b", "c"])
    }

    func testStopWhileAPauseIsPendingKeepsTheLastSegment() {
        var machine = recording()
        run(&machine, [.pause])
        XCTAssertEqual(machine.handle(.stop), [.publish(.stopping)])
        XCTAssertEqual(machine.handle(.ended(seconds: 3)), [.publish(.finished), .closeCapture])
    }

    func testPausesAndStopsWaitForTheWriter() {
        var first = Machine(path: "a")
        run(&first, [.start, .ready])
        XCTAssertEqual(first.handle(.pause), [])
        XCTAssertEqual(first.phase, .recording)
        for event in [Machine.Event.pause, .stop] {
            var machine = recording()
            run(&machine, [.pause, .ended(seconds: 3), .resume(path: "b")])
            XCTAssertFalse(machine.handle(event).contains(.end))
            XCTAssertEqual(machine.handle(.prepared), [.end])
            XCTAssertEqual(machine.handle(.ended(seconds: 0)).last, event == .pause ? .publish(.paused) : .closeCapture)
            XCTAssertEqual(machine.result, .init(path: "a", seconds: 3))
        }
    }

    func testTheLimitPausesTheRecordingOnce() {
        var machine = recording(seconds: 59.9)
        XCTAssertEqual(machine.handle(.elapsed(60)), [.end])
        XCTAssertEqual(machine.handle(.elapsed(60.1)), [])
        XCTAssertEqual(machine.handle(.ended(seconds: 60)), [.publish(.paused)])
        XCTAssertEqual(machine.handle(.resume(path: "b")), [])
        XCTAssertEqual(machine.handle(.stop).suffix(2), [.publish(.finished), .closeCapture])
        XCTAssertEqual(machine.result?.seconds, 60)
    }

    func testTheLimitCountsEverySegment() {
        var machine = recording(seconds: 40)
        run(&machine, [.pause, .ended(seconds: 40), .resume(path: "b"), .prepared])
        XCTAssertEqual(machine.handle(.elapsed(19)), [])
        XCTAssertEqual(machine.handle(.elapsed(20)), [.end])
    }

    func testCancelReleasesTheCaptureInEveryPhase() {
        let phases: [[Machine.Event]] = [[], [.start], [.start, .ready], [.start, .ready, .prepared, .elapsed(2)], [.start, .ready, .prepared, .elapsed(2), .pause],
                                         [.start, .ready, .prepared, .elapsed(2), .pause, .ended(seconds: 2)], [.start, .ready, .prepared, .elapsed(2), .stop]]
        for events in phases {
            var machine = Machine(path: "a")
            run(&machine, events)
            XCTAssertEqual(machine.handle(.cancel), [.publish(.stopped), .abandonJoin, .closeCapture])
            XCTAssertEqual(run(&machine, [.ready, .prepared, .ended(seconds: 2)]), [])
            XCTAssertEqual(machine.phase, .stopped)
            XCTAssertNil(machine.result)
        }
    }

    func testARecordingUnderHalfASecondIsDropped() {
        var machine = recording(seconds: 0.4)
        XCTAssertEqual(machine.handle(.stop), [.publish(.stopping), .publish(.stopped), .abandonJoin, .closeCapture])
        var late = recording(seconds: 0.6)
        run(&late, [.stop])
        XCTAssertEqual(late.handle(.ended(seconds: 0.3)).first, .publish(.stopped))
    }

    func testARefusedPermissionFailsTheStart() {
        var machine = Machine(path: "a")
        run(&machine, [.start])
        XCTAssertEqual(machine.handle(.failure), [.publish(.failed), .abandonJoin, .closeCapture])
        XCTAssertEqual(run(&machine, [.ready, .stop, .cancel]), [])
    }

    func testAnUnpluggedCameraKeepsWhatWasRecorded() {
        var machine = recording()
        XCTAssertEqual(machine.handle(.deviceLost), [.end])
        XCTAssertEqual(machine.handle(.ended(seconds: 3)), [.publish(.paused), .closeCapture])
        XCTAssertEqual(machine.handle(.resume(path: "b")), [])
        XCTAssertEqual(machine.handle(.stop).suffix(2), [.publish(.finished), .closeCapture])
        var starting = Machine(path: "a")
        run(&starting, [.start])
        XCTAssertEqual(starting.handle(.deviceLost).first, .publish(.failed))
    }

    func testARestoredTakeOpensTheCameraOnlyToGoOn() {
        for (seconds, phase) in [(0, Machine.Phase.idle), (.nan, .idle), (3, .paused), (60, .paused)] {
            var machine = Machine(path: "a")
            run(&machine, [.restore([.init(path: "a", seconds: seconds)])])
            XCTAssertEqual(machine.phase, phase)
            XCTAssertEqual(machine.handle(.resume(path: "b")), seconds == 3 ? [.abandonJoin, .publish(.starting), .openCapture] : [])
        }
        let resumed: [Machine.Event] = [.restore([.init(path: "a", seconds: 3)]), .resume(path: "b")]
        for event in [Machine.Event.pause, .deviceLost, .failure, .stop] {
            var machine = Machine(path: "a")
            run(&machine, resumed)
            XCTAssertEqual(machine.handle(event), event == .pause ? [.publish(.paused)] : (event == .stop ? [.publish(.stopping), .publish(.finished)] : [.publish(.paused)]) + [.closeCapture])
            XCTAssertEqual(machine.result, .init(path: "a", seconds: 3))
            if event == .pause { XCTAssertEqual(run(&machine, [.resume(path: "b"), .pause]), [.publish(.paused)]) }
            XCTAssertEqual(machine.handle(.ready), [])
            XCTAssertEqual(machine.handle(.resume(path: "b")), event == .pause ? [.abandonJoin, .publish(.recording), .begin("b")] : [])
        }
        var machine = Machine(path: "a")
        run(&machine, resumed)
        XCTAssertEqual(machine.handle(.ready), [.publish(.recording), .begin("b")])
        XCTAssertEqual(run(&machine, [.prepared, .elapsed(2), .pause, .ended(seconds: 2)]), [.join(1, ["a", "b"], range: nil, path: "a.joined0.mp4")])
        XCTAssertEqual([machine.segments.count, machine.isEnding ? 1 : 0], [2, 0])
        var sent = Machine(path: "a")
        run(&sent, resumed + [.ready, .prepared, .elapsed(2), .stop])
        XCTAssertTrue(sent.isEnding)
        XCTAssertEqual(sent.handle(.ended(seconds: 2)), [.join(1, ["a", "b"], range: nil, path: "a.joined0.mp4")])
        XCTAssertFalse(sent.isEnding)
        var parts = Machine(path: "a")
        XCTAssertEqual(parts.handle(.restore(machine.segments)), [.join(1, ["a", "b"], range: nil, path: "a.joined0.mp4")])
        XCTAssertEqual(parts.handle(.start), [])
        XCTAssertEqual(parts.phase, .pausing)
        var failed = parts
        XCTAssertEqual(failed.handle(.joined(1, nil)).first, .publish(.failed))
        XCTAssertNil(failed.result)
        XCTAssertEqual(parts.handle(.joined(1, .init(path: "j", seconds: 5))), [.publish(.paused)])
    }

    func testAWriteErrorFailsTheRecording() {
        for events in [[], [.stop], [.pause]] as [[Machine.Event]] {
            var machine = recording()
            run(&machine, events)
            XCTAssertEqual(machine.handle(.failure), [.publish(.failed), .abandonJoin, .closeCapture, .notStored(seconds: nil, isSent: false)])
            XCTAssertEqual(machine.handle(.ended(seconds: 3)), [])
        }
        var machine = recording()
        run(&machine, [.pause, .ended(seconds: 3), .resume(path: "b"), .prepared, .elapsed(1), .stop, .ended(seconds: 1)])
        XCTAssertEqual(machine.handle(.joined(1, nil)), [.publish(.finished), .closeCapture, .notStored(seconds: 3, isSent: true)])
        XCTAssertEqual(machine.result, .init(path: "a", seconds: 3))
    }

    func testATrimReplacesTheRecording() {
        var machine = recording()
        run(&machine, [.pause, .ended(seconds: 3)])
        for bad in [-1.0 ..< 2.0, 1.0 ..< 4.0, 1.0 ..< 1.0] { XCTAssertEqual(machine.handle(.trim(bad, path: "t")), []) }
        XCTAssertEqual(machine.handle(.trim(1 ..< 2, path: "t")), [.join(1, ["a"], range: 1 ..< 2, path: "t")])
        XCTAssertTrue(machine.isTrimming)
        XCTAssertEqual(machine.handle(.joined(7, .init(path: "t", seconds: 1))), [])
        XCTAssertEqual(machine.handle(.joined(1, .init(path: "t", seconds: 1))), [.publish(.paused)])
        XCTAssertEqual(machine.completed, 1)
        XCTAssertFalse(machine.isOriginalTake)
        XCTAssertEqual(machine.handle(.trim(0 ..< 1, path: "u")).count, 1)
        XCTAssertEqual(machine.handle(.joined(2, nil)), [])
        XCTAssertEqual(machine.result?.path, "t")
    }
}
