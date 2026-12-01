import XCTest
@testable import AgentHarnessApp

final class SettingsGrainFieldTests: XCTestCase {
    private static let height: Float = 12

    private static let width: Float = 640

    private func run(_ field: inout SettingsGrainField, frames: Int, level: Float, flow: Float = 0.5, energy: Float = 1) {
        for _ in 0 ..< frames {
            field.step(delta: 1 / 60, level: level, flow: flow, energy: energy, height: SettingsGrainFieldTests.height, width: SettingsGrainFieldTests.width)
        }
    }

    private func count(_ level: Float) -> Int {
        return SettingsGrainField.count(for: level, width: SettingsGrainFieldTests.width)
    }

    private func tenths(_ field: SettingsGrainField, level: Float) -> [Int] {
        var bins = [Int](repeating: 0, count: 10)
        for grain in field.grains where grain.x >= 0 && grain.x < level {
            bins[min(9, Int(grain.x / level * 10))] += 1
        }
        return bins
    }

    private func assertHolds(_ field: SettingsGrainField, _ level: Float, within share: Double = 0.06, file: StaticString = #filePath, line: UInt = #line) {
        let wanted = Double(count(level))
        XCTAssertEqual(Double(field.grains.count), wanted, accuracy: wanted * share, file: file, line: line)
    }

    func testHoldsTheCountForItsLength() {
        var field = SettingsGrainField(seed: 7)
        run(&field, frames: 1, level: 200)
        assertHolds(field, 200)
        run(&field, frames: 600, level: 200)
        assertHolds(field, 200)
        XCTAssertGreaterThan(field.grains.count, 1000)
    }

    func testAJumpLeavesNoHoleInTheStream() {
        var field = SettingsGrainField(seed: 33)
        run(&field, frames: 120, level: 20)
        for frames in [1, 30, 60, 120] {
            run(&field, frames: frames, level: 420, flow: 0.8)
            let bins = tenths(field, level: 420)
            XCTAssertGreaterThan(bins[0], bins[9] * 2, "\(bins)")
            for index in 1 ..< bins.count {
                XCTAssertLessThan(Double(bins[index]), Double(bins[index - 1]) * 1.2, "after \(frames) frames: \(bins)")
            }
            assertHolds(field, 420)
            if frames > 1 {
                XCTAssertFalse(field.grains.contains { $0.passed && $0.x < 419 }, "what had left the short bar does not ride inside the long one")
            }
        }
    }

    func testAFastSweepDoesNotPileUpAtTheTip() {
        var field = SettingsGrainField(seed: 35)
        run(&field, frames: 120, level: 30)
        var level: Float = 30
        while level < 400 {
            level = min(400, level + 2.5)
            run(&field, frames: 1, level: level, flow: 0.6)
        }
        let bins = tenths(field, level: 400)
        for index in 1 ..< bins.count {
            XCTAssertLessThan(Double(bins[index]), Double(bins[index - 1]) * 1.2, "\(bins)")
        }
        assertHolds(field, 400)
    }

    func testIsDenseAtTheStartThinAtTheTipAndAlmostEmptyBeyond() {
        var field = SettingsGrainField(seed: 31)
        run(&field, frames: 1, level: 200)
        let seeded = tenths(field, level: 200)
        XCTAssertGreaterThan(seeded[0], seeded[9] * 2)
        run(&field, frames: 1500, level: 200, flow: 1)
        let settled = tenths(field, level: 200)
        XCTAssertGreaterThan(settled[0], settled[9] * 2)
        XCTAssertLessThan(settled[0], settled[9] * 8)
        for index in 1 ..< settled.count {
            XCTAssertLessThan(Double(settled[index]), Double(settled[index - 1]) * 1.15, "density falls along the bar: \(settled)")
        }
        let past = field.grains.filter { $0.x > 280 && $0.x < 630 }
        XCTAssertGreaterThan(past.count, 80)
        XCTAssertLessThan(past.count * 4, settled[9] * 350 / 20, "past the tip the stream is a small share of the tip's density")
        XCTAssertTrue(past.allSatisfy(\.far))
        let tail = field.grains.filter { $0.x > 203 && $0.x < 240 && !$0.far }
        XCTAssertGreaterThan(tail.count, 20, "the stream thins out past the progress point instead of stopping at it")
    }

    func testGrainsRunToTheRightWithLittleSidewaysMotionAndSpeedUpTowardsTheTip() {
        var field = SettingsGrainField(seed: 11)
        run(&field, frames: 240, level: 160)
        var along: Float = 0
        var across: Float = 0
        var near: Float = 0
        var nearCount: Float = 0
        var far: Float = 0
        var farCount: Float = 0
        for grain in field.grains where grain.x > 0 {
            along += grain.vx
            across += abs(grain.vy)
            if grain.x < 30 {
                near += grain.vx
                nearCount += 1
            } else if grain.x > 130, grain.x < 160 {
                far += grain.vx
                farCount += 1
            }
        }
        XCTAssertGreaterThan(along, 0)
        XCTAssertLessThan(across, along * 0.08)
        XCTAssertGreaterThan(nearCount, 100)
        XCTAssertGreaterThan(farCount, 50)
        XCTAssertGreaterThan(far / farCount, near / nearCount * 2.5)
        XCTAssertGreaterThan(field.grains.filter { $0.vx > 0 }.count, field.grains.count * 95 / 100)
    }

