import CoreGraphics
import XCTest
@testable import HarnessCore

final class DictationFlightTests: XCTestCase {
    func testTheDuckSpraysSparksToEverySideFromItsBeak() {
        let mouth = CGPoint(x: 400, y: 300)
        let sparks = DictationDust.spray(from: mouth, count: 10, seed: 4)
        XCTAssertEqual(sparks.count, 10)
        XCTAssertEqual(sparks, DictationDust.spray(from: mouth, count: 10, seed: 4), "the same word sprays the same way")
        XCTAssertNotEqual(sparks, DictationDust.spray(from: mouth, count: 10, seed: 5))
        for spark in sparks {
            XCTAssertLessThanOrEqual(hypot(spark.start.x - mouth.x, spark.start.y - mouth.y), 3, "every spark starts at the beak")
            XCTAssertGreaterThan(hypot(spark.velocity.dx, spark.velocity.dy), 60)
            XCTAssertLessThan(spark.life, 0.6)
        }
        let sides = Set(DictationDust.spray(from: mouth, count: 40, seed: 9).map { ($0.velocity.dx > 0 ? 1 : 0) + ($0.velocity.dy > 0 ? 2 : 0) })
        XCTAssertEqual(sides.count, 4, "sparks leave to all sides, not only toward the field")
        XCTAssertTrue(DictationDust.spray(from: mouth, count: 0, seed: 1).isEmpty)
    }

    func testPiecesKeepTheirSpacesAndJoinBackToTheText() {
        for text in [" Please book a", "Hello world ", "Привет, как дела?", " one\ntwo", "", "   "] {
            XCTAssertEqual(DictationFlight.pieces(text).joined(), text, text)
        }
        XCTAssertEqual(DictationFlight.pieces(" Please book a"), [" Please", " book", " a"])
        XCTAssertEqual(DictationFlight.words(" Please book a"), ["Please", "book", "a"])
    }

    func testEachWordLandsAfterTheOneBeforeAndLongTextsFlyOnlyTheirFirstWords() {
        let landings = DictationFlight.landings(count: 3)
        XCTAssertEqual(landings.count, 3)
        XCTAssertEqual(landings[0], DictationFlight.duration * DictationFlight.landingShare, accuracy: 1e-9)
        XCTAssertEqual(landings[2] - landings[1], DictationFlight.stagger, accuracy: 1e-9)
        XCTAssertEqual(DictationFlight.landings(count: 40).count, DictationFlight.maximumWords)
        XCTAssertTrue(DictationFlight.landings(count: 0).isEmpty)
    }

    func testThePathBendsAwayFromTheStraightLineAndEndsOnTheCaret() {
        let start = CGPoint(x: 700, y: 950)
        let end = CGPoint(x: 400, y: 200)
        let control = DictationFlight.control(from: start, to: end)
        XCTAssertGreaterThan(hypot(control.x - (start.x + end.x) / 2, control.y - (start.y + end.y) / 2), 50)
        XCTAssertEqual(DictationFlight.point(at: 0, from: start, control: control, to: end), start)
        XCTAssertEqual(DictationFlight.point(at: 1, from: start, control: control, to: end), end)
    }

    func testAccessibilityRectsFlipIntoAppKitCoordinates() {
        let rect = DictationFlight.appKitRect(fromAccessibility: CGRect(x: 100, y: 200, width: 2, height: 18), primaryHeight: 982)
        XCTAssertEqual(rect, CGRect(x: 100, y: 764, width: 2, height: 18))
        XCTAssertTrue(DictationFlight.plausibleCaret(rect))
        XCTAssertFalse(DictationFlight.plausibleCaret(.zero))
        XCTAssertFalse(DictationFlight.plausibleCaret(CGRect(x: 10, y: 10, width: 300, height: 900)))
    }
}

