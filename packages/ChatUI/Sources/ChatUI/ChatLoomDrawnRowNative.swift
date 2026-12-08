import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import LocalAnimations
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import InputTextView
import MessageUtils
import Localization
import TelegramTheme
import ChatHistoryModel

struct ChatLoomDrawnText {
    typealias ScrollViewport = (id: String, frame: CGRect)

    enum Role: Equatable {
        case body
        case caption
        case name
        case forward
        case badge
        case time
        case other
    }

    let frame: CGRect
    let layout: ChatDrawnSelectableText
    let role: Role
    let selectable: Bool
    let richText: ChatLoomDrawnRichTextHost.Entry?
    let scrolls: [ScrollViewport]

    init(frame: CGRect, layout: ChatDrawnSelectableText, role: Role, selectable: Bool = true,
         richText: ChatLoomDrawnRichTextHost.Entry? = nil, scrolls: [ScrollViewport] = []) {
        self.frame = frame
        self.layout = layout
        self.role = role
        self.selectable = selectable && role != .time
        self.richText = richText
        self.scrolls = scrolls
    }

    func hover(selecting: Bool, scrollOffset: (String) -> CGFloat) -> ChatLoomDrawnRowInteraction.HoverText {
        var offset: CGFloat = 0
        var clip: CGRect?
        for viewport in scrolls {
            let frame = viewport.frame.offsetBy(dx: -offset, dy: 0)
            clip = clip.map { $0.intersection(frame) } ?? frame
            offset += scrollOffset(viewport.id)
        }
        return .init(frame: frame.offsetBy(dx: -offset, dy: 0), layout: layout, selectable: selectable && !selecting,
                     richText: richText, clip: clip)
    }
}

struct ChatLoomDrawnRowTarget {
    let key: Int
    let item: ChatHistoryMessageRow
    let actions: ChatHistoryRowActions
    let row: CGRect
    let dx: CGFloat
    let bubble: CGRect
    let time: CGRect?
    let texts: [ChatLoomDrawnRowInteraction.HoverText]
    let body: ChatLoomDrawnRowInteraction.HoverText?
    let selectables: [ChatLoomDrawnRowInteraction.HoverText]
    let regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)]
    var textRuns: [ChatLoomDrawnTextRun] = []
    var anchors: [(id: String, frame: CGRect)] = []

    var forceRow: ChatLoomDrawnRowNative.ForceRow {
        .init(key: key, item: item, frame: row, offset: dx)
    }

    func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - row.minX - dx, y: point.y - row.minY)
    }

    func text(at local: CGPoint) -> ChatLoomDrawnRowInteraction.HoverText? {
        texts.last(where: { $0.contains(local) })
    }

    func region(at local: CGPoint) -> ChatLoomTextBubble.Region? {
        regions.last(where: { $0.frame.contains(local) })?.region
    }

    func isSelectable(_ text: ChatLoomDrawnRowInteraction.HoverText) -> Bool {
        text.selectable && selectables.contains { $0.layout === text.layout }
    }

    func selectableIndex(_ layout: ChatDrawnSelectableText) -> Int {
        selectables.firstIndex { $0.layout === layout } ?? 0
    }

    func allowsDoubleAction(at local: CGPoint, host: ChatLoomDrawnRowHost?) -> Bool {
        let presentation = item.chatInteraction.presentation
        guard presentation.canReplyInRestrictedMode, let message = item.message else { return false }
        if text(at: local) != nil { return false }
        if host?.drawnVisualRegion(key: key, local: local) != nil { return false }
        if let time, time.contains(local) { return false }
        if region(at: local) != nil { return false }
        return canReplyMessage(message, peerId: item.chatInteraction.peerId, chatLocation: item.chatInteraction.chatLocation, mode: item.chatInteraction.mode)
    }
}

protocol ChatLoomDrawnRowHost: AnyObject {
    var drawnRoot: LoomView? { get }
    var drawnKeys: [Int] { get }
    var drawnRealizedKeys: Set<Int> { get }
    func drawnTarget(atRoot point: CGPoint) -> ChatLoomDrawnRowTarget?
    func drawnTarget(key: Int) -> ChatLoomDrawnRowTarget?
    func drawnKey(for item: HostedRowItem) -> Int?
    func drawnRowItem(for key: Int) -> (any ChatHistoryMessageRow)?
    func drawnRowSize(for key: Int) -> CGSize?
    func drawnImageName(_ image: CGImage) -> String?
    func drawnHasTextSelection(key: Int, item: any ChatHistoryMessageRow) -> Bool
    func drawnTextOrigin(key: Int, layout: ChatDrawnSelectableText) -> CGPoint?
    func drawnReleaseImage(_ name: String)
    var drawnOwner: ChatLoomDrawnRows? { get }
    func drawnServiceHit(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, region: ChatLoomDrawnService.Region)?
    func drawnServiceRow(atRoot point: CGPoint) -> (key: Int, item: HostedRowItem, local: CGPoint)?
    func drawnServiceMorphSource(key: Int, region: ChatLoomDrawnService.Region) -> NSView?
    func drawnVisualRegion(key: Int, local: CGPoint) -> ChatLoomVisualBubble.Region?
    func drawnRowRect(key: Int) -> CGRect?
    func drawnPreview(_ target: ChatLoomDrawnRowTarget, atRoot point: NSPoint) -> ChatLoomDrawnPreview?
    func previewDrawnMedia(_ preview: ChatLoomDrawnPreview, target: ChatLoomDrawnRowTarget) -> Bool
    func isDrawnPreviewContent(_ view: NSView, target: ChatLoomDrawnRowTarget, atRoot point: NSPoint) -> Bool
    func drawnPressable(key: Int, id: String) -> Element?
    func drawnPressable(key: Int, atRoot point: CGPoint) -> Element?
}

enum ChatLoomDrawnRowMotion {
    static let focusDuration: Double = 0.5
    static let quoteFade: Double = 0.2
    static let quoteHold: Double = 3.0
    static let quoteRelease: Double = quoteFade + 0.05
    static let replyThreshold: CGFloat = 100
    static let revealActionInset: CGFloat = 4
    static let controlSize = CGSize(width: 33, height: 33)
    static let rightRevealWidth: CGFloat = 40
    static let selectionSlide: CGFloat = 32
    static let selectionInset: CGFloat = 15

    static func springValue(_ t: Double, mass: Double = 3, stiffness: Double = 1000, damping: Double = 500) -> Double {
        let omega = sqrt(stiffness / mass)
        let zeta = damping / (2 * sqrt(stiffness * mass))
        if zeta > 1 {
            let root = omega * sqrt(zeta * zeta - 1)
            let r1 = -zeta * omega + root
            let r2 = -zeta * omega - root
            let c1 = r2 / (r2 - r1)
            let c2 = -r1 / (r2 - r1)
            return 1 - (c1 * exp(r1 * t) + c2 * exp(r2 * t))
        }
        if zeta == 1 {
            return 1 - (1 + omega * t) * exp(-omega * t)
        }
        let wd = omega * sqrt(1 - zeta * zeta)
        return 1 - exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }

    static func focusKeyframes(peak: Double = 0.5, samples: Int = 10) -> (values: [Double], times: [Double]) {
        var values: [Double] = []
        var times: [Double] = []
        for index in 0 ... samples {
            let t = focusDuration * Double(index) / Double(samples)
            values.append(peak * springValue(t))
            times.append(Double(index) / Double(samples) / 2)
        }
        for index in stride(from: samples - 1, through: 0, by: -1) {
            let t = focusDuration * Double(index) / Double(samples)
            values.append(peak * springValue(t))
            times.append(1 - Double(index) / Double(samples) / 2)
        }
        return (values, times)
    }

    static func swipeProgress(delta: CGFloat) -> CGFloat {
        min(1, max(0, -delta / replyThreshold))
    }

    struct Arrow: Equatable {
        let scale: CGFloat
        let foreground: CGFloat
        let semi: CGFloat
        let opacity: CGFloat
        let ring: CGFloat
    }

    static func arrow(progress value: CGFloat, succeeded: Bool) -> Arrow {
        let progress = max(0, min(1, value))
        if succeeded {
            return Arrow(scale: progress, foreground: progress, semi: progress, opacity: progress, ring: progress)
        }
        let foreground = min(1, progress * 1.2)
        return Arrow(scale: 0.65 + foreground * 0.35, foreground: foreground, semi: progress, opacity: 1, ring: progress)
    }

