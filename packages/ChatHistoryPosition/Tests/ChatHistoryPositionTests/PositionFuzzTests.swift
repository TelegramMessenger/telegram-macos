import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class PositionFuzzTests: XCTestCase {
    private var seeds: Int {
        Int(ProcessInfo.processInfo.environment["CHP_FUZZ_SEEDS"] ?? "") ?? 8
    }

    private var firstSeed: UInt64 {
        UInt64(ProcessInfo.processInfo.environment["CHP_FUZZ_FIRST_SEED"] ?? "") ?? 1
    }

    static func signature(_ violation: Violation) -> String {
        violation.invariant.rawValue + " " + String(violation.detail.unicodeScalars.filter { !CharacterSet.decimalDigits.contains($0) && $0 != "-" && $0 != "." })
    }

    static func violations(_ scenario: Scenario) -> [Violation] {
        let run = EngineHarness.run(scenario)
        var found = run.result.violations
        if run.result.worstBlankPt > 0 {
            found.append(Violation(invariant: .rest, frame: -1, detail: "blank \(run.result.worstBlankPt) pt"))
        }
        return found
    }

    private var profiles: [FuzzProfile] {
        guard let names = ProcessInfo.processInfo.environment["CHP_FUZZ_PROFILES"] else { return FuzzProfile.allCases }
        return names.split(separator: ",").compactMap { FuzzProfile(rawValue: String($0)) }
    }

    func testRandomStreamsRunCleanThroughTheOracle() {
        var classes: [String: (count: Int, example: String)] = [:]
        var order: [String] = []
        var runs = 0
        var checks = 0
        var failingRuns = 0
        let shrinks = ProcessInfo.processInfo.environment["CHP_FUZZ_NO_SHRINK"] == nil
        for profile in profiles {
            for seed in firstSeed..<(firstSeed + UInt64(seeds)) {
                let scenario = FuzzStreams.scenario(profile: profile, seed: seed)
                let run = EngineHarness.run(scenario)
                runs += 1
                checks += run.result.checks
                var found = run.result.violations
                if run.result.worstBlankPt > 0 {
                    found.append(Violation(invariant: .rest, frame: -1, detail: "blank \(run.result.worstBlankPt) pt"))
                }
                guard let first = found.first else { continue }
                failingRuns += 1
                let signature = PositionFuzzTests.signature(first)
                if let known = classes[signature] {
                    classes[signature] = (known.count + 1, known.example)
                    print("POSITION-FUZZ-FAIL \(profile.rawValue) \(seed) [known] \(signature)")
                    continue
                }
                var example = "\(profile.rawValue) seed \(seed): \(first)"
                if shrinks {
                    let shrunk = FuzzStreams.shrink(scenario) { trial in
                        PositionFuzzTests.violations(trial).contains { PositionFuzzTests.signature($0) == signature }
                    }
                    example += "\n\(FuzzStreams.describe(shrunk))\n\(PositionFuzzTests.violations(shrunk).prefix(3).map { $0.description }.joined(separator: "\n"))"
                }
                classes[signature] = (1, example)
                order.append(signature)
                print("POSITION-FUZZ-FAIL \(profile.rawValue) \(seed) [new] \(example)")
                fflush(stdout)
            }
        }
        print("POSITION-FUZZ: \(runs) runs, \(checks) checks, \(failingRuns) failing runs, \(classes.count) failure classes")
        let report = order.map { "[\(classes[$0]!.count)x] \(classes[$0]!.example)" }
        XCTAssertEqual(report, [], report.joined(separator: "\n\n"))
    }

    func testOpenSideClassesStillReproduce() {
        guard ProcessInfo.processInfo.environment["CHP_FUZZ_OPEN"] != nil else { return }
        let open: [(FuzzProfile, UInt64)] = [(.readingUpdates, 27), (.promptStream, 20), (.everything, 26)]
        for (profile, seed) in open {
            let found = PositionFuzzTests.violations(FuzzStreams.scenario(profile: profile, seed: seed))
            print("OPEN \(profile.rawValue) \(seed): \(found.first?.description ?? "clean")")
        }
    }
}