final class DictationFlightPathTests: XCTestCase {
    func testAWordLeavesThePillOvershootsALittleAndStopsOnTheCaret() {
        let path = DictationFlightPath(from: CGPoint(x: 700, y: 950), to: CGPoint(x: 400, y: 300), intensity: 0.2, index: 0)
        XCTAssertEqual(path.point(at: 0), path.from)
        XCTAssertEqual(path.point(at: path.duration).x, path.to.x, accuracy: 0.01)
        XCTAssertEqual(path.point(at: path.duration).y, path.to.y, accuracy: 0.01)
        var past = false
        var t = 0.0
        while t < path.duration {
            past = past || path.point(at: t).y < path.to.y - 0.3
            t += 1.0 / 240
        }
        XCTAssertTrue(past, "the ease-out-back carries it past the caret")
        XCTAssertGreaterThanOrEqual(path.duration, 0.22)
        XCTAssertLessThanOrEqual(path.duration, 0.7)
    }

    func testLouderWordsFlyFasterAndHotter() {
        let calm = DictationFlightPath(from: .zero, to: CGPoint(x: 600, y: 300), intensity: 0.15, index: 1)
        let loud = DictationFlightPath(from: .zero, to: CGPoint(x: 600, y: 300), intensity: 0.8, index: 1)
        XCTAssertLessThan(loud.duration, calm.duration)
        XCTAssertGreaterThan(loud.startHeat, calm.startHeat)
        XCTAssertEqual(DictationFlightPath.intensity(dbfs: -60), 0.12, accuracy: 1e-6)
        XCTAssertEqual(DictationFlightPath.intensity(dbfs: 0), 0.92, accuracy: 1e-6)
    }

    func testEachWordBangsLikeTheCompactBlackHoleAndTheDustSlowsAndFades() {
        let dust = DictationDust.bang(centre: CGPoint(x: 100, y: 50), width: 60, count: 30, seed: 3)
        XCTAssertEqual(dust.count, 30)
        XCTAssertTrue(dust.allSatisfy { abs($0.start.x - 100) <= 21 && abs($0.start.y - 50) <= 1.5 })
        XCTAssertTrue(dust.allSatisfy { abs($0.velocity.dy) <= abs(hypot($0.velocity.dx, $0.velocity.dy / 0.42)) * 0.43 }, "the burst is flattened like the compact bang")
        XCTAssertTrue(dust.allSatisfy { $0.size <= 0.85 && $0.size >= 0.35 })
        let track = dust[1].track()
        XCTAssertEqual(track.count, DictationDust.steps + 1)
        XCTAssertLessThan(hypot(track.last!.velocity.dx, track.last!.velocity.dy), hypot(track[0].velocity.dx, track[0].velocity.dy) / 3)
        XCTAssertEqual(DictationDust.alpha(at: 0, life: 1), 1)
        XCTAssertEqual(DictationDust.alpha(at: 1, life: 1), 0)
        XCTAssertEqual(DictationDust.flash(at: 0), 1)
        XCTAssertLessThan(DictationDust.flash(at: 0.3), 0.05)
        XCTAssertGreaterThan(DictationDust.wave(at: 0.6, width: 60).radius, DictationDust.wave(at: 0.1, width: 60).radius)
        XCTAssertEqual(DictationDust.wave(at: 0.7, width: 60).alpha, 0, accuracy: 1e-6)
    }

    func testTheShockwaveIsAFlattenedRingOfDotsRacingOutward() {
        let dots = DictationDust.ring(count: 24, seed: 2)
        XCTAssertEqual(dots.count, 24)
        XCTAssertTrue(dots.allSatisfy { $0.size >= 0.3 && $0.size <= 0.7 })
        let centre = CGPoint(x: 100, y: 50)
        let early = DictationDust.ringPoint(centre: centre, angle: 0, lag: 1, at: 0.05, width: 60)
        let late = DictationDust.ringPoint(centre: centre, angle: 0, lag: 1, at: 0.6, width: 60)
        XCTAssertGreaterThan(late.x - centre.x, early.x - centre.x)
        let top = DictationDust.ringPoint(centre: centre, angle: .pi / 2, lag: 1, at: 0.6, width: 60)
        XCTAssertEqual(top.y - centre.y, (late.x - centre.x) * 0.4, accuracy: 0.01)
    }