    static func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ t: Double) -> Double {
        let x = max(0, min(1, t))
        func sample(_ a: Double, _ b: Double, _ u: Double) -> Double {
            3 * a * u * (1 - u) * (1 - u) + 3 * b * u * u * (1 - u) + u * u * u
        }
        func slope(_ a: Double, _ b: Double, _ u: Double) -> Double {
            3 * a * (1 - u) * (1 - u) + 6 * (b - a) * u * (1 - u) + 3 * (1 - b) * u * u
        }
        var u = x
        for _ in 0 ..< 8 {
            let error = sample(x1, x2, u) - x
            if abs(error) < 1e-7 { return sample(y1, y2, u) }
            let d = slope(x1, x2, u)
            if abs(d) < 1e-6 { break }
            u -= error / d
        }
        var low = 0.0
        var high = 1.0
        u = x
        for _ in 0 ..< 40 {
            let value = sample(x1, x2, u)
            if abs(value - x) < 1e-7 { break }
            if value < x { low = u } else { high = u }
            u = (low + high) / 2
        }
        return sample(y1, y2, u)
    }

    static func easeOut(_ t: Double) -> Double { cubicBezier(0, 0, 0.58, 1, t) }
    static func easeInEaseOut(_ t: Double) -> Double { cubicBezier(0.42, 0, 0.58, 1, t) }

    static let successDuration: Double = 0.35
    static let progressLineWidth: CGFloat = 2
    static let successRingRadius: CGFloat = 35
    static let successFillLineWidth: CGFloat = 18
    static let discRadius: CGFloat = 16.5
    static let successFillInset: CGFloat = 9

    struct Success: Equatable {
        let ring: (outer: CGFloat, inner: CGFloat, alpha: CGFloat)?
        let fill: (outer: CGFloat, inner: CGFloat)
        let scale: CGFloat?

        static func == (lhs: Success, rhs: Success) -> Bool {
            lhs.ring?.outer == rhs.ring?.outer && lhs.ring?.inner == rhs.ring?.inner && lhs.ring?.alpha == rhs.ring?.alpha
                && lhs.fill.outer == rhs.fill.outer && lhs.fill.inner == rhs.fill.inner && lhs.scale == rhs.scale
        }
    }

    static func success(at phase: Double?) -> Success {
        let t = phase ?? successDuration
        let line = min(1, max(0, t / 0.3))
        var ring: (outer: CGFloat, inner: CGFloat, alpha: CGFloat)?
        if t < 0.3 {
            let radius = discRadius + (successRingRadius - discRadius) * CGFloat(springValue(t * 0.5 / 0.3))
            let width = progressLineWidth * CGFloat(1 - line)
            ring = (radius + width / 2, max(0, radius - width / 2), CGFloat(1 - easeOut(line)))
        }
        let radius = discRadius - successFillInset * CGFloat(line)
        let width = progressLineWidth + (successFillLineWidth - progressLineWidth) * CGFloat(line)
        let scale: CGFloat?
        if t < 0.2 {
            scale = 1 + 0.1 * CGFloat(easeInEaseOut(t / 0.2))
        } else if t < successDuration {
            scale = 1.1 - 0.1 * CGFloat(easeInEaseOut((t - 0.2) / 0.15))
        } else {
            scale = nil
        }
        return Success(ring: ring, fill: (radius + width / 2, max(0, radius - width / 2)), scale: scale)
    }

    static func annulusPath(outer: CGFloat, inner: CGFloat, box: CGFloat = 73) -> String {
        let center = box / 2
        func number(_ value: CGFloat) -> String { String(format: "%.3f", Double(value)) }
        func circle(_ r: CGFloat) -> String {
            let k = r * 0.5522847498
            let c = center
            return "M\(number(c)) \(number(c - r)) C\(number(c + k)) \(number(c - r)) \(number(c + r)) \(number(c - k)) \(number(c + r)) \(number(c)) "
                + "C\(number(c + r)) \(number(c + k)) \(number(c + k)) \(number(c + r)) \(number(c)) \(number(c + r)) "
                + "C\(number(c - k)) \(number(c + r)) \(number(c - r)) \(number(c + k)) \(number(c - r)) \(number(c)) "
                + "C\(number(c - r)) \(number(c - k)) \(number(c - k)) \(number(c - r)) \(number(c)) \(number(c - r)) Z"
        }
        var path = "M0 0 L0 0 M\(number(box)) \(number(box)) L\(number(box)) \(number(box)) " + circle(outer)
        if inner > 0 { path += " " + circle(inner) }
        return path
    }

    static func selectionRects(_ layout: TextViewLayout, size: CGSize) -> [CGRect] {
        var less = layout.selectedRange.range
        guard less.location != NSNotFound, !layout.lines.isEmpty else { return [] }
        var rects: [CGRect] = []
        let origins = ChatLoomDrawnHostText.origins(layout, drawingSize: size)
        for (index, line) in layout.lines.enumerated() {
            let lineRange = line.range
            guard lineRange.intersection(less) != nil else { continue }
            let ct = line.line
            let lineX = index < origins.count ? origins[index].x : CGFloat(CTLineGetPenOffsetForFlush(ct, line.penFlush, Double(size.width))) + line.frame.minX
            let begin = less.location
            let maxSelect = lineRange.length + lineRange.location - begin
            let length = min(maxSelect, less.length)
            less.length -= length
            less.location += length
            let end = min(begin + length, NSMaxRange(lineRange))
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(ct, &ascent, &descent, &leading)
            let startOffset = CTLineGetOffsetForStringIndex(ct, begin, nil)
            var endOffset = CTLineGetOffsetForStringIndex(ct, end, nil)
            if begin < end {
                var index = end - 1
                while endOffset == 0 && index > 0 {
                    endOffset = CTLineGetOffsetForStringIndex(ct, index, nil)
                    index -= 1
                }
            }
            var rect = line.frame
            rect.size.width = endOffset - startOffset
            rect.origin.x = lineX + startOffset
            rect.origin.y = rect.minY - rect.height + rect.height * 0.12
            rect.size.height += ceil(descent - leading)
            rects.append(rect)
        }
        return rects
    }

    static func selectionSlide(_ item: any ChatHistoryMessageRow) -> CGFloat {
        guard item.isBubbled, !item.isIncoming, showsCheck(item) else { return 0 }
        return -selectionSlide
    }

    static func showsCheck(_ item: any ChatHistoryMessageRow) -> Bool {
        selects(item) && !isService(item)
    }

    static func selects(_ item: any ChatHistoryMessageRow) -> Bool {
        item.chatInteraction.presentation.selectionState != nil
            && item.chatInteraction.chatLocation.threadMsgId != item.message?.id
    }

    static func isService(_ item: any ChatHistoryMessageRow) -> Bool {
        item is ChatHistoryServiceRow || item is ChatCompactServiceCardItem
    }

    static func checkFrame(_ item: any ChatHistoryMessageRow, rowSize: CGSize) -> CGRect {
        let unselected = item.presentation.chat_toggle_unselected.backingSize
        let selected = item.presentation.chat_toggle_selected.backingSize
        let size = CGSize(width: max(unselected.width, selected.width), height: max(unselected.height, selected.height))
        if item.isBubbled {
            return CGRect(x: rowSize.width - size.width - selectionInset, y: floorToScreenPixels((rowSize.height - size.height) / 2), width: size.width, height: size.height)
        }
        if let item = item as? ChatCompactStickerLocationRow {
            return CGRect(x: item.stamp.maxX + 4, y: item.contentTop - 3, width: size.width, height: size.height)
        }
        return CGRect(x: rowSize.width - 40, y: 3, width: size.width, height: size.height)
    }
}

protocol ChatSwipeReveal {
    var width: CGFloat { get }
    func initRevealState()
    func moveReveal(delta: CGFloat)
    func completeReveal(direction: SwipeDirection)
}

final class ChatLoomDrawnReveal: ChatSwipeReveal {
    fileprivate weak var engine: ChatLoomDrawnRowNative?
    let key: Int
    fileprivate(set) var delta: CGFloat?
    fileprivate(set) var succeeded = false
    fileprivate(set) var leaving = false
    fileprivate(set) var animated = false
    fileprivate(set) var nonce = 0
    fileprivate(set) var successStart: CFTimeInterval?
    fileprivate(set) var frozenProgress: CGFloat?
    fileprivate var playedHaptic = false
    var endRevealState: SwipeDirection?

    init(engine: ChatLoomDrawnRowNative?, key: Int) {
        self.engine = engine
        self.key = key
    }

    var additionalRevealDelta: CGFloat { 0 }
    var rightRevealWidth: CGFloat { ChatLoomDrawnRowMotion.rightRevealWidth }
    var width: CGFloat { engine?.host?.drawnRowSize(for: key)?.width ?? 0 }

    var progress: CGFloat {
        frozenProgress ?? ChatLoomDrawnRowMotion.swipeProgress(delta: delta ?? 0)
    }

    func successPhase(at now: CFTimeInterval = CACurrentMediaTime()) -> Double? {
        guard let successStart else { return nil }
        let phase = now - successStart
        return phase < ChatLoomDrawnRowMotion.successDuration ? max(0, phase) : nil
    }

    func initRevealState() {
        delta = 0
        succeeded = false
        successStart = nil
        frozenProgress = nil
        leaving = false
        animated = false
        playedHaptic = false
        nonce += 1
        engine?.revealChanged(self, immediate: true)
    }

    func moveReveal(delta value: CGFloat) {
        if delta == nil || leaving { initRevealState() }
        let delta = value - additionalRevealDelta
        self.delta = delta
        animated = false
        let progress = ChatLoomDrawnRowMotion.swipeProgress(delta: delta)
        if progress == 1 {
            if !succeeded {
                succeeded = true
                successStart = CACurrentMediaTime()
            }
            if !playedHaptic {
                playedHaptic = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
            }
        } else {
            playedHaptic = false
        }
        engine?.revealChanged(self, immediate: true)
    }

    func completeReveal(direction: SwipeDirection) {
        guard let delta, !leaving else { return }
        playedHaptic = false
        endRevealState = nil
        if case .right = direction, -delta >= ChatLoomDrawnRowMotion.replyThreshold {
            _ = engine?.host?.drawnRowItem(for: key)?.historyRowActions.reply()
        }
        frozenProgress = progress
        self.delta = 0
        leaving = true
        animated = true
        let nonce = self.nonce
        engine?.revealChanged(self, immediate: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.nonce == nonce, self.leaving else { return }
            self.engine?.removeReveal(self)
        }
    }
}

final class ChatLoomDrawnSelectRow: ChatSelectTextRow {
    let target: ChatLoomDrawnRowTarget
    private weak var root: LoomView?
    private weak var host: ChatLoomDrawnRowHost?

    init(target: ChatLoomDrawnRowTarget, root: LoomView, host: ChatLoomDrawnRowHost?) {
        self.target = target
        self.root = root
        self.host = host
    }

    private func local(windowPoint: NSPoint) -> CGPoint? {
        guard let root else { return nil }
        return target.local(root.convert(windowPoint, from: nil))
    }

    func selectTextBubbleContains(windowPoint: NSPoint) -> Bool? {
        guard let point = local(windowPoint: windowPoint) else { return nil }
        return target.bubble.contains(point)
    }

    var selectTextMessageId: MessageId? { target.item.message?.id }

