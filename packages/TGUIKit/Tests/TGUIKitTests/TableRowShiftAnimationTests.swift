import AppKit
import XCTest
@testable import TGUIKit

private final class ShiftSpacerItem: TableRowItem {
    var value: CGFloat = 52
    override var height: CGFloat { value }
}

private final class ShiftBubbleItem: TableRowItem {
    override var height: CGFloat { 82 }
    override func viewClass() -> AnyClass { ShiftBubbleRow.self }
}

private final class ShiftBubbleRow: TableRowView {}

final class TableRowShiftAnimationTests: XCTestCase {
    override func setUp() {
        TGUIKitTestBootstrap.install()
    }

    func testPlanSettlesWithoutOverridingAnimation() {
        XCTAssertEqual(TableRowShiftPlan.make(shift: 80, duration: 0.2, base: nil, now: 100), .settle(from: -80, duration: 0.2))
    }

    func testPlanRetargetsPendingInsertionAnimation() {
        let base = TableRowShiftBase(beginTime: 0, duration: 0.2, speed: 1)
        XCTAssertEqual(TableRowShiftPlan.make(shift: 80, duration: 0.2, base: base, now: 100), .retargetPending(shift: 80))
    }

    func testPlanRetargetsRunningInsertionAnimationUntilItEnds() {
        let base = TableRowShiftBase(beginTime: 99.9, duration: 0.2, speed: 1)
        guard case let .retarget(shift, beginTime, duration) = TableRowShiftPlan.make(shift: -40, duration: 0.2, base: base, now: 100) else {
            return XCTFail("A running insertion animation must be retargeted")
        }
        XCTAssertEqual(shift, -40)
        XCTAssertEqual(beginTime, 100)
        XCTAssertEqual(beginTime + duration, 100.1, accuracy: 0.0001)
    }

    func testPlanSettlesWhenInsertionAnimationIsOver() {
        let base = TableRowShiftBase(beginTime: 99.5, duration: 0.2, speed: 1)
        XCTAssertEqual(TableRowShiftPlan.make(shift: 30, duration: 0.2, base: base, now: 100), .settle(from: -30, duration: 0.2))
    }

    func testNearestShiftStaysOnTheSameSideOfTheResizedRow() {
        let shifts: [(index: Int, shift: CGFloat)] = [(1, 10), (2, 10), (5, 12)]
        XCTAssertEqual(TableRowShiftPlan.nearestShift(to: 7, pivot: 0, in: shifts), 12)
        XCTAssertEqual(TableRowShiftPlan.nearestShift(to: 3, pivot: 0, in: shifts), 10)
        XCTAssertNil(TableRowShiftPlan.nearestShift(to: 0, pivot: 0, in: shifts))
        XCTAssertNil(TableRowShiftPlan.nearestShift(to: 1, pivot: 4, in: [(5, 12)]))
    }