    func testGrainsKeepApartInsteadOfClumping() {
        var field = SettingsGrainField(seed: 19)
        run(&field, frames: 1, level: 160)
        func closest(_ field: SettingsGrainField) -> Float {
            let picked = field.grains.filter { $0.x > 100 && $0.x < 140 }
            var total: Float = 0
            for grain in picked {
                var best = Float.greatestFiniteMagnitude
                for other in picked where other.x != grain.x || other.y != grain.y {
                    let dx = other.x - grain.x
                    let dy = other.y - grain.y
                    best = min(best, dx * dx + dy * dy)
                }
                total += best.squareRoot()
            }
            return total / Float(max(1, picked.count))
        }
        let random = closest(field)
        run(&field, frames: 400, level: 160)
        XCTAssertGreaterThan(closest(field), random * 1.25)
    }

    func testTheCursorPartsTheStream() {
        var field = SettingsGrainField(seed: 23)
        run(&field, frames: 240, level: 160)
        func around(_ field: SettingsGrainField) -> Int {
            return field.grains.filter { abs($0.x - 60) < 3 && abs($0.y - 6) < 3 }.count
        }
        let before = around(field)
        for _ in 0 ..< 120 {
            field.step(delta: 1 / 60, level: 160, flow: 0.5, energy: 1, height: SettingsGrainFieldTests.height, width: SettingsGrainFieldTests.width, cursor: SIMD2(60, 6))
        }
        XCTAssertGreaterThan(before, 8)
        XCTAssertLessThan(around(field) * 2, before)
        run(&field, frames: 300, level: 160)
        XCTAssertGreaterThan(around(field) * 2, before, "the gap closes when the cursor leaves")
    }

    func testGrainsStayInTheTubeAndFadeAtTheirEnd() {
        var field = SettingsGrainField(seed: 13)
        run(&field, frames: 400, level: 240, flow: 1)
        var values: [Float] = []
        field.write(into: &values, level: 240, width: SettingsGrainFieldTests.width)
        XCTAssertEqual(values.count, field.grains.count * SettingsGrainField.stride)
        for (index, grain) in field.grains.enumerated() {
            XCTAssertTrue(grain.x.isFinite && grain.y.isFinite)
            XCTAssertGreaterThanOrEqual(grain.x, -4)
            XCTAssertGreaterThanOrEqual(grain.y, grain.radius)
            XCTAssertLessThanOrEqual(grain.y, SettingsGrainFieldTests.height - grain.radius)
            XCTAssertLessThanOrEqual(grain.x, grain.far ? SettingsGrainFieldTests.width + 3 : 240 + grain.stop)
            let alpha = values[index * SettingsGrainField.stride + 3]
            XCTAssertGreaterThanOrEqual(alpha, 0)
            XCTAssertLessThanOrEqual(alpha, 1)
            if grain.x >= (grain.far ? SettingsGrainFieldTests.width + 2 : 240 + grain.stop - 1) {
                XCTAssertEqual(alpha, 0)
            }
        }
        XCTAssertTrue(stride(from: 3, to: values.count, by: SettingsGrainField.stride).contains { values[$0] > 0.5 })
    }

