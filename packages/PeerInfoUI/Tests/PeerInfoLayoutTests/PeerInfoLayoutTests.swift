import Foundation
import XCTest
@testable import PeerInfoLayout

final class PeerInfoLayoutTests: XCTestCase {
    func testCardLayoutWidthClampsAndCaps() {
        let layout = PeerInfoCardLayout(maxWidth: 600, horizontalInset: 16, cornerRadius: 12)
        XCTAssertEqual(layout.width(for: 20), 0)
        XCTAssertEqual(layout.width(for: 32), 0)
        XCTAssertEqual(layout.width(for: 400), 368)
        XCTAssertEqual(layout.width(for: 632), 600)
        XCTAssertEqual(layout.width(for: 1000), 600)
        XCTAssertEqual(layout.width(for: 100.5), 68.5)
    }

    func testBlockWidthMatchesLegacyAndModernRules() {
        let card = PeerInfoCardLayout(maxWidth: 520, horizontalInset: 14, cornerRadius: 10)
        XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: 800, outerHorizontalInset: 40, isLegacy: true, cardLayout: card), 760)
        XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: 800, outerHorizontalInset: 40, isLegacy: false, cardLayout: card), 520)
        XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: 400, outerHorizontalInset: 40, isLegacy: false, cardLayout: card), 372)
        XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: 800, outerHorizontalInset: 40, isLegacy: false, cardLayout: nil), 600)
        XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: 400, outerHorizontalInset: 40, isLegacy: false, cardLayout: nil), 360)
    }

    func testBlockWidthNeverBecomesNegativeWithoutCardLayout() {
        for (width, expected) in [(39, 0), (40, 0), (400, 360)] as [(CGFloat, CGFloat)] {
            for isLegacy in [true, false] {
                XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: width, outerHorizontalInset: 40, isLegacy: isLegacy, cardLayout: nil), expected)
            }
        }
    }

    func testActionRowHeight() {
        XCTAssertEqual(PeerInfoRowMetrics.actionRowHeight(baseHeight: 0, isLegacy: true, verticalInsets: 24, titleHeight: 16), 40)
        XCTAssertEqual(PeerInfoRowMetrics.actionRowHeight(baseHeight: 8, isLegacy: true, verticalInsets: 24, titleHeight: 16), 48)
        XCTAssertEqual(PeerInfoRowMetrics.actionRowHeight(baseHeight: 0, isLegacy: false, verticalInsets: 24, titleHeight: 16), 40)
        XCTAssertEqual(PeerInfoRowMetrics.actionRowHeight(baseHeight: 5, isLegacy: false, verticalInsets: 24, titleHeight: 18), 47)
    }

    func testBoldSelectionRangesRemapAndFilter() {
        let runs = [
            NSRange(location: 0, length: 3),
            NSRange(location: 4, length: 6),
            NSRange(location: 10, length: 0),
            NSRange(location: 15, length: 4),
            NSRange(location: 30, length: 2),
        ]
        let selection = NSRange(location: 5, length: 12)
        XCTAssertEqual(PeerInfoRowMetrics.boldSelectionRanges(boldRuns: runs, in: selection), [0 ..< 5, 10 ..< 12])
        XCTAssertEqual(PeerInfoRowMetrics.boldSelectionRanges(boldRuns: runs, in: NSRange(location: 20, length: 5)), [])
    }

    func testSingleWholeLinkValidation() {
        XCTAssertTrue(PeerInfoRowMetrics.isSingleWholeLink(text: "  Telegram \n", links: [NSRange(location: 2, length: 8)]))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "   ", links: [NSRange(location: 0, length: 3)]))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "Visit Telegram", links: [NSRange(location: 6, length: 8)]))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "AB", links: [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)]))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "AB", links: []))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "AB", links: [NSRange(location: 0, length: 10)]))
        XCTAssertFalse(PeerInfoRowMetrics.isSingleWholeLink(text: "AB", links: [NSRange(location: NSNotFound, length: 1)]))
    }

    func testRowPositionRawValues() {
        XCTAssertEqual(PeerInfoRowPosition(rawValue: "first"), .first)
        XCTAssertEqual(PeerInfoRowPosition(rawValue: "last"), .last)
        XCTAssertEqual(PeerInfoRowPosition(rawValue: "inner"), .inner)
        XCTAssertEqual(PeerInfoRowPosition(rawValue: "single"), .single)
        XCTAssertNil(PeerInfoRowPosition(rawValue: "other"))
    }
}
