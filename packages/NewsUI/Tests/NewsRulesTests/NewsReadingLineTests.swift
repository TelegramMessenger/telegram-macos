import NewsRules
import XCTest

final class NewsReadingLineTests: XCTestCase {
    private let line = NewsReadingLine(height: 650, topInset: 50)

    func testTheLineComesDownToAThirdOfTheFeedWithTheFirstPoints() {
        XCTAssertEqual([-5, 0, 100, 200, 900].map(line.line(at:)), [0, 0, 100, 200, 200])
        XCTAssertEqual(NewsReadingLine(height: 40, topInset: 50).line(at: 100), 0)
        XCTAssertEqual([-5, 100, 900].map { line.probe(at: $0, hold: nil) }, [-5, 200, 1100])
    }

    func testAPostUnderTheLineNeedsNoHold() {
        XCTAssertNil(line.hold(on: CGRect(x: 0, y: 150, width: 10, height: 100), at: 100))
        XCTAssertNil(line.hold(on: CGRect(x: 0, y: 200, width: 10, height: 100), at: 100))
        XCTAssertNotNil(line.hold(on: CGRect(x: 0, y: 100, width: 10, height: 100), at: 100))
        XCTAssertNotNil(line.hold(on: CGRect(x: 0, y: 201, width: 10, height: 100), at: 100))
        XCTAssertNil(line.hold(on: CGRect(x: 0, y: 500, width: 10, height: 0), at: 100))
    }

    func testAHoldPutsTheLineIntoThePostAndLetsGoWithTheScroll() throws {
        let hold = try XCTUnwrap(line.hold(on: CGRect(x: 0, y: 500, width: 10, height: 100), at: 100))
        XCTAssertEqual(line.probe(at: 100, hold: hold), 501)
        XCTAssertEqual([100, 250.5, -50.5, 401, 900].map(hold.shift(at:)), [301, 150.5, 150.5, 0, 0])
        XCTAssertEqual([100, 400, 401, 402, -201].map(hold.isPassed(at:)), [false, false, true, true, true])
    }

    func testAHoldReachesUpToAPostAboveTheLine() throws {
        let hold = try XCTUnwrap(line.hold(on: CGRect(x: 0, y: 20, width: 10, height: 79), at: 100))
        XCTAssertEqual(line.probe(at: 100, hold: hold), 21)
        XCTAssertEqual([100, 189.5, 279].map(hold.shift(at:)), [-179, -89.5, 0])
        XCTAssertEqual([278, 279].map(hold.isPassed(at:)), [false, true])
    }

    func testAHoldThatShiftsNothingIsPassedAtOnce() throws {
        let hold = try XCTUnwrap(line.hold(on: CGRect(x: 0, y: 199, width: 10, height: 1), at: 100))
        XCTAssertEqual(hold.shift(at: 100), 0)
        XCTAssertTrue(hold.isPassed(at: 100))
        let small = try XCTUnwrap(line.hold(on: CGRect(x: 0, y: 199.5, width: 10, height: 0.5), at: 100))
        XCTAssertEqual([100, 100.25].map(small.shift(at:)), [0.5, 0.25])
    }

    func testTheReadPartOfAPostIsBetweenZeroAndOne() {
        let post = CGRect(x: 0, y: 100, width: 10, height: 200)
        XCTAssertEqual([50, 100, 150, 300, 400].map { NewsReadingLine.fraction(of: $0, in: post) }, [0, 0, 0.25, 1, 1])
        XCTAssertEqual(NewsReadingLine.fraction(of: 100.5, in: CGRect(x: 0, y: 100, width: 10, height: 1)), 0.5)
        XCTAssertEqual(NewsReadingLine.fraction(of: 150, in: CGRect(x: 0, y: 100, width: 10, height: 0)), 0)
    }

    private func led(from first: CGFloat = 100, to shown: CGFloat = 104, model: CGFloat = 200, after passed: TimeInterval = 0.0078125, target: TimeInterval = 0.015625) -> CGFloat {
        var lead = NewsReadingLead()
        lead.rest(at: first, now: 0)
        return lead.offset(shown: shown, model: model, now: passed, target: passed + target)
    }

    func testTheReadingLeadsTheScrollByHalfTheTimeToTheNextFrame() {
        XCTAssertEqual(led(), 108)
        XCTAssertEqual(led(to: 96, model: 0), 92)
        var lead = NewsReadingLead()
        lead.rest(at: 100, now: 8)
        XCTAssertEqual(lead.offset(shown: 104, model: 200, now: 8.0078125, target: 8.0234375), 108)
        XCTAssertEqual(lead.offset(shown: 106, model: 200, now: 8.0087890625, target: 8.0244140625), 106)
        XCTAssertEqual(led(target: 0), 104)
        XCTAssertEqual(led(target: -0.015625), 104)
    }

    func testTheLeadStopsAtTheOffsetThatTheScrollWillReach() {
        XCTAssertEqual(led(model: 106), 106)
        XCTAssertEqual(led(model: 108), 108)
        XCTAssertEqual(led(to: 96, model: 94), 94)
        XCTAssertEqual(led(model: 104), 108)
        XCTAssertEqual(led(model: 100), 108)
    }

    func testAnOldOrARepeatedSampleGivesNoLead() {
        XCTAssertEqual([0.001, 0.002, 0.05, 1].map { led(after: $0) }, [104, 104, 104, 104])
        XCTAssertGreaterThan(led(after: 0.0021), 104)
        XCTAssertGreaterThan(led(after: 0.0499), 104)
        var lead = NewsReadingLead()
        XCTAssertEqual(lead.offset(shown: 104, model: 200, now: 0, target: 1), 104)
        XCTAssertEqual(lead.offset(shown: 108, model: 200, now: 0.0078125, target: 0.0234375), 112)
        XCTAssertEqual(lead.offset(shown: 116, model: 200, now: 0.015625, target: 0.03125), 124)
    }

    func testASampleWithoutALeadStillCountsForTheNextOne() {
        var lead = NewsReadingLead()
        lead.rest(at: 0, now: 0)
        XCTAssertEqual(lead.offset(shown: 100, model: 200, now: 1, target: 1.015625), 100)
        XCTAssertEqual(lead.offset(shown: 104, model: 200, now: 1.0078125, target: 1.0234375), 108)
        XCTAssertEqual(lead.offset(shown: 110, model: 200, now: 1.015625, target: 1.015625), 110)
        XCTAssertEqual(lead.offset(shown: 112, model: 200, now: 1.0234375, target: 1.0390625), 114)
    }
}