    func testSurvivesLongFramesAndOddInput() {
        var field = SettingsGrainField(seed: 27)
        run(&field, frames: 120, level: 300)
        for _ in 0 ..< 60 {
            field.step(delta: 0.3, level: 300, flow: 1.3, energy: 1, height: SettingsGrainFieldTests.height, width: SettingsGrainFieldTests.width)
        }
        field.step(delta: 1 / 60, level: .nan, flow: 1, energy: 1, height: SettingsGrainFieldTests.height, width: SettingsGrainFieldTests.width)
        field.step(delta: 1 / 60, level: 300, flow: 1, energy: 1, height: 0, width: SettingsGrainFieldTests.width)
        field.step(delta: 0, level: 300, flow: 1, energy: 1, height: SettingsGrainFieldTests.height, width: SettingsGrainFieldTests.width)
        assertHolds(field, 300)
        XCTAssertTrue(field.grains.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0.vx) < 400 && abs($0.vy) < 100 })
    }

    func testAFullBarKeepsNothingBeyondIt() {
        var field = SettingsGrainField(seed: 15)
        run(&field, frames: 90, level: SettingsGrainFieldTests.width + 14, flow: 1)
        assertHolds(field, SettingsGrainFieldTests.width + 14)
        XCTAssertTrue(field.grains.allSatisfy { $0.x <= SettingsGrainFieldTests.width + 17 })
    }

    func testOnlySettlesWithoutEnergy() {
        var field = SettingsGrainField(seed: 9)
        run(&field, frames: 120, level: 160)
        run(&field, frames: 120, level: 160, energy: 0)
        let before = field.grains.map(\.x).reduce(0, +) / Float(field.grains.count)
        run(&field, frames: 120, level: 160, energy: 0)
        let after = field.grains.map(\.x).reduce(0, +) / Float(field.grains.count)
        XCTAssertEqual(before, after, accuracy: 0.5)
        XCTAssertTrue(field.grains.allSatisfy { abs($0.vx) < 3 })
    }

    func testFollowsTheLevelBothWays() {
        var field = SettingsGrainField(seed: 5)
        run(&field, frames: 60, level: 100)
        var level: Float = 100
        for _ in 0 ..< 120 {
            level += 1
            run(&field, frames: 1, level: level)
        }
        assertHolds(field, 220)
        run(&field, frames: 2, level: 20)
        XCTAssertLessThan(field.grains.count, count(220) / 2)
        XCTAssertTrue(field.grains.allSatisfy { $0.far || $0.x <= 20 + $0.stop })
        run(&field, frames: 30, level: 20)
        let sprinkle = SettingsGrainField.source * (1 - SettingsGrainField.thinning) * SettingsGrainField.escape * (SettingsGrainFieldTests.width - 20)
        XCTAssertLessThan(Float(field.grains.filter(\.far).count), sprinkle * 1.4, "a retreat does not flood the rest of the track")
        assertHolds(field, 20, within: 0.2)
        run(&field, frames: 600, level: 20)
        assertHolds(field, 20, within: 0.2)
    }

    func testADotThatRunsOnDoesNotPopBrighterAtTheTip() {
        var field = SettingsGrainField(seed: 41)
        run(&field, frames: 300, level: 300)
        var values: [Float] = []
        var worst: Float = 0
        var promoted = 0
        for _ in 0 ..< 240 {
            var before: [SIMD2<Float>: Float] = [:]
            field.write(into: &values, level: 300, width: SettingsGrainFieldTests.width)
            for (index, grain) in field.grains.enumerated() where !grain.far {
                before[SIMD2(grain.tone, grain.radius)] = values[index * SettingsGrainField.stride + 3]
            }
            run(&field, frames: 1, level: 300)
            field.write(into: &values, level: 300, width: SettingsGrainFieldTests.width)
            for (index, grain) in field.grains.enumerated() where grain.far {
                guard let was = before[SIMD2(grain.tone, grain.radius)] else { continue }
                promoted += 1
                worst = max(worst, abs(values[index * SettingsGrainField.stride + 3] - was))
            }
        }
        XCTAssertGreaterThan(promoted, 50)
        XCTAssertLessThan(worst, 0.15)
    }

    func testTheTrailIsThereFromTheFirstFrame() {
        var field = SettingsGrainField(seed: 43)
        run(&field, frames: 1, level: 200)
        let trail = field.grains.filter { $0.passed && !$0.far && $0.x > 200 && $0.x < 216 }
        XCTAssertGreaterThan(trail.count, 15)
        XCTAssertTrue(field.grains.allSatisfy { $0.far || $0.x <= 200 + $0.stop })
    }

    func testABarAtRestIsDrawnAtOnceAndFillsANewWidth() {
        var field = SettingsGrainField(seed: 45)
        field.step(delta: 1 / 60, level: 654, flow: 0, energy: 0, height: SettingsGrainFieldTests.height, width: 640)
        var values: [Float] = []
        field.write(into: &values, level: 654, width: 640)
        func lit(_ from: Float, _ to: Float) -> Int {
            return field.grains.enumerated().filter { $0.element.x >= from && $0.element.x < to && values[$0.offset * SettingsGrainField.stride + 3] > 0.4 }.count
        }
        XCTAssertGreaterThan(lit(0, 320), 3000)
        XCTAssertGreaterThan(lit(560, 640), 150)
        field.step(delta: 1 / 60, level: 754, flow: 0, energy: 0, height: SettingsGrainFieldTests.height, width: 740)
        field.write(into: &values, level: 754, width: 740)
        XCTAssertGreaterThan(lit(650, 740), 150)
        XCTAssertGreaterThan(lit(0, 320), 3000)
    }

    func testTheSameSeedGivesTheSameField() {
        var first = SettingsGrainField(seed: 21)
        var second = SettingsGrainField(seed: 21)
        run(&first, frames: 90, level: 120, flow: 0.8)
        run(&second, frames: 90, level: 120, flow: 0.8)
        XCTAssertEqual(first.grains.map(\.x), second.grains.map(\.x))
        XCTAssertEqual(first.grains.map(\.y), second.grains.map(\.y))
    }
}