    func isSelectInGroup(_ location: NSPoint) -> Bool {
        let point = local(windowPoint: location)
        let presentation = target.item.chatInteraction.presentation
        if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            if let message = point.flatMap(files.message(at:)) { return presentation.isSelectedMessageId(message.id) }
            return files.isSelectedMessage
        }
        if let fallback = target.item as? ChatHistoryContentFallbackItem {
            return fallback.isSelectedMessage
        }
        let album = target.item as? ChatCompactMediaItem
        let message = point.flatMap { album?.message(at: $0) } ?? target.item.message
        return message.map { presentation.isSelectedMessageId($0.id) } ?? false
    }

    func toggleSelected(_ select: Bool, in point: NSPoint) {
        if let album = target.item as? ChatCompactMediaItem, album.messages.count > 1 {
            album.select(at: local(windowPoint: point), selected: select)
        } else if let files = target.item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
            files.select(at: local(windowPoint: point), selected: select)
        } else if let fallback = target.item as? ChatHistoryContentFallbackItem {
            fallback.select(selected: select)
        } else {
            target.actions.selectMessage(in: target.item, selected: select)
        }
    }

    func canStartTextSelecting(_ event: NSEvent) -> Bool {
        target.body != nil
    }

    func selectTextAllowsDoubleAction(windowPoint: NSPoint) -> Bool {
        guard let point = local(windowPoint: windowPoint) else { return false }
        return target.allowsDoubleAction(at: point, host: host)
    }

    func selectTextRestoreFocus(in window: Window) {
        if !selectManager.isEmpty {
            _ = window.makeFirstResponder(selectManager)
        }
    }

    func canDropSelection(in location: NSPoint) -> Bool {
        true
    }
}

final class ChatLoomDrawnTextSelection {
    let layout: ChatDrawnSelectableText
    private weak var root: LoomView?
    private let frameInRoot: CGRect
    private let changed: () -> Void

    init(layout: ChatDrawnSelectableText, frameInRoot: CGRect, root: LoomView, changed: @escaping () -> Void) {
        self.layout = layout
        self.frameInRoot = frameInRoot
        self.root = root
        self.changed = changed
    }

    var textLayout: ChatDrawnSelectableText? {
        layout.mayItems && root?.window != nil ? layout : nil
    }

    func selectionFrame(in document: NSView?) -> NSRect {
        guard let root, let document else { return .zero }
        return document.convert(root.convert(frameInRoot, to: nil), from: nil)
    }

    func convert(_ point: NSPoint, from document: NSView?) -> NSPoint {
        guard let root, let document else { return point }
        let local = root.convert(document.convert(point, to: nil), from: nil)
        return NSPoint(x: local.x - frameInRoot.minX, y: local.y - frameInRoot.minY)
    }

    func select(range: NSRange, start: NSPoint, end: NSPoint, manager: SelectManager, header: String?, stableId: AnyHashable, index: Int) {
        layout.selectedRange.range = range
        layout.selectedRange.cursorAlignment = start.x > end.x ? .min(range.max) : .max(range.min)
        manager.add(range: range, textView: nil, layout: layout, text: layout.attributedString, header: header, stableId: stableId, index: index)
        changed()
    }
}

final class ChatLoomDrawnRowNative {
    struct ForceRow {
        let key: Int
        weak var item: HostedRowItem?
        let frame: CGRect
        let offset: CGFloat

        func matches(_ other: ForceRow) -> Bool {
            key == other.key && item != nil && item === other.item && frame == other.frame && offset == other.offset
        }
    }

    struct MenuRequest {
        let row: ForceRow
        weak var window: NSWindow?
        let pointer: (root: NSPoint, window: NSPoint)?
        var isFragmentAdOverflow = false
        var allowsHostedContent = false

        func accepts(_ current: ForceRow?, visibleRect: CGRect) -> Bool {
            guard let current, row.key == current.key, let item = row.item, current.item === item,
                  current.frame.intersects(visibleRect) else { return false }
            return pointer == nil || row.matches(current)
        }
    }

    private struct Press {
        let row: ForceRow
        let local: CGPoint
        let window: NSPoint
        let clickCount: Int
        let text: ChatLoomDrawnRowInteraction.HoverText?
        let region: ChatLoomTextBubble.Region?
        let linkRange: NSRange?
        let date: TextViewFormattedDateData?
        let hadSelection: Bool
        var canForcePress = true
        var canDragMedia = true
        var visual: ChatLoomVisualBubble.Region? = nil
        var nativeContent = false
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
        let start: CFTimeInterval
    }

    private struct Quote {
        struct Span {
            let name: String
            let frame: CGRect
        }

        let nonce: Int
        let spans: [Span]
    }

    weak var host: ChatLoomDrawnRowHost?
    private var press: Press?
    private var mediaDrag: ChatLoomDrawnMediaDrag?
    private var servicePress: ServicePress?
    private var scaledPresses: [Element] = []
    private var commentsHighlight: CAShapeLayer?
    private var lastPressureStage = 0
    private let forceDelay = MetaDisposable()
    private var appMenu: AppMenu?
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
    private var keyObservers: [NSObjectProtocol] = []
    private var actionHandlers: [Int: [NSAccessibilityCustomAction]] = [:]
    private var lingering: [Int: CFAbsoluteTime] = [:]
    private var checkSlides: [Int: (distance: CGFloat, until: CFAbsoluteTime)] = [:]
    private var successTimer: Foundation.Timer?
    private var quotes: [Int: Quote] = [:]
    private var quoteNonce = 0

