import InputDataUI
import PlatformServices
import ChatCore
import HostedRows
import Foundation; import Colors; import FoundationUtils
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputTextView
import InputView
import ChatModeTypes
import TelegramTheme
import TelegramContext
import ChatHistoryModel

public struct ChatLoomDrawnText {
    public typealias ScrollViewport = (id: String, frame: CGRect)

    public enum Role: String {
        case body
        case caption
        case name
        case forward
        case badge
        case time
        case other
    }

    public let frame: CGRect
    public let hitFrame: CGRect
    public let layout: ChatDrawnSelectableText
    public let role: Role
    public let selectable: Bool
    public let richText: ChatLoomDrawnRichTextHost.Entry?
    public let scrolls: [ScrollViewport]

    public init(frame: CGRect, hitFrame: CGRect? = nil, layout: ChatDrawnSelectableText, role: Role, selectable: Bool = true,
         richText: ChatLoomDrawnRichTextHost.Entry? = nil, scrolls: [ScrollViewport] = []) {
        self.frame = frame
        self.hitFrame = hitFrame ?? frame
        self.layout = layout
        self.role = role
        self.selectable = selectable && role != .time
        self.richText = richText
        self.scrolls = scrolls
    }

    public func hover(selecting: Bool, rightToLeft: Bool = false, scrollOffset: (String) -> CGFloat) -> ChatLoomDrawnRowInteraction.HoverText {
        var offset: CGFloat = 0
        var clip: CGRect?
        for viewport in scrolls {
            let frame = viewport.frame.offsetBy(dx: -offset, dy: 0)
            clip = clip.map { $0.intersection(frame) } ?? frame
            offset += scrollOffset(viewport.id)
        }
        var hover = ChatLoomDrawnRowInteraction.HoverText(frame: frame.offsetBy(dx: -offset, dy: 0), layout: layout, selectable: selectable && !selecting,
                                                          richText: richText, clip: clip)
        hover.rightToLeft = rightToLeft
        hover.hitFrame = hitFrame.offsetBy(dx: -offset, dy: 0)
        return hover
    }
}

public struct ChatLoomDrawnRowSpace {
    public let row: CGRect
    public let dx: CGFloat
    public let rightToLeft: Bool

    public init(row: CGRect, dx: CGFloat, rightToLeft: Bool) {
        self.row = row
        self.dx = dx
        self.rightToLeft = rightToLeft
    }

    public func local(_ point: CGPoint) -> CGPoint {
        let x = point.x - row.minX
        return CGPoint(x: rightToLeft ? row.width - x - dx : x - dx, y: point.y - row.minY)
    }

    public func root(_ local: CGPoint) -> CGPoint {
        CGPoint(x: row.minX + (rightToLeft ? row.width - local.x - dx : local.x + dx), y: row.minY + local.y)
    }

    public func root(_ frame: CGRect) -> CGRect {
        CGRect(x: row.minX + (rightToLeft ? row.width - frame.maxX - dx : frame.minX + dx), y: row.minY + frame.minY,
               width: frame.width, height: frame.height)
    }
}

public struct ChatLoomDrawnRowTarget {
    public let key: Int
    public let item: ChatHistoryMessageRow
    public let actions: ChatHistoryRowActions
    public let row: CGRect
    public let dx: CGFloat
    public let bubble: CGRect
    public let time: CGRect?
    public let texts: [ChatLoomDrawnRowInteraction.HoverText]
    public let body: ChatLoomDrawnRowInteraction.HoverText?
    public let selectables: [ChatLoomDrawnRowInteraction.HoverText]
    public let regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)]
    public var textRuns: [ChatLoomDrawnTextRun] = []
    public var anchors: [(id: String, frame: CGRect)] = []
    public var rightToLeft = false

    public var forceRow: ChatLoomDrawnRowNative.ForceRow {
        .init(key: key, item: item, frame: row, offset: dx)
    }

    public var space: ChatLoomDrawnRowSpace {
        .init(row: row, dx: dx, rightToLeft: rightToLeft)
    }

    public func local(_ point: CGPoint) -> CGPoint {
        space.local(point)
    }

    public func rootRect(_ frame: CGRect) -> CGRect {
        space.root(frame)
    }

    public func text(at local: CGPoint) -> ChatLoomDrawnRowInteraction.HoverText? {
        texts.last(where: { $0.contains(local) })
    }

    public func region(at local: CGPoint) -> ChatLoomTextBubble.Region? {
        regions.last(where: { $0.frame.contains(local) })?.region
    }

    public func isSelectable(_ text: ChatLoomDrawnRowInteraction.HoverText) -> Bool {
        text.selectable && selectables.contains { $0.layout === text.layout }
    }

    public func selectableIndex(_ layout: ChatDrawnSelectableText) -> Int {
        selectables.firstIndex { $0.layout === layout } ?? 0
    }

    public func allowsDoubleAction(at local: CGPoint, host: ChatLoomDrawnRowHost?) -> Bool {
        let presentation = item.chatInteraction.presentation
        guard presentation.canReplyInRestrictedMode, let message = item.message else { return false }
        if text(at: local) != nil { return false }
        if host?.drawnVisualRegion(key: key, local: local) != nil { return false }
        if let time, time.contains(local) { return false }
        if region(at: local) != nil { return false }
        if anchors.contains(where: { $0.id.hasPrefix("markup:") && $0.frame.contains(local) }) || ChatLoomDrawnRichText.buttonAnchor(at: local, in: anchors) != nil { return false }
        return canReplyMessage(message, peerId: item.chatInteraction.peerId, chatLocation: item.chatInteraction.chatLocation, mode: item.chatInteraction.mode)
    }

    public init(
        key: Int,
        item: ChatHistoryMessageRow,
        actions: ChatHistoryRowActions,
        row: CGRect,
        dx: CGFloat,
        bubble: CGRect,
        time: CGRect?,
        texts: [ChatLoomDrawnRowInteraction.HoverText],
        body: ChatLoomDrawnRowInteraction.HoverText?,
        selectables: [ChatLoomDrawnRowInteraction.HoverText],
        regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)],
        textRuns: [ChatLoomDrawnTextRun] = [],
        anchors: [(id: String, frame: CGRect)] = [],
        rightToLeft: Bool = false
    ) {
        self.key = key
        self.item = item
        self.actions = actions
        self.row = row
        self.dx = dx
        self.bubble = bubble
        self.time = time
        self.texts = texts
        self.body = body
        self.selectables = selectables
        self.regions = regions
        self.textRuns = textRuns
        self.anchors = anchors
        self.rightToLeft = rightToLeft
    }
}

public protocol ChatDrawnSelectManager: AnyObject {
    var isEmpty: Bool { get }
    var focus: LoomFocusTarget { get }
    func removeAll()
    func contains(_ range: NSRange, stableId: AnyHashable) -> Bool
    func add(range: NSRange, layout: ChatDrawnSelectableText, header: String?, stableId: AnyHashable, index: Int)
}

public protocol ChatLoomDrawnRowHost: ChatLoomDrawnCardList {
    var drawnRoot: LoomView? { get }
    var drawnSelectManager: any ChatDrawnSelectManager { get }
    var drawnKeys: [Int] { get }
    var drawnRealizedKeys: Set<Int> { get }
    func drawnTarget(atRoot point: CGPoint) -> ChatLoomDrawnRowTarget?
    func drawnTarget(key: Int) -> ChatLoomDrawnRowTarget?
    func drawnKey(for item: HostedRowItem) -> Int?
    func drawnRowItem(for key: Int) -> (any ChatHistoryMessageRow)?
    func drawnRowSize(for key: Int) -> CGSize?
    func drawnImageName(_ image: LoomPixelImage) -> String?
    func drawnHasTextSelection(key: Int, item: any ChatHistoryMessageRow) -> Bool
    func drawnText(key: Int, layout: ChatDrawnSelectableText) -> ChatLoomDrawnRowInteraction.HoverText?
    func drawnReleaseImage(_ name: String)
    var drawnOwner: ChatLoomDrawnRows? { get }
    func performDrawnService(_ region: ChatLoomDrawnService.Region, item: HostedRowItem) -> Bool
    func drawnServiceHit(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, region: ChatLoomDrawnService.Region)?
    func drawnServiceRow(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, local: CGPoint)?
    func drawnVisualRegion(key: Int, local: CGPoint) -> ChatLoomVisualBubble.Region?
    func drawnRowRect(key: Int) -> CGRect?
    func drawnPreview(_ target: ChatLoomDrawnRowTarget, atRoot point: NSPoint) -> ChatLoomDrawnPreview?
    func previewDrawnMedia(_ preview: ChatLoomDrawnPreview, target: ChatLoomDrawnRowTarget) -> Bool
    func drawnPressable(key: Int, id: String) -> Element?
    func drawnPressable(key: Int, atRoot point: CGPoint) -> Element?
}

public func chatTextSelectionDidDrag(from start: NSPoint, to location: NSPoint) -> Bool {
    let dx = location.x - start.x
    let dy = location.y - start.y
    return dx * dx + dy * dy > 4 * 4
}

enum ChatLoomDrawnRowMotion {
    static let focusDuration: Double = 0.5
    static let quoteFade: Double = 0.2
    static let quoteHold: Double = 3.0
    static let quoteRelease: Double = quoteFade + 0.05
    static var replyThreshold: CGFloat { ChatLoomDrawnSwipeReply.threshold }
    static let successDuration = 0.35
    static func swipeProgress(delta: CGFloat) -> CGFloat {
        min(1, max(0, -delta / replyThreshold))
    }

    static func selectionSlide(_ item: any ChatHistoryMessageRow, width: CGFloat) -> CGFloat {
        guard item.isBubbled, !item.isIncoming, showsCheck(item) else { return 0 }
        let metrics = ChatHistoryMetrics.current
        let offset = metrics.selectionCheckOffset
        guard offset > 0 else { return -32 }
        guard width > 0, !metrics.isWide(rowWidth: width) else { return 0 }
        let remaining = width - item.drawnBubbleFrame(rowWidth: width).maxX - metrics.bubblePadding
        return min(0, max(-offset, remaining - offset))
    }

