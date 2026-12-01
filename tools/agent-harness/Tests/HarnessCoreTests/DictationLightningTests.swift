import CoreGraphics
import XCTest
@testable import HarnessCore

final class DictationLightningTests: XCTestCase {
    func testJaggedSparkKeepsItsEndsAndDoublesItsPointsPerLevel() {
        let a = CGPoint(x: 10, y: 20)
        let b = CGPoint(x: 22, y: 26)
        let points = DictationLightning.jag(from: a, to: b, roughness: 0.4, depth: 3, seed: 4)
        XCTAssertEqual(points.count, 9)
        XCTAssertEqual(points.first, a)
        XCTAssertEqual(points.last, b)
        XCTAssertEqual(points, DictationLightning.jag(from: a, to: b, roughness: 0.4, depth: 3, seed: 4))
        XCTAssertNotEqual(points, DictationLightning.jag(from: a, to: b, roughness: 0.4, depth: 3, seed: 5))
    }

    func testSparksAreShortAndHugTheWord() {
        let centre = CGPoint(x: 400, y: 300)
        let word = CGRect(x: centre.x - 24, y: centre.y - 9, width: 48, height: 18)
        for step in 0..<DictationLightning.steps {
            let sparks = DictationLightning.sparks(centre: centre, width: 48, height: 18, count: 13, seed: 9, step: step)
            XCTAssertEqual(sparks.count, 13)
            for spark in sparks {
                XCTAssertLessThan(hypot(spark.points.last!.x - spark.points[0].x, spark.points.last!.y - spark.points[0].y), 24)
                for point in spark.points {
                    XCTAssertTrue(word.insetBy(dx: -22, dy: -22).contains(point))
                }
                XCTAssertTrue(word.insetBy(dx: -4, dy: -4).contains(spark.points[0]))
            }
        }
    }

    func testEveryStepIsANewDischarge() {
        let first = DictationLightning.sparks(centre: .zero, width: 40, height: 16, count: 10, seed: 3, step: 0)
        XCTAssertNotEqual(first, DictationLightning.sparks(centre: .zero, width: 40, height: 16, count: 10, seed: 3, step: 1))
        XCTAssertEqual(first, DictationLightning.sparks(centre: .zero, width: 40, height: 16, count: 10, seed: 3, step: 0))
    }

    func testSomeSparksCrawlAlongTheWordAndTheRestSpikeOut() {
        var arcs = 0
        var spikes = 0
        for step in 0..<DictationLightning.steps {
            for spark in DictationLightning.sparks(centre: .zero, width: 60, height: 18, count: 13, seed: 1, step: step) {
                if spark.weight <= 0.8, spark.points.count == 5, abs(spark.points[0].y) > 9.5 || abs(spark.points[0].x) > 31 {
                    arcs += 1
                } else {
                    spikes += 1
                }
            }
        }
        XCTAssertGreaterThan(arcs, 10)
        XCTAssertGreaterThan(spikes, arcs)
    }

    func testPerimeterRunsAroundTheWordWithOutwardNormals() {
        let centre = CGPoint(x: 10, y: 10)
        for k in 0..<40 {
            let (point, normal) = DictationLightning.perimeter(CGFloat(k) / 40, centre: centre, width: 30, height: 12)
            XCTAssertEqual(hypot(normal.dx, normal.dy), 1, accuracy: 1e-9)
            XCTAssertGreaterThan((point.x - centre.x) * normal.dx + (point.y - centre.y) * normal.dy, 0)
            XCTAssertLessThanOrEqual(abs(point.x - centre.x), 16.5 + 1e-9)
            XCTAssertLessThanOrEqual(abs(point.y - centre.y), 7 + 1e-9)
        }
    }

