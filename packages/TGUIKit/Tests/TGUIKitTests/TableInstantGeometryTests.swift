import AppKit
import XCTest
@testable import TGUIKit

private final class GeometryItem: TableRowItem {
    private let rowHeight: CGFloat
    private let anchor: TableRowResizeAnchor?

    init(id: Int, height: CGFloat, anchor: TableRowResizeAnchor? = nil) {
        self.rowHeight = height
        self.anchor = anchor
        super.init(.zero, stableId: id)
    }

    override var height: CGFloat {
        return rowHeight
    }

    override func viewClass() -> AnyClass {
        return RecordingRowView.self
    }

    override func resizeAnchor(previous: TableRowItem) -> TableRowResizeAnchor? {
        return anchor
    }
}

private final class RecordingRowView: TableRowView {
    var animatedSets: [Bool] = []
    var transitions: [Bool] = []
    var animatedItemIDs: Set<AnyHashable> = []
    var anchorTransitions: [Bool] = []

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        animatedSets.append(animated)
        if animated {
            animatedItemIDs.insert(item.stableId)
        }
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        transitions.append(transition.isAnimated)
    }

    override func applyResizeAnchor(_ anchor: TableRowResizeAnchor, transition: ContainedViewLayoutTransition) {
        anchorTransitions.append(transition.isAnimated)
    }
}

