import VideoMessageRules
import XCTest

final class VideoMessageLossTests: XCTestCase {
    private typealias Machine = VideoMessageMachine

    @discardableResult
    private func run(_ machine: inout Machine, _ events: [Machine.Event]) -> [Machine.Effect] {
        events.reduce([]) { _, event in machine.handle(event) }
    }

    private func recording(after segments: [Double]) -> Machine {
        var machine = Machine(path: "0")
        run(&machine, [.start, .ready, .prepared])
        for (index, seconds) in segments.enumerated() {
            run(&machine, [.elapsed(seconds), .pause, .ended(seconds: seconds)])
            if index > 0 { run(&machine, [.joined(index, .init(path: "joined", seconds: machine.completed))]) }
            run(&machine, [.resume(path: "\(index + 1)"), .prepared])
        }
        run(&machine, [.elapsed(2)])
        return machine
    }

    func testAWriteErrorAfterAPauseKeepsTheFinishedSegment() {
        for events in [[], [.pause]] as [[Machine.Event]] {
            var machine = recording(after: [3])
            run(&machine, events)
            XCTAssertEqual(machine.handle(.failure), [.publish(.paused), .closeCapture, .notStored(seconds: 3, isSent: false)])
            XCTAssertEqual(machine.result, .init(path: "0", seconds: 3))
            XCTAssertEqual(machine.total, 3)
            XCTAssertEqual(run(&machine, [.failure, .ended(seconds: 2), .resume(path: "2")]), [])
            XCTAssertEqual(machine.handle(.stop), [.publish(.stopping), .abandonJoin, .publish(.finished), .closeCapture])
            XCTAssertEqual(machine.result, .init(path: "0", seconds: 3))
        }
    }

    func testAWriteErrorWhileSendingSendsTheFinishedSegmentAndSaysSo() {
        var machine = recording(after: [3])
        run(&machine, [.stop])
        XCTAssertEqual(machine.handle(.failure), [.publish(.finished), .closeCapture, .notStored(seconds: 3, isSent: true)])
        XCTAssertEqual(machine.result, .init(path: "0", seconds: 3))
    }

    func testAWriteErrorJoinsEveryFinishedSegment() {
        var machine = recording(after: [3, 4])
        XCTAssertEqual(machine.handle(.failure), [.join(2, ["0", "1"], range: nil, path: "0.joined1.mp4")])
        XCTAssertEqual(machine.phase, .pausing)
        var stopped = machine, failed = machine
        XCTAssertEqual(machine.handle(.joined(2, .init(path: "j", seconds: 7))), [.publish(.paused), .closeCapture, .notStored(seconds: 7, isSent: false)])
        XCTAssertEqual(machine.result, .init(path: "j", seconds: 7))
        XCTAssertEqual(run(&stopped, [.stop, .joined(2, .init(path: "j", seconds: 7))]), [.publish(.finished), .closeCapture, .notStored(seconds: 7, isSent: true)])
        XCTAssertEqual(failed.handle(.joined(2, nil)), [.publish(.paused), .closeCapture, .notStored(seconds: 4, isSent: false)])
        XCTAssertEqual(failed.result, .init(path: "1", seconds: 4))
    }

    func testAnEndThatComesAfterTheErrorIsIgnored() {
        for event in [Machine.Event.pause, .stop] {
            var machine = recording(after: [3, 4])
            XCTAssertEqual(run(&machine, [event]).last, .end)
            XCTAssertEqual(machine.handle(.failure), [.join(2, ["0", "1"], range: nil, path: "0.joined1.mp4")])
            XCTAssertEqual(machine.handle(.ended(seconds: 2)), [])
            XCTAssertEqual(machine.total, 7)
            XCTAssertEqual(machine.handle(.joined(2, .init(path: "j", seconds: 7))).last, .notStored(seconds: 7, isSent: event == .stop))
        }
    }

