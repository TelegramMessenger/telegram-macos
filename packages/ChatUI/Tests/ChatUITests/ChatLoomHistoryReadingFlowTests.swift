import XCTest
import AppKit
import HostedRows
import TGUIKit
@testable import ChatUI

private final class ReadingRow: HostedRowItem {
    var rowHeight: CGFloat

    init(_ id: AnyHashable, height: CGFloat = 50) {
        self.rowHeight = height
        super.init(NSMakeSize(400, height), stableId: id)
    }

    override var height: CGFloat { rowHeight }
}

private final class ReadingHostSurface: ChatLoomHistorySurface {
    let surfaceView = NSView(frame: NSMakeRect(0, 0, 400, 400))
    var surfaceDocument: NSView? { nil }
    weak var model: ChatLoomHistoryModel?
    var distance: CGFloat = 0
    var shows = 0
    var motions: [ChatLoomHistoryMotion] = []
    var removing: [Set<AnyHashable>] = []
    var insertSignals: [Set<AnyHashable>] = []
    var realized = true

    var maxDistance: CGFloat {
        guard let model else { return 0 }
        return max(0, model.listHeight + model.contentInsets.top - model.frame.height)
    }

    var surfaceDistance: CGFloat? { distance }

    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        if !inserted.isEmpty { insertSignals.append(inserted) }
    }

    func surfaceShow(distance: CGFloat) {
        shows += 1
        self.distance = min(max(0, distance), maxDistance)
    }

    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void) {
        self.distance = min(max(0, distance), maxDistance)
        completion(true)
    }

    func surfaceStopAnimation() {}
    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>) { self.removing.append(removing) }
    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) { motions.append(motion) }
    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets) {}
    func surfaceRowView(for item: HostedRowItem, interactive: Bool) -> HostedRowView? { nil }
    func surfaceReload(_ item: HostedRowItem) {}
    func surfaceDidChange() {}
    func surfaceDidMeasure(width: CGFloat) {}
    func surfaceFocus(_ item: HostedRowItem) {}
    func surfaceScrollWheel(_ event: NSEvent) {}
    func surfaceIsRealized(_ item: HostedRowItem) -> Bool { realized }
    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool { false }

    func userScroll(toDistance distance: CGFloat) {
        self.distance = distance
        model?.surfaceDidScroll()
    }
}

private final class ModelReadingSurface: ChatReadingSurface {
    let model: ChatLoomHistoryModel
    let document = CALayer()
    var rows: [AnyHashable: CALayer] = [:]
    var companions: [AnyHashable: [CALayer]] = [:]
    var pins: [CGFloat] = []
    var preserved: [(NSRange, CGFloat)] = []

    init(model: ChatLoomHistoryModel) {
        self.model = model
    }

    var history: ChatHistoryViewport? { model }
    var isLive: Bool { true }
    var clockHost: CALayer? { nil }
    var documentLayer: CALayer? { document }
    func documentSign(_ layer: CALayer) -> CGFloat { -1 }
    func documentAnimation(forKey key: String) -> CAAnimation? { document.animation(forKey: key) }

    func setDocumentAnimation(forKey key: String, _ make: ((CALayer, CGFloat) -> CAAnimation)?) {
        document.removeAnimation(forKey: key)
        if let make {
            document.add(make(document, -1), forKey: key)
        }
    }

    func rowLayer(_ id: AnyHashable) -> CALayer? { rows[id] }
    func rowCompanions(_ id: AnyHashable, of layer: CALayer) -> [CALayer] { rows[id] === layer ? companions[id] ?? [] : [] }
    func rowSign(_ layer: CALayer) -> CGFloat { -1 }

    func modelTop(_ id: AnyHashable) -> CGFloat? {
        guard let item = model.item(stableId: id), let index = model.index(of: item) else { return nil }
        let rect = model.rectOf(index: index)
        return model.frame.height - (rect.maxY - model.clipBounds.minY)
    }

    func modelHeight(_ id: AnyHashable) -> CGFloat? {
        guard let item = model.item(stableId: id), let index = model.index(of: item) else { return nil }
        return model.rectOf(index: index).height
    }

    var isAtBottom: Bool { (model.scrollDestination?.y ?? model.clipBounds.minY) <= 1 }
    var isAnimateScrolling: Bool { model.isAnimateScrolling }
    func scrollToBottom() {}
    func pin(by delta: CGFloat) { pins.append(delta) }
    func takeRowContentChanges() -> [AnyHashable: Bool] { model.takeRowContentChanges() }
    func preserveRows(_ range: NSRange, reach: CGFloat, duration: Double) { preserved.append((range, reach)) }
}

