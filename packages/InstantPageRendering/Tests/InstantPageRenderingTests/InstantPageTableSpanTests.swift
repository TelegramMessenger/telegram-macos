import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

private func cell(colspan: Int32, rowspan: Int32, text: RichText? = nil) -> InstantPageTableCell {
    return InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: colspan, rowspan: rowspan)
}

private func row(_ cells: InstantPageTableCell...) -> InstantPageTableRow {
    return InstantPageTableRow(cells: cells)
}

final class InstantPageTableSpanTests: XCTestCase {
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

    func testReaderTableCountsColumnsThatNoSingleRowFills() {
        let rows = [row(cell(colspan: 2, rowspan: 1, text: .plain("a")), cell(colspan: 1, rowspan: 1, text: .plain("b"))),
                    row(cell(colspan: 1, rowspan: 1, text: .plain("c")), cell(colspan: 2, rowspan: 1, text: .plain("d")))]
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let layout = layoutInstantPageTable(rtl: false, rows: rows, styleStack: InstantPageTextStyleStack(),
                                            bordered: true, striped: false, boundingWidth: 320, media: [:], webpage: webpage)
        guard layout.cells.count == 4 else { return XCTFail("Expected four laid out cells") }
        XCTAssertTrue(layout.cells.allSatisfy { $0.textWidth > 0 })
        XCTAssertEqual(layout.cells[1].frame.minX, layout.cells[0].frame.maxX, accuracy: 0.001)
        XCTAssertEqual(layout.cells[3].frame.maxX, layout.cells[1].frame.maxX, accuracy: 0.001)
        XCTAssertTrue(layout.cells[1].sides.contains(.right))
        XCTAssertTrue(layout.cells[3].sides.contains(.right))
    }

