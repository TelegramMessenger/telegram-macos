import XCTest
import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI
@testable import ChatCore

private final class FlowRow: HostedRowItem {
    var rowHeight: CGFloat
    var measured: [CGFloat] = []
    var anchor: HostedRowResizeAnchor?
    init(_ id: Int, height: CGFloat = 50) { self.rowHeight = height; super.init(NSMakeSize(400, height), stableId: AnyHashable(id)) }
    override var height: CGFloat { rowHeight }
    override var accessibilityLabel: String? { "row \(stableId)" }
    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? { anchor }
    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool { measured.append(width); return super.makeSize(width, oldWidth: oldWidth) }
}

private final class FlowEmptyOverlay: HostedRowItem, ChatHistoryEmptyOverlayItem {
    private(set) var overlayView: LoomView?
    private(set) var updates: [NSSize] = []
    init() { super.init(NSMakeSize(400, 400), stableId: 0) }
    func makeEmptyOverlay(frame: NSRect) -> ChatHistoryEmptyOverlay? {
        let env = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let doc = Document(nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Empty")))])])
        guard let screen = LoomEmbeddedScreen(.binary(doc.encoded()), environment: env, account: nil, frame: frame) else { return nil }
        overlayView = screen.view
        return ChatHistoryEmptyOverlay(self, screen: screen) { $0.updates.append(screen.view.bounds.size) }
    }
}

private final class FlowSurface: ChatHistoryTestSurface {
    var presented: [[AnyHashable]] = [], motionDepth = 0, animations: [(distance: CGFloat, from: CGFloat?)] = []
    var distancesBeforeAnimations: [CGFloat] = [], animationDurations: [Double] = [], completesScrollAnimations = true
    var holds: [(id: AnyHashable, top: CGFloat)] = [], measured: [CGFloat] = [], surfaceChanges = 0, reloaded: [AnyHashable] = []
    var nativeRows: [AnyHashable: HostedRowView] = [:], log: [String] = [], playedFocus: [(id: AnyHashable, text: String?, range: NSRange?)] = []
    var playsFocus = false, morphSignals: [Set<AnyHashable>] = []

    override func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        presented.append(items.map(\.stableId)); log.append("present")
        if let hold {
            holds.append((hold.item.stableId, hold.rowTop))
            if let model, let index = model.index(of: hold.item) {
                distance = min(max(0, model.rectOf(index: index).maxY + hold.rowTop - model.frame.height + model.contentInsets.bottom), maxDistance)
            }
        }
        super.surfacePresent(items, animated: animated, hold: hold, inserted: inserted, morphing: morphing)
        if !morphing.isEmpty { morphSignals.append(morphing) }
    }

    override func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void) {
        animations.append((distance, start)); log.append("animate"); distancesBeforeAnimations.append(self.distance); animationDurations.append(duration)
        surfaceShow(distance: distance)
        if completesScrollAnimations { completion(true) }
    }

    override func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        motionDepth += 1; super.surfaceBeginMotion(items, range: range, removing: removing, reshaping: reshaping)
    }
    override func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {
        motionDepth -= 1; super.surfaceEndMotion(motion, items: items, range: range); log.append(motion.isEmpty ? "end" : "end+motion")
    }
    override func surfaceRowView(for item: HostedRowItem) -> HostedRowView? { nativeRows[item.stableId] }
    override func surfaceReload(_ item: HostedRowItem) { reloaded.append(item.stableId) }
    override func surfaceDidChange() { surfaceChanges += 1 }
    override func surfaceDidMeasure(width: CGFloat) { measured.append(width) }
    override func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool {
        guard playsFocus else { return false }; playedFocus.append((item.stableId, text, range)); return true
    }
}

final class ChatLoomHistoryModelFlowTests: XCTestCase {
    private var hostWindows: [NSWindow] = []
    override func tearDown() { hostWindows.forEach { $0.close() }; hostWindows.removeAll(); super.tearDown() }