    func testWordsLandWhereTheyWillBeTypedIncludingTheirSpaces() {
        let pieces = [" how", " are", "  you?"].map(DictationFlightText.init(piece:))
        XCTAssertEqual(pieces.map(\.word), ["how", "are", "you?"])
        XCTAssertEqual(pieces.map(\.leadingSpaces), [1, 1, 2])
        let landings = DictationFlightText.landings(pieces, caret: 100, width: { CGFloat($0.count) * 10 }, space: 5)
        XCTAssertEqual(landings.map(\.start), [105, 140, 180])
        XCTAssertEqual(landings.map(\.width), [30, 30, 40])
    }

    func testWordsThatDoNotFitLandAtTheStartOfTheNextLine() {
        let pieces = [" The", " weather", " is", " nice"].map(DictationFlightText.init(piece:))
        let landings = DictationFlightText.landings(pieces, caret: 150, line: 0, lineStart: 20, right: 200, width: { CGFloat($0.count) * 10 }, space: 5)
        XCTAssertEqual(landings.map(\.start), [155, 20, 95, 120])
        XCTAssertEqual(landings.map(\.line), [0, 1, 1, 1])
        let roomy = DictationFlightText.landings(pieces, caret: 150, line: 0, lineStart: nil, right: nil, width: { CGFloat($0.count) * 10 }, space: 5)
        XCTAssertTrue(roomy.allSatisfy { $0.line == 0 })
    }

    func testAWrappedWordStaysOnTheCaretLineWhenTheFieldGrowsUpward() {
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 159, line: 1, lineHeight: 17, fieldBottom: 146), 159, "Telegram's input: no room below, the field grows upward")
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 549, line: 1, lineHeight: 21, fieldBottom: 300), 528, "a tall field: the next line is below")
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 549, line: 2, lineHeight: 21, fieldBottom: 300), 507)
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 180, line: 3, lineHeight: 20, fieldBottom: 140), 160, "only the lines that fit go down")
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 549, line: 0, lineHeight: 21, fieldBottom: 300), 549)
        XCTAssertEqual(DictationFlightText.lineCentre(caret: 549, line: 1, lineHeight: 21, fieldBottom: nil), 528)
    }

    func testTheNextBatchContinuesAfterWordsStillInFlightEvenOnAWrappedLine() {
        let caret = CGPoint(x: 640, y: 159)
        let wrapped = (x: CGFloat(170), y: CGFloat(159), until: 10.5)
        XCTAssertEqual(DictationFlightText.start(caret: caret, inFlight: wrapped, now: 10.2), CGPoint(x: 170, y: 159), "a growing input wraps onto the same height with a smaller x")
        let below = (x: CGFloat(90), y: CGFloat(138), until: 10.5)
        XCTAssertEqual(DictationFlightText.start(caret: caret, inFlight: below, now: 10.2), CGPoint(x: 90, y: 138))
        XCTAssertEqual(DictationFlightText.start(caret: caret, inFlight: wrapped, now: 10.6), caret, "once those words are typed the caret is the truth again")
        XCTAssertEqual(DictationFlightText.start(caret: caret, inFlight: nil, now: 10.2), caret)
    }

    func testAWordWiderThanTheLineStillLandsAtTheLineStartOnce() {
        let pieces = ["Supercalifragilistic"].map(DictationFlightText.init(piece:))
        let landings = DictationFlightText.landings(pieces, caret: 20, line: 0, lineStart: 20, right: 100, width: { CGFloat($0.count) * 10 }, space: 5)
        XCTAssertEqual(landings.map(\.start), [20])
        XCTAssertEqual(landings.map(\.line), [0])
    }

    func testTheTintRunsFromAccentBlueToAlmostWhite() {
        XCTAssertGreaterThan(DictationFlightTint.tone(0).blue, DictationFlightTint.tone(0).red * 2.5)
        XCTAssertGreaterThan(DictationFlightTint.tone(1).red, 0.9)
    }


    func testAnEmptyFieldsCaretThatSitsAboveTheFieldMovesDownIntoIt() {
        let field = CGRect(x: 205, y: 422, width: 640, height: 260)
        XCTAssertEqual(DictationFlight.insideField(CGRect(x: 205, y: 401, width: 0, height: 21), field: field).minY, 422)
        XCTAssertEqual(DictationFlight.insideField(CGRect(x: 205, y: 430, width: 0, height: 21), field: field).minY, 430)
    }
}
