import Metal
import XCTest
@testable import AgentHarnessApp

@MainActor
final class SettingsDustTests: XCTestCase {
    func testNothingHasMovedOnTheFirstFrame() {
        for across in stride(from: Float(0), through: 1, by: 0.05) {
            XCTAssertEqual(SettingsDustMotion.age(phase: SettingsDustMotion.start, across: across), 0, accuracy: 0.0001)
        }
    }

    func testTheLeftEdgeLeavesFirstAndTheRightEdgeWaits() {
        let early = SettingsDustMotion.start + 0.05
        XCTAssertGreaterThan(SettingsDustMotion.age(phase: early, across: 0), 0.05)
        XCTAssertEqual(SettingsDustMotion.age(phase: early, across: 1), 0, accuracy: 0.0001)
        var previous: Float = 2
        for across in stride(from: Float(0), through: 1, by: 0.1) {
            let age = SettingsDustMotion.age(phase: 0.7, across: across)
            XCTAssertLessThanOrEqual(age, previous)
            previous = age
        }
    }

    func testAParticleOnlyEverGetsOlder() {
        for across in [Float(0), 0.3, 0.6, 1] {
            var previous: Float = 0
            for step in 0 ... 120 {
                let age = SettingsDustMotion.age(phase: SettingsDustMotion.start + Float(step) * 0.01, across: across)
                XCTAssertGreaterThanOrEqual(age, previous - 0.0001)
                previous = age
            }
        }
    }

    func testTheEffectEndsWhenTheLastParticleHasFaded() {
        XCTAssertEqual(SettingsDustMotion.age(phase: SettingsDustMotion.end, across: 1), SettingsDustMotion.longest, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(SettingsDustMotion.age(phase: SettingsDustMotion.end, across: 0), SettingsDustMotion.longest)
        XCTAssertGreaterThan(SettingsDustMotion.duration, 0.8)
        XCTAssertLessThan(SettingsDustMotion.duration, 1.4)
    }

    func testTheCanvasReachesAsFarAsAParticleCanFly() {
        let reach = SettingsDustMotion.reach
        let age = SettingsDustMotion.longest
        XCTAssertGreaterThanOrEqual(reach.side, CGFloat(SettingsDustMotion.fastest * age))
        XCTAssertGreaterThanOrEqual(reach.up, CGFloat(SettingsDustMotion.fastest * age + SettingsDustMotion.lift * age * age))
        var lowest: Float = 0
        for step in 0 ... 150 {
            let moment = Float(step) * 0.01
            lowest = min(lowest, -SettingsDustMotion.fastest * moment + SettingsDustMotion.lift * moment * moment)
        }
        XCTAssertGreaterThanOrEqual(reach.down, CGFloat(-lowest))
    }

    func testALargeAreaGetsCoarserGrainsInsteadOfMoreOfThem() {
        XCTAssertEqual(SettingsDustMotion.cell([NSMakeSize(600, 70)]), 1)
        let cell = SettingsDustMotion.cell([NSMakeSize(900, 600), NSMakeSize(900, 600)])
        XCTAssertGreaterThan(cell, 1)
        XCTAssertLessThanOrEqual(Int(2 * (900 / cell) * (600 / cell)), SettingsDustMotion.budget + 1)
    }

    func testADismissArmsOnlyTheNextRemovalAndOnlyForAMoment() {
        XCTAssertFalse(SettingsDust.claim(now: 10))
        SettingsDust.arm(now: 10)
        XCTAssertTrue(SettingsDust.claim(now: 11))
        XCTAssertFalse(SettingsDust.claim(now: 11.1))
        SettingsDust.arm(now: 20)
        XCTAssertFalse(SettingsDust.claim(now: 24))
        XCTAssertFalse(SettingsDust.claim(now: 24.1))
    }

    func testAClosingAlertKeepsTheWindowShotOutOfTheDustForAMoment() {
        XCTAssertFalse(SettingsDust.isVeiled(now: 5))
        SettingsDust.veil(for: 0.4, now: 5)
        XCTAssertTrue(SettingsDust.isVeiled(now: 5.3))
        XCTAssertFalse(SettingsDust.isVeiled(now: 5.5))
    }

    func testAPageSwitchDropsAnArmedDismiss() {
        SettingsDust.arm(now: 10)
        SettingsDust.reset()
        XCTAssertFalse(SettingsDust.claim(now: 10.1))
    }

    func testTheShaderCompiles() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("no Metal device")
        }
        let library = try device.makeLibrary(source: SettingsDustRenderer.source, options: nil)
        XCTAssertNotNil(library.makeFunction(name: "dustVertex"))
        XCTAssertNotNil(library.makeFunction(name: "dustFragment"))
        XCTAssertEqual(MemoryLayout<SettingsDustUniforms>.stride, 48)
    }
}
