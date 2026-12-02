import Foundation
@_spi(LoomBench) import LoomCore

enum StyleBench {
    static func run(shared: Bool, unique: Bool, plainConstants: Int) {
        let document = LoomBenchStyleFixture.document(unique: unique, plainConstants: plainConstants)
        let documents = unique ? (0..<10).map { LoomBenchStyleFixture.document(unique: true, window: $0, plainConstants: plainConstants) }
                               : Array(repeating: document, count: 10)
        let warm = LoomBenchStyleFixture.make(document: document, shared: shared)
        let expected = LoomBenchStyleFixture.counts(warm)
        let before = Measure.footprintKB()
        var samples: [Double] = []
        var held: [LoomRuntime] = []
        for _ in 0..<30 {
            held.removeAll()
            let start = Measure.counters()
            held = documents.map { LoomBenchStyleFixture.make(document: $0, shared: shared) }
            let instructions = Measure.counters().instructions - start.instructions
            guard instructions > 0 else { exit(1) }
            samples.append(instructions * 100_000)
            guard held.allSatisfy({ LoomBenchStyleFixture.counts($0).elements == expected.elements }) else { exit(1) }
        }
        let opened = Measure.footprintKB()
        print("styles shared=\(shared) unique=\(unique) plainConstants=\(plainConstants) elementsPerWindow=\(expected.elements) staticStylesPerWindow=\(expected.staticStyles) rareBoxesPerWindow=\(expected.rareBoxes) instructionsPerOpen=\(Measure.median(samples)) footprintDeltaKiB=\(opened - before)")
        print("perf styleInstructionsPerOpen=\(Measure.median(samples))")
        Measure.hold()
        let heldMalloc = Measure.mallocKB()
        held.removeAll()
        print("perf styleRetainedMallocKiB=\(heldMalloc - Measure.mallocKB())")
        print("styles footprintAfterCloseKiB=\(Measure.footprintKB())")
    }
}