final class ChatLoomHistoryReadingFlowTests: XCTestCase {
    private func withLegacyPosition(_ body: () throws -> Void) rethrows {
        let enabled = ChatHistoryPositionBridge.isEnabled
        ChatHistoryPositionBridge.isEnabled = false
        defer { ChatHistoryPositionBridge.isEnabled = enabled }
        try body()
    }

    private func makeModel(rows count: Int, height: CGFloat = 50, viewport: CGFloat = 400) -> (ChatLoomHistoryModel, ReadingHostSurface) {
        let model = ChatLoomHistoryModel()
        model.container.frame = NSMakeRect(0, 0, 400, viewport)
        let surface = ReadingHostSurface()
        surface.model = model
        model.surface = surface
        model.container.addSubview(surface.surfaceView)
        let items = (0 ..< count).map { ReadingRow(AnyHashable($0), height: height) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false, state: .down(false)))
        surface.motions.removeAll()
        surface.removing.removeAll()
        surface.insertSignals.removeAll()
        return (model, surface)
    }

    func testInstantGeometryRecordsRowContentChangesInsteadOfRowMotion() {
        let (model, surface) = makeModel(rows: 20)
        model.instantRowGeometry = true
        (model.item(at: 1) as! ReadingRow).rowHeight = 80
        model.noteHeightOfRow(1, true)
        XCTAssertTrue(surface.motions.isEmpty)
        XCTAssertEqual(model.rectOf(index: 1).height, 80)
        XCTAssertEqual(model.takeRowContentChanges(), [AnyHashable(1): false])
        XCTAssertEqual(model.takeRowContentChanges(), [:])
    }

    func testRowsThatAreNotRealizedRecordNoContentChange() {
        let (model, surface) = makeModel(rows: 20)
        model.instantRowGeometry = true
        surface.realized = false
        model.noteHeightOfRow(2, true)
        XCTAssertEqual(model.takeRowContentChanges(), [:])
    }

    func testWithoutInstantGeometryNoteHeightStillSlidesAndResizes() {
        let (model, surface) = makeModel(rows: 20)
        model.noteHeightOfRow(1, true)
        XCTAssertEqual(surface.motions.count, 1)
        XCTAssertTrue(surface.motions[0].slides)
        XCTAssertTrue(surface.motions[0].resizes)
        XCTAssertEqual(model.takeRowContentChanges(), [:])
    }

    func testInstantInsertFadesInWithoutSlidingOrSignallingAnInsert() {
        let (model, surface) = makeModel(rows: 20)
        model.instantRowGeometry = true
        let arrival = ReadingRow(AnyHashable(100))
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, arrival)], updated: [], animated: true, state: .none(nil)))
        let motion = surface.motions.last
        XCTAssertEqual(motion?.fadeIn, [AnyHashable(100)])
        XCTAssertEqual(motion?.slides, false)
        XCTAssertEqual(motion?.resizes, false)
        XCTAssertTrue(surface.insertSignals.allSatisfy { !$0.contains(AnyHashable(100)) })
    }

    func testInstantDeleteNeitherSlidesNorFadesOut() {
        let (model, surface) = makeModel(rows: 20)
        model.instantRowGeometry = true
        model.merge(with: ChatHistoryTransition(deleted: [1], inserted: [], updated: [], animated: true, state: .none(nil)))
        XCTAssertEqual(surface.removing.last, [])
        XCTAssertEqual(surface.motions.last?.fadeOut, [])
        XCTAssertEqual(surface.motions.last?.slides, false)
        XCTAssertEqual(model.count, 19)
    }

    func testTheChangeCoordinatorWrapsMergeAndNoteHeightButNotReload() {
        let (model, _) = makeModel(rows: 20)
        var calls = 0
        var nested = 0
        model.changeCoordinator = { change in
            calls += 1
            change()
            model.noteHeightOfRow(0, false)
            nested += 1
        }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, ReadingRow(AnyHashable(200)))], updated: [], animated: false, state: .none(nil)))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(nested, 1)
        model.noteHeightOfRow(3, false)
        XCTAssertEqual(calls, 2)
        model.reloadData(row: 3, animated: false)
        XCTAssertEqual(calls, 2)
    }

    func testCoordinatedUpdatesLeaveTheClipToTheCoordinator() {
        let (model, _) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 500), cancel: false)
        model.changeCoordinator = { change in change() }
        let taller = ReadingRow(AnyHashable(2), height: 100)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(2, taller)], animated: false, state: .none(nil)))
        XCTAssertEqual(model.rectOf(index: 2).height, 100)
        XCTAssertEqual(model.clipBounds.minY, 500)
    }

    func testOverscrollIsKeptWhileTheOwnerAsksForIt() throws {
        try withLegacyPosition {
            let (model, surface) = makeModel(rows: 40)
            var keeps = true
            model.keepsOverscroll = { keeps }
            surface.userScroll(toDistance: -30)
            XCTAssertEqual(model.clipBounds.minY, -30)
            model.noteHeightOfRow(10, false)
            XCTAssertEqual(surface.distance, -30)
            keeps = false
            model.noteHeightOfRow(10, false)
            XCTAssertEqual(surface.distance, 0)
        }
    }

    func testOverscrollBeyondHalfTheViewportIsNotKept() throws {
        try withLegacyPosition {
            let (model, surface) = makeModel(rows: 40)
            model.keepsOverscroll = { true }
            surface.userScroll(toDistance: -260)
            model.noteHeightOfRow(10, false)
            XCTAssertEqual(surface.distance, 0)
        }
    }

    func testAnExplicitClipMoveIsNotHeldByTheOverscrollKeep() {
        let (model, surface) = makeModel(rows: 40)
        model.keepsOverscroll = { true }
        surface.userScroll(toDistance: -30)
        model.setClipOrigin(NSMakePoint(0, 120), cancel: false)
        XCTAssertEqual(model.clipBounds.minY, 120)
        XCTAssertEqual(surface.distance, 120)
    }

    func testOutOfBoundsFollowsTheModelConstraint() throws {
        try withLegacyPosition {
            let (model, surface) = makeModel(rows: 40)
            XCTAssertFalse(model.isOutOfBounds)
            surface.userScroll(toDistance: -30)
            XCTAssertTrue(model.isOutOfBounds)
        }
    }

    func testReadingSpaceSizesItsSpacerFromTheModelGeometry() {
        let (model, _) = makeModel(rows: 0)
        let spacer = ReadingRow(AnyHashable("bottom"), height: 20)
        let anchor = ReadingRow(AnyHashable("anchor"), height: 60)
        let older = ReadingRow(AnyHashable("older"), height: 50)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, spacer), (1, anchor), (2, older)], updated: [], animated: false, state: .down(false)))
        let surface = ModelReadingSurface(model: model)
        var applied: [CGFloat] = []
        let readingSpace = ChatReadingSpace(surface: surface, spacerId: AnyHashable("bottom"), base: { 12 }, apply: { applied.append($0) })
        readingSpace.begin(anchor: AnyHashable("anchor"))
        XCTAssertTrue(readingSpace.isActive)
        XCTAssertEqual(readingSpace.required(), floor(400 - ChatReadingSpace.gap - 12 - 60))
        XCTAssertEqual(readingSpace.space, floor(400 - ChatReadingSpace.gap - 12 - 60))
        XCTAssertEqual(applied, [floor(400 - ChatReadingSpace.gap - 12 - 60)])
        readingSpace.end()
        XCTAssertEqual(readingSpace.space, 0)
    }

    func testAPerformWithoutMotionLeavesTheDocumentAtRest() {
        let (model, _) = makeModel(rows: 10)
        model.instantRowGeometry = true
        let surface = ModelReadingSurface(model: model)
        let readingSpace = ChatReadingSpace(surface: surface, spacerId: AnyHashable("bottom"), base: { 0 }, apply: { _ in })
        model.changeCoordinator = { [weak readingSpace] change in
            if let readingSpace {
                readingSpace.perform(change)
            } else {
                change()
            }
        }
        model.noteHeightOfRow(3, false)
        XCTAssertFalse(readingSpace.isPerforming)
        XCTAssertNil(readingSpace.glide)
        XCTAssertNil(surface.document.animation(forKey: ChatReadingSpace.glideKey))
        XCTAssertEqual(model.takeRowContentChanges(), [:])
        readingSpace.cancelGlides()
        XCTAssertNil(surface.document.animation(forKey: ChatReadingSpace.glideKey))
    }

    func testTheModelServesTheHTMLWidgetFeed() {
        let (model, _) = makeModel(rows: 30)
        model.setClipOrigin(NSMakePoint(0, 200), cancel: false)
        XCTAssertEqual(model.twidgetViewport, model.clipBounds)
        XCTAssertEqual(model.twidgetCount, 30)
        XCTAssertEqual(model.twidgetVisibleRows(0), model.visibleRows())
        XCTAssertTrue(model.twidgetClip === model.clipProxy)
        let inner = NSView(frame: NSMakeRect(0, 0, 10, 10))
        model.container.addSubview(inner)
        XCTAssertTrue(inner.enclosingChatHistoryModel === model)
    }
}
