import XCTest
import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import HostedRows
import TGUIKit
@testable import ChatUI

private final class FlowRow: HostedRowItem {
    var rowHeight: CGFloat
    var measured: [CGFloat] = []
    var anchor: HostedRowResizeAnchor?

    init(_ id: Int, height: CGFloat = 50) {
        self.rowHeight = height
        super.init(NSMakeSize(400, height), stableId: AnyHashable(id))
    }

    override var height: CGFloat { rowHeight }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        measured.append(width)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        anchor
    }

    override var accessibilityLabel: String? { "row \(stableId)" }
}

private final class PIPRowView: HostedRowView {
    lazy var visibleFrame = bounds
    override var visibleRect: NSRect { visibleFrame }
}

private final class FlowSurface: ChatLoomHistorySurface {
    let surfaceView = NSView(frame: NSMakeRect(0, 0, 400, 400))
    var surfaceDocument: NSView? { nil }
    weak var model: ChatLoomHistoryModel?
    var distance: CGFloat = 0
    var presented: [[AnyHashable]] = []
    var animatedPresents = 0
    var motions: [ChatLoomHistoryMotion] = []
    var motionDepth = 0
    var removing: [Set<AnyHashable>] = []
    var animations: [(distance: CGFloat, from: CGFloat?)] = []
    var distancesBeforeAnimations: [CGFloat] = []
    var animationDurations: [Double] = []
    var completesScrollAnimations = true
    var stoppedScrollAnimations = 0
    var holds: [(id: AnyHashable, top: CGFloat)] = []
    var focused: [AnyHashable] = []
    var measured: [CGFloat] = []
    var surfaceChanges = 0
    var reloaded: [AnyHashable] = []
    var nativeRows: [AnyHashable: HostedRowView] = [:]
    var log: [String] = []
    var playedFocus: [(id: AnyHashable, text: String?, range: NSRange?)] = []
    var playsFocus = false

    var maxDistance: CGFloat {
        guard let model else { return 0 }
        return max(0, model.listHeight + model.contentInsets.top - model.frame.height)
    }

    var surfaceDistance: CGFloat? { distance }

    var insertSignals: [Set<AnyHashable>] = []
    var morphSignals: [Set<AnyHashable>] = []

    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        presented.append(items.map { $0.stableId })
        log.append("present")
        if let hold {
            holds.append((hold.item.stableId, hold.rowTop))
            if let model, model.positionEngine != nil, let index = model.index(of: hold.item) {
                let rect = model.rectOf(index: index)
                let clip = rect.maxY + hold.rowTop - model.frame.height
                distance = min(max(0, clip + model.contentInsets.bottom), maxDistance)
            }
        }
        if !inserted.isEmpty { insertSignals.append(inserted) }
        if !morphing.isEmpty { morphSignals.append(morphing) }
        if animated { animatedPresents += 1 }
    }

    func surfaceShow(distance: CGFloat) {
        self.distance = min(max(0, distance), maxDistance)
    }

    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void) {
        animations.append((distance, start))
        log.append("animate")
        distancesBeforeAnimations.append(self.distance)
        animationDurations.append(duration)
        self.distance = min(max(0, distance), maxDistance)
        if completesScrollAnimations { completion(true) }
    }

    func surfaceStopAnimation() { stoppedScrollAnimations += 1 }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>) {
        motionDepth += 1
        self.removing.append(removing)
    }

    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {
        motionDepth -= 1
        motions.append(motion)
        log.append(motion.isEmpty ? "end" : "end+motion")
    }

    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets) {}
    func surfaceRowView(for item: HostedRowItem, interactive: Bool) -> HostedRowView? { nativeRows[item.stableId] }
    func surfaceReload(_ item: HostedRowItem) { reloaded.append(item.stableId) }
    func surfaceDidChange() { surfaceChanges += 1 }
    func surfaceDidMeasure(width: CGFloat) { measured.append(width) }
    func surfaceFocus(_ item: HostedRowItem) { focused.append(item.stableId) }
    func surfaceScrollWheel(_ event: NSEvent) {}
    var realized = true
    func surfaceIsRealized(_ item: HostedRowItem) -> Bool { realized }
    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool {
        guard playsFocus else { return false }
        playedFocus.append((item.stableId, text, range))
        return true
    }

    func userScroll(toDistance distance: CGFloat) {
        self.distance = distance
        model?.surfaceDidScroll()
    }
}

final class ChatLoomHistoryModelFlowTests: XCTestCase {
    private var hostWindows: [NSWindow] = []

    override func tearDown() {
        hostWindows.forEach { $0.close() }
        hostWindows.removeAll()
        super.tearDown()
    }

    private func withLegacyPosition(_ body: () throws -> Void) rethrows {
        let enabled = ChatHistoryPositionBridge.isEnabled
        ChatHistoryPositionBridge.isEnabled = false
        defer { ChatHistoryPositionBridge.isEnabled = enabled }
        try body()
    }