    static func showsCheck(_ item: any ChatHistoryMessageRow) -> Bool {
        selects(item) && !isService(item)
    }

    static func selects(_ item: any ChatHistoryMessageRow) -> Bool {
        item.chatInteraction.presentation.selectionState != nil
            && item.chatInteraction.chatLocation.threadMsgId != item.message?.id
    }

    static func isService(_ item: any ChatHistoryMessageRow) -> Bool {
        item is ChatHistoryServiceRow || item is ChatLoomDrawnCardStickerRow
    }
}

enum ChatLoomDrawnSwipeReply {
    struct Release: Equatable {
        let reply: Bool
        let duration: Double
        let retire: Double
        let scale: CGFloat
        let opacity: Double
    }

    private static let document = ChatPresentationDocument("chat.history.row-motion", bundle: ChatDrawnRowsBundle.bundle)
    static let threshold = CGFloat(document.initial("swipeReplyThreshold")?.asFiniteDouble ?? 100)
    private static let fallback = Release(reply: false, duration: 0.2, retire: 0.3, scale: 0.2, opacity: 0)

    static func complete(renderedDelta: CGFloat) -> Release {
        guard case let .record(plan)? = document.value("finishSwipeReply", [.string("right"), .double(renderedDelta)], slot: "swipeReplyRelease"),
              let duration = plan["duration"]?.asFiniteDouble, let retire = plan["retire"]?.asFiniteDouble,
              let scale = plan["scale"]?.asFiniteDouble, let opacity = plan["opacity"]?.asFiniteDouble else { return fallback }
        return Release(reply: plan["reply"]?.isTruthy == true, duration: duration, retire: retire, scale: scale, opacity: opacity)
    }
}

public protocol ChatSwipeReveal {
    var width: CGFloat { get }
    func initRevealState()
    func moveReveal(delta: CGFloat)
    func completeReveal()
}

final class ChatLoomDrawnReveal: ChatSwipeReveal {
    fileprivate weak var engine: ChatLoomDrawnRowNative?
    let key: Int
    fileprivate(set) var delta: CGFloat?
    fileprivate(set) var succeeded = false
    fileprivate var release: ChatLoomDrawnSwipeReply.Release?
    var leaving: Bool { release != nil }
    var returnDuration: Double { release?.duration ?? 0 }
    fileprivate(set) var nonce = 0
    fileprivate(set) var successStart: TimeInterval?
    fileprivate(set) var frozenProgress: CGFloat?
    fileprivate var playedHaptic = false

    init(engine: ChatLoomDrawnRowNative?, key: Int) {
        self.engine = engine
        self.key = key
    }

    var width: CGFloat { engine?.host?.drawnRowSize(for: key)?.width ?? 0 }

    var progress: CGFloat {
        frozenProgress ?? ChatLoomDrawnRowMotion.swipeProgress(delta: delta ?? 0)
    }

    func successPhase(at now: TimeInterval = PlatformClock.now) -> Double? {
        guard let successStart else { return nil }
        let phase = now - successStart
        return phase < ChatLoomDrawnRowMotion.successDuration ? max(0, phase) : nil
    }

    func initRevealState() {
        delta = 0
        succeeded = false
        successStart = nil
        frozenProgress = nil
        release = nil
        playedHaptic = false
        nonce += 1
        engine?.revealChanged(self)
    }

    func moveReveal(delta: CGFloat) {
        if leaving { initRevealState() }
        self.delta = delta
        let progress = ChatLoomDrawnRowMotion.swipeProgress(delta: delta)
        if progress == 1 {
            if !succeeded {
                succeeded = true
                successStart = PlatformClock.now
            }
            if !playedHaptic {
                playedHaptic = true
                Platform.current.haptics.perform(.alignment, performanceTime: .drawCompleted)
            }
        } else {
            playedHaptic = false
        }
        engine?.revealChanged(self)
    }

    func completeReveal() {
        guard let delta, !leaving else { return }
        playedHaptic = false
        let release = ChatLoomDrawnSwipeReply.complete(renderedDelta: delta)
        if release.reply {
            _ = engine?.host?.drawnRowItem(for: key)?.historyRowActions.reply()
        }
        frozenProgress = progress
        self.delta = 0
        self.release = release
        let nonce = self.nonce
        engine?.revealChanged(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + release.retire) { [weak self] in
            guard let self, self.nonce == nonce, self.leaving else { return }
            self.engine?.removeReveal(self)
        }
    }
}

public final class ChatLoomDrawnTextSelection {
    public let layout: ChatDrawnSelectableText
    private weak var root: LoomView?
    private let frameInRoot: CGRect
    public let changed: () -> Void

    public init(layout: ChatDrawnSelectableText, frameInRoot: CGRect, root: LoomView, changed: @escaping () -> Void) {
        self.layout = layout
        self.frameInRoot = frameInRoot
        self.root = root
        self.changed = changed
    }

    public var textLayout: ChatDrawnSelectableText? {
        layout.mayItems && root?.window != nil ? layout : nil
    }

    public func selectionFrame(in document: PlatformHost?) -> NSRect {
        guard let root, let document else { return .zero }
        return document.rect(root.convert(frameInRoot, to: nil), fromHost: nil)
    }

    public func convert(_ point: NSPoint, from document: PlatformHost?) -> NSPoint {
        guard let root, let document else { return point }
        let local = root.convert(document.point(point, toHost: nil), from: nil)
        return NSPoint(x: local.x - frameInRoot.minX, y: local.y - frameInRoot.minY)
    }
}

public final class ChatLoomDrawnRowNative {
    public struct ForceRow {
        public let key: Int
        public weak var item: HostedRowItem?
        public let frame: CGRect
        public let offset: CGFloat

        public func matches(_ other: ForceRow) -> Bool {
            key == other.key && item != nil && item === other.item && frame == other.frame && offset == other.offset
        }
    }

    public struct MenuRequest {
        public let row: ForceRow
        public weak var window: PlatformWindow?
        public let pointer: (root: NSPoint, window: NSPoint)?
        public var isFragmentAdOverflow = false
        public var allowsHostedContent = false

        public func accepts(_ current: ForceRow?, visibleRect: CGRect) -> Bool {
            guard let current, row.key == current.key, let item = row.item, current.item === item,
                  current.frame.intersects(visibleRect) else { return false }
            return pointer == nil || row.matches(current)
        }
    }

    private struct Press {
        let row: ForceRow
        let local: CGPoint
        let window: NSPoint
        let text: ChatLoomDrawnRowInteraction.HoverText?
        let region: ChatLoomTextBubble.Region?
        let linkRange: NSRange?
        let date: TextViewFormattedDateData?
        let hadSelection: Bool
        var canForcePress = true
        var canDragMedia = true
        var visual: ChatLoomVisualBubble.Region? = nil
        var dragged = false
        var scrub: (id: String, frame: CGRect)? = nil
        var resumeAfterScrub = false

        var key: Int { row.key }
    }

    private struct ServicePress {
        let key: Int
        let region: ChatLoomDrawnService.Region
        let window: NSPoint
        var dragged = false
    }

    private var serviceSelectPress: (key: Int, selected: Bool)?
    private var serviceSelected: [Int: Bool] = [:]

    private struct Focus {
        let nonce: Int
        let below: Bool
        let start: TimeInterval
    }

    private struct Quote {
        struct Span {
            let name: String
            let frame: CGRect
        }

        let nonce: Int
        let spans: [Span]
    }

    struct LinkTap {
        let nonce: Int
        let key: Int
        let progress: LoomSpinnerBinding
        let part: ChatLoomDrawnLinkProgress.Part
        var shown = false
    }

    public weak var host: ChatLoomDrawnRowHost?
    private var press: Press?
    private var mediaDrag: ChatLoomDrawnMediaDrag?
    private var servicePress: ServicePress?
    private var scaledPresses: [(element: Element, hasLayer: Bool)] = []
    private var pressHighlights: [SimpleLayer] = []
    private var richButtonRelease: (() -> Void)?
    private var commentsPress: (key: Int, value: Value)?
    private var lastPressureStage = 0
    private let forceDelay = MetaDisposable()
    private var activeMenu: LoomMenuHost?
    private var menuKey: Int?
    private var menuVersion = 0
    private var pendingMenu: MenuRequest?
    private let menuDisposable = MetaDisposable()
    private var reveals: [Int: ChatLoomDrawnReveal] = [:]
    private var focuses: [Int: Focus] = [:]
    private var focusNonce = 0
    private var animatedSlide = false
    private var published: Value?
    private var scheduled = false
    private let selectionDisposable = MetaDisposable()
    private weak var observedInteraction: ChatInteraction?
    private var clearObserver: NSObjectProtocol?
    private lazy var focusWatch = PlatformWindowWatch([.focus]) { [weak self] _ in self?.scheduleRefresh() }
    private var actionHandlers: [Int: [PlatformAccessibilityAction]] = [:]
    private var lingering: [Int: CFAbsoluteTime] = [:]
    private var checkSlides: [Int: CFAbsoluteTime] = [:]
    private var successTimer: Foundation.Timer?
    private var quotes: [Int: Quote] = [:]
    private var quoteNonce = 0
    private(set) var linkTap: LinkTap?
    private var menuSelection: (stableId: AnyHashable, range: NSRange)?
    private var linkTapNonce = 0

    public static let selectionDidChange = Notification.Name("SelectManagerDidChange")

    public init() {
        clearObserver = NotificationCenter.default.addObserver(forName: Self.selectionDidChange, object: nil, queue: nil, using: { [weak self] _ in
            self?.scheduleRefresh()
        })
    }

