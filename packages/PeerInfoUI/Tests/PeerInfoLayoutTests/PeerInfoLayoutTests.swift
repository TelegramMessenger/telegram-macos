import Foundation
import XCTest
@testable import PeerInfoLayout

final class PeerInfoLayoutTests: XCTestCase {
    func testCardLayoutWidthClampsAndCaps() {
        let layout = PeerInfoCardLayout(maxWidth: 600, horizontalInset: 16, cornerRadius: 12)
        for (width, expected) in [(20, 0), (32, 0), (400, 368), (632, 600), (1000, 600), (100.5, 68.5)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(layout.width(for: width), expected)
        }
    }

    func testBlockWidthMatchesLegacyAndModernRules() {
        let card = PeerInfoCardLayout(maxWidth: 520, horizontalInset: 14, cornerRadius: 10)
        let cases: [(CGFloat, PeerInfoCardLayout?, CGFloat, CGFloat)] = [
            (800, card, 760, 520), (400, card, 360, 372),
            (800, nil, 760, 600), (400, nil, 360, 360), (39, nil, 0, 0), (40, nil, 0, 0)
        ]
        for (width, layout, legacy, modern) in cases {
            XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: width, outerHorizontalInset: 40, isLegacy: true, cardLayout: layout), legacy)
            XCTAssertEqual(PeerInfoRowMetrics.blockWidth(totalWidth: width, outerHorizontalInset: 40, isLegacy: false, cardLayout: layout), modern)
        }
    }

    func testActionRowHeight() {
        for (base, legacy, title, expected) in [(0, true, 16, 40), (8, true, 16, 48), (0, false, 16, 40), (5, false, 18, 47)] as [(CGFloat, Bool, CGFloat, CGFloat)] {
            XCTAssertEqual(PeerInfoRowMetrics.actionRowHeight(baseHeight: base, isLegacy: legacy, verticalInsets: 24, titleHeight: title), expected)
        }
    }

    func testBoldSelectionRangesRemapAndFilter() {
        let runs = [(0, 3), (4, 6), (10, 0), (15, 4), (30, 2)].map(NSRange.init(location:length:))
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
        for (name, position) in [("first", PeerInfoRowPosition.first), ("last", .last), ("inner", .inner), ("single", .single)] {
            XCTAssertEqual(PeerInfoRowPosition(rawValue: name), position)
        }
        XCTAssertNil(PeerInfoRowPosition(rawValue: "other"))
    }
}
