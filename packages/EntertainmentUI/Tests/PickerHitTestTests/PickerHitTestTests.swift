import Foundation
import PickerHitTest
import XCTest

final class PickerHitTestTests: XCTestCase {
    private struct Cell {
        let key: String?
        var frame = NSMakeRect(0, 0, 20, 20)
        var children: [Cell] = []
    }

    private func hit(_ cells: [Cell], x: CGFloat = 10, prefix: String? = nil, resolve: (String) -> String? = { $0 }) -> String? {
        pickerHit(at: NSMakePoint(x, 5), visible: NSMakeRect(5, 0, 25, 20),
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

    func testCellsCoverThePointsTheirRectanglesContain() {
        let steps = stride(from: CGFloat(-25), through: 25, by: 5)
        let points = steps.flatMap { x in steps.map { NSMakePoint(x, $0) } }
        func check(_ rect: CGRect, contains: (CGPoint) -> Bool) {
            for point in points {
                let hit = pickerHit(at: point, visible: rect, root: Cell(key: "cell", frame: rect), cellPrefix: nil,
                                    mediaKey: \.key, frame: \.frame, children: \.children) { $0 }
                XCTAssertEqual(hit != nil, contains(point), "\(rect) \(point)")
            }
        }
        let offsets: [(CGFloat, Range<CGFloat>)] = [(-15, -15..<0), (0, 0..<0), (15, 0..<15)]
        for (width, xs) in offsets {
            for (height, ys) in offsets {
                check(NSMakeRect(5, -5, width, height)) { xs.contains($0.x - 5) && ys.contains($0.y + 5) }
            }
        }
        check(NSMakeRect(.infinity, .infinity, 0, 0)) { _ in false }
        let extent = CGFloat.greatestFiniteMagnitude
        check(NSMakeRect(-extent / 2, -extent / 2, extent, extent)) { _ in true }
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
        let right = NSMakeRect(20, 0, 10, 20)
        let missed = Cell(key: "left", children: [Cell(key: "child", frame: right)])
        XCTAssertEqual(hit([missed], x: 25), "child")
        XCTAssertEqual(hit([Cell(key: "left"), Cell(key: "right", frame: right)], x: 25), "right")
    }

    func testGridRequiresACellKeyAndStopsBeforeFileLookup() {
        let header = Cell(key: "stickerPanel:h:1", children: [Cell(key: "stickerPanel:c:2")])
        XCTAssertNil(hit([Cell(key: "other:c:1")], prefix: "stickerPanel:c:"))
        XCTAssertEqual(hit([header, Cell(key: "stickerPanel:c:3")], prefix: "stickerPanel:c:"), "stickerPanel:c:2")
    }

    func testAxisLockHoldsFromTheFirstMovementUntilTheGestureEnds() {
        var lock = PickerAxisLock()
        func swallows(_ dx: CGFloat, _ dy: CGFloat, starts: Bool = false, ends: Bool = false) -> Bool {
            lock.swallows(dx: dx, dy: dy, starts: starts, ends: ends)
        }
        XCTAssertFalse(swallows(0, 0, starts: true))
        XCTAssertEqual([swallows(20, 2), swallows(1, 20), swallows(0, 0, ends: true), swallows(0, 0)], [true, true, true, false])
        XCTAssertEqual([swallows(2, 20, starts: true), swallows(20, 1), swallows(0, 0, ends: true)], [false, false, false])
        XCTAssertEqual([swallows(20, 1, starts: true), swallows(1, 20, starts: true), swallows(5, 5, starts: true)], [true, false, false])
    }
}
