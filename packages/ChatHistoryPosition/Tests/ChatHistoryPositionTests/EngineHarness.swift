import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

struct EngineRun {
    let result: RunResult
    let runner: ScenarioRunner
    let engine: PositionEngine

    var decisions: [DecisionRecord] { result.decisions }

    func lastDecision(by frame: Int) -> DecisionRecord? {
        result.decisions.last { $0.frame <= frame }
    }

    func ends(_ id: IntentId) -> [NavigationEnd] {
        result.navigationEnds.filter { $0.end.id == id }.map { $0.end }
    }

    func intentId(_ index: Int) -> IntentId {
        result.intents[index].intent.id
    }

    func lastIntentId() -> IntentId {
        result.intents.last!.intent.id
    }

    func presentedTop(_ key: RowKey, at frame: Int) -> Double? {
        result.row(key, at: frame)?.presentedTopPt
    }

    func teleports(from frame: Int) -> Int {
        let samples = result.samples.filter { $0.frame >= frame }
        return zip(samples, samples.dropFirst()).filter { abs($1.presentedOffsetPt - $0.presentedOffsetPt) > $1.heightPt }.count
    }

    func requests(containing text: String) -> [String] {
        result.decisions.flatMap { $0.requests }.filter { $0.contains(text) }
    }
}

enum EngineHarness {
    static func key(_ row: Int) -> RowKey {
        RowKey(1_000 + Int64(row))
    }

    static func run(_ scenario: Scenario, configuration: PositionConfiguration = PositionConfiguration()) -> EngineRun {
        let engine = PositionEngine(lines: scenario.world.lines, configuration: configuration)
        let referee = ContractReferee(policy: configuration.motion)
        let runner = ScenarioRunner(scenario, decider: engine, referee: referee)
        referee.sim = runner.sim
        let result = runner.run()
        return EngineRun(result: result, runner: runner, engine: engine)
    }
}

func assertClean(_ run: EngineRun, _ name: String, evaluates invariants: [InvariantId] = [.instant, .presence, .rest],
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(run.result.violations.map { $0.description }, [], name, file: file, line: line)
    for invariant in invariants {
        XCTAssertGreaterThan(run.result.checksByInvariant[invariant, default: 0], 0, "\(name) never evaluates \(invariant.rawValue)", file: file, line: line)
    }
    XCTAssertEqual(run.result.worstBlankPt, 0, "\(name) shows a blank", file: file, line: line)
    XCTAssertEqual(run.engine.counters.offsetDrifts, 0, "\(name) drifted from the surface's offset", file: file, line: line)
}

func assertNoFailures(_ failures: [String], _ name: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(failures, [], name, file: file, line: line)
}