    deinit {
        linkTap?.progress.cancel()
        successTimer?.invalidate()
        for quote in quotes.values {
            for span in quote.spans { host?.drawnReleaseImage(span.name) }
        }
        forceDelay.dispose()
        menuDisposable.dispose()
        if let clearObserver { NotificationCenter.default.removeObserver(clearObserver) }
        selectionDisposable.dispose()
    }

    public func observe(_ interaction: ChatInteraction?) {
        guard observedInteraction !== interaction else { return }
        selectionDisposable.set(nil)
        observedInteraction = interaction
        guard let interaction else { return }
        typealias SelectionUpdate = (selection: ChatInterfaceSelectionState?, state: ChatState, animated: Bool)
        let selection: Signal<SelectionUpdate, NoError> = interaction.presentationUpdates
            |> map { update in (update.value.selectionState, update.value.state, update.animated) }
        let distinct = selection |> distinctUntilChanged(isEqual: { $0.selection == $1.selection && $0.state == $1.state })
        let updates = distinct |> deliverOnMainQueue |> mapToSignal { update in
            Signal<SelectionUpdate, NoError>.single(update) |> delay(0, queue: .mainQueue())
        }
        selectionDisposable.set(updates.start(next: { [weak self] update in
            self?.refresh(animated: update.animated)
        }))
    }

    private func exposedView(_ event: PlatformInputEvent, root: LoomView) -> PlatformHost? {
        exposedView(at: event.locationInWindow, in: event.hostWindow, root: root)
    }

    private func exposedView(at location: NSPoint, in eventWindow: PlatformWindow?, root: LoomView) -> PlatformHost? {
        guard let window = root.hostWindow, eventWindow === window else { return nil }
        if LoomModals.blocksContent(in: window) { return nil }
        return window.host(at: location)
    }

    private func hitTarget(for event: PlatformInputEvent) -> (ChatLoomDrawnRowTarget, CGPoint, LoomView, nativeContent: Bool)? {
        hitTarget(at: event.locationInWindow, in: event.hostWindow)
    }

    private func hitTarget(at location: NSPoint, in window: PlatformWindow?, allowsHostedContent: Bool = false) -> (ChatLoomDrawnRowTarget, CGPoint, LoomView, nativeContent: Bool)? {
        guard let host, let root = host.drawnRoot, let hit = exposedView(at: location, in: window, root: root),
              hit.isWithin(root) else { return nil }
        let point = root.convert(location, from: nil)
        guard let target = host.drawnTarget(atRoot: point) else { return nil }
        if hit === root {
            return (target, target.local(point), root, false)
        }
        guard allowsHostedContent else { return nil }
        return (target, target.local(point), root, true)
    }

    public func handle(_ event: PlatformInputEvent) -> Bool {
        switch event.kind {
        case .mouseDown:
            return leftMouseDown(event)
        case .mouseDragged:
            if press?.scrub != nil {
                scrubDragged(event)
                return true
            }
            if dragMedia(event) { return true }
            if var press, chatTextSelectionDidDrag(from: press.window, to: event.locationInWindow) {
                press.dragged = true
                self.press = press
                cancelForcePress()
            }
            if var servicePress, chatTextSelectionDidDrag(from: servicePress.window, to: event.locationInWindow) {
                servicePress.dragged = true
                self.servicePress = servicePress
            }
            return false
        case .mouseUp:
            leftMouseUp(event)
            return false
        case .rightMouseDown:
            return rightMouseDown(event)
        case .pressure:
            pressure(event)
            return false
        default:
            return false
        }
    }

