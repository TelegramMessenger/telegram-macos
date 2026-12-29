import XCTest
import ChatHistoryPosition

extension Snapshot {
    static func testSnapshot(time: Double = 1_000, frame: Int64 = 0, offset: Px = 0, presented: Px? = nil,
                             input: InputPhase = .idle, visible: Bool = true) -> Snapshot {
        Snapshot(time: PositionTime(seconds: time), modelOffsetPx: offset, presentedOffsetPx: presented ?? offset,
                 top: nil, isVisible: visible)
    }
}

extension PositionEngine {
    @discardableResult
    func openFixture(_ rows: [RowSpec], at placement: OpeningPlacement = .newest, window: WindowEdges = .whole,
                     initialLines: Lines? = nil, animation: TransactionAnimation = .structural, snapshot: Snapshot = .testSnapshot()) -> Decision {
        let intent = Intent(id: mintIntentId(), kind: .open(Opening(placement: placement)))
        return apply(PositionTransaction(ops: [.replaceWindow(rows)], window: window, lines: initialLines,
                                         intents: [intent], animation: animation, cause: .opening), snapshot: snapshot)
    }

    var rows: [RowHit] {
        var rows: [RowHit] = []
        _ = firstRow(inScreenRange: -offsetPx..<Px.max) { rows.append($0); return false }
        return rows
    }
}

struct EngineRun {
    let result: RunResult
    let runner: ScenarioRunner
    let engine: PositionEngine

    var decisions: [(decision: Decision, frame: Int)] { result.decisions }

    func ends(_ id: IntentId) -> [NavigationEnd] {
        result.navigationEnds.filter { $0.end.id == id }.map(\.end)
    }

    func teleports(from frame: Int) -> Int {
        let samples = result.samples.filter { $0.frame >= frame }
        return zip(samples, samples.dropFirst()).filter { abs($1.presentedOffsetPt - $0.presentedOffsetPt) > $1.heightPt }.count
    }

    func requests(containing text: String) -> [String] {
        result.decisions.flatMap { $0.decision.requests }.map { String(describing: $0) }.filter { $0.contains(text) }
    }

    func assertStill(_ rows: [RowKey], frames: ClosedRange<Int>, tolerance: Double = Invariants.tolerancePt, _ name: String = "",
                     file: StaticString = #filePath, line: UInt = #line) {
        var failures: [String] = []
        for key in rows {
            guard let first = result.row(key, at: frames.lowerBound) else {
                failures.append("row \(key.raw) is not sampled at frame \(frames.lowerBound)")
                continue
            }
            for frame in frames {
                guard let row = result.row(key, at: frame) else { continue }
                if abs(row.presentedTopPt - first.presentedTopPt) > tolerance {
                    failures.append("row \(key.raw) moved \(row.presentedTopPt - first.presentedTopPt) pt by frame \(frame)")
                    break
                }
            }
        }
        XCTAssertEqual(failures, [], name, file: file, line: line)
    }

    func assertPlaced(_ key: RowKey, linePt: Double, at frame: Int, tolerance: Double = Invariants.tolerancePt, _ name: String = "",
                      file: StaticString = #filePath, line: UInt = #line) {
        guard let row = result.row(key, at: frame) else {
            return XCTFail("row \(key.raw) is not sampled at frame \(frame)", file: file, line: line)
        }
        XCTAssertEqual(row.presentedTopPt, linePt, accuracy: tolerance, name, file: file, line: line)
    }

    func assertEnded(_ id: IntentId, landed: Bool, _ name: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let ends = ends(id)
        XCTAssertEqual(ends.map(\.landed), [landed], name, file: file, line: line)
    }
}

enum EngineHarness {
    static func key(_ row: Int) -> RowKey { RowKey(1_000 + Int64(row)) }

    static func run(_ scenario: Scenario, configuration: PositionConfiguration = PositionConfiguration()) -> EngineRun {
        let engine = PositionEngine(lines: scenario.world.lines, configuration: configuration)
        let referee = ContractReferee(policy: configuration.motion)
        let runner = ScenarioRunner(scenario, decider: engine, referee: referee)
        referee.sim = runner.sim
        return EngineRun(result: runner.run(), runner: runner, engine: engine)
    }

    @discardableResult
    static func runChecked(_ scenario: Scenario, configuration: PositionConfiguration = PositionConfiguration(), label: String? = nil,
                           evaluates invariants: [InvariantId] = [.instant, .presence, .rest],
                           file: StaticString = #filePath, line: UInt = #line) -> EngineRun {
        let run = run(scenario, configuration: configuration)
        assertClean(run, label ?? scenario.name, evaluates: invariants, file: file, line: line)
        return run
    }
}

func assertClean(_ run: EngineRun, _ name: String, evaluates invariants: [InvariantId] = [.instant, .presence, .rest],
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(run.result.violations.map(\.description), [], name, file: file, line: line)
    for invariant in invariants {
        XCTAssertGreaterThan(run.result.checksByInvariant[invariant, default: 0], 0, "\(name) never evaluates \(invariant.rawValue)", file: file, line: line)
    }
    XCTAssertEqual(run.result.worstBlankPt, 0, "\(name) shows a blank", file: file, line: line)
}