final class TableInstantGeometryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    private func withChat(count: Int = 12, rowHeight: CGFloat = 60, _ body: (TableView) throws -> Void) rethrows {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let table = TableView(frame: window.contentView!.bounds, isFlipped: false)
        window.contentView!.addSubview(table)
        for id in 0 ..< count {
            _ = table.addItem(item: GeometryItem(id: id, height: rowHeight))
        }
        table.layoutSubtreeIfNeeded()
        try body(table)
    }

    private func motionKeys(_ table: TableView) -> [String] {
        var keys: [String] = []
        let range = table.visibleRows()
        for index in range.location ..< range.location + range.length {
            for key in table.viewNecessary(at: index)?.layer?.animationKeys() ?? [] where !key.lowercased().contains("opacity") {
                keys.append(key)
            }
        }
        return keys
    }

    func testCoordinatorWrapsMergesAndHeightChangesOnce() {
        withChat { table in
            var calls = 0
            table.changeCoordinator = { change in
                calls += 1
                change()
            }
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(2, GeometryItem(id: 2, height: 90))], animated: true))
            XCTAssertEqual(calls, 1)
            table.noteHeightOfRow(3, true)
            XCTAssertEqual(calls, 2)
            table.changeCoordinator = { change in
                calls += 1
                change()
                table.noteHeightOfRow(4, false)
            }
            table.noteHeightOfRow(3, false)
            XCTAssertEqual(calls, 3, "a change made while coordinating is applied without a second coordination")
        }
    }

    func testInstantGeometryAppliesHeightsWithoutRowMotion() {
        withChat { table in
            table.instantRowGeometry = true
            let before = table.rectOf(index: 5)
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(2, GeometryItem(id: 2, height: 140))], animated: true, state: .none(nil)))
            XCTAssertEqual(table.rectOf(index: 2).height, 140)
            XCTAssertEqual(table.rectOf(index: 5).minY, before.minY + 80, accuracy: 0.5)
            if let view = table.viewNecessary(at: 5) {
                XCTAssertEqual(view.frame.minY, before.minY + 80, accuracy: 0.5, "row views move to the new layout at once")
            }
            XCTAssertEqual(motionKeys(table), [])
            table.noteHeightOfRow(2, true)
            XCTAssertEqual(motionKeys(table), [])
        }
    }

    func testInstantGeometryFadesInsertedRowsInPlace() {
        withChat { table in
            table.instantRowGeometry = true
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [(0, GeometryItem(id: 100, height: 50))], updated: [], animated: true, state: .none(nil)))
            let inserted = table.viewNecessary(at: 0)
            XCTAssertNotNil(inserted?.layer?.animation(forKey: "opacity"))
            XCTAssertEqual(motionKeys(table), [])
        }
    }

    func testCoordinatedTableLeavesScrollContinuityToTheCoordinator() {
        withChat(count: 30) { table in
            table.clipView.updateBounds(to: NSMakePoint(0, 300))
            table.layoutSubtreeIfNeeded()
            let offset = table.clipView.bounds.minY
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(1, GeometryItem(id: 1, height: 160))], animated: false, state: .none(nil)))
            XCTAssertEqual(table.clipView.bounds.minY, offset + 100, accuracy: 0.5, "an uncoordinated table keeps the visible rows still by scrolling")
            table.changeCoordinator = { change in
                change()
            }
            let coordinated = table.clipView.bounds.minY
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(1, GeometryItem(id: 1, height: 60))], animated: false, state: .none(nil)))
            XCTAssertEqual(table.clipView.bounds.minY, coordinated, accuracy: 0.5, "a coordinated table does not scroll on its own")
        }
    }

    func testInstantGeometryRecordsWhetherRowContentAnimated() {
        withChat { table in
            table.instantRowGeometry = true
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(2, GeometryItem(id: 2, height: 90))], animated: true, state: .none(nil)))
            table.noteHeightOfRow(3, false)
            let changes = table.takeRowContentChanges()
            XCTAssertEqual(changes[AnyHashable(2)], true)
            XCTAssertEqual(changes[AnyHashable(3)], false)
            XCTAssertTrue(table.takeRowContentChanges().isEmpty)
        }
    }

    func testAnchoredResizeKeepsContentAnimatedWithoutRowMotionUnderInstantGeometry() {
        withChat { table in
            table.instantRowGeometry = true
            table.changeCoordinator = { change in
                change()
            }
            let view = table.viewNecessary(at: 2) as? RecordingRowView
            XCTAssertNotNil(view)
            view?.animatedSets.removeAll()
            view?.transitions.removeAll()
            let offset = table.clipView.bounds.minY
            _ = table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(2, GeometryItem(id: 2, height: 150, anchor: .bottom(oldHeight: 60, newHeight: 150)))], animated: true, state: .none(nil)))
            XCTAssertEqual(view?.animatedSets.first, true, "the resized row still animates its content")
            XCTAssertEqual(view?.transitions.first, true)
            XCTAssertEqual(view?.anchorTransitions, [false], "content is not pinned against a motion the coordinator owns")
            XCTAssertEqual(table.takeRowContentChanges()[AnyHashable(2)], true)
            XCTAssertEqual(motionKeys(table), [])
            XCTAssertEqual(table.clipView.bounds.minY, offset, accuracy: 0.5, "a coordinated table leaves scrolling to the coordinator")
        }
    }

    func testRevealedResizingRowAnimatesItsContent() throws {
        try withChat(count: 30) { table in
            table.window?.orderFront(nil)
            defer { table.window?.orderOut(nil) }
            table.clipView.updateBounds(to: NSMakePoint(0, 600))
            table.layoutSubtreeIfNeeded()

            let revealedRow = 17
            XCTAssertFalse(table.visibleRows().contains(revealedRow))
            let view = try XCTUnwrap(table.viewNecessary(at: revealedRow, makeIfNecessary: true) as? RecordingRowView)
            view.transitions.removeAll()
            let updated: [(Int, TableRowItem)] = [11, 12, revealedRow].map { index in
                (index, GeometryItem(id: index, height: 20, anchor: .top))
            }
            let animation = TableAnimationInterface(false, true, { _ in })
            table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: updated, animated: true, state: .none(animation), animateVisibleOnly: true))

            XCTAssertTrue(view.transitions.contains(true))
            XCTAssertTrue(table.visibleRows().contains(revealedRow))
        }
    }

    func testNewlyMaterializedResizingRowAnimatesItsContent() throws {
        try withChat(count: 30, rowHeight: 100) { table in
            table.window?.orderFront(nil)
            defer { table.window?.orderOut(nil) }
            table.clipView.updateBounds(to: NSMakePoint(0, 600))
            table.layoutSubtreeIfNeeded()

            let revealedRow = 13
            XCTAssertNil(table.viewNecessary(at: revealedRow))
            let updated: [(Int, TableRowItem)] = (7...revealedRow).map { index in
                (index, GeometryItem(id: index, height: 20, anchor: .top))
            }
            let animation = TableAnimationInterface(false, true, { _ in })
            table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: updated, animated: true, state: .none(animation), animateVisibleOnly: true))

            XCTAssertTrue(table.visibleRows().contains(revealedRow))
            let view = try XCTUnwrap(table.viewNecessary(at: revealedRow) as? RecordingRowView)
            XCTAssertTrue(view.animatedItemIDs.contains(AnyHashable(revealedRow)))
        }
    }

    func testDefaultsKeepLegacyBehaviour() {
        withChat { table in
            XCTAssertFalse(table.instantRowGeometry)
            XCTAssertNil(table.changeCoordinator)
        }
    }
}