    private func scalePress(_ element: Element, root: LoomView) {
        if root.pressScale(element, on: true) {
            scaledPresses.append((element, element.renderObject != nil))
            #if os(macOS) && !LOOM_PORTABLE
            if element.style.id.hasPrefix("mk"), let layer = (element.renderObject as? LoomHostLayer)?.appKitLayer {
                let highlight = SimpleLayer()
                highlight.frame = layer.bounds
                highlight.backgroundColor = PlatformColor.white.withAlphaComponent(0.08).cgColor
                highlight.actions = ["opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
                layer.addSublayer(highlight)
                pressHighlights.append(highlight)
            }
            #endif
        }
    }

    private func highlightComments(_ target: ChatLoomDrawnRowTarget) {
        guard let rect = target.regions.last(where: { $0.region == .comments })?.frame, ChatLoomDrawnRecord.validRect(rect) else { return }
        commentsPress = (target.key, CommentsPress(area: .init(rect), bubble: .init(target.bubble), style: ChatLoomDrawnRecord.bubbleFacts(target.item),
                                                   fill: ChatLoomTextBubble.color(theme.colors.grayText)).loomValue)
        refresh(animated: false)
    }

    private func releaseCommentsHighlight() {
        guard commentsPress != nil else { return }
        commentsPress = nil
        refresh(animated: false)
    }

    private func releaseScaledPresses() {
        releaseCommentsHighlight()
        richButtonRelease?()
        richButtonRelease = nil
        for press in scaledPresses {
            host?.drawnRoot?.pressScale(press.element, on: false)
        }
        scaledPresses.removeAll(keepingCapacity: true)
        for highlight in pressHighlights {
            highlight.removeFromSuperlayer()
        }
        pressHighlights.removeAll(keepingCapacity: true)
    }

    private func cancelForcePress() {
        forceDelay.set(nil)
        press?.canForcePress = false
    }

    private func cancelHeldPress() {
        cancelForcePress()
        guard servicePress != nil || !scaledPresses.isEmpty || richButtonRelease != nil || commentsPress != nil else { return }
        releaseScaledPresses()
        servicePress = nil
        if press?.scrub == nil { press = nil }
    }

    public func historyScrolled() {
        press?.canDragMedia = false
        cancelHeldPress()
        if pendingMenu?.pointer != nil {
            cancelPendingMenu()
        } else {
            validatePendingMenu()
        }
    }

    public func historyDetached() {
        mediaDrag?.cancel()
        cancelHeldPress()
        if let press { _ = scrubEnded(press) }
        press = nil
        cancelPendingMenu()
    }

    public func historyRendered() {
        if scaledPresses.contains(where: { host?.drawnRoot?.isRendered($0.element) != true || $0.hasLayer && $0.element.renderObject == nil }) ||
            servicePress.map({ host?.drawnRowRect(key: $0.key) == nil }) == true {
            cancelHeldPress()
        }
        if let press, (press.canForcePress || press.canDragMedia),
           host?.drawnTarget(key: press.key).map({ press.row.matches($0.forceRow) }) != true {
            self.press?.canDragMedia = false
            cancelForcePress()
        }
        validatePendingMenu()
    }

    private func dragMedia(_ event: PlatformInputEvent) -> Bool {
        guard var press, press.canDragMedia, !event.modifiers.contains(.control),
              abs(press.window.x - event.locationInWindow.x) > 10 || abs(press.window.y - event.locationInWindow.y) > 10,
              let host, let root = host.drawnRoot, let owner = host.drawnOwner,
              let target = host.drawnTarget(key: press.key), press.row.matches(target.forceRow),
              target.item.chatInteraction.presentation.selectionState == nil else { return false }
        let candidate: (Media, Message, CGRect)
        if let visual = press.visual, let current = host.drawnVisualRegion(key: press.key, local: press.local),
           visual.hasSameTarget(as: current),
           let (media, message) = ChatDrawnRowsHooks.shared.draggableVisual(current, target.item, owner) {
            candidate = (media, message, current.frame)
        } else if press.region == .media, let sticker = target.item as? any ChatDrawnStaticStickerRow,
                  let file = sticker.drawnStaticStickerFile, let message = sticker.drawnStaticStickerMessage {
            candidate = (file, message, sticker.drawnStaticStickerContentFrame)
        } else if let attachment = ChatLoomDrawnAudioLive.live(for: owner)?.draggableAttachment(key: press.key, at: press.local) {
            candidate = attachment
        } else if let rich = target.item as? any ChatDrawnRichDocumentRow,
                  let export = ChatLoomDrawnRichText.draggableFile(in: rich, anchors: target.anchors, at: press.local) {
            candidate = export
        } else {
            return false
        }
        let (media, message, frame) = candidate
        let drag = mediaDrag ?? ChatLoomDrawnMediaDrag()
        mediaDrag = drag
        let started = drag.begin(media, message: message, cachedData: target.item.chatInteraction.presentation.cachedData,
                                 context: target.item.context,
                                 frame: target.rootRect(frame), root: root, event: event)
        if started {
            press.canDragMedia = false
            press.dragged = true
            self.press = press
            cancelForcePress()
        }
        return started
    }

    private func leftMouseDown(_ event: PlatformInputEvent) -> Bool {
        mediaDrag?.cancel()
        releaseScaledPresses()
        press = nil
        servicePress = nil
        serviceSelectPress = nil
        if !event.modifiers.contains(.control), let host, let root = host.drawnRoot, exposedView(event, root: root) === root,
           let row = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil)),
           let service = row.item as? ChatHistoryServiceRow, service.chatInteraction.presentation.state == .selecting,
           service.isSelectable, service.message != nil {
            serviceSelectPress = (row.key, service.isSelectedMessage)
        }
        forceDelay.set(nil)
        lastPressureStage = 0
        if !event.modifiers.contains(.control), let host, let root = host.drawnRoot, exposedView(event, root: root) === root,
           let hit = host.drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)) {
            servicePress = ServicePress(key: hit.key, region: hit.region, window: event.locationInWindow)
            if (hit.item as? ChatHistoryMessageRow)?.chatInteraction.presentation.state != .selecting,
               let element = host.drawnPressable(key: hit.key, atRoot: root.convert(event.locationInWindow, from: nil)) {
                scalePress(element, root: root)
            }
        }
        dropTextSelection(event)
        guard let (target, local, root, _) = hitTarget(for: event) else { return false }
        if event.modifiers.contains(.control) {
            if event.clickCount == 1 { showMenu(target, local: local, event: event, root: root) }
            return true
        }
        let item = target.item
        if item.chatInteraction.presentation.state != .selecting, target.region(at: local) == .reactions {
            return false
        }
        if item.chatInteraction.presentation.state != .selecting,
           let ad = ChatDrawnRowsHooks.shared.fragmentAdMenuItem(target, local) {
            showFragmentAdMenu(ad, target: target, event: event, root: root)
            return true
        }
        if event.clickCount == 2, target.allowsDoubleAction(at: local, host: host), item.message != nil {
            _ = target.actions.reply()
        }
        let text = target.text(at: local)
        var linkRange: NSRange?
        var date: TextViewFormattedDateData?
        if let text, item.chatInteraction.presentation.state != .selecting {
            let point = text.inner(local)
            date = text.layout.formattedDate(at: point)?.0
            if date == nil { linkRange = text.link(at: point)?.2 }
            if text.selectable, target.isSelectable(text), !event.modifiers.contains(.shift),
               root.handlerWindow?.focusTarget === host?.drawnSelectManager.focus {
                _ = root.window?.makeFirstResponder(nil)
            }
        }
        press = Press(row: target.forceRow, local: local, window: event.locationInWindow, text: text,
                      region: target.region(at: local), linkRange: linkRange, date: date,
                      hadSelection: text?.layout.hasSelectText ?? false,
                      visual: host?.drawnVisualRegion(key: target.key, local: local))
        if item.chatInteraction.presentation.state != .selecting {
            press?.scrub = target.anchors.last(where: { ChatLoomDrawnScrub.isScrubbable($0.id) && $0.frame.contains(local) })
            if press?.region == .comments {
                highlightComments(target)
            }
            if let anchor = target.anchors.last(where: { $0.id.hasPrefix("markup:") && $0.frame.contains(local) }) {
                let id = "mk" + anchor.id.dropFirst("markup:".count).replacingOccurrences(of: ":", with: "_")
                if let element = host?.drawnPressable(key: target.key, id: id) { scalePress(element, root: root) }
            }
            if let index = ChatLoomDrawnRichText.buttonAnchor(at: local, in: target.anchors) {
                richButtonRelease = (item as? any ChatDrawnRichTextRow)?.pressRichButton(index)
            }
            if let id = ChatLoomDrawnRowChrome.pressId(press?.region, key: target.key),
               let element = host?.drawnPressable(key: target.key, id: id) {
                scalePress(element, root: root)
            }
        }
        return false
    }

    private func dropTextSelection(_ event: PlatformInputEvent) {
        guard !event.modifiers.contains(.control), !event.modifiers.contains(.shift), observedInteraction?.presentation.state != .selecting,
              let host, !host.drawnSelectManager.isEmpty, let root = host.drawnRoot,
              let hit = exposedView(event, root: root), hit.isWithin(root) else { return }
        if root.handlerWindow?.focusTarget === host.drawnSelectManager.focus { _ = root.window?.makeFirstResponder(nil) }
        clearTextSelection()
    }

    private func clearTextSelection() {
        menuSelection = nil
        host?.drawnSelectManager.removeAll()
        scheduleRefresh()
    }

    private func scrubDragged(_ event: PlatformInputEvent) {
        guard var press, let scrub = press.scrub, let host, let root = host.drawnRoot, let target = host.drawnTarget(key: press.key) else { return }
        if chatTextSelectionDidDrag(from: press.window, to: event.locationInWindow) {
            press.dragged = true
        }
        let local = target.local(root.convert(event.locationInWindow, from: nil))
        if ChatLoomDrawnScrub.seek(scrub.id, item: target.item, fraction: ChatLoomDrawnScrub.fraction(local, in: scrub.frame)) {
            press.resumeAfterScrub = true
        }
        self.press = press
    }

    private func scrubEnded(_ press: Press) -> Bool {
        guard let scrub = press.scrub else { return false }
        if let item = host?.drawnTarget(key: press.key)?.item ?? host?.drawnRowItem(for: press.key) {
            ChatLoomDrawnScrub.end(scrub.id, context: item.context, resume: press.resumeAfterScrub)
        }
        return press.dragged
    }

    private func serviceMouseUp(_ event: PlatformInputEvent) -> Bool {
        guard let servicePress else { return false }
        self.servicePress = nil
        guard !servicePress.dragged, event.clickCount == 1, let host, let root = host.drawnRoot,
              let hit = host.drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)),
              hit.key == servicePress.key, hit.region == servicePress.region else { return false }
        if let item = hit.item as? ChatHistoryMessageRow, item.chatInteraction.presentation.state == .selecting { return false }
        return host.performDrawnService(hit.region, item: hit.item)
    }

    private func leftMouseUp(_ event: PlatformInputEvent) {
        mediaDrag?.cancel()
        releaseScaledPresses()
        forceDelay.set(nil)
        if let pending = serviceSelectPress {
            serviceSelectPress = nil
            if event.clickCount <= 1, let host, let root = host.drawnRoot,
               let row = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil)), row.key == pending.key,
               let service = row.item as? ChatHistoryServiceRow, service.message != nil, service.isSelectedMessage == pending.selected {
                service.toggleSelect()
                press = nil
                servicePress = nil
                return
            }
        }
        if serviceMouseUp(event) {
            press = nil
            return
        }
        guard let press else { return }
        self.press = nil
        if scrubEnded(press) { return }
        guard let host, let root = host.drawnRoot, let target = host.drawnTarget(key: press.key) else { return }
        let local = target.local(root.convert(event.locationInWindow, from: nil))
        let item = target.item
        let presentation = item.chatInteraction.presentation
        let stampRegions: [ChatLoomTextBubble.Region] = [.sending, .failed]
        let inStamp = target.region(at: local) != .effect && (target.time?.contains(local) == true || target.region(at: local).map { stampRegions.contains($0) } == true)
        if !item.chatInteraction.isLogInteraction, !item.chatInteraction.disableSelectAbility, !target.actions.sending,
           presentation.state != .selecting, inStamp, let time = target.time ?? target.regions.first(where: { $0.frame.contains(local) })?.frame {
            if target.actions.isFailed, let messageId = item.message?.id {
                target.actions.resendFailed(messageId)
            } else if item.message?.pendingProcessingAttribute != nil {
                LoomTooltip.show(at: .init(view: root, rect: target.rootRect(time)), text: L.chat.videoProccessingTooltip)
            } else if item is ChatDrawnMediaGroup, item.messages.count > 1 {
                item.toggleSelect()
            } else {
                target.actions.selectMessage(in: item)
            }
            return
        }
        guard !press.dragged, presentation.state != .selecting else { return }
        if let text = press.text, let current = target.text(at: local), current.layout.isSameText(as: text.layout) {
            let point = current.inner(local)
            let layout = current.layout
            if current.selectable, target.isSelectable(current) {
                if event.clickCount == 3 {
                    layout.selectAll(at: point)
                    layout.selectedRange.anchor = layout.selectedRange.range.min
                    registerSelection(layout, target: target, root: root)
                    return
                }
                if event.clickCount == 2 {
                    layout.selectWord(at: point)
                    layout.selectedRange.anchor = layout.selectedRange.range.min
                    registerSelection(layout, target: target, root: root)
                    return
                }
            }
            guard event.clickCount == 1, !press.hadSelection || !current.selectable, !layout.hasSelectText || !current.selectable else { return }
            if let date = press.date, let now = layout.formattedDate(at: point)?.0, now === date {
                if let pick = date.menuPick {
                    LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: LoomMenuHost.bundle, data: date.menuData, event: event, for: root, pick: pick)
                }
                return
            }
            if let range = press.linkRange, let link = current.link(at: point), link.2 == range {
                let rect = target.rootRect(current.outer(link.3))
                if rect.width >= 1, rect.height >= 1, let window = root.window, let image = LoomModalMorph.controlImage(root, rect: rect) {
                    LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(root.convert(rect, to: nil)))
                }
                let progress = startLinkTap(key: target.key, part: ChatLoomDrawnLinkProgress.textPart(current, range: range, hit: link.3, item: item))
                LoomSpinnerBinding.during(progress) { layout.interactions.processURL(link.0) }
                return
            }
        }
        let anchorProgress = event.clickCount == 1 ? ChatLoomDrawnLinkProgress.anchorPart(target, local: local, pressed: press.local).map { startLinkTap(key: target.key, part: $0) } : nil
        if LoomSpinnerBinding.during(anchorProgress, perform: { ChatDrawnRowsHooks.shared.activateRegionAnchor(target, local, press.local, event.clickCount, root, host) }) { return }
        guard event.clickCount == 1 else { return }
        if let region = press.region, target.region(at: local) == region {
            let progress = ChatLoomDrawnLinkProgress.regionPart(region, target: target).map { startLinkTap(key: target.key, part: $0) }
            if LoomSpinnerBinding.during(progress, perform: { ChatDrawnRowsHooks.shared.performRegion(region, target, local, root, host) }) { return }
        }
        if let pressedVisual = press.visual, let visual = host.drawnVisualRegion(key: target.key, local: local),
           pressedVisual.hasSameTarget(as: visual), let owner = host.drawnOwner {
            ChatDrawnRowsHooks.shared.performVisual(visual, item, owner)
        }
    }

    private func select(_ range: NSRange, in layout: ChatDrawnSelectableText, target: ChatLoomDrawnRowTarget, manager: any ChatDrawnSelectManager) {
        manager.removeAll()
        layout.selectedRange.range = range
        manager.add(range: range, layout: layout, header: nil, stableId: target.item.stableId, index: target.selectableIndex(layout))
    }

    private func registerSelection(_ layout: ChatDrawnSelectableText, target: ChatLoomDrawnRowTarget, root: LoomView) {
        guard root.window != nil, let manager = host?.drawnSelectManager else { return }
        let range = layout.selectedRange.range
        guard range.location != NSNotFound, range.length > 0 else { return }
        select(range, in: layout, target: target, manager: manager)
        if let window = root.handlerWindow, window.focusTarget !== manager.focus { window.makeFirstResponder(manager.focus) }
        scheduleRefresh()
    }

    private func pressure(_ event: PlatformInputEvent) {
        let stage = event.stage
        let previousStage = lastPressureStage
        lastPressureStage = stage
        guard let press, press.canForcePress, !press.dragged, press.scrub == nil,
              let (target, _, root, _) = hitTarget(for: event), press.row.matches(target.forceRow) else {
            cancelForcePress()
            return
        }
        let location = event.locationInWindow
        if stage == 2 && previousStage < 2 {
            forceDelay.set(nil)
            deliverForcePress(at: location, in: event.hostWindow)
        } else if stage >= 1 && stage != previousStage {
            let preview = host?.drawnPreview(target, atRoot: root.convert(location, from: nil))
            forceDelay.set((Signal<NoValue, NoError>.complete() |> delay(0.5, queue: .mainQueue())).start(completed: { [weak self, weak window = event.hostWindow] in
                guard let self, let window, Platform.current.input.pressedMouseButtons & 1 != 0,
                      window.pointerLocation == location else { return }
                self.deliverForcePress(at: location, in: window, matching: { $0 == preview })
            }))
        } else if stage < 1 {
            forceDelay.set(nil)
        }
    }

    private func deliverForcePress(at location: NSPoint, in window: PlatformWindow?, matching: (ChatLoomDrawnPreview?) -> Bool = { _ in true }) {
        guard let press, press.canForcePress, !press.dragged, press.scrub == nil, let host,
              let (target, local, root, _) = hitTarget(at: location, in: window), press.row.matches(target.forceRow) else { return }
        let preview = host.drawnPreview(target, atRoot: root.convert(location, from: nil))
        guard matching(preview) else { return }
        self.press?.canDragMedia = false
        cancelForcePress()
        let item = target.item
        guard item.chatInteraction.presentation.state != .editing else { return }
        if let preview, item.chatInteraction.presentation.state != .selecting, host.previewDrawnMedia(preview, target: target) {
            releaseScaledPresses()
            servicePress = nil
            self.press = nil
            return
        }
        let result: Bool
        switch FastSettings.forceTouchAction {
        case .edit:
            result = target.actions.edit()
        case .reply:
            result = target.actions.reply()
        case .forward:
            result = target.actions.forward()
        case .previewMedia:
            result = false
        case .react:
            result = target.region(at: local) == .reactions ? false : target.actions.react()
        }
        if result { focus(key: target.key, text: nil) }
    }

    private static func showMenu(_ items: [ContextMenuItem], event: PlatformInputEvent, root: LoomView) {
        LoomMenuHost.present(items, event: event, for: root)
    }

    private func rightMouseDown(_ event: PlatformInputEvent) -> Bool {
        guard let (target, local, root, _) = hitTarget(for: event) else { return false }
        showMenu(target, local: local, event: event, root: root)
        return true
    }

    private func showMenu(_ target: ChatLoomDrawnRowTarget, local: CGPoint, event: PlatformInputEvent, root: LoomView) {
        cancelPendingMenu()
        if let (stableId, range) = menuSelection, host?.drawnSelectManager.contains(range, stableId: stableId) == true { clearTextSelection() }
        menuSelection = nil
        let item = target.item
        let presentation = item.chatInteraction.presentation
        var copyLink: ContextMenuItem?
        if presentation.state == .selecting {
            let selectedIds = presentation.selectionState?.selectedIds ?? []
            guard item.messages.contains(where: { selectedIds.contains($0.id) }) else { return }
        } else if let frame = target.regions.last(where: { $0.region == .reactions && $0.frame.contains(local) })?.frame,
                  ChatDrawnRowsHooks.shared.showReactionMenu(item, frame, local, event, root) {
            return
        } else if ChatDrawnRowsHooks.shared.showRegionMenu(target, local, event, root) {
            return
        } else if let text = target.text(at: local) {
            let point = text.inner(local)
            let richLink = text.richText != nil && text.layout.mayItems ? text.link(at: point)?.0 as? ChatLoomDrawnRichTextHost.Link : nil
            if richLink == nil, text.selectable, target.isSelectable(text) {
                if showTextMenu(text.layout, point: point, target: target, event: event, root: root) { return }
            } else if let value = richLink {
                copyLink = LoomMenuHost.copyItems(linkTitle: ChatHistoryLink.copyContextText(from: value.type), resolved: true, translation: nil) {
                    Platform.current.pasteboard.copy(value.copyText)
                }.first
            }
        }
        showRowMenu(target, local: local, event: event, root: root, copyLink: copyLink)
    }

    private func showTextMenu(_ layout: ChatDrawnSelectableText, point: CGPoint, target: ChatLoomDrawnRowTarget, event: PlatformInputEvent, root: LoomView) -> Bool {
        guard layout.mayItems else { return false }
        if layout.hasSelectText, let link = layout.link(at: point), NSIntersectionRange(link.2, layout.selectedRange.range).length == 0 {
            layout.clearSelect()
        }
        if (!layout.hasSelectText || layout.selectedRange.range.length == 0) && (!layout.alwaysStaticItems || layout.link(at: point) != nil) {
            layout.selectWord(at: point)
        }
        guard layout.hasSelectText || !layout.alwaysStaticItems else {
            layout.selectedRange.range = NSMakeRange(NSNotFound, 0)
            scheduleRefresh()
            return false
        }
        if layout.hasSelectText {
            let range = layout.selectedRange.range
            if let manager = host?.drawnSelectManager, !manager.contains(range, stableId: target.item.stableId) {
                select(range, in: layout, target: target, manager: manager)
                menuSelection = (target.item.stableId, range)
            }
        }
        scheduleRefresh()
        let version = beginMenuRequest(target, root: root, event: event)
        let key = target.key
        let link = layout.link(at: point)
        let items = layout.interactions.menuItems?(link?.1) ?? .single([])
        let window = layout.interactions.topWindow?() ?? .single(nil)
        menuDisposable.set(combineLatest(queue: .mainQueue(), items |> take(1), Self.optionalMenuWindow(window)).start(next: { [weak self, weak root] items, topWindow in
            guard let self, let root, let event = self.finishMenuRequest(key: key, version: version, root: root, event: event) else { return }
            let menu = LoomMenuHost.menu(items)
            menu.options.topWindow = topWindow
            LoomMenuHost.present(menu, event: event, for: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
        return true
    }

    private func showFragmentAdMenu(_ item: HostedRowItem, target: ChatLoomDrawnRowTarget, event: PlatformInputEvent, root: LoomView) {
        let version = beginMenuRequest(target, root: root, event: event, isFragmentAdOverflow: true)
        let key = target.key
        let items = item.menuItems(in: .zero) |> deliverOnMainQueue |> take(1)
        menuDisposable.set(items.start(next: { [weak self, weak root] items in
            guard let self, let root, let event = self.finishMenuRequest(key: key, version: version, root: root, event: event) else { return }
            LoomMenuHost.present(items, event: event, for: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
    }

    private func showRowMenu(_ target: ChatLoomDrawnRowTarget, local: CGPoint, event: PlatformInputEvent?, root: LoomView, copyLink: ContextMenuItem? = nil,
                             allowsHostedContent: Bool = false) {
        let item = target.item
        let key = target.key
        activeMenu = nil
        setMenuKey(nil)
        guard let width = host?.drawnRowSize(for: key)?.width else { return }
        let version = beginMenuRequest(target, root: root, event: event, allowsHostedContent: allowsHostedContent)
        let actions = target.actions
        let selecting = item.chatInteraction.presentation.state == .selecting
        let items = actions.menuItems(width, local) |> deliverOnMainQueue |> take(1)
        menuDisposable.set(Self.rowMenuSources(items, addition: actions.menuAdditionView(), side: actions.menuSideView()).start(next: { [weak self, weak item, weak root] items, topWindow, sideWindow in
            guard let self, let root, let event = self.finishMenuRequest(key: key, version: version, root: root, event: event),
                  let item, !selecting || !items.isEmpty else { return }
            let menu = LoomMenuHost.menu((copyLink.map { [$0] } ?? []) + items, presentation: actions.menuPresentation)
            (menu.options.topWindow, menu.options.sideWindow) = (topWindow, sideWindow)
            menu.options.onClose = { [weak self, weak menu, weak item] in
                guard let self, let menu, self.activeMenu === menu else { return }
                self.activeMenu = nil
                self.menuVersion += 1
                self.menuDisposable.set(nil)
                self.setMenuKey(nil)
                item?.chatInteraction.focusInputField()
            }
            self.activeMenu = menu
            self.setMenuKey(key)
            LoomMenuHost.present(menu, event: event, for: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
    }

    public static func rowMenuSources(_ items: Signal<[ContextMenuItem], NoError>, addition: Signal<PlatformWindow?, NoError>, side: Signal<PlatformWindow?, NoError>) -> Signal<([ContextMenuItem], PlatformWindow?, PlatformWindow?), NoError> {
        combineLatest(queue: .mainQueue(), items |> take(1), optionalMenuWindow(addition), optionalMenuWindow(side))
    }

    private static func optionalMenuWindow(_ signal: Signal<PlatformWindow?, NoError>) -> Signal<PlatformWindow?, NoError> {
        (signal |> then(.single(nil))) |> take(1)
    }

    private func beginMenuRequest(_ target: ChatLoomDrawnRowTarget, root: LoomView, event: PlatformInputEvent?, isFragmentAdOverflow: Bool = false,
                                  allowsHostedContent: Bool = false) -> Int {
        cancelPendingMenu()
        menuVersion += 1
        pendingMenu = MenuRequest(row: target.forceRow, window: root.hostWindow,
                                  pointer: event.map { (root.convert($0.locationInWindow, from: nil), $0.locationInWindow) },
                                  isFragmentAdOverflow: isFragmentAdOverflow, allowsHostedContent: allowsHostedContent)
        return menuVersion
    }

    private func cancelPendingMenu() {
        guard pendingMenu != nil else { return }
        menuVersion += 1
        pendingMenu = nil
        menuDisposable.set(nil)
    }

    private func clearCompletedMenuRequest(version: Int) {
        guard menuVersion == version else { return }
        pendingMenu = nil
    }

    private func pendingMenuLocation(_ request: MenuRequest, root: LoomView) -> NSPoint? {
        guard let host, root === host.drawnRoot, let window = root.hostWindow, window === request.window,
              let target = host.drawnTarget(key: request.row.key),
              request.accepts(target.forceRow, visibleRect: root.visibleRect) else { return nil }
        if let pointer = request.pointer {
            guard root.visibleRect.contains(pointer.root),
                  root.convert(pointer.window, from: nil) == pointer.root,
                  let (hit, local, _, nativeContent) = hitTarget(at: pointer.window, in: window, allowsHostedContent: request.allowsHostedContent),
                  request.row.matches(hit.forceRow) else { return nil }
            if request.isFragmentAdOverflow {
                guard !nativeContent, hit.item.chatInteraction.presentation.state != .selecting,
                      ChatDrawnRowsHooks.shared.fragmentAdMenuItem(hit, local) != nil else { return nil }
            }
            return pointer.window
        }
        let visible = target.row.intersection(root.visibleRect)
        let point = NSPoint(x: visible.midX, y: visible.midY)
        let location = root.convert(point, to: nil)
        guard let hit = exposedView(at: location, in: window, root: root),
              hit.isWithin(root) else { return nil }
        return location
    }

    private func validatePendingMenu() {
        guard let request = pendingMenu else { return }
        if let root = host?.drawnRoot, pendingMenuLocation(request, root: root) != nil { return }
        cancelPendingMenu()
    }

    private func finishMenuRequest(key: Int, version: Int, root: LoomView, event: PlatformInputEvent?) -> PlatformInputEvent? {
        guard menuVersion == version, let request = pendingMenu, request.row.key == key else { return nil }
        guard let window = root.hostWindow, let point = pendingMenuLocation(request, root: root) else {
            cancelPendingMenu()
            return nil
        }
        pendingMenu = nil
        if let event {
            guard event.hostWindow === window else { return nil }
            return event
        }
        return Platform.current.input.pointerEvent(.rightMouseDown, at: point, in: window)
    }

    private func setMenuKey(_ key: Int?) {
        guard menuKey != key else { return }
        menuKey = key
        scheduleRefresh()
    }

    public func showMenu(key: Int, event: PlatformInputEvent) -> Bool {
        guard let (target, local, root, _) = hitTarget(at: event.locationInWindow, in: event.hostWindow, allowsHostedContent: true),
              target.key == key else { return false }
        showRowMenu(target, local: local, event: event, root: root, allowsHostedContent: true)
        return true
    }

    public func showMenu(key: Int) -> Bool {
        guard let host, let root = host.drawnRoot, root.window != nil, let target = host.drawnTarget(key: key) else { return false }
        let visible = target.row.intersection(root.visibleRect)
        guard !visible.isEmpty else { return false }
        let point = NSPoint(x: visible.midX, y: visible.midY)
        showRowMenu(target, local: target.local(point), event: nil, root: root)
        return true
    }

    public func performAccessibilityAction(key: Int, index: Int) {
        guard let actions = actionHandlers[key], index >= 0, index < actions.count else { return }
        let action = actions[index]
        if action.name == L.voiceOver.messageContextOpenMessageMenu {
            _ = showMenu(key: key)
        } else {
            _ = action.perform()
        }
    }

    public func reveal(for item: HostedRowItem) -> ChatSwipeReveal? {
        guard let host, let key = host.drawnKey(for: item), host.drawnTarget(key: key) != nil else { return nil }
        if let current = reveals[key] { return current }
        let reveal = ChatLoomDrawnReveal(engine: self, key: key)
        reveals[key] = reveal
        return reveal
    }

    fileprivate func revealChanged(_ reveal: ChatLoomDrawnReveal) {
        guard reveals[reveal.key] === reveal else { return }
        refresh(animated: false)
        driveSuccess()
    }

    private var successAnimating: Bool {
        reveals.values.contains { $0.successPhase() != nil }
    }

    private func driveSuccess() {
        guard successTimer == nil, successAnimating else { return }
        let timer = Foundation.Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let running = self.successAnimating
            self.refresh(animated: false)
            if !running {
                self.successTimer?.invalidate()
                self.successTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        successTimer = timer
    }

    fileprivate func removeReveal(_ reveal: ChatLoomDrawnReveal) {
        guard reveals[reveal.key] === reveal else { return }
        reveals[reveal.key] = nil
        refresh(animated: false)
    }

    public func revealOffset(for key: Int) -> CGFloat? {
        reveals[key]?.delta
    }

    public var hasReveals: Bool { !reveals.isEmpty }

    public func focus(key: Int, text: String?, range: NSRange? = nil, messageId: MessageId? = nil) {
        guard let item = host?.drawnRowItem(for: key) else { return }
        let quoted = text.map { !$0.isEmpty && highlightQuote(key: key, item: item, text: $0, range: range, messageId: messageId) } ?? false
        focusNonce += 1
        let nonce = focusNonce
        focuses[key] = Focus(nonce: nonce, below: quoted, start: PlatformClock.now)
        refresh(animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRowMotion.focusDuration * 2) { [weak self] in
            guard let self, self.focuses[key]?.nonce == nonce else { return }
            self.focuses[key] = nil
            self.refresh(animated: false)
        }
    }

    public func focus(_ item: HostedRowItem, text: String?, range: NSRange? = nil, messageId: MessageId? = nil) -> Bool {
        guard let host, let key = host.drawnKey(for: item), let target = host.drawnTarget(key: key), let root = host.drawnRoot else { return false }
        let visible = target.row.intersection(root.bounds)
        guard !visible.isNull, visible.height > 10 else { return false }
        focus(key: key, text: text, range: range, messageId: messageId)
        return true
    }

    public struct QuoteSpan: Equatable {
        public let block: Int
        public let range: NSRange
    }

    public static func quoteSpans(layoutText: ChatTextValue, blockRanges: [NSRange], blockStrings: [NSString], text: String, offset: Int?) -> [QuoteSpan] {
        let count = min(blockRanges.count, blockStrings.count)
        let layoutRange = chatQuoteTextRange(in: layoutText, text: text, offset: offset)
        if let layoutRange {
            var spans: [QuoteSpan] = []
            for index in 0 ..< count {
                guard let intersection = blockRanges[index].intersection(layoutRange), intersection.length > 0 else { continue }
                let local = NSRange(location: intersection.location - blockRanges[index].location, length: intersection.length)
                let length = blockStrings[index].length
                guard local.location >= 0, local.location < length, local.length <= length - local.location else { continue }
                spans.append(QuoteSpan(block: index, range: local))
            }
            if !spans.isEmpty { return spans }
        }
        var candidates = [text]
        if let layoutRange {
            let shown = (layoutText.string as NSString).substring(with: layoutRange)
            if shown != text { candidates.insert(shown, at: 0) }
        }
        for candidate in candidates where !candidate.isEmpty {
            for index in 0 ..< count {
                let found = blockStrings[index].range(of: candidate)
                if found.location != NSNotFound, found.length > 0 {
                    return [QuoteSpan(block: index, range: found)]
                }
            }
        }
        return []
    }

    public static func quoteValue(_ spans: [(name: String, frame: CGRect)]) -> Value {
        .list(spans.map { ChatLoomDrawnRecord.placed($0.frame, QuoteImage(i: $0.name)) })
    }

    private func storeQuote(key: Int, spans: [Quote.Span]) -> Bool {
        guard !spans.isEmpty else { return false }
        quoteNonce += 1
        let nonce = quoteNonce
        quotes[key] = Quote(nonce: nonce, spans: spans)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRowMotion.quoteHold) { [weak self] in
            guard let self, self.quotes[key]?.nonce == nonce else { return }
            self.quotes[key] = nil
            self.refresh(animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRowMotion.quoteRelease) { [weak self] in
                for span in spans { self?.host?.drawnReleaseImage(span.name) }
            }
        }
        return true
    }

    func startLinkTap(key: Int, part: ChatLoomDrawnLinkProgress.Part) -> LoomSpinnerBinding {
        cancelLinkTap()
        linkTapNonce += 1
        let nonce = linkTapNonce
        let progress = LoomSpinnerBinding { [weak self] active in
            guard let self, self.linkTap?.nonce == nonce else { return }
            self.linkTap?.shown = active
            self.refresh(animated: false)
        }
        linkTap = LinkTap(nonce: nonce, key: key, progress: progress, part: part)
        return progress
    }

    public func cancelLinkTap() {
        guard let tap = linkTap else { return }
        linkTap = nil
        tap.progress.cancel()
        if tap.shown { refresh(animated: false) }
    }

    private func releaseQuote(key: Int) {
        guard let previous = quotes.removeValue(forKey: key) else { return }
        for span in previous.spans { host?.drawnReleaseImage(span.name) }
    }

    private func highlightQuote(key: Int, item: any ChatHistoryMessageRow, text: String, range: NSRange?, messageId: MessageId?) -> Bool {
        releaseQuote(key: key)
        guard let host, let lookup = ChatDrawnRowsHooks.shared.quoteLookupLayout(item, messageId) else { return false }
        let color = item.presentation.colors.focusAnimationColor
        var images: [Quote.Span] = []
        for selection in lookup.selections(text: text, offset: range?.location) {
            guard let text = host.drawnText(key: key, layout: selection.layout) else { continue }
            let rects = selection.rects()
            guard !rects.isEmpty else { continue }
            guard let (origin, contents) = LoomSelectionShape.blockImage(rects, color: color.cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: 4, innerRadius: 4, flipped: true),
                  let name = host.drawnImageName(contents) else { continue }
            images.append(Quote.Span(name: name, frame: text.outer(CGRect(origin: origin, size: contents.backingSize))))
        }
        return storeQuote(key: key, spans: images)
    }

    public func interactionEntry(for key: Int) -> LoomRecord? {
        guard case let .record(entries)? = published, case let .record(entry)? = entries["\(key)"] else { return nil }
        return entry
    }

    public func offset(for key: Int) -> CGFloat {
        CGFloat(interactionEntry(for: key)?["dx"]?.asDouble ?? 0)
    }

    public func didPublish(_ interaction: ChatInteraction?, animated: Bool) {
        observe(interaction)
        if animated {
            DispatchQueue.main.async { [weak self] in self?.refresh(animated: true) }
        } else {
            scheduleRefresh()
        }
    }

    public func scheduleRefresh() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refresh(animated: false)
        }
    }

    public func refresh(animated: Bool) {
        guard let host, let root = host.drawnRoot else { return }
        animatedSlide = animated
        let now = CFAbsoluteTimeGetCurrent()
        lingering = lingering.filter { $0.value > now }
        if animated, case let .record(previous)? = published {
            for key in previous.keys.compactMap(Int.init) {
                guard case let .record(entry)? = previous["\(key)"], let dx = entry["dx"]?.asDouble, dx != 0,
                      let item = host.drawnRowItem(for: key), ChatLoomDrawnRowMotion.selectionSlide(item, width: host.drawnRowSize(for: key)?.width ?? 0) == 0, reveals[key] == nil else { continue }
                lingering[key] = now + 0.25
            }
            if !lingering.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scheduleRefresh() }
            }
        }
        var entries: [String: Value] = [:]
        var handlers: [Int: [PlatformAccessibilityAction]] = [:]
        let voiceOver = ChatLoomDrawnRowInteraction.assistiveTechnologyRunning
        let keys = refreshKeys(host, voiceOver: voiceOver)
        var reselected: Set<Int> = []
        for key in keys {
            guard let item = host.drawnRowItem(for: key), let size = host.drawnRowSize(for: key) else { continue }
            if let selected = (item as? ChatHistoryServiceRow)?.isSelectedMessage {
                if let previous = serviceSelected[key], previous != selected { reselected.insert(key) }
                serviceSelected[key] = selected
            }
            if let value = value(for: key, item: item, size: size, root: root, voiceOver: voiceOver, handlers: &handlers) {
                entries["\(key)"] = value
            }
        }
        if serviceSelected.count > keys.count * 2 {
            let live = Set(keys)
            serviceSelected = serviceSelected.filter { live.contains($0.key) }
        }
        if !reselected.isEmpty {
            DispatchQueue.main.async { [weak host, reselected] in host?.republishDrawn(keys: reselected) }
        }
        for key in reveals.keys where host.drawnRowItem(for: key) == nil { reveals[key] = nil }
        checkSlides = checkSlides.filter { $0.value > now }
        if animated, !checkSlides.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scheduleRefresh() }
        }
        actionHandlers = handlers
        let value = Value.record(LoomRecord(entries))
        guard value != published else { return }
        let slides = Self.slideChanged(from: published, to: entries)
        published = value
        Platform.current.compositor.batch(animated: slides) {
            root.runtime.set("ix", value, animation: slides ? 0.2 : 0)
            root.updateNow()
        }
    }

    private static func slideChanged(from previous: Value?, to entries: [String: Value]) -> Bool {
        func slide(_ value: Value?) -> (dx: Double, duration: Double) {
            guard case let .record(entry)? = value else { return (0, 0) }
            return (entry["dx"]?.asDouble ?? 0, entry["dd"]?.asDouble ?? 0)
        }
        var old: [String: Value] = [:]
        if case let .record(record)? = previous {
            for key in record.keys { old[key] = record[key] }
        }
        for key in Set(old.keys).union(entries.keys) {
            let before = slide(old[key])
            let after = slide(entries[key])
            if before.dx != after.dx, max(before.duration, after.duration) > 0 { return true }
        }
        return false
    }

    private func refreshKeys(_ host: ChatLoomDrawnRowHost, voiceOver: Bool) -> [Int] {
        guard !voiceOver, let interaction = observedInteraction, interaction.presentation.selectionState == nil else {
            return host.drawnKeys
        }
        var keys = host.drawnRealizedKeys
        keys.formUnion(reveals.keys)
        keys.formUnion(lingering.keys)
        keys.formUnion(quotes.keys)
        keys.formUnion(focuses.keys)
        if let menuKey { keys.insert(menuKey) }
        if let linkTap, linkTap.shown { keys.insert(linkTap.key) }
        if let commentsPress { keys.insert(commentsPress.key) }
        return Array(keys)
    }

    private func value(for key: Int, item: any ChatHistoryMessageRow, size: CGSize, root: LoomView, voiceOver: Bool, handlers: inout [Int: [PlatformAccessibilityAction]]) -> Value? {
        var fields: [String: Value] = [:]
        var dx = ChatLoomDrawnRowMotion.selectionSlide(item, width: size.width)
        var duration: Double = animatedSlide ? 0.2 : 0, sliding = dx != 0
        if let reveal = reveals[key], let delta = reveal.delta {
            sliding = true
            dx = delta
            duration = reveal.returnDuration
            fields["rp"] = arrow(reveal, item: item, size: size)
        } else if !sliding, let until = lingering[key], until > CFAbsoluteTimeGetCurrent() {
            sliding = true
            duration = 0.2
        }
        let selectedInList = ChatLoomDrawnRowMotion.showsCheck(item) && item.message.map { item.chatInteraction.presentation.isSelectedMessageId($0.id) } == true
        if menuKey == key || selectedInList, !item.isBubbled {
            fields["mh"] = ChatLoomDrawnRecord.color(item.presentation.colors.selectMessage)
        }
        if item is ChatLoomDrawnCardStickerRow, ChatLoomDrawnRowMotion.selects(item), let selection = serviceSelection(item, key: key) {
            fields["sv"] = selection
        }
        if ChatLoomDrawnRowMotion.showsCheck(item), let checkValue = check(item, size: size, key: key) {
            fields["ck"] = checkValue
            if let tiles = tileChecks(item) { fields["tk"] = tiles }
        }
        var selection = ""
        if host?.drawnHasTextSelection(key: key, item: item) == true, let target = host?.drawnTarget(key: key) {
            for text in target.selectables where text.layout.selectedRange.range.location != NSNotFound {
                let layout = text.layout
                let rects = layout.drawnSelectionRects(size: text.frame.size)
                if let height = rects.map(\.height).min() {
                    let path = LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height))
                    let origin = CGPoint(x: target.rightToLeft ? size.width - text.frame.maxX : text.frame.minX, y: text.frame.minY)
                    let data = LoomSelectionShape.svg(path, offset: origin)
                    if !data.isEmpty { selection += selection.isEmpty ? data : " " + data }
                }
                focusWatch.watch(root.window)
                let color = root.window?.isKeyWindow == true ? layout.selectText : PlatformColor(white: 2 / 3, alpha: 1)
                if !selection.isEmpty { fields["sc"] = ChatLoomDrawnRecord.color(color) }
            }
        }
        if let quote = quotes[key] {
            fields["qh"] = Self.quoteValue(quote.spans.map { ($0.name, $0.frame) })
        }
        if let linkTap, linkTap.shown, linkTap.key == key, let progress = ChatLoomDrawnLinkProgress.value(linkTap.part, motion: ChatLoomDrawnLinkProgress.motion) {
            fields["lp"] = progress
        }
        if let commentsPress, commentsPress.key == key {
            fields["cp"] = commentsPress.value
        }
        if !selection.isEmpty {
            fields["sp"] = .string(selection)
            fields["sw"] = ChatLoomDrawnRecord.number(size.width)
            fields["sh"] = ChatLoomDrawnRecord.number(size.height)
        }
        if let focus = focuses[key] {
            fields["fo"] = FocusFacts(c: ChatLoomTextBubble.color(theme.colors.focusAnimationColor), n: focus.nonce, s: focus.start).loomValue
            fields["fb"] = .bool(focus.below)
        }
        if voiceOver {
            var actions = (item.accessibilityCustomActions ?? []) + linkActions(item)
            if let warning = item as? any ChatDrawnUnsupportedWarningArtwork { actions.append(warning.drawnUpdateAction) }
            if item.chatInteraction.presentation.selectionState != nil, item.isSelectable {
                actions.append(PlatformAccessibilityAction(L.voiceOver.commonSelect, perform: { [weak item] in
                    item?.accessibilityPerformPress() ?? false
                }))
            }
            handlers[key] = actions
            fields["al"] = .string(item.accessibilityLabel ?? "")
            fields["av"] = .string(item.accessibilityValue ?? "")
            fields["ah"] = .string(item.accessibilityHelp ?? "")
            fields["aa"] = .list(actions.map { .string($0.name) })
        }
        guard sliding || !fields.isEmpty else { return nil }
        fields["dx"] = ChatLoomDrawnRecord.number(dx)
        fields["dd"] = .double(duration)
        return .record(LoomRecord(fields))
    }

    private func linkActions(_ item: any ChatHistoryMessageRow) -> [PlatformAccessibilityAction] {
        guard let layout = (item as? ChatHistoryServiceRow)?.serviceText as ChatDrawnSelectableText? ?? (item as? any ChatDrawnRichTextRow)?.linkText else { return [] }
        var result: [PlatformAccessibilityAction] = []
        var seen: Set<String> = []
        let label = item.accessibilityLabel
        for (range, value) in layout.value.linkRuns where range.length > 0 {
            guard let text = layout.value.substring(range), text != label, !seen.contains(text) else { continue }
            seen.insert(text)
            result.append(PlatformAccessibilityAction(text, perform: { [weak layout] in
                guard let layout else { return false }
                layout.interactions.processURL(value)
                return true
            }))
        }
        return result
    }

    private func arrow(_ reveal: ChatLoomDrawnReveal, item: any ChatHistoryMessageRow, size: CGSize) -> Value? {
        let fill: PlatformColor, icon: LoomPixelImage
        if item.isBubbled, item.presentation.chatBackground != item.presentation.chatServiceItemColor {
            fill = item.presentation.chatServiceItemColor
            icon = item.presentation.chat.serviceIcon(.replySwipe, theme: item.presentation)
        } else {
            fill = item.presentation.colors.grayBackground
            icon = item.presentation.icons[.chat_swipe_reply]
        }
        guard let name = host?.drawnImageName(icon) else { return nil }
        let iconSize = icon.backingSize
        let bubble = item.drawnBubbleFrame(rowWidth: size.width)
        return ReplyArrow(width: size.width, height: size.height, pixels: System.backingScale, bubbleRight: bubble.maxX, bubbleY: bubble.midY,
                          bubbleH: bubble.height, delta: reveal.delta ?? 0, p: reveal.progress, dd: reveal.returnDuration,
                          o: reveal.release?.opacity ?? 1, iw: iconSize.width, ih: iconSize.height,
                          left: item.isIncoming || ChatHistoryMetrics.current.isWide(rowWidth: size.width), share: item.isSharable,
                          ok: reveal.succeeded, out: reveal.leaving, phase: reveal.successPhase(), releaseScale: reveal.release.map { $0.scale },
                          c: ChatLoomTextBubble.color(fill), sf: ChatLoomTextBubble.color(fill.withAlphaComponent(0.6)), i: name).loomValue
    }

    private func serviceSelection(_ item: any ChatHistoryMessageRow, key: Int) -> Value? {
        guard let message = item.message, item.chatInteraction.presentation.isSelectedMessageId(message.id),
              let bubble = host?.drawnTarget(key: key)?.bubble, bubble.width > 0, bubble.height > 0 else { return nil }
        let accent = item.presentation.colors.accent
        return ServiceSelection(frame: .init(bubble), c: ChatLoomTextBubble.color(accent.withAlphaComponent(0.18)),
                                b: ChatLoomTextBubble.color(accent.withAlphaComponent(0.7))).loomValue
    }

    private struct CommentsPress: LoomEncodableRecord {
        let area, bubble: ChatLoomDrawnRecord.Frame
        let style: Value
        let fill: String
    }

    private struct QuoteImage: Encodable { let i: String }

    private struct FocusFacts: LoomEncodableRecord {
        let c: String
        let n: Int
        let s: Double
    }

    private struct ServiceSelection: LoomEncodableRecord {
        let frame: ChatLoomDrawnRecord.Frame
        let c, b: String
    }

    private struct ReplyArrow: LoomEncodableRecord {
        let width, height, pixels, bubbleRight, bubbleY, bubbleH, delta, p, dd, o, iw, ih: Double
        let left, share, ok, out: Bool
        let phase, releaseScale: Double?
        let c, sf, i: String
    }

    private struct Toggle: Encodable {
        let u, si: String
        let uw, uh, sw, sh: Double
        let s: Bool
        var scale = Double(System.backingScale)
        var id: String?
        var files, music, voice, preview, enter: Bool?
        var bb, cb, stamp, top, rowWidth: Double?
        var metrics: Value?

        init(unselected: (name: String, size: CGSize), selected: (name: String, size: CGSize), isSelected: Bool) {
            (u, uw, uh) = (unselected.name, unselected.size.width, unselected.size.height)
            (si, sw, sh) = (selected.name, selected.size.width, selected.size.height)
            s = isSelected
        }
    }

    private func tileChecks(_ item: any ChatHistoryMessageRow) -> Value? {
        guard let host, let group = item as? ChatDrawnMediaGroup, item.messages.count > 1 else { return nil }
        let isFiles = group is ChatDrawnAudioRow
        let unselected = isFiles ? item.presentation.icons[.chatGroupToggleUnselected] : item.presentation.chat_toggle_unselected
        let selected = isFiles ? item.presentation.icons[.chatGroupToggleSelected] : item.presentation.chat_toggle_selected
        guard let u = host.drawnImageName(unselected), let si = host.drawnImageName(selected) else { return nil }
        let us = unselected.backingSize
        let ss = selected.backingSize
        let interaction = item.chatInteraction.presentation
        let tiles: [Value] = group.visualCells.map { cell in
            var toggle = Toggle(unselected: (u, us), selected: (si, ss), isSelected: interaction.isSelectedMessageId(cell.message.id))
            toggle.files = isFiles
            if isFiles, let file = cell.media as? TelegramMediaFile {
                toggle.music = file.isMusic
                toggle.voice = file.isVoice
                toggle.preview = !file.previewRepresentations.isEmpty
            }
            toggle.id = "tk\(cell.message.id.id)"
            return ChatLoomDrawnRecord.placed(cell.frame, toggle)
        }
        return .list(tiles)
    }

    private static let rings = ChatLoomDrawnCache<String, LoomPixelImage>(limit: 8)

    private static func unselectedRing(_ presentation: TelegramPresentationTheme) -> LoomPixelImage {
        let color = presentation.colors.grayIcon.withAlphaComponent(0.6)
        return rings.value("\(color.argb)|\(System.backingScale)") {
            generateChatGroupToggleUnselected(foregroundColor: color, backgroundColor: PlatformColor.black.withAlphaComponent(0.05))
        }
    }

    private func check(_ item: any ChatHistoryMessageRow, size: CGSize, key: Int) -> Value? {
        guard let host else { return nil }
        let unselected = Self.unselectedRing(item.presentation)
        let selected = item.presentation.chat_toggle_selected
        guard let u = host.drawnImageName(unselected), let s = host.drawnImageName(selected) else { return nil }
        let base = item.presentation.chat_toggle_unselected.backingSize, checked = selected.backingSize
        let frame = CGRect(x: 0, y: 0, width: max(base.width, checked.width), height: max(base.height, checked.height))
        let now = CFAbsoluteTimeGetCurrent()
        if animatedSlide, interactionEntry(for: key)?["ck"] == nil { checkSlides[key] = now + 0.25 }
        var toggle = Toggle(unselected: (u, unselected.backingSize), selected: (s, selected.backingSize), isSelected: item.isSelectedMessage)
        if item.isBubbled {
            toggle.bb = size.height - item.bubbleGapDelta
            toggle.cb = ChatHistoryMetrics.current.selectionCheckBottom
            if ChatHistoryMetrics.current.selectionCheckOffset > 0 { toggle.metrics = ChatHistoryMetrics.current.textLayout }
        } else if let sticker = ChatDrawnRowsHooks.shared.isStickerLocationRow(item) {
            toggle.stamp = sticker.stampMaxX
            toggle.top = sticker.contentTop
        }
        toggle.rowWidth = size.width
        if let until = checkSlides[key], until > now { toggle.enter = true }
        return ChatLoomDrawnRecord.placed(frame, toggle)
    }

    public func textSelections(for target: ChatLoomDrawnRowTarget) -> [ChatLoomDrawnTextSelection] {
        guard let root = host?.drawnRoot else { return [] }
        return target.selectables.map { text in
            let frame = target.rootRect(text.frame)
            return ChatLoomDrawnTextSelection(layout: text.layout, frameInRoot: frame, root: root, changed: { [weak self] in self?.scheduleRefresh() })
        }
    }
}

public extension ChatLoomTextBubble {
    static func drawnTexts(body: Text?, time: Text?, stamp: CGRect, parts: [Part], richTexts: [ChatLoomDrawnText],
                           chrome: ChatLoomDrawnRowChrome?) -> [ChatLoomDrawnText] {
        var texts: [ChatLoomDrawnText] = []
        for part in parts {
            let frame = CGRect(origin: part.text.origin, size: part.text.drawingSize)
            switch part.suffix {
            case "f": texts.append(ChatLoomDrawnText(frame: frame, layout: part.text.layout, role: .forward, selectable: false))
            default: break
            }
        }
        let chromeTexts = chrome?.texts ?? []
        texts += chromeTexts.filter { $0.role != .time }
        if let body {
            texts.append(ChatLoomDrawnText(frame: CGRect(origin: body.origin, size: body.fold?.size ?? body.drawingSize), layout: body.layout,
                                           role: .body, selectable: body.richDrawingEntry == nil))
        }
        texts += richTexts
        for part in parts where part.suffix.hasPrefix("t") {
            texts.append(ChatLoomDrawnText(frame: CGRect(origin: part.text.origin, size: part.text.fold?.size ?? part.text.drawingSize), layout: part.text.layout, role: .body))
        }
        if let date = chromeTexts.last(where: { $0.role == .time }) {
            texts.append(date)
        } else if let time {
            texts.append(ChatLoomDrawnText(frame: stamp, layout: time.layout, role: .time, selectable: false))
        }
        return texts
    }
}

public extension ChatLoomDrawnRows {
    func imageChain(context: any AccountContextProtocol, base: LoomImageSource?) -> LoomImageSource? {
        var source: LoomImageSource? = images.chrome.attach(fallback: base)
        source = inlineEmoji.attach(context: context, fallback: source)
        let service = ChatLoomDrawnServiceAssets(owner: self, fallback: source)
        serviceAssets = service
        source = visual.attach(fallback: service)
        if let audio = ChatLoomDrawnAudioLive.live(for: self) { source = audio.images.attach(fallback: source) }
        return source
    }
}