    private func makeModel(rows count: Int, height: CGFloat = 50, viewport: CGFloat = 400) -> (ChatLoomHistoryModel, FlowSurface) {
        let model = ChatLoomHistoryModel()
        model.container.frame = NSMakeRect(0, 0, 400, viewport)
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, viewport), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(model.container)
        hostWindows.append(window)
        let surface = FlowSurface()
        surface.model = model
        model.surface = surface
        model.container.addSubview(surface.surfaceView)
        let items = (0 ..< count).map { FlowRow($0, height: height) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false, state: .down(false)))
        return (model, surface)
    }

    func testWheelStepsEndTheInputOnceAfterTheLastStep() throws {
        let (model, _) = makeModel(rows: 20)
        let bridge = try XCTUnwrap(model.positionEngine)
        func wait(_ seconds: Double) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        let settle = 0.4
        let first = CACurrentMediaTime()
        bridge.inputStep(.wheel, settleAfter: settle)
        XCTAssertEqual(bridge.engine.summary.tracking, .wheel)
        wait(0.25)
        let second = CACurrentMediaTime()
        bridge.inputStep(.wheel, settleAfter: settle)
        wait(max(0, first + settle + 0.05 - CACurrentMediaTime()))
        if CACurrentMediaTime() < second + settle - 0.02 {
            XCTAssertEqual(bridge.engine.summary.tracking, .wheel)
        }
        wait(max(0, second + settle + 0.2 - CACurrentMediaTime()))
        XCTAssertNil(bridge.engine.summary.tracking)
    }

    func testRoundVideoPIPUsesVisibilityOfDrawnAndNativeRows() {
        let (model, surface) = makeModel(rows: 20, height: 50, viewport: 150)
        let row = model.item(at: 1)
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let message = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1)
        let other = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 2)
        var transcription: TranscribeAudioState?
        var drawsRoundVideo = true
        func shouldShow(_ current: MessageId = message) -> Bool {
            InstantVideoPIP.shouldShow(for: current, in: model, messageRow: { item in
                item === row ? (message, transcription, drawsRoundVideo) : nil
            })
        }

        XCTAssertNil(row.view)
        XCTAssertFalse(shouldShow())
        XCTAssertTrue(shouldShow(other))
        transcription = .loading
        XCTAssertTrue(shouldShow())
        transcription = .revealed(false)
        XCTAssertTrue(shouldShow())
        transcription = .collapsed(false)
        XCTAssertFalse(shouldShow())

        surface.userScroll(toDistance: 75)
        XCTAssertEqual(model.visibleRect(of: row).height, 25)
        XCTAssertTrue(shouldShow())
        surface.userScroll(toDistance: 110)
        XCTAssertEqual(model.visibleRect(of: row), .zero)
        XCTAssertTrue(shouldShow())
        surface.userScroll(toDistance: 0)
        XCTAssertFalse(shouldShow())

        drawsRoundVideo = false
        XCTAssertNil(row.view)
        XCTAssertTrue(shouldShow())

        let nativeRow = PIPRowView(frame: NSMakeRect(0, 0, 400, 50))
        nativeRow.set(item: row, animated: false)
        surface.nativeRows[row.stableId] = nativeRow
        XCTAssertTrue(row.view === nativeRow)
        XCTAssertFalse(shouldShow())
        nativeRow.visibleFrame.size.width -= 1
        XCTAssertTrue(shouldShow())
    }

    func testTheFirstMergeLaysRowsOutFromTheBottomLikeTheTable() {
        let (model, surface) = makeModel(rows: 40)
        XCTAssertEqual(model.count, 40)
        XCTAssertEqual(model.rectOf(index: 0), NSMakeRect(0, 0, 400, 50))
        XCTAssertEqual(model.rectOf(index: 3), NSMakeRect(0, 150, 400, 50))
        XCTAssertEqual(model.documentSize.height, 2000)
        XCTAssertTrue(model.isAtBottom)
        XCTAssertEqual(model.visibleRows(), NSMakeRange(0, 8))
        XCTAssertEqual(surface.distance, 0)
        XCTAssertEqual(surface.presented.last?.count, 40)
    }

    func testBothOpeningBatchesPublishWithoutRowMotion() throws {
        let (model, surface) = makeModel(rows: 0)
        let first = (0 ..< 12).map { ($0, FlowRow($0) as HostedRowItem) }
        model.mergeOpening(ChatHistoryTransition(deleted: [], inserted: first, updated: [], animated: true, state: .saveVisible(.upper, false), isPartOfTransition: true),
                           appearAnimated: true, id: AnyHashable(8), offset: 30)
        XCTAssertEqual(surface.holds.last?.id, AnyHashable(8))
        XCTAssertEqual(surface.holds.last?.top, 30)
        XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty)

        let remainder = (12 ..< 30).map { ($0, FlowRow($0) as HostedRowItem) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: remainder, updated: [], animated: true, state: .saveVisible(.upper, false), isPartOfTransition: true), appearAnimated: true)
        XCTAssertEqual(model.count, 30)
        XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty)
        XCTAssertTrue(surface.insertSignals.isEmpty)
        XCTAssertTrue(surface.morphSignals.isEmpty)
    }

    func testAnUnreadOpeningKeepsTheDividerAnchorWhenUnreadRowsFillTheViewport() {
        let heights: [CGFloat] = [100, 100, 100, 100, 100, 100, 100, 100, 32, 550]
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 8, previous: 9, available: 700) { heights[$0] }, 8)
    }

    func testAnUnreadOpeningShowsTheLastReadMessageWhenUnreadRowsAreShort() {
        let heights: [CGFloat] = [50, 32, 550]
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 1, previous: 2, available: 700) { heights[$0] }, 2)
        XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 1, previous: 0, available: 700) { heights[$0] }, 1)
    }

    func testTheUnreadDividerOpensBelowTheHeaderInsetAndStaysThereAfterTheRemainder() {
        let (model, _) = makeModel(rows: 0, viewport: 700)
        let header: CGFloat = 110
        let opening = (0 ..< 14).map { ($0, FlowRow($0, height: $0 == 8 ? 32 : ($0 == 9 ? 550 : 100)) as HostedRowItem) }
        model.mergeOpening(ChatHistoryTransition(deleted: [], inserted: opening, updated: [], animated: false, state: .saveVisible(.upper, false), isPartOfTransition: true),
                           appearAnimated: false, id: AnyHashable(8), offset: header)
        let divider = { model.clipBounds.maxY - model.rectOf(item: model.item(stableId: AnyHashable(8))!).maxY }
        XCTAssertEqual(divider(), header)
        let remainder = (14 ..< 40).map { ($0, FlowRow($0) as HostedRowItem) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: remainder, updated: [], animated: false, state: .saveVisible(.upper, false), isPartOfTransition: true), appearAnimated: false)
        XCTAssertEqual(divider(), header)
    }

    func testItemsReachTheModelThroughTheirOwner() {
        let (model, _) = makeModel(rows: 10)
        let item = model.item(at: 4)
        XCTAssertTrue(item.owner === model)
        XCTAssertEqual(item.index, 4)
        XCTAssertEqual(item.frame, NSMakeRect(0, 200, 400, 50))
        XCTAssertEqual(item.width, 400)
        XCTAssertTrue(item.isVisible)
        XCTAssertTrue(item.chatHistory === model)
        XCTAssertTrue(item.historyHostsRowsInLoom)
    }

    func testReplacingDrawnRowsWaitsForTheBatchPublication() {
        let (model, surface) = makeModel(rows: 10)
        let first = FlowRow(0, height: 92)
        let second = FlowRow(1, height: 92)

        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, first), (1, second)], animated: false, state: .saveVisible(.upper, false)))

        XCTAssertTrue(surface.reloaded.isEmpty)
        XCTAssertTrue(model.item(at: 0) === first)
        XCTAssertTrue(model.item(at: 1) === second)
        XCTAssertEqual(model.rectOf(index: 0).height, 92)
        XCTAssertEqual(model.rectOf(index: 1).minY, 92)
    }

    func testSaveVisibleUpperKeepsTheTopRowWhenRowsArriveBelow() {
        let (model, _) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 500), cancel: false)
        let before = model.visibleItems()
        XCTAssertEqual(before.last?.0.stableId, AnyHashable(17))
        let arrivals = (100 ..< 105).map { FlowRow($0) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: arrivals.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false, state: .saveVisible(.upper, false)))
        XCTAssertEqual(model.clipBounds.minY, 750)
        let after = model.visibleItems()
        XCTAssertEqual(after.last?.0.stableId, AnyHashable(17))
        XCTAssertEqual(after.last?.1, before.last?.1)
    }

    func testSaveVisibleLowerKeepsTheBottomRowWhenOlderRowsLoad() {
        let (model, _) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 1000), cancel: false)
        let before = model.visibleItems()
        let older = (200 ..< 210).map { FlowRow($0) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: older.enumerated().map { (40 + $0.offset, $0.element) }, updated: [], animated: false, state: .saveVisible(.lower, false)))
        XCTAssertEqual(model.clipBounds.minY, 1000)
        XCTAssertEqual(model.visibleItems().first?.0.stableId, before.first?.0.stableId)
        XCTAssertEqual(model.documentSize.height, 2500)
    }

    func testAnArrivalWithoutAScrollStateKeepsTheReadingPosition() {
        let (model, surface) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 300), cancel: false)
        let before = model.visibleItems().map { $0.0.stableId }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(500))], updated: [], animated: false, state: .none(nil)))
        XCTAssertEqual(model.clipBounds.minY, 350)
        XCTAssertEqual(surface.distance, 350)
        XCTAssertEqual(model.visibleItems().map { $0.0.stableId }, before)
        XCTAssertEqual(model.item(at: 0).stableId, AnyHashable(500))
    }

    func testAnAnimatedArrivalAtTheBottomSlidesInWhilePinned() throws {
        let (model, surface) = makeModel(rows: 20)
        let animationsBefore = surface.animations.count
        let interface = TableAnimationInterface(true, { _ in })
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(900))], updated: [], animated: true, state: .none(interface)))
        XCTAssertEqual(model.clipBounds.minY, 0)
        XCTAssertTrue(model.isAtBottom)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.enterOffset.isEmpty)
        XCTAssertEqual(motion.fadeIn, [AnyHashable(900)])
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(motion.follows)
        XCTAssertEqual(surface.insertSignals.last, [AnyHashable(900)])
        XCTAssertEqual(surface.motionDepth, 0)
        XCTAssertEqual(surface.animations.count, animationsBefore + 1)
        XCTAssertEqual(surface.animations.last?.distance, 0)
        XCTAssertNil(surface.animations.last?.from ?? nil)
        XCTAssertEqual(surface.distancesBeforeAnimations.last, 50)
        XCTAssertEqual(surface.animationDurations.last, 0.2)
    }

    func testASecondArrivalDuringTheFollowContinuesToTheNewBottom() throws {
        let (model, surface) = makeModel(rows: 20)
        surface.completesScrollAnimations = false
        let interface = TableAnimationInterface(true, { _ in })
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(900))], updated: [], animated: true, state: .none(interface)))
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(901, height: 30))], updated: [], animated: true, state: .none(TableAnimationInterface(true, { _ in }))))
        XCTAssertEqual(surface.distancesBeforeAnimations.suffix(2), [50, 30])
        XCTAssertEqual(surface.animations.last?.distance, 0)
        XCTAssertTrue(model.isAtBottom)
        XCTAssertEqual(model.positionEngine?.isPinned, true)
    }

    func testAnUnanimatedArrivalAtTheBottomStillFollowsWithAGlide() throws {
        let (model, surface) = makeModel(rows: 20)
        let animationsBefore = surface.animations.count
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(902))], updated: [], animated: false, state: .none(nil)))
        XCTAssertEqual(surface.animations.count, animationsBefore + 1, "an arrival while following slides in whatever state the update carries")
        XCTAssertEqual(surface.animations.last?.distance, 0)
        XCTAssertTrue(model.isAtBottom)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.follows)
        XCTAssertEqual(motion.fadeIn, [AnyHashable(902)])
    }

    func testAnAnimatedArrivalWhileScrolledUpKeepsTheReadingPosition() {
        let (model, surface) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 100), cancel: false)
        let interface = TableAnimationInterface(false, { _ in })
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(901))], updated: [], animated: true, state: .none(interface)))
        XCTAssertEqual(model.clipBounds.minY, 150)
        XCTAssertTrue(surface.motions.last?.enterOffset.isEmpty ?? false)
    }

    func testAnimatedDeletesFadeOutAndTheArrivalSlidesInFromBelow() throws {
        let (model, surface) = makeModel(rows: 20)
        model.merge(with: ChatHistoryTransition(deleted: [1], inserted: [(0, FlowRow(300))], updated: [], animated: true, state: .none(nil)))
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.slides)
        XCTAssertEqual(motion.fadeOut, [AnyHashable(1)])
        XCTAssertEqual(surface.removing.last, [AnyHashable(1)])
        XCTAssertEqual(motion.enterOffset, [AnyHashable(300): 50], "the bottom did not move, so the arrival slides in by its own height")
        XCTAssertTrue(motion.fadeIn.isEmpty)
        XCTAssertEqual(surface.insertSignals.last, [AnyHashable(300)])
        XCTAssertEqual(surface.motionDepth, 0)
    }

    func testGenericDeletionAtTheBottomClosesTheGapWithoutMovingTheAnchor() throws {
        let (model, surface) = makeModel(rows: 20)
        let neighbour = model.item(at: 2)
        let previousY = model.viewportRect(ofRow: 2).minY
        let interface = TableAnimationInterface(false, { _ in XCTFail("A deletion has no entering row") })
        model.merge(with: ChatHistoryTransition(deleted: [1], inserted: [], updated: [], state: .none(interface)))
        XCTAssertTrue(model.isAtBottom)
        XCTAssertEqual(model.viewportRect(ofRow: neighbour.index).minY, previousY - 50)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(motion.enterOffset.isEmpty)
        XCTAssertEqual(motion.fadeOut, [AnyHashable(1)])
    }

    func testAnUnanimatedMergeMovesOnlyTheArrivalWhileFollowing() throws {
        let (model, surface) = makeModel(rows: 20)
        model.merge(with: ChatHistoryTransition(deleted: [1], inserted: [(0, FlowRow(301))], updated: [], animated: false, state: .none(nil)))
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.fadeOut.isEmpty, "an unanimated delete never leaves a ghost")
        XCTAssertEqual(motion.enterOffset, [AnyHashable(301): 50])
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(surface.insertSignals.isEmpty)
    }

    func testAnUnanimatedMergeWhileReadingRequestsNoRowMotion() throws {
        let (model, surface) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, 300), cancel: false)
        model.merge(with: ChatHistoryTransition(deleted: [30], inserted: [(0, FlowRow(302))], updated: [], animated: false, state: .none(nil)))
        XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty)
    }

    func testAReactionOnlyUpdateMovesNoRows() throws {
        let (model, surface) = makeModel(rows: 20)
        let interface = TableAnimationInterface(false, { _ in })
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(2, FlowRow(2))], state: .none(interface)))
        XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty, "an update without a height change has nothing to move")
    }

    func testAnimatedHeightChangesSlideAndResizeRows() throws {
        let (model, surface) = makeModel(rows: 20)
        let row = model.item(at: 2) as! FlowRow
        row.rowHeight = 90
        model.noteHeightOfRow(2, true)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(motion.resizes)
        XCTAssertEqual(model.rectOf(index: 3).minY, 190)
    }

    func testAnEditedDrawnRowWhoseHeightChangesSlidesItsNeighboursLikeReplaceForResize() throws {
        let (model, surface) = makeModel(rows: 20)
        let edited = FlowRow(2, height: 90)
        edited.anchor = .top
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(2, edited)], animated: true, state: .none(nil)))
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(motion.resizes)
        XCTAssertEqual(model.rectOf(index: 3).minY, 190)
    }

    func testDrawnEditAtTheBottomKeepsTheBottomEdgeAnchored() throws {
        let (model, surface) = makeModel(rows: 20)
        let edited = FlowRow(0, height: 90)
        edited.anchor = .bottom(oldHeight: 50, newHeight: 90)
        let older = model.item(at: 1)
        let interface = TableAnimationInterface(false, { _ in XCTFail("An edit has no entering row") })
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, edited)], state: .none(interface)))
        XCTAssertEqual(model.clipBounds.minY, 0)
        XCTAssertEqual(model.viewportRect(ofRow: edited.index).minY, 0)
        XCTAssertEqual(model.viewportRect(ofRow: older.index).minY, 90)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.slides)
        XCTAssertTrue(motion.resizes)
        XCTAssertTrue(motion.enterOffset.isEmpty)
    }

    func testDrawnEditDoesNotReplaceAnActiveScrollDestination() throws {
        try withLegacyPosition {
            let (model, surface) = makeModel(rows: 30)
            model.setClipOrigin(NSPoint(x: 0, y: 100), cancel: false)
            surface.completesScrollAnimations = false
            model.scrollClip(to: NSPoint(x: 0, y: 200), animated: true)

            let edited = FlowRow(4, height: 90)
            edited.anchor = .top
            let interface = TableAnimationInterface(false, { _ in XCTFail("An edit has no entering row") })
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(4, edited)], state: .none(interface)))

            XCTAssertEqual(model.scrollDestination?.y, 200)
            XCTAssertEqual(surface.stoppedScrollAnimations, 0)
            XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty)
            XCTAssertTrue(surface.morphSignals.isEmpty)
        }
    }

    func testAnEditedRowThatIsNotRealizedResizesWithoutMotion() throws {
        let (model, surface) = makeModel(rows: 20)
        surface.realized = false
        let edited = FlowRow(2, height: 90)
        edited.anchor = .top
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(2, edited)], animated: true, state: .none(nil)))
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertFalse(motion.resizes)
        XCTAssertEqual(model.rectOf(index: 3).minY, 190)
        XCTAssertTrue(surface.morphSignals.isEmpty)
    }

    func testAnAnimatedEditOfARealizedDrawnRowAsksForTheInBubbleMorphOnlyOnThePresentThatCarriesTheNewItem() throws {
        let (model, surface) = makeModel(rows: 20)
        let edited = FlowRow(2, height: 90)
        edited.anchor = .top
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(2, edited)], animated: true, state: .none(nil)))
        XCTAssertEqual(surface.morphSignals, [[AnyHashable(2)]])
        XCTAssertTrue(model.item(at: 2) === edited)
    }

    func testAnAnimatedSameHeightEditMorphsInsideTheBubbleAndAnUnanimatedOneDoesNot() throws {
        let (model, surface) = makeModel(rows: 20)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(3, FlowRow(3))], animated: true, state: .none(nil)))
        XCTAssertEqual(surface.morphSignals, [[AnyHashable(3)]])
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(4, FlowRow(4))], animated: false, state: .none(nil)))
        XCTAssertEqual(surface.morphSignals, [[AnyHashable(3)]])
    }

    func testCenterAndTopScrollPlaceTheRowBelowTheHeaderLine() {
        let (model, _) = makeModel(rows: 40)
        model.scroll(to: .center(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        XCTAssertEqual(model.clipBounds.minY, 325)
        model.scroll(to: .top(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        XCTAssertEqual(model.clipBounds.minY, 150)
        model.contentInsets = NSEdgeInsets(top: 40, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(model.clipBounds.minY, 150)
        model.scroll(to: .top(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        XCTAssertEqual(model.clipBounds.minY, 190)
        model.scroll(to: .top(id: AnyHashable(10), innerId: nil, animated: false, focus: .init(focus: false), inset: 70))
        XCTAssertEqual(model.clipBounds.minY, 220)
        model.scroll(to: .down(false))
        XCTAssertEqual(model.clipBounds.minY, 0)
        XCTAssertTrue(model.isAtBottom)
    }

    func testAFocusedOpeningInADetachedChatHighlightsOnceWhenTheChatJoinsAWindow() {
        let model = ChatLoomHistoryModel()
        model.container.frame = NSMakeRect(0, 0, 400, 400)
        let surface = FlowSurface()
        surface.model = model
        model.surface = surface
        model.container.addSubview(surface.surfaceView)
        let items = (0 ..< 40).map { FlowRow($0, height: 50) }
        let before = ChatHistoryPositionBridge.highlightStarts
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false,
                                                state: .center(id: AnyHashable(12), innerId: nil, animated: false, focus: .init(focus: true), inset: 0)))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, before)

        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        hostWindows.append(window)
        window.contentView?.addSubview(model.container)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, before + 1)

        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(5, FlowRow(5, height: 90))], animated: false, state: .none(nil)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, before + 1)
    }

    private func quoteJump(to id: Int, text: String = "quoted words", range: NSRange? = NSRange(location: 6, length: 12)) -> TableScrollState {
        .center(id: AnyHashable(id), innerId: nil, animated: true, focus: .init(focus: true, string: text, range: range), inset: 0)
    }

    func testAReplyJumpInsideTheWindowEndsRowMotionBeforeTheScrollStartsAndMovesOneWay() throws {
        let (model, surface) = makeModel(rows: 40)
        surface.completesScrollAnimations = false
        let startDistance = surface.distance
        surface.log.removeAll()
        let remade = (0 ..< 10).map { ($0, FlowRow($0)) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: remade, animated: false, state: quoteJump(to: 24)))
        XCTAssertEqual(surface.log, ["present", "end", "animate"], "row motion is settled at the old offset; only the scroll moves the content")
        XCTAssertTrue(try XCTUnwrap(surface.motions.last).isEmpty, "no row slides on top of the scroll animation")
        XCTAssertEqual(surface.animations.count, 1)
        let animation = try XCTUnwrap(surface.animations.last)
        XCTAssertNil(animation.from ?? nil)
        XCTAssertEqual(surface.distancesBeforeAnimations.last, startDistance)
        XCTAssertGreaterThan(animation.distance, startDistance, "the jump goes up toward the older reply target and never toward the bottom first")
        XCTAssertEqual(animation.distance, 1025, accuracy: 1)
    }

    func testAReplyJumpThatSwapsThePageShowsEveryRowOnceWithoutFades() throws {
        let (model, surface) = makeModel(rows: 40)
        surface.completesScrollAnimations = false
        let insertsBefore = surface.insertSignals.count
        surface.log.removeAll()
        let older = (100 ..< 120).map { FlowRow($0) }
        model.merge(with: ChatHistoryTransition(deleted: Array(0 ..< 12), inserted: older.enumerated().map { (28 + $0.offset, $0.element) }, updated: [], animated: true,
                                                state: quoteJump(to: 105)))
        let presented = try XCTUnwrap(surface.presented.last)
        XCTAssertEqual(presented.count, Set(presented).count, "no row is presented twice")
        XCTAssertTrue(Set(presented).isDisjoint(with: (0 ..< 12).map { AnyHashable($0) }), "the dropped page is gone, not kept next to the new one")
        XCTAssertEqual(presented.count, 48)
        let motion = try XCTUnwrap(surface.motions.last)
        XCTAssertTrue(motion.isEmpty, "no fade ghosts or slides while the scroll carries the content")
        XCTAssertEqual(surface.insertSignals.count, insertsBefore)
        XCTAssertEqual(surface.log.filter { $0 == "present" }.count, 1)
        XCTAssertEqual(surface.log.last, "animate")
        XCTAssertEqual(surface.animations.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(surface.animations.last).distance, try XCTUnwrap(surface.distancesBeforeAnimations.last))
    }

    func testAReplyJumpHighlightsTheQuotedRangeOnceAfterItLands() throws {
        let (model, surface) = makeModel(rows: 40)
        surface.playsFocus = true
        let before = ChatHistoryPositionBridge.highlightStarts
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(3, FlowRow(3))], animated: false, state: quoteJump(to: 24)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(ChatHistoryPositionBridge.highlightStarts, before + 1)
        XCTAssertEqual(surface.playedFocus.count, 1)
        let played = try XCTUnwrap(surface.playedFocus.first)
        XCTAssertEqual(played.id, AnyHashable(24))
        XCTAssertEqual(played.text, "quoted words")
        XCTAssertEqual(played.range, NSRange(location: 6, length: 12))
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(5, FlowRow(5, height: 90))], animated: false, state: .none(nil)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(surface.playedFocus.count, 1, "a later update does not replay the highlight")
    }

    func testAFocusedScrollPromotesTheTargetRow() {
        let (model, surface) = makeModel(rows: 40)
        model.scroll(to: .center(id: AnyHashable(12), innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        XCTAssertEqual(surface.focused, [AnyHashable(12)])
    }

    func testPageUpAndPageDownScrollNineTenthsOfTheVisibleHeightAnimated() {
        let (model, surface) = makeModel(rows: 40)
        XCTAssertEqual(model.pageScrollOffset, 360)
        model.scrollPage(up: true)
        XCTAssertEqual(surface.animations.last?.distance, 360)
        XCTAssertEqual(surface.animationDurations.last, 0.35)
        XCTAssertEqual(model.clipBounds.minY, 360)
        model.scrollPage(up: true)
        XCTAssertEqual(model.clipBounds.minY, 720)
        model.scrollPage(up: false)
        XCTAssertEqual(model.clipBounds.minY, 360)
        model.scrollPage(up: false)
        model.scrollPage(up: false)
        XCTAssertEqual(model.clipBounds.minY, 0)
        model.contentInsets = NSEdgeInsets(top: 50, left: 0, bottom: 50, right: 0)
        XCTAssertEqual(model.pageScrollOffset, 270)
    }

    func testAnAnimatedScrollReportsTheDestinationAsTheDocumentOffset() {
        let (model, surface) = makeModel(rows: 40)
        var completed: Bool?
        model.scroll(to: .center(id: AnyHashable(20), innerId: nil, animated: true, focus: .init(focus: false), inset: 0), completion: { completed = $0 })
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(completed, true)
        XCTAssertEqual(model.clipBounds.minY, 825)
        XCTAssertFalse(model.isAnimateScrolling)
        XCTAssertEqual(surface.animations.last?.distance, 825)
        XCTAssertNil(surface.animations.last?.from ?? nil)
    }

    func testTheBottomOverscrollQuirkSurvivesWhileTheLoomListSitsAtItsBottom() throws {
        try withLegacyPosition {
            let (model, surface) = makeModel(rows: 40)
            model.setClipOrigin(NSMakePoint(0, -55), cancel: true)
            XCTAssertEqual(model.clipBounds.minY, -55)
            XCTAssertEqual(surface.distance, 0)
            XCTAssertTrue(model.isAtBottom)
            surface.userScroll(toDistance: 0)
            XCTAssertEqual(model.clipBounds.minY, -55)
            surface.userScroll(toDistance: 30)
            XCTAssertEqual(model.clipBounds.minY, 30)
            surface.userScroll(toDistance: 0)
            XCTAssertEqual(model.clipBounds.minY, 0)
        }
    }

    func testAConstrainedClipWriteClampsToTheDocument() {
        let (model, _) = makeModel(rows: 40)
        model.setClipOrigin(NSMakePoint(0, -55), cancel: false)
        XCTAssertEqual(model.clipBounds.minY, 0)
        model.setClipOrigin(NSMakePoint(0, 5000), cancel: false)
        XCTAssertEqual(model.clipBounds.minY, 1600)
    }

    func testNativeScrollCoalescesSurfacePlacementAndKeepsClipCurrent() {
        let (model, surface) = makeModel(rows: 40)
        let placementCount = surface.surfaceChanges
        surface.userScroll(toDistance: 10)
        let clip = model.clipObservable
        XCTAssertEqual(clip.bounds.minY, 10)
        surface.userScroll(toDistance: 30)
        XCTAssertTrue(model.clipObservable === clip)
        XCTAssertEqual(clip.bounds.minY, 30)
        XCTAssertEqual(model.clipBounds.minY, 30)
        XCTAssertEqual(surface.surfaceChanges, placementCount)
        let settled = expectation(description: "scroll settles")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 1)
        XCTAssertEqual(surface.surfaceChanges, placementCount + 1)
    }

    func testDeletionsAndUpdatesKeepIndexesAndHashesInStep() {
        let (model, _) = makeModel(rows: 10)
        let replacement = FlowRow(5, height: 80)
        model.merge(with: ChatHistoryTransition(deleted: [2, 3], inserted: [], updated: [(3, replacement)], animated: false, state: .none(nil)))
        XCTAssertEqual(model.count, 8)
        XCTAssertTrue(model.item(stableId: AnyHashable(5)) === replacement)
        XCTAssertEqual(replacement.index, 3)
        XCTAssertNil(model.item(stableId: AnyHashable(2)))
        for index in 0 ..< model.count {
            XCTAssertEqual(model.item(at: index).index, index)
        }
        XCTAssertEqual(model.rectOf(index: 3).height, 80)
        XCTAssertEqual(model.rectOf(index: 4).minY, 230)
    }

    func testTheSameTransitionIsAppliedOnce() {
        let (model, _) = makeModel(rows: 5)
        weak var applied: ChatHistoryTransition?
        do {
            let transition = ChatHistoryTransition(deleted: [], inserted: [(0, FlowRow(77))], updated: [], animated: false, state: .none(nil))
            applied = transition
            XCTAssertTrue(model.merge(with: transition))
            XCTAssertFalse(model.merge(with: transition))
        }
        XCTAssertNil(applied)
        XCTAssertEqual(model.count, 6)
    }

    func testRowLookupAndTheMergingTransitionMatchTheTable() {
        let (model, _) = makeModel(rows: 10)
        XCTAssertEqual(model.row(at: NSMakePoint(10, 10)), 0)
        XCTAssertEqual(model.row(at: NSMakePoint(10, 260)), 5)
        XCTAssertEqual(model.row(at: NSMakePoint(10, 900)), -1)
        XCTAssertNil(model.mergingTransition)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "drain main queue")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
    }

    func testScrollListenersHonourTheVisibleRangeFlag() {
        let (model, _) = makeModel(rows: 40)
        var always = 0
        var ranged = 0
        model.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { _ in always += 1 }))
        model.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: true, { _ in ranged += 1 }))
        model.setClipOrigin(NSMakePoint(0, 10), cancel: false)
        drainMainQueue()
        model.setClipOrigin(NSMakePoint(0, 12), cancel: false)
        drainMainQueue()
        XCTAssertEqual(always, 2)
        XCTAssertEqual(ranged, 1)
    }

    func testAWidthChangeRemeasuresVisibleRowsThenTheRest() {
        let (model, surface) = makeModel(rows: 30)
        var scheduled: DispatchWorkItem?
        model.scheduleStaleLayout = { work in
            scheduled = work
        }
        let visible = model.item(at: 0) as! FlowRow
        let hidden = model.item(at: 29) as! FlowRow
        visible.measured.removeAll()
        hidden.measured.removeAll()
        model.container.setFrameSize(NSMakeSize(500, 400))
        XCTAssertEqual(visible.measured.last, 500)
        XCTAssertTrue(hidden.measured.isEmpty)
        XCTAssertNotNil(scheduled)
        scheduled?.perform()
        XCTAssertEqual(hidden.measured.last, 500)
        XCTAssertEqual(surface.measured, [500])
    }

    func testTheContainerIsTheAccessibilityListOfRows() {
        let (model, _) = makeModel(rows: 10)
        let wasEnabled = TGUIKitAccessibility.isEnabled
        TGUIKitAccessibility.isEnabled = true
        defer { TGUIKitAccessibility.isEnabled = wasEnabled }
        XCTAssertEqual(model.container.accessibilityRole(), .list)
        let rows = model.accessibilityRowElements()
        XCTAssertEqual(rows.count, 10)
        let first = rows.first as? ChatLoomHistoryRowAccessibility
        XCTAssertEqual(first?.accessibilityLabel(), "row 9")
        XCTAssertTrue(first?.accessibilityParent() as AnyObject === model.container)
    }

    func testMediaInsideTheLoomHistoryObservesTheModelScrollProxiesAndElsewhereItsScrollView() {
        let model = ChatLoomHistoryModel()
        let host = NSView(frame: NSMakeRect(0, 0, 100, 100))
        model.container.addSubview(host)
        let media = ChatMediaContentView(frame: NSMakeRect(0, 0, 10, 10))
        media.loomHistory = model
        XCTAssertTrue(media.mediaScrollObservables.content === model.clipObservable)
        XCTAssertTrue(media.mediaHistorySource === model)
        media.loomHistory = nil
        host.addSubview(media)
        XCTAssertTrue(media.mediaScrollObservables.content === model.clipObservable)
        XCTAssertTrue(media.mediaScrollObservables.document === model.documentObservable)
        XCTAssertTrue(media.mediaHistorySource === model)

        let scroll = NSScrollView(frame: NSMakeRect(0, 0, 100, 100))
        let document = NSView(frame: NSMakeRect(0, 0, 100, 300))
        scroll.documentView = document
        let other = ChatMediaContentView(frame: NSMakeRect(0, 0, 10, 10))
        document.addSubview(other)
        XCTAssertTrue(other.mediaScrollObservables.content === scroll.contentView)
        XCTAssertTrue(other.mediaScrollObservables.document === document)
        XCTAssertNil(other.mediaHistorySource)
    }
}