    func testFlickerIsSteppedShortAndDiesDown() {
        XCTAssertEqual(DictationLightning.life, Double(DictationLightning.steps) / 60, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(DictationLightning.life, 0.3)
        let values = (0...DictationLightning.steps).map { DictationLightning.brightness(step: $0) }
        XCTAssertEqual(values.first, 1)
        XCTAssertEqual(values.last, 0)
        XCTAssertLessThanOrEqual(Set(values).count, 7)
        XCTAssertLessThan(values[1], values[0])
        XCTAssertLessThan(values[DictationLightning.steps - 1], values[0])
        XCTAssertGreaterThan(DictationLightning.count(step: 0, of: 13), DictationLightning.count(step: DictationLightning.steps - 1, of: 13))
        XCTAssertEqual(DictationLightning.count(step: 0, of: 13), 13)
        XCTAssertGreaterThanOrEqual(DictationLightning.count(step: 100, of: 2), 2)
        XCTAssertEqual(DictationLightning.blink.first, 1)
        XCTAssertEqual(DictationLightning.blink.last, 0)
        XCTAssertTrue(DictationLightning.blink.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertLessThan(Double(DictationLightning.blink.count - 1) * DictationLightning.step, 0.1)
    }

    func testSomeSparksFlashAcrossTheWordItself() {
        let centre = CGPoint(x: 50, y: 50)
        var across = 0
        for step in 0..<DictationLightning.steps {
            for spark in DictationLightning.sparks(centre: centre, width: 60, height: 18, count: 13, seed: 2, step: step) where abs(spark.points[0].y - centre.y) < 7.5 && abs(spark.points[0].x - centre.x) < 29 {
                across += 1
                XCTAssertLessThanOrEqual(spark.points.last!.x, centre.x + 30 + 1e-9)
            }
        }
        XCTAssertGreaterThan(across, 10)
    }

    func testTheWordDissolvesIntoAFewFineParticlesFromItsGlyphs() {
        let centre = CGPoint(x: 200, y: 100)
        let dust = DictationLightning.dissolve(centre: centre, width: 50, height: 18, count: 16, seed: 4)
        XCTAssertEqual(dust.count, 16)
        for grain in dust {
            XCTAssertLessThanOrEqual(abs(grain.start.x - centre.x), 24 + 1e-9)
            XCTAssertLessThanOrEqual(abs(grain.start.y - centre.y), 5.8 + 1e-9)
            XCTAssertLessThan(grain.size, 0.8)
            XCTAssertLessThanOrEqual(grain.life, 0.36 + 1e-9)
            let end = grain.track().last!.position
            XCTAssertGreaterThan(hypot(end.x - centre.x, end.y - centre.y), hypot(grain.start.x - centre.x, grain.start.y - centre.y) - 4)
        }
        XCTAssertEqual(dust, DictationLightning.dissolve(centre: centre, width: 50, height: 18, count: 16, seed: 4))
    }

    func testRibbonTapersTowardTheTip() {
        let points = (0...8).map { CGPoint(x: CGFloat($0) * 10, y: 0) }
        let outline = DictationLightning.ribbon(points, width: 6)
        XCTAssertEqual(outline.count, points.count * 2)
        XCTAssertEqual(outline[0].y - outline[outline.count - 1].y, 6, accuracy: 1e-6)
        XCTAssertEqual(outline[8].y - outline[9].y, 6 * 0.25, accuracy: 1e-6)
        XCTAssertTrue(DictationLightning.ribbon([.zero], width: 6).isEmpty)
    }

    func testSparksTakeTheFlyingWordsBlueByDefault() {
        XCTAssertEqual(DictationLightningPalette.current, .ice)
        XCTAssertEqual(DictationLightningPalette.ice.glow, DictationRGB(0.36, 0.60, 0.98))
        XCTAssertEqual(DictationLightningPalette.ice.core, DictationRGB(0.96, 0.98, 1.0))
        XCTAssertGreaterThan(DictationLightningPalette.ember.glow.red, DictationLightningPalette.ember.glow.blue)
    }
}