    init() {
        clearObserver = NotificationCenter.default.addObserver(forName: SelectManager.didChangeNotification, object: nil, queue: nil, using: { [weak self] _ in
            self?.scheduleRefresh()
        })
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: { [weak self] notification in
                guard let self, (notification.object as? NSWindow) === self.host?.drawnRoot?.window else { return }
                self.scheduleRefresh()
            }))
        }
    }

    deinit {
        successTimer?.invalidate()
        for quote in quotes.values {
            for span in quote.spans { host?.drawnReleaseImage(span.name) }
        }
        forceDelay.dispose()
        menuDisposable.dispose()
        if let clearObserver { NotificationCenter.default.removeObserver(clearObserver) }
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        selectionDisposable.dispose()
    }

    func observe(_ interaction: ChatInteraction?) {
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

    private func exposedView(_ event: NSEvent, root: LoomView) -> NSView? {
        exposedView(at: event.locationInWindow, in: event.window, root: root)
    }

    private func exposedView(at location: NSPoint, in eventWindow: NSWindow?, root: LoomView) -> NSView? {
        guard let window = root.window, eventWindow === window else { return nil }
        if let window = window as? Window, hasModals(window) { return nil }
        return window.contentView?.hitTest(location)
    }

    private func hitTarget(for event: NSEvent) -> (ChatLoomDrawnRowTarget, CGPoint, LoomView, nativeContent: Bool)? {
        hitTarget(at: event.locationInWindow, in: event.window)
    }

    private func hitTarget(at location: NSPoint, in window: NSWindow?, allowsHostedContent: Bool = false) -> (ChatLoomDrawnRowTarget, CGPoint, LoomView, nativeContent: Bool)? {
        guard let host, let root = host.drawnRoot, let hit = exposedView(at: location, in: window, root: root),
              hit === root || hit.isDescendant(of: root) else { return nil }
        let point = root.convert(location, from: nil)
        guard let target = host.drawnTarget(atRoot: point) else { return nil }
        if hit === root {
            return (target, target.local(point), root, false)
        }
        guard allowsHostedContent || host.isDrawnPreviewContent(hit, target: target, atRoot: point) else { return nil }
        return (target, target.local(point), root, true)
    }

    func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            return leftMouseDown(event)
        case .leftMouseDragged:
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
        case .leftMouseUp:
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
            scaledPresses.append(element)
        }
    }

    private func highlightComments(_ target: ChatLoomDrawnRowTarget, root: LoomView) {
        guard let rootLayer = root.layer, let frame = target.regions.last(where: { $0.region == .comments })?.frame else { return }
        let rect = frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
        let bubble = target.bubble.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
        let item = target.item
        let layer = CAShapeLayer()
        let radius: CGFloat = item.isBubbled ? min(15, bubble.height / 2) : 0
        let path = CGMutablePath()
        let r = min(radius, rect.height, rect.width / 2)
        if item.isBubbled, item.hasBubble, bubble.width > 0, bubble.height > 0, rect.minY >= bubble.minY, rect.maxY >= bubble.maxY - 0.5 {
            let neighbors = ChatFloatingTargetShape.neighbors(item.itemType)
            let radii = ChatFloatingTargetShape.radii(incoming: item.isIncoming, above: neighbors.above, below: neighbors.below)
            let mask = CAShapeLayer()
            mask.path = ChatFloatingTargetShape.bubblePath(size: bubble.size, radii: radii, incoming: item.isIncoming, outset: 0)
            layer.frame = bubble
            mask.frame = layer.bounds
            layer.mask = mask
            path.addRect(CGRect(x: 0, y: rect.minY - bubble.minY, width: bubble.width, height: bubble.maxY - rect.minY))
        } else if r > 0, bubble.width > 0, rect.maxY >= bubble.maxY - 0.5 {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
            path.closeSubpath()
        } else {
            path.addRect(rect)
        }
        layer.path = path
        layer.fillColor = theme.colors.grayText.withAlphaComponent(0.12).cgColor
        layer.zPosition = 1000
        rootLayer.addSublayer(layer)
        commentsHighlight = layer
    }

    private func releaseCommentsHighlight() {
        guard let layer = commentsHighlight else { return }
        commentsHighlight = nil
        layer.opacity = 0
        layer.animateAlpha(from: 1, to: 0, duration: 0.15, timingFunction: .easeOut, removeOnCompletion: true, completion: { [weak layer] _ in
            layer?.removeFromSuperlayer()
        })
    }

    private func releaseScaledPresses() {
        releaseCommentsHighlight()
        for element in scaledPresses {
            host?.drawnRoot?.pressScale(element, on: false)
        }
        scaledPresses.removeAll(keepingCapacity: true)
    }

    private func cancelForcePress() {
        forceDelay.set(nil)
        press?.canForcePress = false
    }

    private func cancelHeldPress() {
        cancelForcePress()
        guard servicePress != nil || !scaledPresses.isEmpty || commentsHighlight != nil || press?.nativeContent == true else { return }
        releaseScaledPresses()
        servicePress = nil
        if press?.scrub == nil { press = nil }
    }

    func historyScrolled() {
        press?.canDragMedia = false
        cancelHeldPress()
        if pendingMenu?.pointer != nil {
            cancelPendingMenu()
        } else {
            validatePendingMenu()
        }
    }

    func historyDetached() {
        mediaDrag?.cancel()
        cancelHeldPress()
        if let press { _ = scrubEnded(press) }
        press = nil
        cancelPendingMenu()
    }

    func historyRendered() {
        if scaledPresses.contains(where: { !$0.rendered || $0.renderObject == nil }) ||
            servicePress.map({ host?.drawnRowRect(key: $0.key) == nil }) == true ||
            press.map({ $0.nativeContent && host?.drawnRowRect(key: $0.key) == nil }) == true {
            cancelHeldPress()
        }
        if let press, (press.canForcePress || press.canDragMedia),
           host?.drawnTarget(key: press.key).map({ press.row.matches($0.forceRow) }) != true {
            self.press?.canDragMedia = false
            cancelForcePress()
        }
        validatePendingMenu()
    }

    private func dragMedia(_ event: NSEvent) -> Bool {
        guard var press, press.canDragMedia, !press.nativeContent, !event.modifierFlags.contains(.control),
              abs(press.window.x - event.locationInWindow.x) > 10 || abs(press.window.y - event.locationInWindow.y) > 10,
              let host, let root = host.drawnRoot, let owner = host.drawnOwner,
              let target = host.drawnTarget(key: press.key), press.row.matches(target.forceRow),
              target.item.chatInteraction.presentation.selectionState == nil else { return false }
        let candidate: (Media, Message, CGRect)
        if let visual = press.visual, let current = host.drawnVisualRegion(key: press.key, local: press.local),
           visual.hasSameTarget(as: current),
           let (media, message) = ChatLoomDrawnRowActions.draggableVisual(current, item: target.item, owner: owner) {
            candidate = (media, message, current.frame)
        } else if press.region == .media, let sticker = target.item as? ChatCompactStickerItem,
                  let file = sticker.staticSticker, let message = sticker.message {
            candidate = (file, message, sticker.geometry.content)
        } else if let attachment = ChatLoomDrawnAudioLive.live(for: owner)?.draggableAttachment(key: press.key, at: press.local) {
            candidate = attachment
        } else if let rich = target.item as? any ChatLoomRichDocumentHost,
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
                                 frame: frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY), root: root, event: event)
        if started {
            press.canDragMedia = false
            press.dragged = true
            self.press = press
            cancelForcePress()
        }
        return started
    }

    private func leftMouseDown(_ event: NSEvent) -> Bool {
        mediaDrag?.cancel()
        releaseScaledPresses()
        press = nil
        servicePress = nil
        serviceSelectPress = nil
        if !event.modifierFlags.contains(.control), let host, let root = host.drawnRoot, exposedView(event, root: root) === root,
           let row = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil)),
           let service = row.item as? ChatLoomHistoryServiceItem, service.chatInteraction.presentation.state == .selecting,
           service.isSelectable, let message = service.message {
            serviceSelectPress = (row.key, service.chatInteraction.presentation.isSelectedMessageId(message.id))
        }
        forceDelay.set(nil)
        lastPressureStage = 0
        if !event.modifierFlags.contains(.control), let host, let root = host.drawnRoot, exposedView(event, root: root) === root,
           let hit = host.drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)) {
            servicePress = ServicePress(key: hit.key, region: hit.region, window: event.locationInWindow)
            if (hit.item as? ChatHistoryMessageRow)?.chatInteraction.presentation.state != .selecting,
               let element = host.drawnPressable(key: hit.key, atRoot: root.convert(event.locationInWindow, from: nil)) {
                scalePress(element, root: root)
            }
        }
        if event.modifierFlags.contains(.control), event.clickCount == 1, showServiceMenu(event) { return true }
        guard let (target, local, root, nativeContent) = hitTarget(for: event) else { return false }
        if event.modifierFlags.contains(.control) {
            if event.clickCount == 1 { showMenu(target, local: local, event: event, root: root) }
            return true
        }
        if nativeContent {
            press = Press(row: target.forceRow, local: local, window: event.locationInWindow, clickCount: event.clickCount,
                          text: nil, region: nil, linkRange: nil, date: nil, hadSelection: false, nativeContent: true)
            return false
        }
        let item = target.item
        if item.chatInteraction.presentation.state != .selecting, target.region(at: local) == .reactions {
            return false
        }
        if item.chatInteraction.presentation.state != .selecting,
           let ad = ChatLoomDrawnRegionActions.fragmentAdMenuItem(target: target, local: local) {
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
            let point = CGPoint(x: local.x - text.frame.minX, y: local.y - text.frame.minY)
            date = text.layout.formattedDate(at: point)?.0
            if date == nil { linkRange = text.link(at: point)?.2 }
            if text.selectable, target.isSelectable(text), !event.modifierFlags.contains(.shift),
               let window = root.window, window.firstResponder === selectManager {
                _ = window.makeFirstResponder(nil)
            }
        }
        press = Press(row: target.forceRow, local: local, window: event.locationInWindow, clickCount: event.clickCount, text: text,
                      region: target.region(at: local), linkRange: linkRange, date: date,
                      hadSelection: text?.layout.selectedRange.hasSelectText ?? false,
                      visual: host?.drawnVisualRegion(key: target.key, local: local))
        if item.chatInteraction.presentation.state != .selecting {
            press?.scrub = ChatLoomDrawnRegionActions.scrubAnchor(target: target, local: local)
            if press?.region == .comments {
                highlightComments(target, root: root)
            }
            if let anchor = target.anchors.last(where: { $0.id.hasPrefix("markup:") && $0.frame.contains(local) }) {
                let id = "mk" + anchor.id.dropFirst("markup:".count).replacingOccurrences(of: ":", with: "_")
                if let element = host?.drawnPressable(key: target.key, id: id) { scalePress(element, root: root) }
            }
            if let id = ChatLoomDrawnRowChrome.pressId(press?.region, key: target.key),
               let element = host?.drawnPressable(key: target.key, id: id) {
                scalePress(element, root: root)
            }
        }
        return false
    }

    private func scrubDragged(_ event: NSEvent) {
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

    private func serviceMouseUp(_ event: NSEvent) -> Bool {
        guard let servicePress else { return false }
        self.servicePress = nil
        guard !servicePress.dragged, event.clickCount == 1, let host, let root = host.drawnRoot,
              let hit = host.drawnServiceHit(atRoot: root.convert(event.locationInWindow, from: nil)),
              hit.key == servicePress.key, hit.region == servicePress.region else { return false }
        if let item = hit.item as? ChatHistoryMessageRow, item.chatInteraction.presentation.state == .selecting { return false }
        if hit.region == .datePill, let owner = host.drawnOwner {
            ChatLoomDrawnRowActionsState.state(for: owner).dates.cancel()
        }
        let key = hit.key
        let region = hit.region
        let local = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil))?.local
        return ChatLoomDrawnService.perform(region, item: hit.item, local: local, morphSource: { [weak host] in
            host?.drawnServiceMorphSource(key: key, region: region)
        })
    }

    private func leftMouseUp(_ event: NSEvent) {
        mediaDrag?.cancel()
        releaseScaledPresses()
        forceDelay.set(nil)
        if let pending = serviceSelectPress {
            serviceSelectPress = nil
            if event.clickCount <= 1, let host, let root = host.drawnRoot,
               let row = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil)), row.key == pending.key,
               let service = row.item as? ChatLoomHistoryServiceItem, let message = service.message,
               service.chatInteraction.presentation.isSelectedMessageId(message.id) == pending.selected {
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
        if press.nativeContent || scrubEnded(press) { return }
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
                tooltip(for: root, text: L.chat.videoProccessingTooltip, rect: time.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY))
            } else if let album = item as? ChatCompactMediaItem, album.messages.count > 1 {
                album.toggleSelect()
            } else if let files = item as? ChatCompactGroupedAudioItem, files.messages.count > 1 {
                files.toggleSelect()
            } else {
                target.actions.selectMessage(in: item)
            }
            return
        }
        guard !press.dragged, presentation.state != .selecting else { return }
        if let text = press.text, let current = target.text(at: local), current.layout === text.layout {
            let point = CGPoint(x: local.x - current.frame.minX, y: local.y - current.frame.minY)
            let layout = current.layout
            if current.selectable, target.isSelectable(current) {
                if event.clickCount == 3 {
                    layout.selectAll(at: point)
                    layout.selectedRange.cursorAlignment = .max(layout.selectedRange.range.min)
                    registerSelection(layout, target: target, root: root)
                    return
                }
                if event.clickCount == 2 {
                    layout.selectWord(at: point)
                    layout.selectedRange.cursorAlignment = .max(layout.selectedRange.range.min)
                    registerSelection(layout, target: target, root: root)
                    return
                }
            }
            guard event.clickCount == 1, !press.hadSelection || !current.selectable, !layout.selectedRange.hasSelectText || !current.selectable else { return }
            if let date = press.date, let now = layout.formattedDate(at: point)?.0, now === date {
                let items = date.contextMenuItems()
                if !items.isEmpty {
                    let menu = ContextMenu()
                    for entry in items { menu.addItem(entry) }
                    AppMenu.show(menu: menu, event: event, for: root)
                }
                return
            }
            if let range = press.linkRange, let link = current.link(at: point), link.2 == range {
                let rect = link.3.offsetBy(dx: target.row.minX + target.dx + current.frame.minX, dy: target.row.minY + current.frame.minY)
                if rect.width >= 1, rect.height >= 1, let window = root.window, let image = ModalMorphTransition.controlImage(root, rect: rect) {
                    ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(root.convert(rect, to: nil)))
                }
                layout.interactions.processURL(link.0)
                return
            }
        }
        if ChatLoomDrawnRegionActions.activateAnchor(target: target, local: local, pressed: press.local, clickCount: event.clickCount, root: root, host: host) { return }
        guard event.clickCount == 1 else { return }
        if let region = press.region, target.region(at: local) == region,
           ChatLoomDrawnRegionActions.perform(region, target: target, local: local, root: root) {
            return
        }
        if let pressedVisual = press.visual, let visual = host.drawnVisualRegion(key: target.key, local: local),
           pressedVisual.hasSameTarget(as: visual), let owner = host.drawnOwner {
            ChatLoomDrawnRowActions.visual(visual, item: item, owner: owner)
        }
    }

    private func registerSelection(_ layout: ChatDrawnSelectableText, target: ChatLoomDrawnRowTarget, root: LoomView) {
        guard let window = root.window else { return }
        let range = layout.selectedRange.range
        guard range.location != NSNotFound, range.length > 0 else { return }
        selectManager.removeAll()
        layout.selectedRange.range = range
        selectManager.add(range: range, textView: nil, layout: layout, text: layout.attributedString, header: nil, stableId: target.item.stableId, index: target.selectableIndex(layout))
        if window.firstResponder !== selectManager { _ = window.makeFirstResponder(selectManager) }
        scheduleRefresh()
    }

    private func pressure(_ event: NSEvent) {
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
            deliverForcePress(at: location, in: event.window)
        } else if stage >= 1 && stage != previousStage {
            let preview = host?.drawnPreview(target, atRoot: root.convert(location, from: nil))
            forceDelay.set(delaySignal(0.5).start(completed: { [weak self, weak window = event.window] in
                guard let self, let window, NSEvent.pressedMouseButtons & 1 != 0,
                      window.mouseLocationOutsideOfEventStream == location else { return }
                self.deliverForcePress(at: location, in: window, matching: { $0 == preview })
            }))
        } else if stage < 1 {
            forceDelay.set(nil)
        }
    }

    private func deliverForcePress(at location: NSPoint, in window: NSWindow?, matching: (ChatLoomDrawnPreview?) -> Bool = { _ in true }) {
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

    private func showServiceMenu(_ event: NSEvent) -> Bool {
        guard let host, let root = host.drawnRoot, exposedView(event, root: root) === root,
              let hit = host.drawnServiceRow(atRoot: root.convert(event.locationInWindow, from: nil)),
              let item = hit.item as? ChatCompactEventLogServiceItem else { return false }
        cancelPendingMenu()
        menuDisposable.set((item.menuItems(in: hit.local) |> deliverOnMainQueue |> take(1)).start(next: { [weak root] items in
            guard let root, !items.isEmpty else { return }
            let menu = ContextMenu()
            for entry in items { menu.addItem(entry) }
            AppMenu.show(menu: menu, event: event, for: root)
        }))
        return true
    }

    private func rightMouseDown(_ event: NSEvent) -> Bool {
        if showServiceMenu(event) { return true }
        guard let (target, local, root, _) = hitTarget(for: event) else { return false }
        showMenu(target, local: local, event: event, root: root)
        return true
    }

    private func showMenu(_ target: ChatLoomDrawnRowTarget, local: CGPoint, event: NSEvent, root: LoomView) {
        cancelPendingMenu()
        let item = target.item
        let presentation = item.chatInteraction.presentation
        var copyLink: ContextMenuItem?
        if presentation.state == .selecting {
            let selectedIds = presentation.selectionState?.selectedIds ?? []
            guard selectedIds.count > 1, item.messages.contains(where: { message in
                selectedIds.contains(message.id) && message.media.contains(where: { $0 is TelegramMediaImage })
            }) else { return }
        } else if let frame = target.regions.last(where: { $0.region == .reactions && $0.frame.contains(local) })?.frame,
                  let reaction = ChatLoomDrawnReactions.reaction(in: item, frame: frame, at: local),
                  ChatLoomDrawnReactions.showMenu(reaction, event: event, root: root) {
            return
        } else if ChatLoomDrawnRegionActions.showMenu(target: target, local: local, event: event, root: root) {
            return
        } else if let text = target.text(at: local) {
            let point = CGPoint(x: local.x - text.frame.minX, y: local.y - text.frame.minY)
            let richLink = text.richText != nil && text.layout.mayItems ? text.link(at: point)?.0 as? ChatLoomDrawnRichTextHost.Link : nil
            if richLink == nil, text.selectable, target.isSelectable(text) {
                if showTextMenu(text.layout, point: point, target: target, event: event, root: root) { return }
            } else if let value = richLink {
                copyLink = ContextMenuItem(ChatHistoryLink.copyContextText(from: value.type), handler: {
                    copyToClipboard(value.copyText)
                }, itemImage: MenuAnimation.menu_copy.value)
            }
        }
        showRowMenu(target, local: local, event: event, root: root, copyLink: copyLink)
    }

    private func showTextMenu(_ layout: ChatDrawnSelectableText, point: CGPoint, target: ChatLoomDrawnRowTarget, event: NSEvent, root: LoomView) -> Bool {
        guard layout.mayItems else { return false }
        if (!layout.selectedRange.hasSelectText || layout.selectedRange.range.length == 0) && (!layout.alwaysStaticItems || layout.link(at: point) != nil) {
            layout.selectWord(at: point)
        }
        guard layout.selectedRange.hasSelectText || !layout.alwaysStaticItems else {
            layout.selectedRange.range = NSMakeRange(NSNotFound, 0)
            scheduleRefresh()
            return false
        }
        if layout.selectedRange.hasSelectText {
            let range = layout.selectedRange.range
            if selectManager.find(target.item.stableId) != range {
                selectManager.removeAll()
                layout.selectedRange.range = range
                selectManager.add(range: range, textView: nil, layout: layout, text: layout.attributedString, header: nil, stableId: target.item.stableId, index: target.selectableIndex(layout))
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
            let menu = ContextMenu()
            for entry in items { menu.addItem(entry) }
            menu.topWindow = topWindow
            AppMenu.show(menu: menu, event: event, for: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
        return true
    }

    private func showFragmentAdMenu(_ item: HostedRowItem, target: ChatLoomDrawnRowTarget, event: NSEvent, root: LoomView) {
        let version = beginMenuRequest(target, root: root, event: event, isFragmentAdOverflow: true)
        let key = target.key
        let items = item.menuItems(in: .zero) |> deliverOnMainQueue |> take(1)
        menuDisposable.set(items.start(next: { [weak self, weak root] items in
            guard let self, let root, let event = self.finishMenuRequest(key: key, version: version, root: root, event: event) else { return }
            let menu = ContextMenu()
            menu.items = items
            AppMenu.show(menu: menu, event: event, for: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
    }

    private func showRowMenu(_ target: ChatLoomDrawnRowTarget, local: CGPoint, event: NSEvent?, root: LoomView, copyLink: ContextMenuItem? = nil,
                             allowsHostedContent: Bool = false) {
        let item = target.item
        let key = target.key
        appMenu = nil
        setMenuKey(nil)
        guard let width = host?.drawnRowSize(for: key)?.width else { return }
        let version = beginMenuRequest(target, root: root, event: event, allowsHostedContent: allowsHostedContent)
        let actions = target.actions
        let items = actions.menuItems(width, local) |> deliverOnMainQueue |> take(1)
        menuDisposable.set(Self.rowMenuSources(items, addition: actions.menuAdditionView(), side: actions.menuSideView()).start(next: { [weak self, weak item, weak root] items, topWindow, sideWindow in
            guard let self, let root, let event = self.finishMenuRequest(key: key, version: version, root: root, event: event),
                  let item else { return }
            let menu = ContextMenu(presentation: actions.menuPresentation)
            menu.topWindow = topWindow
            menu.sideWindow = sideWindow
            if let copyLink { menu.addItem(copyLink) }
            for entry in items { menu.addItem(entry) }
            let appMenu = AppMenu(menu: menu)
            menu.onClose = { [weak self, weak appMenu, weak item] in
                guard let self, let appMenu, self.appMenu === appMenu else { return }
                self.appMenu = nil
                self.menuVersion += 1
                self.menuDisposable.set(nil)
                self.setMenuKey(nil)
                item?.chatInteraction.focusInputField()
            }
            self.appMenu = appMenu
            self.setMenuKey(key)
            appMenu.show(event: event, view: root)
        }, completed: { [weak self] in
            self?.clearCompletedMenuRequest(version: version)
        }))
    }

    static func rowMenuSources(_ items: Signal<[ContextMenuItem], NoError>, addition: Signal<Window?, NoError>, side: Signal<Window?, NoError>) -> Signal<([ContextMenuItem], Window?, Window?), NoError> {
        combineLatest(queue: .mainQueue(), items |> take(1), optionalMenuWindow(addition), optionalMenuWindow(side))
    }

    private static func optionalMenuWindow(_ signal: Signal<Window?, NoError>) -> Signal<Window?, NoError> {
        (signal |> then(.single(nil))) |> take(1)
    }

    private func beginMenuRequest(_ target: ChatLoomDrawnRowTarget, root: LoomView, event: NSEvent?, isFragmentAdOverflow: Bool = false,
                                  allowsHostedContent: Bool = false) -> Int {
        cancelPendingMenu()
        menuVersion += 1
        pendingMenu = MenuRequest(row: target.forceRow, window: root.window,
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
        guard let host, root === host.drawnRoot, let window = root.window, window === request.window,
              let target = host.drawnTarget(key: request.row.key),
              request.accepts(target.forceRow, visibleRect: root.visibleRect) else { return nil }
        if let pointer = request.pointer {
            guard root.visibleRect.contains(pointer.root),
                  root.convert(pointer.window, from: nil) == pointer.root,
                  let (hit, local, _, nativeContent) = hitTarget(at: pointer.window, in: window, allowsHostedContent: request.allowsHostedContent),
                  request.row.matches(hit.forceRow) else { return nil }
            if request.isFragmentAdOverflow {
                guard !nativeContent, hit.item.chatInteraction.presentation.state != .selecting,
                      ChatLoomDrawnRegionActions.fragmentAdMenuItem(target: hit, local: local) != nil else { return nil }
            }
            return pointer.window
        }
        let visible = target.row.intersection(root.visibleRect)
        let point = NSPoint(x: visible.midX, y: visible.midY)
        let location = root.convert(point, to: nil)
        guard let hit = exposedView(at: location, in: window, root: root),
              hit === root || hit.isDescendant(of: root) else { return nil }
        return location
    }

    private func validatePendingMenu() {
        guard let request = pendingMenu else { return }
        if let root = host?.drawnRoot, pendingMenuLocation(request, root: root) != nil { return }
        cancelPendingMenu()
    }

    private func finishMenuRequest(key: Int, version: Int, root: LoomView, event: NSEvent?) -> NSEvent? {
        guard menuVersion == version, let request = pendingMenu, request.row.key == key else { return nil }
        guard let window = root.window, let point = pendingMenuLocation(request, root: root) else {
            cancelPendingMenu()
            return nil
        }
        pendingMenu = nil
        if let event {
            guard event.window === window else { return nil }
            return event
        }
        return NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    var isMenuOpen: Bool { appMenu != nil }

    private func setMenuKey(_ key: Int?) {
        guard menuKey != key else { return }
        menuKey = key
        scheduleRefresh()
    }

    func showMenu(key: Int, event: NSEvent) -> Bool {
        guard let (target, local, root, _) = hitTarget(at: event.locationInWindow, in: event.window, allowsHostedContent: true),
              target.key == key else { return false }
        showRowMenu(target, local: local, event: event, root: root, allowsHostedContent: true)
        return true
    }

    func showMenu(key: Int) -> Bool {
        guard let host, let root = host.drawnRoot, root.window != nil, let target = host.drawnTarget(key: key) else { return false }
        let visible = target.row.intersection(root.visibleRect)
        guard !visible.isEmpty else { return false }
        let point = NSPoint(x: visible.midX, y: visible.midY)
        showRowMenu(target, local: target.local(point), event: nil, root: root)
        return true
    }

    func performAccessibilityAction(key: Int, index: Int) {
        guard let actions = actionHandlers[key], index >= 0, index < actions.count else { return }
        let action = actions[index]
        if action.name == L.voiceOver.messageContextOpenMessageMenu {
            _ = showMenu(key: key)
        } else {
            _ = action.handler?()
        }
    }

    func reveal(for item: HostedRowItem) -> ChatSwipeReveal? {
        guard let host, let key = host.drawnKey(for: item), host.drawnTarget(key: key) != nil else { return nil }
        if let current = reveals[key] { return current }
        let reveal = ChatLoomDrawnReveal(engine: self, key: key)
        reveals[key] = reveal
        return reveal
    }

    fileprivate func revealChanged(_ reveal: ChatLoomDrawnReveal, immediate: Bool) {
        guard reveals[reveal.key] === reveal else { return }
        if immediate { refresh(animated: false) } else { scheduleRefresh() }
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

    func revealOffset(for key: Int) -> CGFloat? {
        reveals[key]?.delta
    }

    var hasReveals: Bool { !reveals.isEmpty }

    var hasActiveReveal: Bool {
        reveals.values.contains { $0.delta != nil && !$0.leaving }
    }

    func focus(key: Int, text: String?, range: NSRange? = nil) {
        guard let item = host?.drawnRowItem(for: key) else { return }
        let quoted = text.map { !$0.isEmpty && highlightQuote(key: key, item: item, text: $0, range: range) } ?? false
        focusNonce += 1
        let nonce = focusNonce
        focuses[key] = Focus(nonce: nonce, below: quoted, start: CACurrentMediaTime())
        refresh(animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRowMotion.focusDuration * 2) { [weak self] in
            guard let self, self.focuses[key]?.nonce == nonce else { return }
            self.focuses[key] = nil
            self.refresh(animated: false)
        }
    }

    func focus(_ item: HostedRowItem, text: String?, range: NSRange? = nil) -> Bool {
        guard let host, let key = host.drawnKey(for: item), let target = host.drawnTarget(key: key), let root = host.drawnRoot else { return false }
        let visible = target.row.intersection(root.bounds)
        guard !visible.isNull, visible.height > 10 else { return false }
        focus(key: key, text: text, range: range)
        return true
    }

    static func quoteRange(in layout: ChatDrawnSelectableText, text: String, range: NSRange?) -> NSRange? {
        let string = layout.attributedString.string as NSString
        if let range, range.location >= 0, range.location != NSNotFound, range.length >= 0, range.location <= string.length,
           range.length <= string.length - range.location, string.substring(with: range) == text {
            return range
        }
        let found = string.range(of: text)
        return found.location == NSNotFound ? nil : found
    }

    struct QuoteSpan: Equatable {
        let block: Int
        let range: NSRange
    }

    static func quoteSpans(layoutString: NSAttributedString, blockRanges: [NSRange], blockStrings: [NSString], text: String, offset: Int?) -> [QuoteSpan] {
        let count = min(blockRanges.count, blockStrings.count)
        let layoutRange = chatQuoteTextRange(in: layoutString, text: text, offset: offset)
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
            let layoutText = (layoutString.string as NSString).substring(with: layoutRange)
            if layoutText != text { candidates.insert(layoutText, at: 0) }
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

    static func quoteValue(_ spans: [(name: String, frame: CGRect)]) -> Value {
        .list(spans.map { span in
            .record([
                "i": .string(span.name), "x": ChatLoomDrawnRecord.number(span.frame.minX), "y": ChatLoomDrawnRecord.number(span.frame.minY),
                "w": ChatLoomDrawnRecord.number(span.frame.width), "h": ChatLoomDrawnRecord.number(span.frame.height)
            ])
        })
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

    private func releaseQuote(key: Int) {
        guard let previous = quotes.removeValue(forKey: key) else { return }
        for span in previous.spans { host?.drawnReleaseImage(span.name) }
    }

    private func highlightQuote(key: Int, body: ChatHostSelectableText, color: NSColor, text: String, range: NSRange?) -> Bool {
        releaseQuote(key: key)
        guard let host, let origin = host.drawnTextOrigin(key: key, layout: body) else { return false }
        let found = chatQuoteTextRange(in: body.attributedString, text: text, offset: range?.location)
        guard let effective = found ?? Self.quoteRange(in: body, text: text, range: nil) else { return false }
        let saved = body.selectedRange
        body.selectedRange = TextSelectedRange(range: effective, color: saved.color)
        let rects = body.drawnSelectionRects(size: body.layoutSize)
        body.selectedRange = saved
        guard !rects.isEmpty else { return false }
        let image = generateRectsImage(color: color, rects: rects, inset: 0, outerRadius: 4, innerRadius: 4, useModernPathCalculation: false)
        guard let contents = image.1, let name = host.drawnImageName(contents) else { return false }
        return storeQuote(key: key, spans: [Quote.Span(name: name, frame: CGRect(origin: CGPoint(x: origin.x + image.0.x, y: origin.y + image.0.y), size: contents.backingSize))])
    }

    private func highlightQuote(key: Int, item: any ChatHistoryMessageRow, text: String, range: NSRange?) -> Bool {
        let hosted = (item as? ChatCompactTextItem)?.body ?? (item as? ChatCompactMediaItem)?.caption
        if let hosted {
            return highlightQuote(key: key, body: hosted, color: item.presentation.colors.focusAnimationColor, text: text, range: range)
        }
        releaseQuote(key: key)
        guard let textLayout = (item as? ChatCompactTextItem)?.textLayout, let host else { return false }
        let blocks = textLayout.blocks.map(\.text)
        let spans = Self.quoteSpans(layoutString: textLayout.attributedString, blockRanges: textLayout.blockRanges,
                                    blockStrings: blocks.map { $0.attributedString.string as NSString }, text: text, offset: range?.location)
        let color = item.presentation.colors.focusAnimationColor
        var images: [Quote.Span] = []
        for span in spans {
            let block = blocks[span.block]
            guard let origin = host.drawnTextOrigin(key: key, layout: block) else { continue }
            let image = block.generateBlock(for: span.range, backgroundColor: color)
            guard let contents = image.1, let name = host.drawnImageName(contents) else { continue }
            images.append(Quote.Span(name: name, frame: CGRect(origin: CGPoint(x: origin.x + image.0.x, y: origin.y + image.0.y), size: contents.backingSize)))
        }
        return storeQuote(key: key, spans: images)
    }

    func interactionEntry(for key: Int) -> LoomRecord? {
        guard case let .record(entries)? = published, case let .record(entry)? = entries["\(key)"] else { return nil }
        return entry
    }

    func offset(for key: Int) -> CGFloat {
        guard case let .record(entries)? = published, case let .record(entry)? = entries["\(key)"],
              let dx = entry["dx"]?.asDouble else { return 0 }
        return CGFloat(dx)
    }

    func didPublish(_ interaction: ChatInteraction?, animated: Bool) {
        observe(interaction)
        if animated {
            DispatchQueue.main.async { [weak self] in self?.refresh(animated: true) }
        } else {
            scheduleRefresh()
        }
    }

    func scheduleRefresh() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refresh(animated: false)
        }
    }

    func refresh(animated: Bool) {
        guard let host, let root = host.drawnRoot else { return }
        animatedSlide = animated
        let now = CFAbsoluteTimeGetCurrent()
        lingering = lingering.filter { $0.value > now }
        if animated, case let .record(previous)? = published {
            for key in previous.keys.compactMap(Int.init) {
                guard case let .record(entry)? = previous["\(key)"], let dx = entry["dx"]?.asDouble, dx != 0,
                      let item = host.drawnRowItem(for: key), ChatLoomDrawnRowMotion.selectionSlide(item) == 0, reveals[key] == nil else { continue }
                lingering[key] = now + 0.25
            }
            if !lingering.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scheduleRefresh() }
            }
        }
        var entries: [String: Value] = [:]
        var handlers: [Int: [NSAccessibilityCustomAction]] = [:]
        let voiceOver = ChatLoomDrawnRowInteraction.assistiveTechnologyRunning
        let keys = refreshKeys(host, voiceOver: voiceOver)
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.refreshVisits, keys.count)
        #endif
        var reselected: Set<Int> = []
        for key in keys {
            guard let item = host.drawnRowItem(for: key), let size = host.drawnRowSize(for: key) else { continue }
            if let service = item as? ChatLoomHistoryServiceItem {
                let selected = service.message.map { service.chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false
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
        if !reselected.isEmpty, let list = host as? ChatLoomHistoryList {
            DispatchQueue.main.async { [weak list] in list?.republishDrawn(keys: reselected) }
        }
        for key in reveals.keys where host.drawnRowItem(for: key) == nil { reveals[key] = nil }
        checkSlides = checkSlides.filter { $0.value.until > now }
        if animated, !checkSlides.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scheduleRefresh() }
        }
        actionHandlers = handlers
        let value = Value.record(LoomRecord(entries))
        guard value != published else { return }
        let slides = Self.slideChanged(from: published, to: entries)
        published = value
        CATransaction.begin()
        CATransaction.setDisableActions(!slides)
        root.runtime.set("ix", value, animation: slides ? 0.2 : 0)
        root.updateNow()
        CATransaction.commit()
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
        return Array(keys)
    }

    private func value(for key: Int, item: any ChatHistoryMessageRow, size: CGSize, root: LoomView, voiceOver: Bool, handlers: inout [Int: [NSAccessibilityCustomAction]]) -> Value? {
        var fields: [String: Value] = [:]
        var dx = ChatLoomDrawnRowMotion.selectionSlide(item)
        var duration: Double = animatedSlide ? 0.2 : 0
        var active = dx != 0
        if let reveal = reveals[key], let delta = reveal.delta {
            dx = delta
            duration = reveal.animated ? 0.2 : 0
            active = true
            fields["rp"] = arrow(reveal, item: item, size: size)
        }
        if dx == 0, !active, let until = lingering[key], until > CFAbsoluteTimeGetCurrent() {
            duration = 0.2
            active = true
        }
        fields["dx"] = ChatLoomDrawnRecord.number(dx)
        fields["dd"] = .double(duration)
        let selectedInList = ChatLoomDrawnRowMotion.showsCheck(item) && item.message.map { item.chatInteraction.presentation.isSelectedMessageId($0.id) } == true
        if menuKey == key || selectedInList, !item.isBubbled {
            fields["mh"] = ChatLoomDrawnRecord.color(item.presentation.colors.selectMessage)
            active = true
        }
        if item is ChatCompactServiceCardItem, ChatLoomDrawnRowMotion.selects(item), let selection = serviceSelection(item, key: key) {
            fields["sv"] = selection
            active = true
        }
        if ChatLoomDrawnRowMotion.showsCheck(item), let checkValue = check(item, size: size, key: key) {
            fields["ck"] = checkValue
            if let tiles = tileChecks(item) { fields["tk"] = tiles }
            active = true
        }
        var selection = ""
        if host?.drawnHasTextSelection(key: key, item: item) == true, let target = host?.drawnTarget(key: key) {
            for text in target.selectables where text.layout.selectedRange.range.location != NSNotFound {
                let layout = text.layout
                let rects = layout.drawnSelectionRects(size: text.frame.size)
                if let height = rects.map(\.height).min() {
                    let path = LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height))
                    let data = LoomSelectionShape.svg(path, offset: text.frame.origin)
                    if !data.isEmpty { selection += selection.isEmpty ? data : " " + data }
                }
                let color = root.window?.isKeyWindow == true ? layout.selectedRange.color : NSColor.lightGray
                fields["sc"] = ChatLoomDrawnRecord.color(color)
            }
        }
        if let quote = quotes[key] {
            fields["qh"] = Self.quoteValue(quote.spans.map { ($0.name, $0.frame) })
            active = true
        }
        if !selection.isEmpty {
            fields["sp"] = .string(selection)
            fields["sw"] = ChatLoomDrawnRecord.number(size.width)
            fields["sh"] = ChatLoomDrawnRecord.number(size.height)
            active = true
        }
        if let focus = focuses[key] {
            let frames = ChatLoomDrawnRowMotion.focusKeyframes()
            fields["fo"] = .record([
                "c": ChatLoomDrawnRecord.color(theme.colors.focusAnimationColor),
                "v": .list(frames.values.map(Value.double)), "t": .list(frames.times.map(Value.double)),
                "d": .double(ChatLoomDrawnRowMotion.focusDuration * 2), "n": .int(focus.nonce), "s": .double(focus.start)
            ])
            fields["fb"] = .bool(focus.below)
            active = true
        }
        if voiceOver {
            var actions = (item.accessibilityCustomActions ?? []) + linkActions(item)
            let warning = item as? ChatCompactUnsupportedItem
            if let warning {
                actions.append(NSAccessibilityCustomAction(name: warning.layout.action, handler: { [weak warning] in
                    guard let warning else { return false }
                    warning.updateApp()
                    return true
                }))
            }
            if item.chatInteraction.presentation.selectionState != nil, item.isSelectable {
                actions.append(NSAccessibilityCustomAction(name: L.voiceOver.commonSelect, handler: { [weak item] in
                    item?.accessibilityPerformPress() ?? false
                }))
            }
            handlers[key] = actions
            fields["al"] = .string(warning?.layout.title ?? item.accessibilityLabel ?? "")
            fields["av"] = .string(warning?.layout.subtitle ?? item.accessibilityValue ?? "")
            fields["ah"] = .string(item.accessibilityHelp ?? "")
            fields["aa"] = .list(actions.map { .string($0.name) })
            active = true
        }
        return active ? .record(LoomRecord(fields)) : nil
    }

    private func linkActions(_ item: any ChatHistoryMessageRow) -> [NSAccessibilityCustomAction] {
        let layout: ChatDrawnSelectableText?
        if let service = item as? ChatHistoryServiceRow {
            layout = service.serviceText
        } else if let compact = item as? ChatCompactTextItem {
            layout = compact.body ?? compact.textLayout?.blocks.first?.text
        } else {
            layout = nil
        }
        guard let layout else { return [] }
        var result: [NSAccessibilityCustomAction] = []
        var seen: Set<String> = []
        let string = layout.attributedString
        let label = item.accessibilityLabel
        string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            guard let value, range.length > 0 else { return }
            let text = string.attributedSubstring(from: range).string
            guard text != label, !seen.contains(text) else { return }
            seen.insert(text)
            result.append(NSAccessibilityCustomAction(name: text, handler: { [weak layout] in
                guard let layout else { return false }
                layout.interactions.processURL(value)
                return true
            }))
        }
        return result
    }

    private func arrow(_ reveal: ChatLoomDrawnReveal, item: any ChatHistoryMessageRow, size: CGSize) -> Value? {
        guard let host else { return nil }
        let fill: NSColor
        let icon: CGImage
        if item.isBubbled, item.presentation.chatBackground != item.presentation.chatServiceItemColor {
            fill = item.presentation.chatServiceItemColor
            icon = item.presentation.chat.chat_reply_swipe_bubble(theme: item.presentation)
        } else {
            fill = item.presentation.colors.grayBackground
            icon = item.presentation.icons.chat_swipe_reply
        }
        guard let name = host.drawnImageName(icon) else { return nil }
        let delta = reveal.delta ?? 0
        let motion = ChatLoomDrawnRowMotion.arrow(progress: reveal.progress, succeeded: reveal.succeeded)
        let phase = reveal.successPhase()
        let success = reveal.succeeded ? ChatLoomDrawnRowMotion.success(at: phase) : nil
        let scale = reveal.leaving ? 0.2 : (success?.scale ?? motion.scale)
        let control = ChatLoomDrawnRowMotion.controlSize
        let iconSize = icon.backingSize
        let x = size.width + delta + ChatLoomDrawnRowMotion.revealActionInset
        let y = floorToScreenPixels((size.height - control.height) / 2)
        var fields: [String: Value] = [:]
        fields["x"] = ChatLoomDrawnRecord.number(x)
        fields["y"] = ChatLoomDrawnRecord.number(y)
        fields["dd"] = .double(reveal.animated ? 0.2 : 0)
        fields["sf"] = ChatLoomDrawnRecord.color(fill.withAlphaComponent(0.6))
        fields["c"] = ChatLoomDrawnRecord.color(fill)
        fields["sp"] = ChatLoomDrawnRecord.number(motion.semi)
        fields["p"] = ChatLoomDrawnRecord.number(motion.ring)
        fields["fp"] = ChatLoomDrawnRecord.number(motion.foreground)
        fields["s"] = ChatLoomDrawnRecord.number(scale)
        fields["o"] = .double(reveal.leaving ? 0 : 1)
        fields["co"] = ChatLoomDrawnRecord.number(motion.opacity)
        fields["ok"] = .bool(reveal.succeeded)
        fields["out"] = .bool(reveal.leaving)
        fields["ra"] = .null
        fields["rao"] = .double(0)
        fields["fa"] = .null
        if let success {
            if let ring = success.ring {
                fields["ra"] = .string(ChatLoomDrawnRowMotion.annulusPath(outer: ring.outer, inner: ring.inner))
                fields["rao"] = ChatLoomDrawnRecord.number(ring.alpha)
            }
            fields["fa"] = .string(ChatLoomDrawnRowMotion.annulusPath(outer: success.fill.outer, inner: success.fill.inner))
        }
        fields["i"] = .string(name)
        fields["iw"] = ChatLoomDrawnRecord.number(iconSize.width)
        fields["ih"] = ChatLoomDrawnRecord.number(iconSize.height)
        fields["ix"] = ChatLoomDrawnRecord.number((control.width - iconSize.width) / 2)
        fields["iy"] = ChatLoomDrawnRecord.number((control.height - iconSize.height) / 2)
        return .record(LoomRecord(fields))
    }

    private func serviceSelection(_ item: any ChatHistoryMessageRow, key: Int) -> Value? {
        guard let message = item.message, item.chatInteraction.presentation.isSelectedMessageId(message.id),
              let bubble = host?.drawnTarget(key: key)?.bubble, bubble.width > 0, bubble.height > 0 else { return nil }
        let accent = item.presentation.colors.accent
        let frame = bubble.insetBy(dx: -2, dy: -2)
        return .record([
            "x": ChatLoomDrawnRecord.number(frame.minX), "y": ChatLoomDrawnRecord.number(frame.minY),
            "w": ChatLoomDrawnRecord.number(frame.width), "h": ChatLoomDrawnRecord.number(frame.height),
            "r": ChatLoomDrawnRecord.number(min(frame.height / 2, item is ChatCompactServiceCardItem ? 20 : 12)),
            "c": ChatLoomDrawnRecord.color(accent.withAlphaComponent(0.18)),
            "b": ChatLoomDrawnRecord.color(accent.withAlphaComponent(0.7))
        ])
    }

    private func fileChecks(_ files: ChatCompactGroupedAudioItem, host: ChatLoomDrawnRowHost) -> Value? {
        let unselected = files.presentation.icons.chatGroupToggleUnselected
        let selected = files.presentation.icons.chatGroupToggleSelected
        guard let u = host.drawnImageName(unselected), let si = host.drawnImageName(selected) else { return nil }
        let us = unselected.backingSize
        let ss = selected.backingSize
        let side = max(us.width, ss.width, us.height, ss.height)
        let interaction = files.chatInteraction.presentation
        let tiles: [Value] = files.visualCells.map { cell in
            let file = cell.media as? TelegramMediaFile
            let hasThumb = file.map { !$0.isMusic && !$0.isVoice && !$0.previewRepresentations.isEmpty } ?? false
            let origin = hasThumb ? CGPoint(x: 40, y: 6) : CGPoint(x: 26, y: 18)
            return .record([
                "x": ChatLoomDrawnRecord.number(cell.frame.minX + origin.x), "y": ChatLoomDrawnRecord.number(cell.frame.minY + origin.y),
                "w": ChatLoomDrawnRecord.number(side), "h": ChatLoomDrawnRecord.number(side),
                "u": .string(u), "uw": ChatLoomDrawnRecord.number(us.width), "uh": ChatLoomDrawnRecord.number(us.height),
                "ux": ChatLoomDrawnRecord.number(floorToScreenPixels((side - us.width) / 2)),
                "uy": ChatLoomDrawnRecord.number(floorToScreenPixels((side - us.height) / 2)),
                "si": .string(si), "sw": ChatLoomDrawnRecord.number(ss.width), "sh": ChatLoomDrawnRecord.number(ss.height),
                "sx": ChatLoomDrawnRecord.number(floorToScreenPixels((side - ss.width) / 2)),
                "sy": ChatLoomDrawnRecord.number(floorToScreenPixels((side - ss.height) / 2)),
                "s": .bool(interaction.isSelectedMessageId(cell.message.id)), "in": .null,
                "id": .string("tk\(cell.message.id.id)")
            ])
        }
        return .list(tiles)
    }

    private func tileChecks(_ item: any ChatHistoryMessageRow) -> Value? {
        if let files = item as? ChatCompactGroupedAudioItem, files.messages.count > 1, let host {
            return fileChecks(files, host: host)
        }
        guard let album = item as? ChatCompactMediaItem, album.messages.count > 1, let host else { return nil }
        let unselected = item.presentation.chat_toggle_unselected
        let selected = item.presentation.chat_toggle_selected
        guard let u = host.drawnImageName(unselected), let si = host.drawnImageName(selected) else { return nil }
        let us = unselected.backingSize
        let ss = selected.backingSize
        let side = max(us.width, ss.width, us.height, ss.height)
        let interaction = item.chatInteraction.presentation
        let tiles: [Value] = album.visualCells.map { cell in
            .record([
                "x": ChatLoomDrawnRecord.number(cell.frame.maxX - side - 6), "y": ChatLoomDrawnRecord.number(cell.frame.minY + 6),
                "w": ChatLoomDrawnRecord.number(side), "h": ChatLoomDrawnRecord.number(side),
                "u": .string(u), "uw": ChatLoomDrawnRecord.number(us.width), "uh": ChatLoomDrawnRecord.number(us.height),
                "ux": ChatLoomDrawnRecord.number(floorToScreenPixels((side - us.width) / 2)),
                "uy": ChatLoomDrawnRecord.number(floorToScreenPixels((side - us.height) / 2)),
                "si": .string(si), "sw": ChatLoomDrawnRecord.number(ss.width), "sh": ChatLoomDrawnRecord.number(ss.height),
                "sx": ChatLoomDrawnRecord.number(floorToScreenPixels((side - ss.width) / 2)),
                "sy": ChatLoomDrawnRecord.number(floorToScreenPixels((side - ss.height) / 2)),
                "s": .bool(interaction.isSelectedMessageId(cell.message.id)), "in": .null,
                "id": .string("tk\(cell.message.id.id)")
            ])
        }
        return .list(tiles)
    }

    private static var rings: [String: CGImage] = [:]

    private static func unselectedRing(_ presentation: TelegramPresentationTheme) -> CGImage {
        let color = presentation.colors.grayIcon.withAlphaComponent(0.6)
        let key = "\(color.argb)|\(System.backingScale)"
        if let ring = rings[key] { return ring }
        let ring = TelegramThemeHooks.shared.chatGroupToggleUnselected(color, NSColor.black.withAlphaComponent(0.05))
        if rings.count >= 8 { rings.removeAll() }
        rings[key] = ring
        return ring
    }

    private func check(_ item: any ChatHistoryMessageRow, size: CGSize, key: Int) -> Value? {
        guard let host else { return nil }
        let unselected = Self.unselectedRing(item.presentation)
        let selected = item.presentation.chat_toggle_selected
        guard let u = host.drawnImageName(unselected), let s = host.drawnImageName(selected) else { return nil }
        let frame = ChatLoomDrawnRowMotion.checkFrame(item, rowSize: size)
        let us = unselected.backingSize
        let ss = selected.backingSize
        let now = CFAbsoluteTimeGetCurrent()
        if animatedSlide, interactionEntry(for: key)?["ck"] == nil {
            checkSlides[key] = (max(0, size.width - frame.minX), now + 0.25)
        }
        let slideValue: Value
        if let slide = checkSlides[key], slide.until > now {
            slideValue = ChatLoomDrawnRecord.number(slide.distance)
        } else {
            slideValue = .null
        }
        return .record([
            "x": ChatLoomDrawnRecord.number(frame.minX), "y": ChatLoomDrawnRecord.number(frame.minY),
            "w": ChatLoomDrawnRecord.number(frame.width), "h": ChatLoomDrawnRecord.number(frame.height),
            "u": .string(u), "uw": ChatLoomDrawnRecord.number(us.width), "uh": ChatLoomDrawnRecord.number(us.height),
            "ux": ChatLoomDrawnRecord.number(floorToScreenPixels((frame.width - us.width) / 2)),
            "uy": ChatLoomDrawnRecord.number(floorToScreenPixels((frame.height - us.height) / 2)),
            "si": .string(s), "sw": ChatLoomDrawnRecord.number(ss.width), "sh": ChatLoomDrawnRecord.number(ss.height),
            "sx": ChatLoomDrawnRecord.number(floorToScreenPixels((frame.width - ss.width) / 2)),
            "sy": ChatLoomDrawnRecord.number(floorToScreenPixels((frame.height - ss.height) / 2)),
            "s": .bool(item.isSelectedMessage), "in": slideValue
        ])
    }

    func textSelections(for target: ChatLoomDrawnRowTarget) -> [ChatLoomDrawnTextSelection] {
        guard let root = host?.drawnRoot else { return [] }
        return target.selectables.map { text in
            let frame = text.frame.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
            return ChatLoomDrawnTextSelection(layout: text.layout, frameInRoot: frame, root: root, changed: { [weak self] in self?.scheduleRefresh() })
        }
    }
}

extension ChatLoomHistoryListHost: ChatSelectTextDrawnSource {
    func selectionChatRow(at row: Int) -> ChatSelectTextRow? {
        let items = selectionItems
        guard items.indices.contains(row) else { return nil }
        if let view = list.rowView(for: items[row]) as? ChatSelectTextRow { return view }
        guard list.interaction?.native != nil, let root = list.loomView, let target = list.drawnTarget(for: items[row]) else {
            return selectionRowView(at: row) as? ChatSelectTextRow
        }
        return ChatLoomDrawnSelectRow(target: target, root: root, host: list)
    }

    func selectionDrawnText(at row: Int) -> (sources: ChatTextSelectionSources, header: String?)? {
        let items = selectionItems
        guard items.indices.contains(row) else { return nil }
        return list.selectionDrawnText(for: items[row])
    }

    func selectionHandle(_ event: NSEvent) -> Bool {
        list.handleNative(event)
    }

    func selectionItem(at row: Int) -> HostedRowItem? {
        let items = selectionItems
        guard items.indices.contains(row) else { return nil }
        return items[row]
    }
}

extension ChatLoomHistoryList {
    func selectionDrawnText(for item: HostedRowItem) -> (sources: ChatTextSelectionSources, header: String?)? {
        guard let native = interaction?.native, rowView(for: item) == nil, let target = drawnTarget(for: item) else { return nil }
        let texts = native.textSelections(for: target)
        guard !texts.isEmpty else { return nil }
        var header: String?
        if let message = target.item.message {
            header = copiedMessageHeader(message, timeDifference: target.item.context.timeDifference) + ":"
            if let replyLine = copiedMessageReplyLine(message, threadId: target.item.chatInteraction.chatLocation.threadId) {
                header = (header ?? "") + "\n" + replyLine
            }
        }
        return (.mixed(texts.map { .drawn($0) }), header)
    }
}
