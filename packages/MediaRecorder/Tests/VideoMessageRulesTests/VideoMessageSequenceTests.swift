import VideoMessageRules
import XCTest

struct Steps {
    var state: UInt64

    mutating func next(_ count: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(count))
    }
}

extension XCTestCase {
    @discardableResult
    func run(_ machine: inout VideoMessageMachine, _ events: [VideoMessageMachine.Event]) -> [VideoMessageMachine.Effect] {
        events.reduce([]) { _, event in machine.handle(event) }
    }
}

final class VideoMessageSequenceTests: XCTestCase {
    private typealias Machine = VideoMessageMachine

    private struct Recorder {
        var machine = Machine(path: "original")
        var replies: [Machine.Event] = []
        var removed: Set<String> = []
        var opened = 0, closed = 0
        var isWriting = false, isPrepared = false
        var seconds = 0.0
        var failsJoin = false
        var problems: [String] = []

        mutating func send(_ event: Machine.Event) {
            for effect in machine.handle(event) { perform(effect) }
            if let result = machine.result, removed.contains(result.path) { problems.append("the result was removed") }
            if [.paused, .finished].contains(machine.phase), machine.result == nil { problems.append("\(machine.phase) without a result") }
        }

        mutating func reply() {
            guard !replies.isEmpty else { return }
            let event = replies.removeFirst()
            if case .prepared = event { isPrepared = true }
            if case .ended = event { isWriting = false }
            send(event)
        }

        private mutating func perform(_ effect: Machine.Effect) {
            switch effect {
            case .openCapture:
                opened += 1
                replies.append(.ready)
            case .closeCapture: closed += 1
            case let .begin(path):
                if isWriting { problems.append("two files at once") }
                if removed.contains(path) { problems.append("a removed file is written again") }
                (isWriting, isPrepared, seconds) = (true, false, 0)
                replies.append(.prepared)
            case .end:
                if !isWriting || !isPrepared { problems.append("the end of a file that isn't written") }
                replies.append(.ended(seconds: seconds))
            case let .join(id, paths, _, path):
                if !removed.isDisjoint(with: paths) { problems.append("a removed file is joined") }
                replies.append(.joined(id, failsJoin ? nil : .init(path: path, seconds: max(Machine.shortest, machine.total))))
            case let .remove(paths): removed.formUnion(paths)
            case .abandonJoin, .publish, .notStored: break
            }
        }
    }

    func testEverySequenceEndsAndKeepsItsFiles() {
        var endings: [String: Int] = [:]
        for seed in 1 ... 40_000 {
            let isRestored = seed > 20_000
            var steps = Steps(state: UInt64(seed)), recorder = Recorder(), log = [String]()
            recorder.failsJoin = steps.next(8) == 0
            recorder.send(!isRestored ? .start : steps.next(2) == 0 ? .restore([.init(path: "original", seconds: 3)]) : .restore([.init(path: "original", seconds: 3), .init(path: "part", seconds: 2)]))
            recorder.reply()
            for index in 0 ..< 3 + steps.next(12) {
                let step = steps.next(24)
                log.append(String(step))
                switch step {
                case 0 ..< 8: recorder.reply()
                case 8 ..< 13 where recorder.isPrepared && recorder.isWriting:
                    recorder.seconds = [0.1, 0.4, 2, 30, 60][steps.next(5)]
                    recorder.send(.elapsed(recorder.seconds))
                case 13 ..< 16: recorder.send(.pause)
                case 16 ..< 19: recorder.send(.resume(path: "resumed\(index)"))
                case 19 ..< 22: recorder.send(.trim(0 ..< (recorder.machine.result?.seconds ?? 1) / 2, path: "trimmed\(index)"))
                case 22: recorder.send(.deviceLost)
                case 23 where steps.next(4) == 0: recorder.send(.cancel)
                default: break
                }
            }
            recorder.send(.stop)
            for _ in 0 ..< 8 { recorder.reply() }
            XCTAssertEqual(recorder.problems, [], "seed \(seed): \(log)")
            XCTAssertTrue([.finished, .stopped, .failed].contains(recorder.machine.phase), "seed \(seed) stays \(recorder.machine.phase): \(log)")
            XCTAssertTrue(recorder.opened == 1 || isRestored && recorder.opened == 0)
            XCTAssertGreaterThan(recorder.closed, 0, "seed \(seed) keeps the camera: \(log)")
            endings["\(recorder.machine.phase)", default: 0] += 1
        }
        for phase in ["finished", "stopped", "failed"] { XCTAssertGreaterThan(endings[phase] ?? 0, 500, phase) }
    }
}
