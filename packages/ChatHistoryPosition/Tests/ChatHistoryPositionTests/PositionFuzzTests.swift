import XCTest
import ChatHistoryPosition

final class PositionFuzzTests: XCTestCase {
    private var seeds: Int { Int(ProcessInfo.processInfo.environment["CHP_FUZZ_SEEDS"] ?? "") ?? 8 }
    private var firstSeed: UInt64 { UInt64(ProcessInfo.processInfo.environment["CHP_FUZZ_FIRST_SEED"] ?? "") ?? 1 }

    private var profiles: [FuzzProfile] {
        guard let names = ProcessInfo.processInfo.environment["CHP_FUZZ_PROFILES"] else { return FuzzProfile.allCases }
        return names.split(separator: ",").compactMap { FuzzProfile(rawValue: String($0)) }
    }

    static func signature(_ violation: Violation) -> String {
        violation.invariant.rawValue + " " + String(violation.detail.unicodeScalars.filter { !CharacterSet.decimalDigits.contains($0) && $0 != "-" && $0 != "." })
    }

    static func violations(_ scenario: Scenario) -> [Violation] {
        let run = EngineHarness.run(scenario)
        var found = run.result.violations
        if run.result.worstBlankPt > 0 { found.append(Violation(invariant: .rest, frame: -1, detail: "blank \(run.result.worstBlankPt) pt")) }
        return found
    }

    func testRandomStreamsRunCleanThroughTheOracle() {
        var classes: [String: (count: Int, example: String)] = [:], order: [String] = []
        let shrinks = ProcessInfo.processInfo.environment["CHP_FUZZ_NO_SHRINK"] == nil
        for profile in profiles {
            for seed in firstSeed..<(firstSeed + UInt64(seeds)) {
                let scenario = FuzzStreams.scenario(profile: profile, seed: seed)
                guard let first = Self.violations(scenario).first else { continue }
                let sig = Self.signature(first)
                if let known = classes[sig] { classes[sig] = (known.count + 1, known.example); continue }
                var example = "\(profile.rawValue) seed \(seed): \(first)"
                if shrinks {
                    let shrunk = FuzzStreams.shrink(scenario) { Self.violations($0).contains { Self.signature($0) == sig } }
                    example += "\n\(FuzzStreams.describe(shrunk))\n\(Self.violations(shrunk).prefix(3).map(\.description).joined(separator: "\n"))"
                }
                classes[sig] = (1, example)
                order.append(sig)
            }
        }
        let report = order.map { "[\(classes[$0]!.count)x] \(classes[$0]!.example)" }
        XCTAssertEqual(report, [], report.joined(separator: "\n\n"))
    }
}