    func testLayoutOfAMaliciousTableReturnsPromptlyInsteadOfHanging() {
        let rows = [row(cell(colspan: Int32.max, rowspan: 1), cell(colspan: Int32.max, rowspan: Int32.max)),
                    row(cell(colspan: 2_000_000_000, rowspan: 1), cell(colspan: 2_000_000_000, rowspan: 1))]
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))

        let started = Date()
        let layout = layoutInstantPageTable(rtl: false, rows: rows, styleStack: InstantPageTextStyleStack(), bordered: true, striped: false, boundingWidth: 320.0, media: [:], webpage: webpage)
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertLessThan(elapsed, 5.0, "laying out a clamped 2x2 table must be near-instant")
        XCTAssertGreaterThan(layout.totalWidth, 0.0)
    }
    
    private func richMessageLayout(_ rows: [InstantPageTableRow]) -> InstantPageV2Layout {
        return instantPageTestLayout([.table(title: .empty, rows: rows, bordered: true, striped: false, compact: false)], inset: 17.0)
    }
    
    func testRichMessageTableWithMaliciousSpansReturnsPromptly() {
        let rows = [row(cell(colspan: Int32.max, rowspan: 1, text: .plain("a")), cell(colspan: Int32.max, rowspan: Int32.max, text: .plain("b"))),
                    row(cell(colspan: 2_000_000_000, rowspan: 1, text: .plain("c")), cell(colspan: 1, rowspan: 2_000_000_000, text: .plain("d")))]
        
        let started = Date()
        let layout = richMessageLayout(rows)
        let elapsed = Date().timeIntervalSince(started)
        
        XCTAssertLessThan(elapsed, 5.0, "a clamped 2x2 rich message table must lay out near-instantly")
        let tables = layout.items.compactMap { item -> InstantPageV2TableItem? in
            if case let .table(table) = item {
                return table
            }
            return nil
        }
        XCTAssertEqual(tables.count, 1)
        XCTAssertEqual(tables.first?.cells.count, 4)
        XCTAssertLessThan(tables.first?.contentSize.width ?? .infinity, 5_000)
    }
    
    func testRichMessageTableWithValidSpansIsUnchanged() {
        let rows = [row(cell(colspan: 2, rowspan: 1, text: .plain("wide header"))),
                    row(cell(colspan: 1, rowspan: 2, text: .plain("tall")), cell(colspan: 1, rowspan: 1, text: .plain("x"))),
                    row(cell(colspan: 1, rowspan: 1, text: .plain("y")))]
        XCTAssertEqual(tableRowsWithClampedSpans(rows), rows)
        XCTAssertGreaterThan(richMessageLayout(rows).contentSize.height, 0.0)
    }

    func testReaderTableDrawsCellsWhoseRowSpanPassesTheLastRow() {
        let rows = [row(cell(colspan: 1, rowspan: 1, text: .plain("Day")), cell(colspan: 1, rowspan: 1, text: .plain("Lesson"))),
                    row(cell(colspan: 1, rowspan: 2, text: .plain("Mon")), cell(colspan: 1, rowspan: 1, text: .plain("Math")))]
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let layout = layoutInstantPageTable(rtl: false, rows: rows, styleStack: InstantPageTextStyleStack(),
                                            bordered: true, striped: false, boundingWidth: 320, media: [:], webpage: webpage)
        XCTAssertEqual(layout.cells.map { $0.text?.plainText }, ["Day", "Lesson", "Mon", "Math"])
        XCTAssertEqual(layout.cells.last?.frame.minX, layout.cells[1].frame.minX)
    }

    func testBothTableLayoutsFinishSpansBeforeFinalRowCells() throws {
        let rows = [
            row(cell(colspan: 1, rowspan: 3, text: .plain("spanning")),
                cell(colspan: 1, rowspan: 1, text: .plain("first"))),
            row(),
            row(cell(colspan: 1, rowspan: 1, text: .plain("last")))
        ]
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let reader = layoutInstantPageTable(rtl: false, rows: rows, styleStack: InstantPageTextStyleStack(),
                                           bordered: true, striped: true, boundingWidth: 320, media: [:], webpage: webpage)
        XCTAssertEqual(reader.cells.map { $0.text?.plainText }, ["first", "spanning", "last"])
        let rich = try XCTUnwrap(richMessageLayout(rows).items.compactMap { item -> InstantPageV2TableItem? in
            guard case let .table(table) = item else { return nil }
            return table
        }.first)
        for frames in [reader.cells.map(\.frame), rich.cells.map(\.frame)] {
            guard frames.count == 3 else { return XCTFail("Expected three laid out cells") }
            XCTAssertEqual(frames[0].minY, frames[1].minY)
            XCTAssertLessThan(frames[1].minX, frames[0].minX)
            XCTAssertEqual(frames[2].minX, frames[0].minX)
            XCTAssertGreaterThan(frames[2].minY, frames[0].minY)
            XCTAssertEqual(frames[1].maxY, frames[2].maxY)
        }
    }

    func testBothTableLayoutsSkipEveryColumnCoveredByARowSpan() throws {
        let rows = [
            row(cell(colspan: 1, rowspan: 1, text: .plain("a")),
                cell(colspan: 1, rowspan: 3, text: .plain("b")),
                cell(colspan: 1, rowspan: 1, text: .plain("c")),
                cell(colspan: 1, rowspan: 3, text: .plain("d")),
                cell(colspan: 1, rowspan: 1, text: .plain("e"))),
            row(cell(colspan: 1, rowspan: 2, text: .plain("f")),
                cell(colspan: 1, rowspan: 1, text: .plain("g")),
                cell(colspan: 1, rowspan: 1, text: .plain("h"))),
            row(cell(colspan: 1, rowspan: 1, text: .plain("i")),
                cell(colspan: 1, rowspan: 1, text: .plain("j")))
        ]
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let reader = layoutInstantPageTable(rtl: false, rows: rows, styleStack: InstantPageTextStyleStack(),
                                           bordered: true, striped: false, boundingWidth: 320, media: [:], webpage: webpage)
        let rich = try XCTUnwrap(richMessageLayout(rows).items.compactMap { item -> InstantPageV2TableItem? in
            guard case let .table(table) = item else { return nil }
            return table
        }.first)
        for frames in [reader.cells.map(\.frame), rich.cells.map(\.frame)] {
            XCTAssertEqual(frames.count, 10)
            for (index, frame) in frames.enumerated() {
                for other in frames.dropFirst(index + 1) {
                    XCTAssertFalse(frame.insetBy(dx: 1, dy: 1).intersects(other), "\(frame) overlaps \(other)")
                }
            }
        }
    }

    func testRichTableRevealHeightGrowsInRowOrder() {
        let rows = ["one", "two", "three"].map { row(cell(colspan: 1, rowspan: 1, text: .plain($0))) }
        let layout = richMessageLayout(rows)
        let map = layout.computeRevealCostMap()
        guard case .hidden? = map.resolvedReveal(revealedCount: 0, layout: layout).first,
              case .table? = map.resolvedReveal(revealedCount: 1, layout: layout).first,
              case .full? = map.resolvedReveal(revealedCount: map.total, layout: layout).first else {
            return XCTFail("Expected hidden, partial and full table reveal")
        }
        let partial = map.revealedContentSize(revealedCount: 1, layout: layout)
        XCTAssertGreaterThan(partial.height, 0)
        XCTAssertLessThan(partial.height, map.revealedContentSize(revealedCount: map.total, layout: layout).height)
    }
}
