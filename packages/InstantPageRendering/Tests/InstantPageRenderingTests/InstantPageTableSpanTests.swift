import XCTest
import TelegramCore
@testable import InstantPageRendering

private func cell(colspan: Int32, rowspan: Int32, text: RichText? = nil) -> InstantPageTableCell {
    return InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: colspan, rowspan: rowspan)
}

private func row(_ cells: InstantPageTableCell...) -> InstantPageTableRow {
    return InstantPageTableRow(cells: cells)
}

final class InstantPageTableSpanTests: XCTestCase {
    private func richMessageLayout(_ rows: [InstantPageTableRow]) -> InstantPageV2Layout {
        return instantPageTestLayout([.table(title: .empty, rows: rows, bordered: true, striped: false, compact: false)], inset: 17.0)
    }

    func testRichTableRevealHeightGrowsInRowOrder() throws {
        let rows = ["one", "two", "three"].map { row(cell(colspan: 1, rowspan: 1, text: .plain($0))) }
        let layout = richMessageLayout(rows)
        let map = layout.computeRevealCostMap()
        func plan(_ count: Int) throws -> InstantPageV2RevealPlan {
            try XCTUnwrap(map.revealPlan(layout: layout, main: [(time: 0, count: count)], segments: [:], pieces: [(top: 0, kind: 3)]))
        }
        XCTAssertEqual(try plan(0).kept, [])
        XCTAssertNil(try plan(1).kept, "A table that is shown in part needs a new drawing")
        XCTAssertEqual(try plan(map.total).kept, [0])
        let partial = try plan(1).size
        XCTAssertGreaterThan(partial.height, 0)
        XCTAssertLessThan(partial.height, try plan(map.total).size.height)
    }
}