    private func makeModel(rows count: Int, height: CGFloat = 50, viewport: CGFloat = 400, in window: NSWindow? = nil) -> (ChatLoomHistoryModel, FlowSurface) {
        let model = ChatLoomHistoryModel(); model.container.frame = NSMakeRect(0, 0, 400, viewport)
        let w = window ?? NSWindow(contentRect: NSMakeRect(0, 0, 400, viewport), styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false; w.contentView?.addSubview(model.container); hostWindows.append(w)
        let surface = FlowSurface(); surface.model = model; model.surface = surface; model.container.addSubview(surface.surfaceView)
        merge(model, inserted: (0 ..< count).map { ($0, FlowRow($0, height: height)) }, state: .down(false))
        return (model, surface)
    }

    @discardableResult
    private func merge(_ model: ChatLoomHistoryModel, deleted: [Int] = [], inserted: [(Int, HostedRowItem)] = [], updated: [(Int, HostedRowItem)] = [],
                       animated: Bool = false, state: TableScrollState = .none(liveUpdate: false), isPartOfTransition: Bool = false, appearAnimated: Bool = false) -> Bool {
        model.merge(with: ChatHistoryTransition(deleted: deleted, inserted: inserted, updated: updated, animated: animated, state: state, isPartOfTransition: isPartOfTransition), appearAnimated: appearAnimated)
    }

    private func quoteJump(to id: Int) -> TableScrollState {
        .center(id: AnyHashable(id), innerId: nil, animated: true, focus: .init(focus: true, string: "quoted words", range: NSRange(location: 6, length: 12)), inset: 0)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "drain")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testEmptyOverlayWheelSettleRoundVideoPIPAndLayoutLookup() throws {
        UITestBootstrap.install()
        let (emptyModel, _) = makeModel(rows: 0), first = FlowEmptyOverlay()
        emptyModel.emptyItem = first; emptyModel.updateEmpties()
        let view = try XCTUnwrap(first.overlayView)
        XCTAssertTrue(view.superview === emptyModel.container && first.updates.last == NSMakeSize(400, 400))
        let replacement = FlowEmptyOverlay(); emptyModel.emptyItem = replacement; emptyModel.updateEmpties()
        emptyModel.container.setFrameSize(NSMakeSize(320, 480))
        XCTAssertTrue(replacement.overlayView == nil && replacement.updates.last == NSMakeSize(320, 480))
        let countBefore = replacement.updates.count; emptyModel.updateEmptyLayout(transition: .immediate)
        XCTAssertEqual(replacement.updates.count, countBefore + 1)
        emptyModel.emptyChecker = { _ in false }; emptyModel.updateEmpties(); XCTAssertNil(view.superview)

        let (wheelModel, _) = makeModel(rows: 20), bridge = wheelModel.positionBridge, settle = 0.4, t0 = CACurrentMediaTime()
        bridge.inputStep(.wheel, settleAfter: settle); XCTAssertEqual(bridge.engine.summary.tracking, .wheel)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        let t1 = CACurrentMediaTime(); bridge.inputStep(.wheel, settleAfter: settle)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: max(0, t0 + settle + 0.05 - CACurrentMediaTime())))
        if CACurrentMediaTime() < t1 + settle - 0.02 { XCTAssertEqual(bridge.engine.summary.tracking, .wheel) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: max(0, t1 + settle + 0.2 - CACurrentMediaTime())))
        XCTAssertNil(bridge.engine.summary.tracking)

        let (pipModel, pipSurface) = makeModel(rows: 20, height: 50, viewport: 150), row = pipModel.item(at: 1)
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let msg = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1), other = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 2)
        var transcription: TranscribeAudioState?, drawsRoundVideo = true
        let show: (MessageId) -> Bool = { id in InstantVideoPIP.shouldShow(for: id, in: pipModel) { $0 === row ? (msg, transcription, drawsRoundVideo) : nil } }
        XCTAssertTrue(!show(msg) && show(other))
        transcription = .loading; XCTAssertTrue(show(msg)); transcription = .revealed(false); XCTAssertTrue(show(msg)); transcription = .collapsed(false); XCTAssertFalse(show(msg))
        pipSurface.userScroll(toDistance: 75); XCTAssertTrue(pipModel.visibleRect(of: row).height == 25 && show(msg))
        pipSurface.userScroll(toDistance: 110); XCTAssertTrue(pipModel.visibleRect(of: row) == .zero && show(msg))
        pipSurface.userScroll(toDistance: 0); drawsRoundVideo = false; XCTAssertTrue(show(msg))
        let nativeRow = try XCTUnwrap(HostedRowView(frame: NSMakeRect(0, 0, 400, 50))); nativeRow.set(item: row, animated: false)
        pipSurface.nativeRows[row.stableId] = nativeRow; XCTAssertFalse(show(msg))
        let narrowWin = NSWindow(contentRect: NSMakeRect(0, 0, 399, 50), styleMask: .borderless, backing: .buffered, defer: true)
        narrowWin.contentView?.addSubview(nativeRow.view); XCTAssertTrue(show(msg))

        let (model, surface) = makeModel(rows: 40), item = model.item(at: 4)
        XCTAssertTrue(model.count == 40 && model.documentSize.height == 2000 && model.isAtBottom && model.visibleRows() == NSMakeRange(0, 8) && surface.distance == 0)
        XCTAssertTrue(item.owner === model && item.index == 4 && model.rectOf(index: 4) == NSMakeRect(0, 200, 400, 50) && NSLocationInRange(item.index, model.visibleRows()) && model.row(at: NSMakePoint(10, 260)) == 5 && model.row(at: NSMakePoint(10, 2900)) == -1)

        let (small, smallSurface) = makeModel(rows: 10), f0 = FlowRow(0, height: 92), f1 = FlowRow(1, height: 92)
        merge(small, updated: [(0, f0), (1, f1)], state: .saveVisible(.upper, false))
        XCTAssertTrue(smallSurface.reloaded.isEmpty && small.item(at: 0) === f0 && small.rectOf(index: 1).minY == 92)
        let rep = FlowRow(5, height: 80)
        merge(small, deleted: [2, 3], updated: [(3, rep)])
        XCTAssertTrue(small.count == 8 && small.item(stableId: AnyHashable(5)) === rep && small.item(stableId: AnyHashable(2)) == nil)
        for i in 0 ..< small.count { XCTAssertEqual(small.item(at: i).index, i) }
        weak var applied: ChatHistoryTransition?
        do { let t = ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(77))], updated: [], animated: false); applied = t; XCTAssertTrue(small.merge(with: t) && !small.merge(with: t)) }
        XCTAssertNil(applied)
    }

    func testOpeningBatchesReadingAnchorsFollowGlidesAndDeleteMotion() throws {
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 8, previous: 9, available: 700) { [100, 100, 100, 100, 100, 100, 100, 100, 32, 550][$0] }, 8)
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 1, previous: 2, available: 700) { [50, 32, 550][$0] }, 2)
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 1, previous: 0, available: 700) { [50, 32, 550][$0] }, 1)

        let (openModel, openSurface) = makeModel(rows: 0, viewport: 700), header: CGFloat = 110
        let opening = (0 ..< 14).map { ($0, FlowRow($0, height: $0 == 8 ? 32 : ($0 == 9 ? 550 : 100)) as HostedRowItem) }
        openModel.mergeOpening(ChatHistoryTransition(deleted: [], inserted: opening, updated: [], animated: true, state: .saveVisible(.upper, false), isPartOfTransition: true), appearAnimated: true, id: AnyHashable(8), offset: header)
        let divider = { openModel.clipBounds.maxY - openModel.rectOf(item: openModel.item(stableId: AnyHashable(8))!).maxY }
        XCTAssertTrue(openSurface.holds.last?.id == AnyHashable(8) && divider() == header && (openSurface.motions.last?.isEmpty == true))
        merge(openModel, inserted: (14 ..< 40).map { ($0, FlowRow($0) as HostedRowItem) }, animated: true, state: .saveVisible(.upper, false), isPartOfTransition: true, appearAnimated: true)
        XCTAssertTrue(divider() == header && (openSurface.motions.last?.isEmpty == true) && openSurface.insertSignals.isEmpty && openSurface.morphSignals.isEmpty)

        let (readModel, readSurface) = makeModel(rows: 40)
        readModel.setClipOrigin(NSMakePoint(0, 500), cancel: false); let upperId = readModel.visibleItems().last?.0.stableId
        merge(readModel, inserted: (100 ..< 105).enumerated().map { ($0.offset, FlowRow($0.element)) }, state: .saveVisible(.upper, false))
        XCTAssertTrue(readModel.clipBounds.minY == 750 && readModel.visibleItems().last?.0.stableId == upperId)
        readModel.setClipOrigin(NSMakePoint(0, 1000), cancel: false); let lowerId = readModel.visibleItems().first?.0.stableId
        merge(readModel, inserted: (200 ..< 210).enumerated().map { (45 + $0.offset, FlowRow($0.element)) }, state: .saveVisible(.lower, false))
        XCTAssertTrue(readModel.clipBounds.minY == 1000 && readModel.visibleItems().first?.0.stableId == lowerId)
        readModel.setClipOrigin(NSMakePoint(0, 300), cancel: false); let visibleIds = readModel.visibleItems().map(\.0.stableId)
        merge(readModel, inserted: [(0, FlowRow(500))])
        XCTAssertTrue(readModel.clipBounds.minY == 350 && readSurface.distance == 350 && readModel.visibleItems().map(\.0.stableId) == visibleIds)
        merge(readModel, inserted: [(0, FlowRow(501))], animated: true, state: .none(liveUpdate: true))
        XCTAssertTrue(readModel.clipBounds.minY == 400 && (readSurface.motions.last?.enterOffset.isEmpty == true))
        merge(readModel, deleted: [30], inserted: [(0, FlowRow(302))], animated: false)
        XCTAssertTrue(readSurface.motions.last?.isEmpty == true)

        let (model, surface) = makeModel(rows: 20)
        merge(model, inserted: [(0, FlowRow(900))], animated: true, state: .none(liveUpdate: true))
        let m1 = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(model.isAtBottom && m1.fadeIn == [AnyHashable(900)] && m1.slides && m1.follows && surface.insertSignals.last == [AnyHashable(900)] && surface.distancesBeforeAnimations.last == 50 && surface.animationDurations.last == 0.2)
        surface.completesScrollAnimations = false
        merge(model, inserted: [(0, FlowRow(901, height: 30))], animated: true, state: .none(liveUpdate: true))
        XCTAssertTrue(surface.distancesBeforeAnimations.last == 30 && model.positionBridge.isPinned)
        surface.completesScrollAnimations = true
        let animCount = surface.animations.count
        merge(model, inserted: [(0, FlowRow(902))], animated: false)
        XCTAssertTrue(surface.animations.count == animCount + 1 && surface.motions.last?.follows == true && surface.motions.last?.fadeIn == [AnyHashable(902)])

        let (delModel, delSurface) = makeModel(rows: 20)
        merge(delModel, deleted: [1], inserted: [(0, FlowRow(300))], animated: true)
        let dm = try XCTUnwrap(delSurface.motions.last)
        XCTAssertTrue(dm.slides && dm.fadeOut == [AnyHashable(1)] && delSurface.removing.last == [AnyHashable(1)] && dm.enterOffset == [AnyHashable(300): 50] && dm.fadeIn.isEmpty)
        let (gapModel, gapSurface) = makeModel(rows: 20), neighbour = gapModel.item(at: 2), prevY = gapModel.viewportRect(ofRow: 2).minY
        merge(gapModel, deleted: [1], state: .none(liveUpdate: true))
        XCTAssertTrue(gapModel.isAtBottom && gapModel.viewportRect(ofRow: neighbour.index).minY == prevY - 50 && gapSurface.motions.last?.fadeOut == [AnyHashable(1)])
        let (unanimDel, unanimSurface) = makeModel(rows: 20)
        merge(unanimDel, deleted: [1], inserted: [(0, FlowRow(301))], animated: false)
        XCTAssertTrue(unanimSurface.motions.last?.fadeOut.isEmpty == true && unanimSurface.motions.last?.enterOffset == [AnyHashable(301): 50])
        merge(unanimDel, updated: [(2, FlowRow(2))], state: .none(liveUpdate: true))
        XCTAssertTrue(unanimSurface.motions.last?.isEmpty == true)
    }

    func testResizeMorphDisplayScalesReplyJumpsAndProgrammaticScroll() throws {
        let (model, surface) = makeModel(rows: 20)
        (model.item(at: 2) as! FlowRow).rowHeight = 90; model.noteHeightOfRow(2, true)
        XCTAssertTrue(surface.motions.last?.slides == true && surface.motions.last?.resizes == true && model.rectOf(index: 3).minY == 190)

        let (editModel, editSurface) = makeModel(rows: 20), edited = FlowRow(2, height: 90); edited.anchor = .top
        merge(editModel, updated: [(2, edited)], animated: true)
        merge(editModel, updated: [(3, FlowRow(3))], animated: true)
        merge(editModel, updated: [(4, FlowRow(4))], animated: false)
        XCTAssertEqual(editSurface.morphSignals, [[AnyHashable(2)], [AnyHashable(3)]])
        let bottomEdit = FlowRow(0, height: 90); bottomEdit.anchor = .bottom(oldHeight: 50, newHeight: 90); let older = editModel.item(at: 1)
        merge(editModel, updated: [(0, bottomEdit)], state: .none(liveUpdate: true))
        XCTAssertTrue(editModel.clipBounds.minY == 0 && editModel.viewportRect(ofRow: older.index).minY == 90 && editSurface.motions.last?.resizes == true)
        editSurface.realized = false; let unrealized = FlowRow(5, height: 90); unrealized.anchor = .top; let mc = editSurface.morphSignals.count
        merge(editModel, updated: [(5, unrealized)], animated: true)
        XCTAssertTrue(editSurface.motions.last?.resizes == false && editSurface.morphSignals.count == mc)

        final class ScaleWindow: NSWindow { var scale: CGFloat = 1; override var backingScaleFactor: CGFloat { scale } }
        let sw = ScaleWindow(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        let (scaleModel, _) = makeModel(rows: 10, in: sw)
        for factor in [2, 1] {
            sw.scale = CGFloat(factor); merge(scaleModel, updated: [(5, FlowRow(5, height: 50 / sw.scale))])
            XCTAssertTrue(scaleModel.item(at: 5).height == 50 / sw.scale && scaleModel.item(at: 6).height == 50 && scaleModel.documentHeight == 450 + 50 / sw.scale)
        }

        let detached = ChatLoomHistoryModel(); detached.container.frame = NSMakeRect(0, 0, 400, 400)
        let dSurface = FlowSurface(); dSurface.model = detached; detached.surface = dSurface; detached.container.addSubview(dSurface.surfaceView)
        let beforeFocus = ChatHistoryPositionBridge.highlightStarts
        merge(detached, inserted: (0 ..< 40).map { ($0, FlowRow($0)) }, state: .center(id: AnyHashable(12), innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, beforeFocus)
        let win = NSWindow(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        win.isReleasedWhenClosed = false; hostWindows.append(win); win.contentView?.addSubview(detached.container)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05)); XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, beforeFocus + 1)
        merge(detached, updated: [(5, FlowRow(5, height: 90))]); RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, beforeFocus + 1)

        let (jumpModel, jumpSurface) = makeModel(rows: 40); jumpSurface.completesScrollAnimations = false; jumpSurface.log.removeAll()
        merge(jumpModel, updated: (0 ..< 10).map { ($0, FlowRow($0)) }, state: quoteJump(to: 24))
        XCTAssertTrue(jumpSurface.log == ["present", "end", "animate"] && (jumpSurface.motions.last?.isEmpty == true) && abs((jumpSurface.animations.last?.distance ?? 0) - 1025) <= 1)

        let (swapModel, swapSurface) = makeModel(rows: 40); swapSurface.completesScrollAnimations = false; swapSurface.log.removeAll(); let insBefore = swapSurface.insertSignals.count
        merge(swapModel, deleted: Array(0 ..< 12), inserted: (100 ..< 120).enumerated().map { (28 + $0.offset, FlowRow($0.element)) }, animated: true, state: quoteJump(to: 105))
        let presented = try XCTUnwrap(swapSurface.presented.last)
        XCTAssertTrue(presented.count == 48 && Set(presented).count == 48 && Set(presented).isDisjoint(with: (0 ..< 12).map { AnyHashable($0) }) && swapSurface.insertSignals.count == insBefore && swapSurface.log.last == "animate")

        let (hlModel, hlSurface) = makeModel(rows: 40); hlSurface.playsFocus = true; let hlBefore = ChatHistoryPositionBridge.highlightStarts
        merge(hlModel, updated: [(3, FlowRow(3))], state: quoteJump(to: 24)); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(ChatHistoryPositionBridge.highlightStarts == hlBefore + 1 && hlSurface.playedFocus.count == 1 && hlSurface.playedFocus[0].id == AnyHashable(24))
        merge(hlModel, updated: [(5, FlowRow(5, height: 90))]); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(hlSurface.playedFocus.count, 1)

        let (sModel, sSurface) = makeModel(rows: 40)
        sModel.scroll(to: .center(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 0)); XCTAssertEqual(sModel.clipBounds.minY, 325)
        sModel.contentInsets = NSEdgeInsets(top: 40, left: 0, bottom: 0, right: 0)
        sModel.scroll(to: .top(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 70)); XCTAssertEqual(sModel.clipBounds.minY, 220)
        sModel.contentInsets = NSEdgeInsets(); sModel.scroll(to: .down(false)); XCTAssertTrue(sModel.clipBounds.minY == 0 && sModel.isAtBottom)
        XCTAssertEqual(sModel.pageScrollOffset, 360); sModel.scrollPage(up: true)
        XCTAssertTrue(sSurface.animations.last?.distance == 360 && sSurface.animationDurations.last == 0.35)
        sModel.scrollPage(up: false); sModel.scrollPage(up: false); XCTAssertEqual(sModel.clipBounds.minY, 0)
        var done: Bool?; sModel.scroll(to: .center(id: AnyHashable(20), innerId: nil, animated: true, focus: .init(focus: false), inset: 0), completion: { done = $0 })
        RunLoop.current.run(until: Date().addingTimeInterval(0.05)); XCTAssertTrue(done == true && sModel.clipBounds.minY == 825 && !sModel.isAnimateScrolling)
        sModel.setClipOrigin(NSMakePoint(0, -55), cancel: false); XCTAssertEqual(sModel.clipBounds.minY, 0)
        sModel.setClipOrigin(NSMakePoint(0, 5000), cancel: false); XCTAssertEqual(sModel.clipBounds.minY, 1600)
    }

    func testScrollCoalescingListenersWidthRemeasureAccessibilityAndInstantGeometry() {
        let (model, surface) = makeModel(rows: 40), count = surface.surfaceChanges
        surface.userScroll(toDistance: 10); XCTAssertEqual(model.twidgetViewport.minY, 10)
        var offsets: [CGFloat] = []
        guard case let .changes(changes) = model.twidgetViewportSource else { return XCTFail() }
        let obs = changes.start(next: { _ in offsets.append(model.twidgetViewport.minY) })
        surface.userScroll(toDistance: 30); obs.dispose()
        XCTAssertTrue(offsets == [30] && model.clipBounds.minY == 30 && surface.surfaceChanges == count)
        drainMainQueue(); XCTAssertEqual(surface.surfaceChanges, count + 1)

        var always = 0, ranged = 0
        model.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { _ in always += 1 }))
        model.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: true, { _ in ranged += 1 }))
        model.setClipOrigin(NSMakePoint(0, 10), cancel: false); drainMainQueue()
        model.setClipOrigin(NSMakePoint(0, 12), cancel: false); drainMainQueue()
        XCTAssertTrue(always == 2 && ranged == 1)

        var scheduled: DispatchWorkItem?; model.scheduleStaleLayout = { scheduled = $0 }
        let visible = model.item(at: 0) as! FlowRow, hidden = model.item(at: 39) as! FlowRow
        visible.measured.removeAll(); hidden.measured.removeAll()
        model.container.setFrameSize(NSMakeSize(500, 400))
        XCTAssertTrue(visible.measured.last == 500 && hidden.measured.isEmpty && scheduled != nil)
        scheduled?.perform(); XCTAssertTrue(hidden.measured.last == 500 && surface.measured == [500])

        let wasEnabled = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = wasEnabled }
        let axRows = model.accessibilityRowElements()
        XCTAssertTrue(model.container.accessibilityRole() == .list && axRows.count == 40 && (axRows.first as? ChatLoomHistoryRowAccessibility)?.accessibilityLabel() == "row 39")

        let (im, isurf) = makeModel(rows: 20); isurf.motions.removeAll(); isurf.removing.removeAll(); isurf.insertSignals.removeAll()
        im.instantRowGeometry = true
        (im.item(at: 1) as! FlowRow).rowHeight = 80; im.noteHeightOfRow(1, true)
        XCTAssertTrue(isurf.motions.isEmpty && im.rectOf(index: 1).height == 80)
        merge(im, inserted: [(0, FlowRow(100))], animated: true)
        XCTAssertTrue(isurf.motions.last?.fadeIn == [AnyHashable(100)] && isurf.motions.last?.slides == false && isurf.insertSignals.allSatisfy { !$0.contains(AnyHashable(100)) })
        merge(im, deleted: [1], animated: true)
        XCTAssertTrue(isurf.removing.last == [] && isurf.motions.last?.fadeOut == [] && isurf.motions.last?.slides == false)
        isurf.userScroll(toDistance: -30); im.setClipOrigin(NSMakePoint(0, 120), cancel: false)
        XCTAssertTrue(im.clipBounds.minY == 120 && isurf.distance == 120 && im.twidgetCount == 20 && im.twidgetVisibleRows(0) == im.visibleRows())
        let inner = NSView(frame: NSMakeRect(0, 0, 10, 10)); im.container.addSubview(inner)
        XCTAssertTrue(inner.enclosingChatHistoryModel === im)
    }
}
