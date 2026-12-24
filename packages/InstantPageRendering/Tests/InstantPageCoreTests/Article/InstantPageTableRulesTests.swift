import TelegramCore
import XCTest
@testable import InstantPageCore

private func cell(colspan: Int32, rowspan: Int32, text: RichText? = nil) -> InstantPageTableCell {
    return InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: colspan, rowspan: rowspan)
}

private func row(_ cells: InstantPageTableCell...) -> InstantPageTableRow {
    return InstantPageTableRow(cells: cells)
}

final class InstantPageTableRulesTests: XCTestCase {
    func testClampLeavesOrdinarySpansUntouched() {
        XCTAssertEqual(clampedTableSpan(1, max: 4), 1)
        XCTAssertEqual(clampedTableSpan(2, max: 4), 2)
        XCTAssertEqual(clampedTableSpan(4, max: 4), 4)
    }

    func testClampTreatsUnsetOrNegativeAsOne() {
        XCTAssertEqual(clampedTableSpan(0, max: 4), 1)
        XCTAssertEqual(clampedTableSpan(-1, max: 4), 1)
        XCTAssertEqual(clampedTableSpan(Int32.min, max: 4), 1)
    }

    func testClampCapsAtTheUpperBound() {
        XCTAssertEqual(clampedTableSpan(5, max: 4), 4)
        XCTAssertEqual(clampedTableSpan(2_000_000_000, max: 3), 3)
        XCTAssertEqual(clampedTableSpan(Int32.max, max: 2), 2)
    }

    func testClampNeverReturnsLessThanOneEvenWithEmptyBound() {
        XCTAssertEqual(clampedTableSpan(Int32.max, max: 0), 1)
        XCTAssertEqual(clampedTableSpan(5, max: -3), 1)
    }

    func testColumnCountIsTheWidestRow() {
        let rows = [row(cell(colspan: 1, rowspan: 1)),
                    row(cell(colspan: 1, rowspan: 1), cell(colspan: 1, rowspan: 1), cell(colspan: 1, rowspan: 1))]
        XCTAssertEqual(maxTableColumnCount(rows), 3)
        XCTAssertEqual(maxTableColumnCount([]), 0)
    }

    func testNormalizationBoundsEveryMaliciousSpanToTheTableSize() {
        let rows = [row(cell(colspan: Int32.max, rowspan: Int32.max),
                        cell(colspan: 2_000_000_000, rowspan: 1)),
                    row(cell(colspan: 1, rowspan: 1),
                        cell(colspan: 1, rowspan: 1))]
        let normalized = tableRowsWithClampedSpans(rows)
        let columnBound = maxTableColumnCount(rows)
        let rowBound = rows.count
        for row in normalized {
            for cell in row.cells {
                XCTAssertGreaterThanOrEqual(cell.colspan, 1)
                XCTAssertGreaterThanOrEqual(cell.rowspan, 1)
                XCTAssertLessThanOrEqual(Int(cell.colspan), columnBound)
                XCTAssertLessThanOrEqual(Int(cell.rowspan), rowBound)
            }
        }
        XCTAssertEqual(normalized[0].cells[0].colspan, 2)
        XCTAssertEqual(normalized[0].cells[0].rowspan, 2)
    }

    func testNormalizationKeepsValidTablesIdentical() {
        let rows = [row(cell(colspan: 2, rowspan: 1), cell(colspan: 1, rowspan: 2)),
                    row(cell(colspan: 1, rowspan: 1), cell(colspan: 1, rowspan: 1), cell(colspan: 1, rowspan: 1))]
        let normalized = tableRowsWithClampedSpans(rows)
        XCTAssertEqual(normalized, rows)
    }
}