    func testInputGrowthInTheSameRunLoopAsInsertionGlidesFromVisibleToFinalPosition() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let rows = bubbleRows(table)
        XCTAssertFalse(rows.isEmpty)
        var visibleBefore: [ObjectIdentifier: CGFloat] = [:]
        for row in rows {
            let layer = try XCTUnwrap(row.layer)
            layer.animatePosition(from: NSPoint(x: 0, y: layer.position.y - 48), to: layer.position, duration: 0.2)
            visibleBefore[ObjectIdentifier(row)] = layer.position.y - 48
        }
        spacer.value = 152
        table.noteHeightOfRowWithVerticalAnimation(0)
        for row in rows where row.superview != nil {
            let layer = try XCTUnwrap(row.layer)
            let start = try XCTUnwrap(visibleBefore[ObjectIdentifier(row)])
            XCTAssertEqual(composedY(layer, atEnd: false), start, accuracy: 0.5, "The row must not jump when the keyboard and a new message land together")
            XCTAssertEqual(composedY(layer, atEnd: true), layer.position.y, accuracy: 0.5, "The row must end where the table put it")
        }
    }

    func testBackToBackInputChangesComposeIntoOneMotion() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let rows = bubbleRows(table)
        var original: [ObjectIdentifier: CGFloat] = [:]
        for row in rows {
            original[ObjectIdentifier(row)] = row.frame.minY
        }
        spacer.value = 132
        table.noteHeightOfRowWithVerticalAnimation(0)
        spacer.value = 92
        table.noteHeightOfRowWithVerticalAnimation(0)
        for row in rows where row.superview != nil {
            let layer = try XCTUnwrap(row.layer)
            let start = try XCTUnwrap(original[ObjectIdentifier(row)])
            XCTAssertEqual(composedY(layer, atEnd: false), start, accuracy: 0.5)
            XCTAssertEqual(composedY(layer, atEnd: true), layer.position.y, accuracy: 0.5)
            XCTAssertNotNil(layer.animation(forKey: CALayer.tableRowShiftKey))
        }
    }

    func testInputChangeDuringRunningInsertionEndsTogetherWithIt() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let rows = bubbleRows(table)
        for row in rows {
            let layer = try XCTUnwrap(row.layer)
            layer.animatePosition(from: NSPoint(x: 0, y: layer.position.y - 48), to: layer.position, duration: 0.3)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        let row = try XCTUnwrap(rows.first)
        let layer = try XCTUnwrap(row.layer)
        let before = try XCTUnwrap(layer.presentation()?.position.y)
        spacer.value = 132
        table.noteHeightOfRowWithVerticalAnimation(0)
        let insertion = try XCTUnwrap(layer.animation(forKey: "position"))
        let shift = try XCTUnwrap(layer.animation(forKey: CALayer.tableRowShiftKey))
        XCTAssertGreaterThan(shift.beginTime, 0)
        XCTAssertEqual(shift.beginTime + shift.duration, insertion.beginTime + insertion.duration, accuracy: 0.0001)
        XCTAssertEqual(layer.animationKeys()?.last, CALayer.tableRowShiftKey, "The shift must apply on top of the running insertion")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        let after = try XCTUnwrap(layer.presentation()?.position.y)
        XCTAssertLessThan(abs(after - before), 20, "The row must continue from where it was")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertEqual(try XCTUnwrap(layer.presentation()?.position.y), layer.position.y, accuracy: 0.5)
    }

    func testInsertionAfterPendingShiftKeepsTheShiftOnTop() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let row = try XCTUnwrap(bubbleRows(table).first)
        let layer = try XCTUnwrap(row.layer)
        spacer.value = 132
        table.noteHeightOfRowWithVerticalAnimation(0)
        layer.animatePosition(from: NSPoint(x: 0, y: layer.position.y - 48), to: layer.position, duration: 0.2)
        XCTAssertEqual(layer.animationKeys()?.last, "position")
        layer.reapplyTableRowShifts()
        XCTAssertEqual(layer.animationKeys()?.last, CALayer.tableRowShiftKey)
        layer.removeTableRowShifts()
        XCTAssertFalse(layer.animationKeys()?.contains(where: { $0.hasPrefix(CALayer.tableRowShiftKey) }) ?? false)
    }

    func testMessageInsertedRightAfterKeyboardCloseKeepsTheCloseMotion() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let row = try XCTUnwrap(bubbleRows(table).first)
        let layer = try XCTUnwrap(row.layer)
        let start = layer.position.y
        spacer.value = 152
        table.noteHeightOfRowWithVerticalAnimation(0)
        table.merge(with: TableUpdateTransition(deleted: [], inserted: [(1, ShiftBubbleItem(table.frame.size, stableId: 100))], updated: [], animated: true, state: .none(TableAnimationInterface(true, true, { _ in }))))
        XCTAssertNotNil(layer.animation(forKey: "position"), "The insertion must animate the row")
        XCTAssertEqual(composedY(layer, atEnd: false), start, accuracy: 0.5, "The row must start where it was before the keyboard closed")
        XCTAssertEqual(composedY(layer, atEnd: true), layer.position.y, accuracy: 0.5)
    }

    func testMessageInsertedWhileKeyboardCloseRunsContinuesFromTheVisiblePosition() throws {
        try assertInsertionDuringRunningShiftIsContinuous(spacerHeights: [152])
    }

    func testMessageInsertedWhileInputShrinksContinuesFromTheVisiblePosition() throws {
        try assertInsertionDuringRunningShiftIsContinuous(spacerHeights: [152, 52], settleFirst: true)
    }

    func testMessageInsertedWhileTwoShiftsRunContinuesFromTheVisiblePosition() throws {
        try assertInsertionDuringRunningShiftIsContinuous(spacerHeights: [152, 92])
    }

    private func assertInsertionDuringRunningShiftIsContinuous(spacerHeights: [CGFloat], settleFirst: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let row = try XCTUnwrap(bubbleRows(table).first, file: file, line: line)
        let layer = try XCTUnwrap(row.layer, file: file, line: line)
        for (index, height) in spacerHeights.enumerated() {
            spacer.value = height
            table.noteHeightOfRowWithVerticalAnimation(0)
            if settleFirst && index == 0 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
            } else {
                CATransaction.flush()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            }
        }
        let running = (layer.animationKeys() ?? []).filter { $0.hasPrefix(CALayer.tableRowShiftKey) }
        XCTAssertFalse(running.isEmpty, "The input shift must still be running", file: file, line: line)
        for key in running {
            XCTAssertGreaterThan(try XCTUnwrap(layer.animation(forKey: key), file: file, line: line).beginTime, 0, "The input shift must be committed", file: file, line: line)
        }
        let before = try XCTUnwrap(layer.presentation()?.position.y, file: file, line: line)
        table.merge(with: TableUpdateTransition(deleted: [], inserted: [(1, ShiftBubbleItem(table.frame.size, stableId: 100))], updated: [], animated: true, state: .none(TableAnimationInterface(true, true, { _ in }))))
        let keys = layer.animationKeys() ?? []
        let insertion = try XCTUnwrap(keys.firstIndex(of: "position"), "The insertion must animate the row", file: file, line: line)
        for key in running {
            let index = try XCTUnwrap(keys.firstIndex(of: key), "The running input shift must survive the insertion", file: file, line: line)
            XCTAssertGreaterThan(index, insertion, "The running input shift must apply on top of the insertion", file: file, line: line)
        }
        CATransaction.flush()
        let after = try XCTUnwrap(layer.presentation()?.position.y, file: file, line: line)
        XCTAssertLessThan(abs(after - before), 12, "The row must not snap when a message lands mid-motion", file: file, line: line)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertEqual(try XCTUnwrap(layer.presentation()?.position.y, file: file, line: line), layer.position.y, accuracy: 0.5, file: file, line: line)
    }

    func testSecondMessageDuringRetargetedInsertionContinuesFromTheVisiblePosition() throws {
        let (window, table, spacer) = makeChat()
        defer { window.close() }
        let row = try XCTUnwrap(bubbleRows(table).first)
        let layer = try XCTUnwrap(row.layer)
        layer.animatePosition(from: NSPoint(x: 0, y: layer.position.y - 82), to: layer.position, duration: 0.3)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        spacer.value = 152
        table.noteHeightOfRowWithVerticalAnimation(0)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        let before = try XCTUnwrap(layer.presentation()?.position.y)
        table.merge(with: TableUpdateTransition(deleted: [], inserted: [(1, ShiftBubbleItem(table.frame.size, stableId: 100))], updated: [], animated: true, state: .none(TableAnimationInterface(true, true, { _ in }))))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        let after = try XCTUnwrap(layer.presentation()?.position.y)
        XCTAssertLessThan(abs(after - before), 20, "The row must not snap when a second message lands mid-motion")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(try XCTUnwrap(layer.presentation()?.position.y), layer.position.y, accuracy: 0.5)
    }

    private func makeChat() -> (Window, TableView, ShiftSpacerItem) {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 700, height: 650), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let table = TableView(frame: NSRect(x: 0, y: 0, width: 700, height: 650), isFlipped: false)
        window.contentView = table
        let spacer = ShiftSpacerItem(table.frame.size, stableId: -1)
        _ = table.addItem(item: spacer)
        for id in 0..<12 {
            _ = table.addItem(item: ShiftBubbleItem(table.frame.size, stableId: id))
        }
        window.orderBack(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        return (window, table, spacer)
    }

    private func bubbleRows(_ table: TableView) -> [TableRowView] {
        var rows: [TableRowView] = []
        table.enumerateVisibleViews(with: { if $0.item is ShiftBubbleItem { rows.append($0) } }, force: true)
        return rows
    }

    private func composedY(_ layer: CALayer, atEnd: Bool) -> CGFloat {
        var value = layer.position.y
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) as? CABasicAnimation else {
                continue
            }
            let raw = atEnd ? animation.toValue : animation.fromValue
            let y: CGFloat
            switch animation.keyPath {
            case "position":
                guard let point = (raw as? NSValue)?.pointValue else { continue }
                y = point.y
            case "position.y":
                guard let number = raw as? NSNumber else { continue }
                y = CGFloat(number.doubleValue)
            default:
                continue
            }
            value = animation.isAdditive ? value + y : y
        }
        return value
    }
}