    func testAFailedJoinKeepsTheLongestSegment() {
        for (segments, kept) in [([3, 50], 1), ([4, 3], 0), ([3, 3], 0), ([0.2, 4], 1)] as [([Double], Int)] {
            var machine = recording(after: segments)
            run(&machine, [.pause, .ended(seconds: 2)])
            let take = Machine.Take(path: "\(kept)", seconds: segments[kept])
            XCTAssertEqual(machine.handle(.joined(2, nil)), [.publish(.paused), .notStored(seconds: take.seconds, isSent: false)])
            XCTAssertEqual(machine.result, take)
            XCTAssertEqual(machine.total, take.seconds)
            XCTAssertEqual(machine.handle(.resume(path: "next")), [.abandonJoin, .publish(.recording), .begin("next")])
        }
        var full = recording(after: [40])
        run(&full, [.elapsed(20), .ended(seconds: 20), .joined(1, nil)])
        XCTAssertEqual(full.handle(.resume(path: "next")).last, .begin("next"))
        var short = recording(after: [0.3])
        XCTAssertEqual(run(&short, [.pause, .ended(seconds: 0.3), .joined(1, nil)]), [.publish(.failed), .abandonJoin, .closeCapture, .notStored(seconds: nil, isSent: false)])
    }

    func testARecordingWithNothingToSendIsLostAloud() {
        for (segments, events) in [([], []), ([], [.stop]), ([], [.pause]), ([0.3], []), ([0.3], [.stop])] as [([Double], [Machine.Event])] {
            var machine = recording(after: segments)
            run(&machine, events)
            XCTAssertEqual(machine.handle(.failure), [.publish(.failed), .abandonJoin, .closeCapture, .notStored(seconds: nil, isSent: false)])
            XCTAssertNil(machine.result)
        }
    }

    func testAnErrorWithoutAnOpenFileLosesNothing() {
        var paused = recording(after: [3])
        run(&paused, [.pause, .ended(seconds: 2)])
        var joining = paused
        run(&paused, [.joined(1, .init(path: "j", seconds: 5))])
        XCTAssertEqual(paused.handle(.failure), [.closeCapture])
        XCTAssertEqual(paused.result, .init(path: "j", seconds: 5))
        XCTAssertEqual(joining.handle(.failure), [])
        XCTAssertEqual(joining.handle(.joined(1, .init(path: "j", seconds: 5))), [.publish(.paused), .closeCapture])
    }

    func testEveryLossIsSaidOnceAndKeepsWhatIsWhole() {
        var state: UInt64 = 1, endings: [String: Int] = [:]
        func next(_ count: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(count))
        }
        for round in 1 ... 20_000 {
            var machine = Machine(path: "0"), replies: [Machine.Event] = [], notices: [Double?] = [], whole: [Double] = [], isUnsaid = false, isWriting = false
            func send(_ event: Machine.Event) {
                if case .failure = event, isWriting { (isUnsaid, isWriting) = (true, false); replies = [] }
                if case let .ended(seconds) = event { isWriting = false; whole.append(seconds) }
                if case .joined(_, nil) = event { isUnsaid = true }
                for effect in machine.handle(event) {
                    switch effect {
                    case .begin: isWriting = true; replies.append(.prepared)
                    case .end: replies.append(.ended(seconds: [0.2, 3, 10][next(3)]))
                    case let .join(id, _, _, path): replies.append(.joined(id, next(3) == 0 ? nil : .init(path: path, seconds: machine.completed)))
                    case let .notStored(seconds, _):
                        XCTAssertTrue(isUnsaid, "round \(round)")
                        isUnsaid = false
                        notices.append(seconds)
                    default: break
                    }
                }
            }
            send(.start)
            send(.ready)
            for index in 1 ... 4 + next(16) {
                switch next(8) {
                case 0 ..< 3: if !replies.isEmpty { send(replies.removeFirst()) }
                case 3: send(.elapsed(3))
                case 4: send(.pause)
                case 5, 6: send(.resume(path: "\(index)"))
                default: if next(3) == 0 { send(.failure) }
                }
            }
            send(.elapsed(3))
            send(.stop)
            while !replies.isEmpty { send(replies.removeFirst()) }
            XCTAssertFalse(isUnsaid, "round \(round)")
            XCTAssertEqual(machine.phase == .failed, notices.last == .some(nil), "round \(round)")
            if machine.phase == .failed { XCTAssertFalse(whole.contains { $0 >= Machine.shortest }, "round \(round)") }
            endings["\(machine.phase), \(!notices.isEmpty)", default: 0] += 1
        }
        for ending in ["finished, false", "finished, true", "failed, true"] { XCTAssertGreaterThan(endings[ending] ?? 0, 500, ending) }
    }
}
