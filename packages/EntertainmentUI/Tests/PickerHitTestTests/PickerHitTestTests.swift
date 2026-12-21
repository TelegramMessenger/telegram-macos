import XCTest
import PickerHitTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class PickerHitTestTests: XCTestCase {
    private struct Cell {
        let key: String?
        var frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        var children: [Cell] = []
    }

    private func hit(_ cells: [Cell], x: CGFloat = 10, prefix: String? = nil, resolve: (String) -> String? = { $0 }) -> String? {
        pickerHit(at: CGPoint(x: x, y: 5), visible: CGRect(x: 5, y: 0, width: 25, height: 20),
                  root: Cell(key: nil, children: cells), cellPrefix: prefix, mediaKey: \.key,
                  frame: \.frame, children: \.children, resolve: resolve)
    }

    func testClippingAndEmptyTree() {
        let cells = [Cell(key: "gif")]
        XCTAssertNil(hit([]))
        XCTAssertNil(hit(cells, x: 4))
        XCTAssertEqual(hit(cells, x: 5), "gif")
        XCTAssertNil(hit(cells, x: 20))
    }

    func testFirstResolvedSiblingWinsWithoutSearchingInsideAMatchingCell() {
        let cells = [Cell(key: "missing", children: [Cell(key: "inner")]), Cell(key: "emoji"), Cell(key: "pack")]
        XCTAssertEqual(hit(cells), "missing")
        var tried: [String] = []
        let result = hit(cells) { key in
            tried.append(key)
            return key == "missing" ? nil : key
        }
        XCTAssertEqual(result, "emoji")
        XCTAssertEqual(tried, ["missing", "emoji"])
    }

    func testMissedCellPassesToItsChildrenAndLaterSiblings() {
        let right = CGRect(x: 20, y: 0, width: 10, height: 20)
        let missed = Cell(key: "left", children: [Cell(key: "child", frame: right)])
        XCTAssertEqual(hit([missed], x: 25), "child")
        XCTAssertEqual(hit([Cell(key: "left"), Cell(key: "right", frame: right)], x: 25), "right")
    }

    func testGridRequiresACellKeyAndStopsBeforeFileLookup() {
        let header = Cell(key: "stickerPanel:h:1", children: [Cell(key: "stickerPanel:c:2")])
        XCTAssertNil(hit([Cell(key: "other:c:1")], prefix: "stickerPanel:c:"))
        XCTAssertEqual(hit([header, Cell(key: "stickerPanel:c:3")], prefix: "stickerPanel:c:"), "stickerPanel:c:2")
    }
}
