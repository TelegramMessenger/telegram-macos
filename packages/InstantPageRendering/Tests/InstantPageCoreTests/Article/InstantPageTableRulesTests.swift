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

    func testEmptyTablesAndRowsKeepOnlyTheBorder() {
        for rows in [[], [row()], [row(), row()]] {
            XCTAssertEqual(tableRowsWithClampedSpans(rows), rows)
            for mode in [InstantPageTableRowMode.reader, .richMessage] {
                XCTAssertEqual(layoutInstantPageTableRows(rows, columnWidths: [], borderWidth: 2, mode: mode, makeCell: { _, _, _, _ in ((), 20) }, finalize: { _, _ in XCTFail() }), 2)
            }
        }
    }

    func testPlacedCellsSkipColumnsCoveredFromEarlierRows() {
        var columns = InstantPageTableColumns()
        func place(_ cells: [InstantPageTableCell], in row: Int) -> [Range<Int>] {
            var next = 0
            return cells.map { columns.place($0, in: row, nextColumn: &next) }
        }
        XCTAssertEqual(place([cell(colspan: 2, rowspan: 3), cell(colspan: 1, rowspan: 2), cell(colspan: 0, rowspan: 0)], in: 0), [0 ..< 2, 2 ..< 3, 3 ..< 4])
        XCTAssertEqual(place([cell(colspan: 1, rowspan: 1)], in: 1), [3 ..< 4])
        XCTAssertEqual(place([cell(colspan: 2, rowspan: 1), cell(colspan: 1, rowspan: 1)], in: 2), [2 ..< 4, 4 ..< 5])
        XCTAssertEqual(place([cell(colspan: 1, rowspan: 1)], in: 3), [0 ..< 1])
    }

    func testRowWithOnlyASpanFromAboveCountsInARichMessage() {
        let rows = [row(cell(colspan: 1, rowspan: 2), cell(colspan: 1, rowspan: 1)), row()]
        func layout(_ mode: InstantPageTableRowMode) -> (height: CGFloat, cells: [Int: CGFloat]) {
            var count = 0, cells: [Int: CGFloat] = [:]
            let height = layoutInstantPageTableRows(rows, columnWidths: [30, 50], borderWidth: 2, mode: mode, makeCell: { _, _, _, _ in
                count += 1
                return (count, count == 1 ? 100 : 20)
            }, finalize: { cells[$0] = $1 })
            return (height, cells)
        }
        XCTAssertEqual(layout(.reader).height, 22)
        XCTAssertEqual(layout(.richMessage).height, 102)
        XCTAssertEqual(layout(.reader).cells, [1: 100, 2: 20])
        XCTAssertEqual(layout(.richMessage).cells, [1: 100, 2: 20])
    }
}
