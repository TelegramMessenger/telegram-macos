import Cocoa
import CoreMedia
import HostedRows
import TGUIKit
import SwiftSignalKit
import TelegramMediaUtils
import ChatModeTypes
import LoomUI
import ChatHistoryPosition
import ChatHistoryChanges

struct ChatLoomHistoryStableMap<Value> {
    private var messages: [UInt32: Value] = [:]
    private var other: [AnyHashable: Value] = [:]

    var count: Int { messages.count + other.count }

    subscript(id: AnyHashable) -> Value? {
        get {
            if case let .message(message)? = id.base as? ChatHistoryEntryId {
                return messages[message.stableId]
            }
            return other[id]
        }
        set {
            if case let .message(message)? = id.base as? ChatHistoryEntryId {
                messages[message.stableId] = newValue
            } else {
                other[id] = newValue
            }
        }
    }

    mutating func removeAll(keepingCapacity: Bool) {
        messages.removeAll(keepingCapacity: keepingCapacity)
        other.removeAll(keepingCapacity: keepingCapacity)
    }
}

protocol ChatLoomHistorySurface: AnyObject {
    var surfaceView: NSView { get }
    var surfaceDocument: NSView? { get }
    var surfaceDistance: CGFloat? { get }
    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>)
    func surfaceShow(distance: CGFloat)
    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void)
    func surfaceStopAnimation()
    func surfaceFreezeScroll()
    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>)
    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>)
    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange)
    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets)
    func surfaceRowView(for item: HostedRowItem, interactive: Bool) -> HostedRowView?
    func surfaceReload(_ item: HostedRowItem)
    func surfaceDidChange()
    func surfaceDidMeasure(width: CGFloat)
    func surfaceFocus(_ item: HostedRowItem)
    func surfaceScrollWheel(_ event: NSEvent)
    func surfaceIsRealized(_ item: HostedRowItem) -> Bool
    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool
    func surfaceReload(items: [HostedRowItem])
    var surfaceAppliesScrollUpdates: Bool { get }
    var surfaceLayoutGeneration: Int? { get }
    var surfaceHasRowViews: Bool { get }
    func surfaceDidScrollWithinRows()
}

extension ChatLoomHistorySurface {
    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {
        surfaceBeginMotion(items, range: range, removing: removing)
    }

    var surfaceAppliesScrollUpdates: Bool { false }
    func surfaceFreezeScroll() {}
    var surfaceLayoutGeneration: Int? { nil }
    var surfaceHasRowViews: Bool { true }
    func surfaceDidScrollWithinRows() {
        surfaceDidChange()
    }

    func surfaceReload(items: [HostedRowItem]) {
        for item in items {
            surfaceReload(item)
        }
    }
}

public final class ChatHistoryMeasurementObserver {
    public let completed: (CGFloat) -> Void

    public init(_ completed: @escaping (CGFloat) -> Void) {
        self.completed = completed
    }
}

final class ChatLoomHistoryContainerView: NSView, HorizontalScrollConsuming {
    weak var model: ChatLoomHistoryModel?
    var onFrameSize: ((NSSize) -> Void)?
    var onWindowChange: ((NSWindow?) -> Void)?
    private var liveWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        (model?.surface as? ChatLoomHistoryListHost)?.list.scrollsHorizontally(atWindowPoint: windowPoint) == true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            (model?.surface as? ChatLoomHistoryListHost)?.list.interaction?.native?.historyDetached()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
        model?.containerDidMoveToWindow()
    }

    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        liveWidth = frame.width
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        if liveWidth != frame.width {
            liveWidth = frame.width
            model?.layoutItemsAfterLiveResize()
        } else {
            model?.resumeStaleRowsLayout()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.size
        let visible = old != newSize ? model?.visibleItems() : nil
        super.setFrameSize(newSize)
        if let visible {
            model?.frameDidChange(from: old, visible: visible)
        }
        if old != newSize { onFrameSize?(newSize) }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .list : super.accessibilityRole()
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, let model else { return super.accessibilityChildren() }
        return model.accessibilityRowElements() + NSAccessibility.unignoredChildren(from: subviews.filter { $0 !== model.surface?.surfaceView })
    }

    override func accessibilityRows() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, let model else { return nil }
        return model.accessibilityRowElements().compactMap { $0 as? NSAccessibilityRow }
    }

    override func accessibilityVisibleRows() -> [Any]? {
        accessibilityRows()
    }

    override func accessibilitySelectedRows() -> [Any]? {
        []
    }

    override func accessibilityParent() -> Any? {
        TGUIKitAccessibility.parent(of: self, default: { super.accessibilityParent() })
    }
}

final class ChatLoomHistoryObservable: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        postsBoundsChangedNotifications = true
        postsFrameChangedNotifications = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func isAccessibilityElement() -> Bool { false }
}

final class ChatLoomHistoryRowAccessibility: NSAccessibilityElement {
    weak var model: ChatLoomHistoryModel?
    weak var item: HostedRowItem?

    init(model: ChatLoomHistoryModel, item: HostedRowItem) {
        self.model = model
        self.item = item
        super.init()
    }

    private var row: Int? {
        guard let item, let model else { return nil }
        return model.index(of: item)
    }

    private var hostedView: HostedRowView? {
        guard let item, let view = model?.surface?.surfaceRowView(for: item, interactive: false), view.item === item, !view.isHidden else { return nil }
        return view
    }

    private var standIn: HostedRowAccessibilityElement? {
        guard let view = hostedView, view.isAccessibilityElement() else { return nil }
        return view.accessibilityStandIn
    }

    override func isAccessibilityElement() -> Bool { standIn?.isAccessibilityElement() ?? (item?.accessibilityHasContent == true) }
    override func accessibilityRole() -> NSAccessibility.Role? { standIn?.accessibilityRole() ?? item?.accessibilityRole ?? .group }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { standIn?.accessibilitySubrole() ?? super.accessibilitySubrole() }
    override func accessibilityRoleDescription() -> String? { standIn?.accessibilityRoleDescription() ?? super.accessibilityRoleDescription() }
    override func accessibilityLabel() -> String? { standIn?.accessibilityLabel() ?? item?.accessibilitySpokenLabel }
    override func accessibilityTitle() -> String? { standIn?.accessibilityTitle() ?? super.accessibilityTitle() }
    override func accessibilityValue() -> Any? { standIn?.accessibilityValue() ?? item?.accessibilitySpokenValue }
    override func accessibilityHelp() -> String? { standIn?.accessibilityHelp() ?? item?.accessibilityHelp }
    override func isAccessibilityEnabled() -> Bool { standIn?.isAccessibilityEnabled() ?? item?.accessibilityIsEnabled ?? false }
    override func isAccessibilitySelected() -> Bool { standIn?.isAccessibilitySelected() ?? item?.accessibilityIsSelected ?? false }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { standIn?.accessibilityCustomActions() ?? item?.accessibilityCustomActions }
    override func accessibilityChildren() -> [Any]? { standIn?.accessibilityChildren() ?? super.accessibilityChildren() }
    override func accessibilityParent() -> Any? { model?.container }
    override func accessibilityIndex() -> Int { row ?? 0 }

    override func accessibilityFrame() -> NSRect {
        if let standIn {
            return standIn.accessibilityFrame()
        }
        guard let model, let row, let window = model.container.window else { return .zero }
        let rect = model.viewportRect(ofRow: row)
        let local = NSMakeRect(0, model.container.bounds.height - rect.maxY, rect.width, rect.height)
        return window.convertToScreen(model.container.convert(local, to: nil))
    }

    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        if accessibilityFocused, let row {
            model?.scrollRowToVisible(row)
        }
        if let standIn {
            standIn.setAccessibilityFocused(accessibilityFocused)
            return
        }
        super.setAccessibilityFocused(accessibilityFocused)
    }

    override func accessibilityPerformPress() -> Bool {
        if let row {
            model?.scrollRowToVisible(row)
        }
        guard let item else { return false }
        if let standIn {
            return standIn.accessibilityPerformPress()
        }
        if let view = model?.surface?.surfaceRowView(for: item, interactive: true) {
            return view.accessibilityPressPrimaryControl()
        }
        return item.accessibilityPerformPress()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let model, let row, let item else { return false }
        model.scrollRowToVisible(row)
        guard let view = model.surface?.surfaceRowView(for: item, interactive: true) else { return false }
        return view.accessibilityPerformShowMenu()
    }

    override func accessibilityPerformIncrement() -> Bool { standIn?.accessibilityPerformIncrement() ?? item?.accessibilityPerformIncrement() ?? false }
    override func accessibilityPerformDecrement() -> Bool { standIn?.accessibilityPerformDecrement() ?? item?.accessibilityPerformDecrement() ?? false }

    override func isAccessibilityFocused() -> Bool { standIn?.isAccessibilityFocused() ?? super.isAccessibilityFocused() }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        let scroll = NSAccessibility.Action(rawValue: "AXScrollToVisible")
        if let standIn {
            var names: [NSAccessibility.Action] = []
            if standIn.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)) {
                names.append(.press)
            }
            if standIn.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformShowMenu)) {
                names.append(.showMenu)
            }
            if standIn.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformIncrement)) {
                names.append(.increment)
            }
            if standIn.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformDecrement)) {
                names.append(.decrement)
            }
            names.append(scroll)
            return names
        }
        let actions: [NSAccessibility.Action] = [.press, .showMenu, scroll]
        return item?.accessibilityIsAdjustable == true ? actions + [.increment, .decrement] : actions
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if action.rawValue == "AXScrollToVisible" {
            if let row { model?.scrollRowToVisible(row) }
        } else if action == .press {
            _ = accessibilityPerformPress()
        } else if action == .showMenu {
            _ = accessibilityPerformShowMenu()
        } else if action == .increment {
            _ = accessibilityPerformIncrement()
        } else if action == .decrement {
            _ = accessibilityPerformDecrement()
        }
    }
}

final class ChatLoomHistoryModel: NSObject, ChatHistoryViewport, HostedRowOwner, InteractionContentViewProtocol, ModalPreviewProtocol {
    static let duration: Double = 0.2
    static let bottomPinTolerance: CGFloat = 0.01

    let container = ChatLoomHistoryContainerView(frame: NSMakeRect(0, 0, 100, 100))
    weak var surface: ChatLoomHistorySurface? {
        didSet { applyScrollerInsets() }
    }
    var scrollerInsets = NSEdgeInsets() {
        didSet { applyScrollerInsets() }
    }

    private func applyScrollerInsets() {
        guard let loom = surface?.surfaceView as? LoomView else { return }
        let current = loom.scrollerInsets
        guard current.top != scrollerInsets.top || current.bottom != scrollerInsets.bottom || current.left != scrollerInsets.left || current.right != scrollerInsets.right else { return }
        loom.scrollerInsets = scrollerInsets
    }

    private(set) var list: [HostedRowItem] = []
    private var listhash = ChatLoomHistoryStableMap<HostedRowItem>()
    private var geometry: (offsets: [CGFloat], heights: [CGFloat], total: CGFloat)?

    private var clipY: CGFloat = 0
    private var destinationY: CGFloat?
    private var scrollAnimationId = 0
    private var scrollCompletion: ((Bool) -> Void)?
    private var applyingSurface = 0

    private var currentpos = ScrollPosition()
    private var previousScroll: ScrollPosition?
    private var scrollHandler: (ScrollPosition) -> Void = { _ in }
    private var scrollListeners: [TableScrollListener] = []
    private var listenerStates: [ObjectIdentifier: (first: Bool, range: NSRange)] = [:]
    private var beginPendingTime: CFAbsoluteTime?
    private var scrollUpdateScheduled = false
    private var appliedScrollPending = false
    private var scrollCrossing: ScrollCrossing?

    private struct ScrollCrossing: Equatable {
        let rows: NSRange
        let layout: Int
        let size: NSSize
        let document: CGFloat
        let moving: Bool
    }
    private var pendingAnimatedScrollListener: TableScrollListener?

    private var processed: [WeakReference<ChatHistoryTransition>] = []
    private var lastAppliedScroll: TableScrollState?
    private var first = true
    private(set) var mergingTransition: ChatHistoryTransition?
    private let changeCache = ChatHistoryChangeCache()
    private(set) var lastChanges: (changes: HistoryChanges<AnyHashable>, plan: HistoryMotionPlan<AnyHashable>)?
    private(set) lazy var positionBridge = ChatHistoryPositionBridge(model: self)

    var positionEngine: ChatHistoryPositionBridge? {
        guard ChatHistoryPositionBridge.isEnabled, changeCoordinator == nil else { return nil }
        return positionBridge
    }

    var positionWindow: ChatHistoryPositionWindow = .whole {
        didSet {
            positionBridge.windowEdges = positionWindow.edges
        }
    }

    func resolvedStableId(_ stableId: AnyHashable) -> AnyHashable? {
        findItem(stableId)?.stableId
    }

    var promptRole: ((HostedRowItem) -> ChatHistoryPromptRole)?
    var liftsSentPrompts = false

    private var emptyView: HostedRowView?
    private var staleRowsLayout: DispatchWorkItem?
    var hasPendingMeasurement: Bool { staleRowsLayout != nil }
    private var accessibilityProxies: [AnyHashable: ChatLoomHistoryRowAccessibility] = [:]

    var contentInsets: NSEdgeInsets = NSEdgeInsets() {
        didSet {
            guard oldValue.top != contentInsets.top || oldValue.bottom != contentInsets.bottom || oldValue.left != contentInsets.left || oldValue.right != contentInsets.right else { return }
            surface?.surfaceLayout(frame: container.frame, insets: contentInsets)
            if positionEngine != nil, !list.isEmpty {
                presentEngine(cause: .insets, animated: true)
                return
            }
            presentClip()
        }
    }

    private(set) var liveScrolling = false
    var emptyItem: HostedRowItem? {
        didSet {
            emptyItem?.owner = self
            updateEmpties(animated: false)
        }
    }
    var emptyChecker: (([HostedRowItem]) -> Bool)?
    var scrollDidUpdate: ((ScrollPosition) -> Void)?
    var scrollDidEndLiveScrolling: (() -> Void)?
    weak var delegate: ChatHistoryGroupResolver?
    var onScroll: (() -> Void)?
    var onItems: (([HostedRowItem]) -> Void)?
    var afterSetupItem: ((HostedRowView, HostedRowItem) -> Void)?
    var instantRowGeometry = false
    var changeCoordinator: ((() -> Void) -> Void)?
    var keepsOverscroll: (() -> Bool)?
    private var coordinatingChange = false
    private var rowContentChanges: [AnyHashable: Bool] = [:]
    private var instantFadeIn: Set<AnyHashable> = []

    func takeRowContentChanges() -> [AnyHashable: Bool] {
        let result = rowContentChanges
        rowContentChanges = [:]
        return result
    }

    private func coordinated(_ change: () -> Void) {
        guard let changeCoordinator, !coordinatingChange else {
            change()
            return
        }
        coordinatingChange = true
        changeCoordinator(change)
        coordinatingChange = false
    }

    private func settleInstantFrame(_ view: HostedRowView, size: NSSize) {
        guard instantRowGeometry, view.frame.size != size else { return }
        ContainedViewLayoutTransition.immediate.updateFrame(view: view, frame: CGRect(origin: view.frame.origin, size: size))
    }

    private func noteInstantContent(_ item: HostedRowItem, view: HostedRowView?, animated: Bool) {
        guard instantRowGeometry else { return }
        if view != nil {
            rowContentChanges[item.stableId] = animated
        } else if surface?.surfaceIsRealized(item) == true {
            rowContentChanges[item.stableId] = false
        }
    }

    var isOutOfBounds: Bool {
        abs(constrain(clipY) - clipY) > 0.5
    }

    private var keptOverscroll: Bool {
        guard let keepsOverscroll, clipY < minimumY || clipY > maximumY else { return false }
        let overscroll = clipY < minimumY ? clipY - minimumY : clipY - maximumY
        guard abs(overscroll) <= frame.height * 0.5 else { return false }
        return keepsOverscroll()
    }

    override init() {
        super.init()
        _ = ChatLoomHistoryModel.installTwidgetResolver
        container.model = self
        container.wantsLayer = true
        container.autoresizesSubviews = false
    }

    deinit {
        staleRowsLayout?.cancel()
    }

    var view: NSView { container }
    var frame: NSRect { container.frame }
    var interactionContent: InteractionContentViewProtocol { self }
    var documentContainer: NSView? { surface?.surfaceDocument }
    private var cachedClipProxy: ChatLoomHistoryObservable?
    private var documentProxy: ChatLoomHistoryObservable?
    var clipProxy: ChatLoomHistoryObservable {
        if let cachedClipProxy { return cachedClipProxy }
        let proxy = ChatLoomHistoryObservable(frame: clipBounds.size.bounds)
        cachedClipProxy = proxy
        proxy.setBoundsOrigin(clipBounds.origin)
        return proxy
    }
    var clipObservable: NSView { clipProxy }

    var presentedClipBounds: NSRect {
        let distance = surface?.surfaceDistance ?? max(0, clipY - minimumY)
        let y = clipY < minimumY && distance <= ChatLoomHistoryModel.bottomPinTolerance ? clipY : minimumY + distance
        return NSMakeRect(0, y, frame.width, frame.height)
    }

    func historyScrollWheel(with event: NSEvent) {
        surface?.surfaceScrollWheel(event)
    }

    func historyRowIsRealized(_ row: Int) -> Bool {
        guard let item = optionalItem(at: row) else { return false }
        return surface?.surfaceIsRealized(item) ?? false
    }
    var documentObservable: NSView? {
        if let documentProxy { return documentProxy }
        let proxy = ChatLoomHistoryObservable(frame: documentSize.bounds)
        documentProxy = proxy
        return proxy
    }

    private func syncObservables() {
        if let clipProxy = cachedClipProxy {
            let size = frame.size
            let origin = NSMakePoint(0, clipY)
            if clipProxy.frame.size != size { clipProxy.setFrameSize(size) }
            if clipProxy.bounds.origin != origin { clipProxy.setBoundsOrigin(origin) }
        }
        if let documentProxy {
            let size = documentSize
            if documentProxy.frame.size != size { documentProxy.setFrameSize(size) }
        }
    }

    func rowHitTest(windowPoint: NSPoint) -> NSView? {
        guard let view = surface?.surfaceView, let superview = view.superview else { return nil }
        return view.hitTest(superview.convert(windowPoint, from: nil))
    }

    var count: Int { list.count }

    var isEmpty: Bool {
        if let emptyChecker {
            return emptyChecker(list)
        }
        return list.isEmpty || list.count == 1
    }

    var firstItem: HostedRowItem? { list.first }
    var lastItem: HostedRowItem? { list.last }

    func item(at index: Int) -> HostedRowItem { list[index] }

    func optionalItem(at index: Int) -> HostedRowItem? {
        guard index >= 0, index < list.count else { return nil }
        return list[index]
    }

    func item(stableId: AnyHashable) -> HostedRowItem? { listhash[stableId] }

    func index(of item: HostedRowItem) -> Int? {
        if let index = item._index, index < list.count, list[index] === item {
            return index
        }
        guard let current = listhash[item.stableId], let index = current._index else { return nil }
        return index
    }

    private func findItem(_ stableId: AnyHashable) -> HostedRowItem? {
        if let item = item(stableId: stableId) {
            return item
        }
        if let group = delegate?.findGroupStableId(for: stableId) {
            return item(stableId: group)
        }
        return nil
    }

    private static func rowHeight(_ item: HostedRowItem) -> CGFloat {
        return ChatLoomHistoryList.height(item)
    }

    private var rows: (offsets: [CGFloat], heights: [CGFloat], total: CGFloat) {
        if let geometry { return geometry }
        var offsets: [CGFloat] = []
        var heights: [CGFloat] = []
        offsets.reserveCapacity(list.count)
        heights.reserveCapacity(list.count)
        var y: CGFloat = 0
        for item in list {
            let height = ChatLoomHistoryModel.rowHeight(item)
            offsets.append(y)
            heights.append(height)
            y += height
        }
        let result = (offsets, heights, y)
        geometry = result
        return result
    }

    func invalidateGeometry() {
        geometry = nil
    }

    func rectOf(index: Int) -> NSRect {
        let rows = self.rows
        guard index >= 0, index < rows.offsets.count else { return .zero }
        return NSMakeRect(0, rows.offsets[index], frame.width, rows.heights[index])
    }

    func rectOf(item: HostedRowItem) -> NSRect {
        guard let index = index(of: item) else { return .zero }
        return rectOf(index: index)
    }

    var listHeight: CGFloat { rows.total }

    private var minimumY: CGFloat { -contentInsets.bottom }

    var documentHeight: CGFloat {
        max(rows.total, frame.height - contentInsets.top - contentInsets.bottom)
    }

    private var maximumY: CGFloat {
        max(minimumY, documentHeight + contentInsets.top - frame.height)
    }

    var documentSize: NSSize { NSMakeSize(frame.width, documentHeight) }

    func constrain(_ y: CGFloat) -> CGFloat {
        min(max(y, minimumY), maximumY)
    }

    var clipBounds: NSRect { NSMakeRect(0, clipY, frame.width, frame.height) }
    var documentOffset: NSPoint { NSMakePoint(0, destinationY ?? clipY) }
    var scrollDestination: NSPoint? { destinationY.map { NSMakePoint(0, $0) } }
    var isAnimateScrolling: Bool { destinationY != nil }

    var isAtBottom: Bool {
        (destinationY ?? clipY) <= 0.5
    }

    var followsLiveEdge: Bool {
        if positionEngine?.isPinned == true {
            return true
        }
        let distance = surface?.surfaceDistance ?? max(0, (destinationY ?? clipY) - minimumY)
        return distance <= ChatHistoryChangeEvents.followTolerance
    }

    private func rows(in rect: NSRect) -> NSRange {
        let rows = self.rows
        let count = rows.offsets.count
        let lower = max(rect.minY, 0)
        let upper = min(rect.maxY, documentHeight)
        guard count > 0, upper > lower else { return NSMakeRange(0, 0) }
        var a = 0
        var b = count
        while a < b {
            let m = (a + b) / 2
            if rows.offsets[m] + rows.heights[m] <= lower { a = m + 1 } else { b = m }
        }
        var last = a - 1
        var i = a
        while i < count, rows.offsets[i] < upper {
            last = i
            i += 1
        }
        guard a < count, last >= a else { return NSMakeRange(0, 0) }
        return NSMakeRange(a, last - a + 1)
    }

    func historyVisibleRows(inset insetHeight: CGFloat) -> NSRange {
        var rect = NSMakeRect(0, documentOffset.y, frame.width, frame.height).insetBy(dx: 0, dy: -insetHeight)
        if insetHeight == 0, contentInsets.top > 0 {
            rect.size.height -= contentInsets.top
        }
        return rows(in: rect)
    }

    func rowOwnerVisibleRows() -> NSRange { visibleRows() }

    func visibleItems() -> [(HostedRowItem, CGFloat, CGFloat)] {
        var result: [(HostedRowItem, CGFloat, CGFloat)] = []
        let visible = visibleRows()
        let offset = documentOffset.y
        for i in visible.min ..< visible.max {
            let item = self.item(at: i)
            let rect = rectOf(index: i)
            let top = frame.height - (rect.minY - offset) - rect.height
            let bottom = rect.minY - offset
            result.append((item, top, bottom))
        }
        return result
    }

    var topVisibleRow: Int? { visibleItems().first?.0.index }

    func viewportRect(ofRow row: Int) -> NSRect {
        let rect = rectOf(index: row)
        return NSMakeRect(0, rect.minY - clipY, rect.width, rect.height)
    }

    func isVisibleInViewport(row: Int) -> Bool {
        let viewport = viewportRect(ofRow: row)
        return viewport.height > 0 && viewport.minY >= 0 && viewport.maxY <= frame.height
    }

    func visibleRect(of item: HostedRowItem) -> NSRect {
        guard let index = index(of: item) else { return .zero }
        let viewport = viewportRect(ofRow: index)
        let lower = max(viewport.minY, 0)
        let upper = min(viewport.maxY, frame.height - contentInsets.top)
        guard upper > lower else { return .zero }
        if lower == viewport.minY, upper == viewport.maxY {
            return NSMakeRect(0, 0, viewport.width, item.height)
        }
        return NSMakeRect(0, viewport.maxY - upper, viewport.width, upper - lower)
    }

    func visibleHeight(of item: HostedRowItem) -> CGFloat {
        visibleRect(of: item).height
    }

    func row(at point: NSPoint) -> Int {
        let rows = self.rows
        let y = point.y
        guard y >= 0, y < rows.total else { return -1 }
        var a = 0
        var b = rows.offsets.count
        while a < b {
            let m = (a + b) / 2
            if rows.offsets[m] + rows.heights[m] <= y { a = m + 1 } else { b = m }
        }
        return a < rows.offsets.count ? a : -1
    }

    func documentPoint(fromWindow point: NSPoint) -> NSPoint {
        if let document = surface?.surfaceDocument, document.superview != nil, document.window != nil {
            return document.convert(point, from: nil)
        }
        let local = container.convert(point, from: nil)
        return NSMakePoint(local.x, clipY + (container.bounds.height - local.y))
    }

    func historyView(at row: Int, makeIfNecessary: Bool) -> HostedRowView? {
        if row == -1000 {
            return emptyView
        }
        guard let item = optionalItem(at: row) else { return nil }
        return surface?.surfaceRowView(for: item, interactive: makeIfNecessary)
    }

    func historyEnumerateItems(reversed: Bool, _ callback: (HostedRowItem) -> Bool) {
        if reversed {
            for item in list.reversed() where !callback(item) { break }
        } else {
            for item in list where !callback(item) { break }
        }
    }

    func historyEnumerateVisibleItems(reversed: Bool, inset: CGFloat, _ callback: (HostedRowItem) -> Bool) {
        let visible = visibleRows(inset)
        guard visible.length > 0, visible.location >= 0 else { return }
        let end = min(visible.location + visible.length, list.count)
        guard visible.location < end else { return }
        if reversed {
            for index in (visible.location ..< end).reversed() {
                guard callback(list[index]) else { break }
            }
        } else {
            for index in visible.location ..< end {
                guard callback(list[index]) else { break }
            }
        }
    }

    func historyEnumerateVisibleViews(force: Bool, _ callback: (HostedRowView) -> Void) {
        guard force || surface?.surfaceHasRowViews != false else { return }
        let visible = visibleRows()
        for index in visible.location ..< visible.location + visible.length {
            if let view = historyView(at: index, makeIfNecessary: force) {
                callback(view)
            }
        }
    }

    var rowOwnerWidth: CGFloat { frame.width }

    func rowOwnerRect(of item: HostedRowItem) -> NSRect { rectOf(item: item) }

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options: NSTableView.AnimationOptions, presentAsNew: Bool) {
        guard let index = index(of: item) else { return }
        reloadRow(index, animated: animated, presentAsNew: presentAsNew)
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard let index = index(of: item) else { return }
        noteHeightOfRow(index, animated)
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
        if item === emptyItem {
            return emptyView
        }
        guard index(of: item) != nil else { return nil }
        return surface?.surfaceRowView(for: item, interactive: makeIfNecessary)
    }

    private func present(animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)? = nil, inserted: Set<AnyHashable> = [], morphing: Set<AnyHashable> = []) {
        applyingSurface += 1
        surface?.surfacePresent(list, animated: animated, hold: hold, inserted: inserted, morphing: morphing)
        if hold != nil, destinationY == nil, let distance = surface?.surfaceDistance {
            clipY = ChatLoomHistoryModel.reportedY(distance: distance, minimum: minimumY, current: clipY)
        }
        applyingSurface -= 1
        syncObservables()
        onItems?(list)
        presentClip()
    }

    func prepareEngineRepublish(cause: TransactionCause) -> (hold: (item: HostedRowItem, rowTop: CGFloat)?, decision: Decision)? {
        guard let bridge = positionEngine, !list.isEmpty, bridge.hasRows, mergingTransition == nil else { return nil }
        let decision = bridge.transact(cause: cause, animated: false)
        return (bridge.hold(for: decision), decision)
    }

    func finishEngineRepublish(_ decision: Decision) {
        applyingSurface += 1
        positionEngine?.reconcile(decision)
        applyingSurface -= 1
        syncClipFromSurface()
        positionEngine?.perform(decision)
        clipDidChange()
    }

    func presentClip(keepingOverscroll: Bool = true) {
        if positionEngine != nil {
            syncClipFromSurface()
            return
        }
        applyingSurface += 1
        defer { applyingSurface -= 1 }
        if keepingOverscroll, keptOverscroll {
            return
        }
        if clipY > maximumY {
            clipY = maximumY
        }
        guard destinationY == nil else { return }
        surface?.surfaceShow(distance: max(0, clipY - minimumY))
    }

    func surfaceDidScroll() {
        guard applyingSurface == 0, let distance = surface?.surfaceDistance else { return }
        let reported = ChatLoomHistoryModel.reportedY(distance: distance, minimum: minimumY, current: clipY)
        guard reported != clipY else { return }
        clipY = reported
        positionEngine?.didScroll(leavingGlide: destinationY.map { abs(reported - $0) > 1 } ?? false)
        clipDidChange(updateSurface: false)
    }

    static func reportedY(distance: CGFloat, minimum: CGFloat, current: CGFloat) -> CGFloat {
        if distance <= bottomPinTolerance, current < minimum - bottomPinTolerance {
            return current
        }
        return minimum + distance
    }

    private func clipDidChange(updateSurface: Bool = true) {
        syncObservables()
        onScroll?()
        if updateSurface {
            scrollCrossing = nil
            surface?.surfaceDidChange()
        }
        scrollDidChangedBounds()
        if !updateSurface, surface?.surfaceAppliesScrollUpdates == true {
            appliedScrollPending = true
            return
        }
        scheduleScrollUpdate()
    }

    private func scheduleScrollUpdate() {
        guard !scrollUpdateScheduled else { return }
        scrollUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scrollUpdateScheduled = false
            self.updateScroll()
        }
    }

    func surfaceDidApplyScroll(withinRows: Bool) {
        guard appliedScrollPending else { return }
        appliedScrollPending = false
        if withinRows, !scrollUpdateScheduled {
            updateScroll()
        } else {
            scheduleScrollUpdate()
        }
    }

    func setClipOrigin(_ point: NSPoint, cancel: Bool) {
        if let bridge = positionEngine {
            applyingSurface += 1
            if let surface {
                surface.surfaceShow(distance: max(0, constrain(point.y) - minimumY))
                syncClipFromSurface()
            } else {
                clipY = constrain(point.y)
            }
            applyingSurface -= 1
            bridge.inputStep(.scroller, settleAfter: 0)
            clipDidChange()
            return
        }
        updateBounds(to: point.y, cancel: cancel)
    }

    func scrollClip(to point: NSPoint, animated: Bool) {
        if positionEngine != nil {
            setClipOrigin(point, cancel: false)
            return
        }
        clipScroll(to: point.y, animated: animated)
    }

    private func updateBounds(to y: CGFloat, cancel: Bool = false) {
        guard clipY != y || cancel else { return }
        scrollAnimationId &+= 1
        let completion = scrollCompletion
        scrollCompletion = nil
        if destinationY != nil {
            destinationY = nil
            surface?.surfaceStopAnimation()
        }
        clipY = cancel ? min(y, maximumY) : constrain(y)
        presentClip(keepingOverscroll: false)
        completion?(false)
        clipDidChange()
    }

    private func clipScroll(to y: CGFloat, animated: Bool, timingFunction: CAMediaTimingFunctionName = .spring, duration: Double = 0.35, completion: @escaping (Bool) -> Void = { _ in }) {
        if animated, y == destinationY {
            scrollCompletion = completion
            return
        }
        scrollAnimationId &+= 1
        let animationId = scrollAnimationId
        scrollCompletion = completion
        destinationY = y
        let minimum: CGFloat = 0
        if animated, y >= minimum, let surface {
            let current = clipY
            let start: CGFloat? = abs(current - y) <= frame.height ? nil : (current < y ? y - frame.height : y + frame.height)
            let curve: CAMediaTimingFunctionName = start == nil ? timingFunction : .spring
            if let start {
                clipY = start
            }
            surface.surfaceAnimate(distance: max(0, constrain(y) - minimumY), from: start.map { max(0, constrain($0) - minimumY) }, duration: start == nil ? duration : 0.35, timing: curve, completion: { [weak self] completed in
                guard let self, self.scrollAnimationId == animationId else { return }
                self.destinationY = nil
                if completed {
                    self.clipY = min(y, self.maximumY)
                    self.presentClip()
                }
                let completion = self.scrollCompletion
                self.scrollCompletion = nil
                let landed = completed && abs(self.clipY - y) <= 0.5
                completion?(landed)
                self.clipDidChange()
            })
            clipDidChange()
        } else {
            let completion = scrollCompletion
            scrollCompletion = nil
            destinationY = nil
            updateBounds(to: max(y, minimum))
            completion?(true)
        }
    }

    private func cancelScrolling() {
        if let destinationY {
            updateBounds(to: destinationY, cancel: true)
        }
    }

    func surfaceLiveScroll(started: Bool) {
        if let bridge = positionEngine {
            if started {
                guard !liveScrolling else { return }
                liveScrolling = true
                bridge.inputBegan(.trackpad)
            } else if liveScrolling {
                liveScrolling = false
                bridge.inputEnded(.trackpad)
                scrollDidEndLiveScrolling?()
            }
            return
        }
        if started {
            focusAnchor = nil
            guard !liveScrolling else { return }
            cancelScrolling()
            liveScrolling = true
        } else if liveScrolling {
            liveScrolling = false
            scrollDidEndLiveScrolling?()
        }
    }

    func addScroll(listener: TableScrollListener) {
        guard !scrollListeners.contains(where: { $0 === listener }) else { return }
        scrollListeners.append(listener)
        listenerStates[ObjectIdentifier(listener)] = (true, NSMakeRange(NSNotFound, 0))
    }

    func removeScroll(listener: TableScrollListener) {
        scrollListeners.removeAll { $0 === listener }
        listenerStates.removeValue(forKey: ObjectIdentifier(listener))
    }

    func setScrollHandler(_ handler: @escaping (ScrollPosition) -> Void) {
        scrollHandler = handler
    }

    func historyScrollPosition(_ visibleRange: NSRange) -> (current: ScrollPosition, previous: ScrollPosition) {
        let bounds = clipBounds
        let rect = NSMakeRect(bounds.minX, bounds.maxY, frame.width, documentHeight)
        var direction = currentpos.direction
        if currentpos.rect.minY > rect.minY {
            direction = .top
        } else if currentpos.rect.minY < rect.minY {
            direction = .bottom
        }
        let next = ScrollPosition(rect, direction, visibleRange)
        let previous = currentpos
        currentpos = next
        return (next, previous)
    }

    private func resetScroll(_ visibleRange: NSRange = NSMakeRange(NSNotFound, 0)) {
        let bounds = clipBounds
        currentpos = ScrollPosition(NSMakeRect(bounds.minX, bounds.maxY, frame.width, documentHeight), .none, visibleRange)
    }

    private func resetScrollNotifies() {
        previousScroll = nil
        resetScroll()
    }

    func notifyScrollHandlers() {
        let scroll = scrollPosition(visibleRows()).current
        for listener in scrollListeners {
            listener.handler(scroll)
        }
    }

    private func scrollDidChangedBounds() {
        guard let scrollDidUpdate else { return }
        let position = ScrollPosition(NSMakeRect(0, clipY, frame.width, documentHeight), .none, NSMakeRange(0, 0))
        scrollDidUpdate(position)
    }

    private func updateScroll() {
        var isNextCallLocked: Bool {
            if let beginPendingTime, CFAbsoluteTimeGetCurrent() - beginPendingTime < 0.05 {
                return true
            }
            beginPendingTime = CFAbsoluteTimeGetCurrent()
            return false
        }
        let reqCount = count / 6
        appliedScrollPending = false
        let visible = visibleRows()
        let crossing = surface?.surfaceLayoutGeneration.map {
            ScrollCrossing(rows: visible, layout: $0, size: frame.size, document: documentHeight, moving: mergingTransition != nil || isAnimateScrolling)
        }
        if let crossing, crossing == scrollCrossing {
            surface?.surfaceDidScrollWithinRows()
        } else {
            scrollCrossing = crossing
            surface?.surfaceDidChange()
        }
        let scroll = scrollPosition(visible)
        if mergingTransition == nil, !isAnimateScrolling {
            let range = scroll.current.visibleRows
            if range.location == NSNotFound {
                return
            }
            if scroll.current.rect != previousScroll?.rect {
                switch scroll.current.direction {
                case .top:
                    if range.location <= reqCount {
                        if !isNextCallLocked {
                            scrollHandler(scroll.current)
                        }
                        previousScroll = scroll.current
                    }
                case .bottom:
                    if count - (range.location + range.length) <= reqCount {
                        if !isNextCallLocked {
                            scrollHandler(scroll.current)
                        }
                        previousScroll = scroll.current
                    }
                case .none:
                    if !isNextCallLocked {
                        scrollHandler(scroll.current)
                    }
                    previousScroll = scroll.current
                }
            }
        }
        for listener in scrollListeners {
            let id = ObjectIdentifier(listener)
            let state = listenerStates[id] ?? (true, NSMakeRange(NSNotFound, 0))
            if !listener.dispatchWhenVisibleRangeUpdated || state.first || !NSEqualRanges(scroll.current.visibleRows, state.range) {
                listener.handler(scroll.current)
                listenerStates[id] = (false, scroll.current.visibleRows)
            }
        }
    }

    func updateStickInset(_ inset: CGFloat, animated: Bool) {
        (surface as? ChatLoomHistoryListHost)?.updateStickInset(inset, animated: animated)
    }

    func historyScrollUp(offset: CGFloat) {
        positionEngine?.inputStep(.keyboard, settleAfter: 0.4)
        let baseY = destinationY ?? clipY
        clipScroll(to: min(baseY + offset, clipBounds.maxY), animated: true, timingFunction: .linear, duration: 0.35)
    }

    func historyScrollDown(offset: CGFloat) {
        positionEngine?.inputStep(.keyboard, settleAfter: 0.4)
        let baseY = destinationY ?? clipY
        clipScroll(to: max(baseY - offset, 0), animated: true, timingFunction: .linear, duration: 0.35)
    }

    func scrollRowToVisible(_ row: Int) {
        guard row >= 0, row < count else { return }
        if let bridge = positionEngine {
            let key = bridge.key(list[row])
            submitEngine(bridge.makeIntent(.reveal(key, animated: false)))
            return
        }
        let rect = rectOf(index: row)
        let lower = clipY
        let upper = clipY + frame.height - contentInsets.top
        if rect.minY < lower {
            updateBounds(to: rect.minY)
        } else if rect.maxY > upper {
            updateBounds(to: rect.maxY - (frame.height - contentInsets.top))
        }
    }

    private var focusAnchor: AnyHashable?

    private func keepFocusAnchor(_ visibleItems: [(HostedRowItem, CGFloat, CGFloat)]) -> Bool {
        guard let focusAnchor, let visible = visibleItems.first(where: { $0.0.stableId == focusAnchor }),
              let item = item(stableId: focusAnchor) else { return false }
        let rect = rectOf(item: item)
        updateBounds(to: rect.minY - (frame.height - visible.1) + rect.height)
        return true
    }

    func saveScrollState(_ visibleItems: [(HostedRowItem, CGFloat, CGFloat)]) {
        guard positionEngine == nil else { return }
        guard !visibleItems.isEmpty else { return }
        if keepFocusAnchor(visibleItems) { return }
        for i in stride(from: visibleItems.count - 1, to: -1, by: -1) {
            let visible = visibleItems[i]
            guard let item = item(stableId: visible.0.stableId) else { continue }
            let rect = rectOf(item: item)
            if let view = viewNecessary(at: i), view.isInsertionAnimated {
                break
            }
            let y = rect.minY - (frame.height - visible.1) + rect.height
            updateBounds(to: y)
            break
        }
    }

    private var motionRange: NSRange {
        visibleRows(frame.height)
    }

    private var motionAnchor: AnyHashable?

    private func beginMotion(removing: Set<AnyHashable> = [], capture: Bool = true, reshaping: Set<AnyHashable> = []) {
        motionAnchor = nil
        CATransaction.begin()
        surface?.surfaceBeginMotion(list, range: capture ? motionRange : NSRange(location: 0, length: 0), removing: removing, reshaping: capture ? reshaping : [])
    }

    private func endMotion(_ motion: ChatLoomHistoryMotion, then follow: (() -> Void)? = nil) {
        var motion = motion
        motion.anchor = motion.anchor ?? motionAnchor
        motionAnchor = nil
        surface?.surfaceEndMotion(motion, items: list, range: motionRange)
        follow?()
        CATransaction.commit()
    }

    private func withMotion(_ enabled: Bool, _ motion: ChatLoomHistoryMotion, _ body: () -> Void) {
        guard enabled else {
            body()
            return
        }
        beginMotion()
        body()
        endMotion(motion)
    }

    func historyNoteHeight(row: Int, animated: Bool) {
        guard row >= 0, row < count else { return }
        coordinated {
            guard row < self.count else { return }
            self.withMotion(animated && !self.instantRowGeometry, ChatLoomHistoryMotion(slides: true, resizes: true)) {
                self.applyNoteHeight(row: row, animated: animated)
            }
        }
    }

    private func startsWithSentPrompt(_ transition: ChatHistoryTransition) -> Bool {
        guard liftsSentPrompts, promptRole != nil, transition.animated, case .none(.some) = transition.state else {
            return false
        }
        return true
    }

    func noteStructuralHeight(of item: HostedRowItem, redraw: () -> Void) {
        guard let row = index(of: item) else {
            redraw()
            return
        }
        coordinated {
            guard row < self.count else {
                redraw()
                return
            }
            self.withMotion(!self.liveScrolling, ChatLoomHistoryMotion(slides: true, resizes: true, clips: [item.stableId])) {
                self.applyNoteHeight(row: row, animated: true)
                redraw()
            }
        }
    }

    private func applyNoteHeight(row: Int, animated: Bool) {
        invalidateGeometry()
        let item = self.item(at: row)
        let height = ChatLoomHistoryModel.rowHeight(item)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: ChatLoomHistoryModel.duration, curve: .easeOut) : .immediate
        let view = surface?.surfaceRowView(for: item, interactive: false)
        noteInstantContent(item, view: view, animated: animated)
        if let view {
            view.set(item: item, animated: animated)
            view.updateLayout(size: NSMakeSize(frame.width, height), transition: transition)
            settleInstantFrame(view, size: NSMakeSize(frame.width, height))
        }
        if positionEngine != nil {
            presentEngine(cause: .history, animated: animated, locations: [item.stableId: .end])
            return
        }
        present(animated: animated)
    }

    func noteHeightOfRowWithVerticalAnimation(_ row: Int) {
        guard row >= 0, row < count else { return }
        if positionEngine != nil {
            withMotion(true, ChatLoomHistoryMotion(slides: true)) {
                invalidateGeometry()
                presentEngine(cause: .insets, animated: true, locations: [list[row].stableId: .start])
            }
            return
        }
        withMotion(true, ChatLoomHistoryMotion(slides: true)) {
            invalidateGeometry()
            present(animated: false)
        }
    }

    func reloadData(row: Int, animated: Bool) {
        reloadRow(row, animated: animated, presentAsNew: false)
    }

    func reloadRow(_ row: Int, animated: Bool = false, presentAsNew: Bool = false) {
        guard row >= 0, row < count else { return }
        if instantRowGeometry {
            let item = list[row]
            let view = surface?.surfaceRowView(for: item, interactive: false)
            let replaced = view.map { presentAsNew || !$0.isKind(of: item.viewClass()) } ?? false
            let fades = replaced && animated && visibleRows().contains(row)
            withMotion(fades, ChatLoomHistoryMotion(fadeIn: [item.stableId])) {
                applyReload(row, animated: animated, presentAsNew: presentAsNew)
            }
            return
        }
        withMotion(animated && visibleRows().contains(row), ChatLoomHistoryMotion(slides: true, resizes: true)) {
            applyReload(row, animated: animated, presentAsNew: presentAsNew)
        }
    }

    private func applyReload(_ row: Int, animated: Bool, presentAsNew: Bool) {
        guard let item = optionalItem(at: row) else { return }
        invalidateGeometry()
        let current = surface?.surfaceRowView(for: item, interactive: false)
        if let view = current, view.isKind(of: item.viewClass()), !presentAsNew {
            let size = NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item))
            let animated = (animated || view.layer?.animation(forKey: "position") != nil) && view.canAnimateUpdate(item)
            noteInstantContent(item, view: view, animated: animated)
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: ChatLoomHistoryModel.duration, curve: .easeOut) : .immediate
            view.set(item: item, animated: animated)
            view.updateLayout(size: size, transition: transition)
            settleInstantFrame(view, size: size)
        } else {
            if current == nil {
                noteInstantContent(item, view: nil, animated: false)
            }
            surface?.surfaceReload(item)
        }
        if positionEngine != nil {
            presentEngine(cause: .history, animated: animated && visibleRows().contains(row), locations: [item.stableId: .whole])
            return
        }
        present(animated: animated && visibleRows().contains(row))
    }

    func reloadData() {
        guard !list.isEmpty else { return }
        for item in list {
            _ = item.makeSize(frame.width)
        }
        invalidateGeometry()
        var reloads: [HostedRowItem] = []
        for item in list {
            let view = surface?.surfaceRowView(for: item, interactive: false)
            if let view, view.isKind(of: item.viewClass()) {
                let size = NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item))
                let animated = view.layer?.animation(forKey: "position") != nil && view.canAnimateUpdate(item)
                noteInstantContent(item, view: view, animated: animated)
                view.set(item: item, animated: animated)
                view.updateLayout(size: size, transition: animated ? .animated(duration: ChatLoomHistoryModel.duration, curve: .easeOut) : .immediate)
                settleInstantFrame(view, size: size)
            } else {
                if view == nil {
                    noteInstantContent(item, view: nil, animated: false)
                }
                reloads.append(item)
            }
        }
        if !reloads.isEmpty {
            surface?.surfaceReload(items: reloads)
        }
        if positionEngine != nil {
            presentEngine(cause: .theme, animated: false, locations: reflowLocations())
            return
        }
        present(animated: false)
    }

    private func reflowLocations() -> [AnyHashable: ChangeLocation] {
        var locations: [AnyHashable: ChangeLocation] = [:]
        locations.reserveCapacity(list.count)
        for item in list {
            locations[item.stableId] = .reflow
        }
        return locations
    }

    func frameDidChange(from old: NSSize, visible: [(HostedRowItem, CGFloat, CGFloat)]) {
        surface?.surfaceLayout(frame: container.frame, insets: contentInsets)
        let size = frame.size
        if positionEngine != nil {
            if old.width != size.width, size.width > 0, size.height > 0 {
                remeasure(visibleRows(), oldWidth: old.width)
            }
            if size.width > 0, size.height > 0 {
                presentEngine(cause: old.width != size.width ? .width : .insets, animated: false, locations: reflowLocations())
            }
            if old.width != size.width, size.width > 0, !container.inLiveResize {
                scheduleStaleRowsLayout()
            }
            updateEmptyFrame()
            return
        }
        let pinnedToBottom = isAtBottom
        if size.width > 0 || size.height > 0 {
            if old.width != size.width, size.width > 0, size.height > 0 {
                layoutIfNeeded(with: visibleRows(), oldWidth: old.width)
            }
        }
        presentClip()
        if old.width != size.width, size.width > 0, size.height > 0, !(container.inLiveResize && pinnedToBottom) {
            saveScrollState(visible)
        }
        if old.width != size.width, size.width > 0, !container.inLiveResize {
            scheduleStaleRowsLayout()
        }
        updateEmptyFrame()
    }

    private func layoutIfNeeded(with range: NSRange, oldWidth: CGFloat) {
        let visibleItems = self.visibleItems()
        var changed = false
        for i in range.min ..< min(range.max, list.count) {
            let item = list[i]
            let before = ChatLoomHistoryModel.rowHeight(item)
            let updated = item.makeSize(frame.width, oldWidth: oldWidth)
            let after = ChatLoomHistoryModel.rowHeight(item)
            if (before != after && updated) || item.instantlyResize || container.inLiveResize {
                changed = true
                if let view = surface?.surfaceRowView(for: item, interactive: false) {
                    view.set(item: item, animated: false)
                    view.updateLayout(size: NSMakeSize(frame.width, after), transition: .immediate)
                }
            } else if oldWidth != frame.width, let view = surface?.surfaceRowView(for: item, interactive: false) {
                view.setFrameSize(NSSize(width: frame.width, height: after))
                view.updateLayout(size: view.frame.size, transition: .immediate)
            }
        }
        if changed {
            invalidateGeometry()
            present(animated: false)
        }
        if !container.inLiveResize && oldWidth != 0 {
            saveScrollState(visibleItems)
        }
        let position = scrollPosition().current
        for listener in scrollListeners {
            listener.handler(position)
        }
    }

    private func remeasure(_ range: NSRange, oldWidth: CGFloat) {
        var changed = false
        for i in range.min ..< min(range.max, list.count) {
            let item = list[i]
            let before = ChatLoomHistoryModel.rowHeight(item)
            let updated = item.makeSize(frame.width, oldWidth: oldWidth)
            let after = ChatLoomHistoryModel.rowHeight(item)
            if (before != after && updated) || item.instantlyResize || container.inLiveResize {
                changed = true
                if let view = surface?.surfaceRowView(for: item, interactive: false) {
                    view.set(item: item, animated: false)
                    view.updateLayout(size: NSMakeSize(frame.width, after), transition: .immediate)
                }
            } else if oldWidth != frame.width, let view = surface?.surfaceRowView(for: item, interactive: false) {
                view.setFrameSize(NSSize(width: frame.width, height: after))
                view.updateLayout(size: view.frame.size, transition: .immediate)
            }
        }
        if changed {
            invalidateGeometry()
        }
    }

    var scheduleStaleLayout: (DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: $0) }

    private func scheduleStaleRowsLayout() {
        staleRowsLayout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.staleRowsLayout = nil
            self?.layoutStaleRows()
        }
        staleRowsLayout = work
        scheduleStaleLayout(work)
    }

    private func layoutStaleRows() {
        let width = frame.width
        guard width > 0, !container.inLiveResize else { return }
        let stale = list.indices.filter { list[$0].oldWidth > 0 && list[$0].oldWidth != width }
        guard !stale.isEmpty else { return }
        let visibleItems = self.visibleItems()
        for index in stale {
            let item = list[index]
            _ = item.makeSize(width, oldWidth: item.oldWidth)
            if let view = surface?.surfaceRowView(for: item, interactive: false) {
                view.set(item: item, animated: false)
                view.updateLayout(size: NSMakeSize(width, ChatLoomHistoryModel.rowHeight(item)), transition: .immediate)
            }
        }
        invalidateGeometry()
        if positionEngine != nil {
            presentEngine(cause: .width, animated: false, locations: reflowLocations())
        } else {
            present(animated: false)
            saveScrollState(visibleItems)
        }
        notifyMeasurementCompleted(at: width)
    }

    weak var measurementObserver: ChatHistoryMeasurementObserver?

    private func notifyMeasurementCompleted(at width: CGFloat) {
        guard width > 0, width == frame.width, !list.isEmpty else { return }
        surface?.surfaceDidMeasure(width: width)
        measurementObserver?.completed(width)
    }

    func resumeStaleRowsLayout() {
        scheduleStaleRowsLayout()
    }

    func layoutItemsAfterLiveResize() {
        let width = frame.width
        let visibleItems = self.visibleItems()
        for item in list {
            _ = item.makeSize(width, oldWidth: item.width)
            if let view = surface?.surfaceRowView(for: item, interactive: false) {
                view.set(item: item, animated: false)
                view.updateLayout(size: NSMakeSize(width, ChatLoomHistoryModel.rowHeight(item)), transition: .immediate)
            }
        }
        invalidateGeometry()
        if positionEngine != nil {
            presentEngine(cause: .width, animated: false, locations: reflowLocations())
        } else {
            present(animated: false)
            saveScrollState(visibleItems)
        }
        notifyMeasurementCompleted(at: width)
    }

    func historyUpdateEmpties(animated: Bool) {
        guard let emptyItem else { return }
        let surfaceView = surface?.surfaceView
        if isEmpty {
            if let current = emptyView, !current.isKind(of: emptyItem.viewClass()) || current.item != emptyItem {
                current.removeFromSuperview()
                emptyView = nil
            }
            if emptyView == nil, let cls = emptyItem.viewClass() as? HostedRowView.Type {
                let view = cls.init(frame: container.bounds)
                if animated {
                    view.layer?.animateAlpha(from: 0, to: 1, duration: ChatLoomHistoryModel.duration)
                }
                emptyView = view
            }
            guard let emptyView else { return }
            if emptyView.superview == nil {
                container.addSubview(emptyView)
            }
            updateEmptyFrame()
            if animated {
                emptyView.layer?.animatePosition(from: emptyView.frame.origin.offsetBy(dx: 0, dy: 25), to: emptyView.frame.origin)
            }
            emptyView.set(item: emptyItem)
            emptyView.needsLayout = true
            surfaceView?._change(opacity: 0, animated: animated)
        } else {
            if let emptyView {
                self.emptyView = nil
                if animated {
                    emptyView.layer?.animateAlpha(from: 1, to: 0, duration: ChatLoomHistoryModel.duration, removeOnCompletion: false, completion: { [weak emptyView] _ in
                        emptyView?.removeFromSuperview()
                    })
                    emptyView.layer?.animatePosition(from: emptyView.frame.origin, to: emptyView.frame.origin.offsetBy(dx: 0, dy: 25), removeOnCompletion: false)
                } else {
                    emptyView.removeFromSuperview()
                }
            }
            surfaceView?._change(opacity: 1, animated: animated)
        }
    }

    private func updateEmptyFrame() {
        guard let emptyView, let superview = container.superview else { return }
        emptyView.frame = container.bounds
        emptyView.centerX(y: superview.frame.height - emptyView.frame.height)
    }

    func historyMerge(_ transition: ChatHistoryTransition, appearAnimated: Bool) -> Bool {
        var result = false
        coordinated {
            result = self.applyMerge(transition, appearAnimated: appearAnimated)
        }
        return result
    }

    func mergeOpening(_ transition: ChatHistoryTransition, appearAnimated: Bool, id: AnyHashable, offset: CGFloat, remainder: Bool = false) {
        coordinated {
            if let bridge = self.positionEngine {
                _ = self.applyEngineMerge(transition, appearAnimated: appearAnimated, opening: (id, offset), remainder: remainder, bridge: bridge)
            } else {
                _ = self.applyMerge(transition, appearAnimated: appearAnimated, opening: (id, offset))
            }
        }
    }

    private func applyMerge(_ transition: ChatHistoryTransition, appearAnimated: Bool, opening: (id: AnyHashable, offset: CGFloat)? = nil) -> Bool {
        if let bridge = positionEngine {
            return applyEngineMerge(transition, appearAnimated: appearAnimated, opening: opening, remainder: false, bridge: bridge)
        }
        if processed.contains(where: { $0.value === transition }) {
            return false
        }
        processed.append(WeakReference(value: transition))
        if processed.count > 32 {
            processed.removeFirst(processed.count - 32)
        }
        if transition.isEmpty, lastAppliedScroll == transition.state {
            return false
        }
        lastAppliedScroll = transition.state
        assertOnMainThread()

        let outer = mergingTransition
        mergingTransition = transition
        defer { mergingTransition = outer }

        let deleted = transition.deleted
        let updated = transition.updated

        if case .saveVisible = transition.state {
            cancelScrolling()
        }
        resetScrollNotifies()

        let oldEmpty = isEmpty
        let documentOffset = self.documentOffset
        let visibleItems = self.visibleItems()
        let visibleRange = visibleRows()
        let animatesRows = !first && opening == nil && !transition.isPartOfTransition
        let hasAnimationInterface: Bool
        if case .none(.some) = transition.state {
            hasAnimationInterface = true
        } else {
            hasAnimationInterface = false
        }
        let resizeAnchor = animatesRows ? self.resizeAnchor(for: transition) : nil

        func deletionAnimates(_ rdx: Int) -> Bool {
            if !animatesRows || instantRowGeometry {
                return false
            }
            if case let .none(interface) = transition.state, interface != nil {
                return visibleRange.indexIn(rdx) || !transition.animateVisibleOnly
            }
            return transition.animated && (visibleRange.indexIn(rdx) || !transition.animateVisibleOnly)
        }

        var motion = ChatLoomHistoryMotion()
        var fadingOut = Set<AnyHashable>()
        for rdx in deleted where rdx < list.count && deletionAnimates(rdx) && list[rdx].animatable {
            fadingOut.insert(list[rdx].stableId)
        }
        beginMotion(removing: fadingOut, capture: animatesRows && !instantRowGeometry && !transition.isEmpty && (transition.animated || hasAnimationInterface || !updated.isEmpty),
                    reshaping: Set(updated.map { $0.1.stableId }))

        let structural = !deleted.isEmpty || !transition.inserted.isEmpty || !ChatHistoryUpdateProbe.allowsSparsePublication
        if structural {
            for item in list {
                item._index = nil
            }
        }

        var inserted: [HostedRowItem] = []
        var removed: [(Int, HostedRowItem)] = []

        for rdx in deleted.reversed() {
            guard rdx < list.count else { continue }
            let animates = deletionAnimates(rdx)
            if animates {
                motion.slides = true
                if list[rdx].animatable {
                    motion.fadeOut.insert(list[rdx].stableId)
                }
            }
            if rdx < visibleRange.location {
                removed.append((rdx, list[rdx]))
            }
            let item = list.remove(at: rdx)
            listhash[item.stableId] = nil
            item._index = nil
        }
        if structural {
            for (i, item) in list.enumerated() {
                item._index = i
            }
        }

        if list.isEmpty, !transition.inserted.isEmpty {
            let count = transition.inserted.count
            list.reserveCapacity(count)
            inserted.reserveCapacity(count)
        }
        for (idx, item) in transition.inserted {
            let animates: Bool
            if !animatesRows || instantRowGeometry {
                animates = false
            } else if hasAnimationInterface {
                animates = false
            } else {
                animates = transition.animated && (visibleRange.indexIn(idx) || visibleRange.isNone || !transition.animateVisibleOnly)
            }
            if animates && item.animatable {
                motion.slides = true
                motion.fadeIn.insert(item.stableId)
            }
            if animatesRows, instantRowGeometry, transition.animated, item.animatable {
                instantFadeIn.insert(item.stableId)
            }
            insert(item, at: idx)
            if item.animatable {
                inserted.append(item)
            }
        }
        if structural {
            for (i, item) in list.enumerated() {
                item._index = i
            }
        }
        invalidateGeometry()

        let state = transition.state

        func saveVisible(_ side: TableSavingSide) {
            cancelScrolling()
            if keepFocusAnchor(visibleItems) { return }
            var aroundIndex: AnyHashable?
            let strideTo: StrideTo<Int>
            switch side {
            case .lower:
                strideTo = stride(from: 0, to: visibleItems.count, by: 1)
            case .upper:
                strideTo = stride(from: visibleItems.count - 1, to: -1, by: -1)
            case let .aroundIndex(index):
                aroundIndex = index
                strideTo = stride(from: 0, to: visibleItems.count, by: 1)
            }
            for i in strideTo {
                let visible = visibleItems[i]
                if let aroundIndex, aroundIndex != visible.0.stableId {
                    continue
                }
                guard let item = findItem(visible.0.stableId) else { continue }
                if !item.canBeAnchor {
                    continue
                }
                let rect = rectOf(item: item)
                if let view = viewNecessary(at: i), view.isInsertionAnimated {
                    break
                }
                let y = rect.minY - (frame.height - visible.1) + rect.height
                updateBounds(to: y, cancel: true)
                break
            }
        }

        var nonAnimatedItems: [(Int, HostedRowItem)] = []
        var animatedItems: [(Int, HostedRowItem)] = []
        var resizeItems: [(Int, HostedRowItem, Bool)] = []
        for (index, item) in updated {
            var animated = visibleRange.indexIn(index) || !transition.animateVisibleOnly
            if case .saveVisible = state {
                animated = transition.animated
            } else if case .none(nil) = state {
                animated = transition.animated
            }
            animated = animated && animatesRows
            if let resizeAnchor, resizeAnchor.stableId == item.stableId {
                if resizeAnchor.animated {
                    resizeItems.append((index, item, true))
                    continue
                }
                animated = false
            }
            if let resizeAnchor, !instantRowGeometry {
                resizeItems.append((index, item, resizeAnchor.animated && animated))
            } else if animated {
                animatedItems.append((index, item))
            } else {
                nonAnimatedItems.append((index, item))
            }
        }

        var morphable = Set<AnyHashable>()
        for (_, item, animated) in resizeItems where animated && morphs(item) {
            morphable.insert(item.stableId)
        }
        for (_, item) in animatedItems where morphs(item) {
            morphable.insert(item.stableId)
        }

        var appearing = Set<ObjectIdentifier>()
        var insertSignal = motion.fadeIn
        for item in inserted {
            let index = item.index
            var accept = true
            let current: HostedRowItem?
            if let candidate = removed.first(where: { $0.0 == index })?.1 {
                current = candidate
            } else if let candidate = updated.first(where: { $0.0 == index })?.1 {
                current = candidate
            } else {
                current = nil
            }
            if let current, object_getClassName(current) == object_getClassName(item) {
                accept = false
            }
            if hasAnimationInterface {
                accept = false
            }
            let appears = animatesRows && appearAnimated && accept && !deleted.contains(index)
            if appears {
                appearing.insert(ObjectIdentifier(item))
                insertSignal.insert(item.stableId)
            }
            if animatesRows, hasAnimationInterface, !oldEmpty {
                insertSignal.insert(item.stableId)
            }
        }

        let hold: (item: HostedRowItem, rowTop: CGFloat)?
        if let opening, let item = item(stableId: opening.id) {
            let leadingEdge = rectOf(item: item).maxY
            clipY = constrain(leadingEdge - frame.height + opening.offset)
            hold = (item, clipY + frame.height - leadingEdge)
        } else {
            hold = presentationHold(around: visibleItems)
        }
        present(animated: false, hold: hold, inserted: insertSignal)

        for item in inserted {
            let appears = appearing.contains(ObjectIdentifier(item))
            surface?.surfaceRowView(for: item, interactive: false)?.onInsert(animatesRows && !instantRowGeometry ? .effectFade : .none, appearAnimated: appears)
        }

        switch state {
        case .none:
            break
        case .bottom, .top, .center, .up, .down, .upOffset:
            scrollHistory(to: state, previousDocumentOffset: documentOffset)
        case let .saveVisible(side, animated):
            if opening != nil { break }
            if case .aroundIndex = side, !animated {
                break
            }
            saveVisible(side)
        case .animate:
            break
        }

        if structural {
            listhash.removeAll(keepingCapacity: true)
            for item in list {
                listhash[item.stableId] = item
            }
        }

        let visibleNow = self.visibleItems()
        for (index, item) in nonAnimatedItems {
            replace(item: item, at: index, animated: false)
        }
        for (index, item, animated) in resizeItems {
            replace(item: item, at: index, animated: animated)
        }
        if !nonAnimatedItems.isEmpty || !resizeItems.isEmpty {
            invalidateGeometry()
            present(animated: resizeItems.contains { $0.2 }, morphing: morphable.intersection(resizeItems.map { $0.1.stableId }))
        }
        if !nonAnimatedItems.isEmpty, changeCoordinator == nil {
            switch transition.state {
            case .none, .top:
                saveScrollState(visibleNow)
            default:
                break
            }
        }
        for (index, item) in animatedItems {
            replace(item: item, at: index, animated: true)
        }
        if !animatedItems.isEmpty {
            if !instantRowGeometry {
                motion.slides = true
                motion.resizes = true
            }
            invalidateGeometry()
            present(animated: false, morphing: morphable.intersection(animatedItems.map { $0.1.stableId }))
        }
        if resizeItems.contains(where: { $0.2 }), !instantRowGeometry {
            motion.slides = true
            motion.resizes = true
        }
        motion.fadeIn.formUnion(instantFadeIn)
        instantFadeIn.removeAll()

        if animatesRows, case let .none(animation) = state, !oldEmpty, let animation {
            let result = animate(animation, documentOffset: documentOffset, added: inserted, removed: removed.map { $0.1 }, previousRange: visibleRange, motion: &motion)
            if result.isEmpty, !transition.isEmpty, clipY > 0, resizeAnchor?.hosted != false {
                saveVisible(.lower)
            }
        }

        if opening == nil, case let .saveVisible(side, animated) = state, case .aroundIndex = side, !animated {
            saveVisible(side)
        }

        if let resizeAnchor {
            apply(resizeAnchor)
        }

        if oldEmpty != isEmpty || first {
            updateEmpties(animated: !first)
        }
        first = false
        endMotion(motion)
        resetScroll(visibleRows())
        surface?.surfaceDidChange()
        clipDidChange()
        #if DEBUG
        ChatLoomHistoryListHost.trace?("didMerge \(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) | clip \(clipY) dest \(destinationY.map { "\($0)" } ?? "-") rows \(list.count) height \(frame.height) inset \(contentInsets.top)")
        #endif
        return true
    }

    private func applyEngineMerge(_ transition: ChatHistoryTransition, appearAnimated: Bool, opening: (id: AnyHashable, offset: CGFloat)?, remainder: Bool, bridge: ChatHistoryPositionBridge) -> Bool {
        if processed.contains(where: { $0.value === transition }) {
            return false
        }
        processed.append(WeakReference(value: transition))
        if processed.count > 32 {
            processed.removeFirst(processed.count - 32)
        }
        if transition.isEmpty, opening == nil, lastAppliedScroll == transition.state {
            return false
        }
        lastAppliedScroll = transition.state
        assertOnMainThread()

        let outer = mergingTransition
        mergingTransition = transition
        defer { mergingTransition = outer }

        let deleted = transition.deleted
        let updated = transition.updated
        resetScrollNotifies()

        let preSnapshot = bridge.snapshot()
        let oldEmpty = isEmpty
        let visibleRange = visibleRows()
        let opensHistory = !bridge.hasRows && !startsWithSentPrompt(transition)
        let animatesRows = !first && opening == nil && !transition.isPartOfTransition && !opensHistory
        let hasAnimationInterface: Bool
        if case .none(.some) = transition.state {
            hasAnimationInterface = true
        } else {
            hasAnimationInterface = false
        }
        let rowsAnimate = animatesRows && !instantRowGeometry && (transition.animated || hasAnimationInterface)
        let previousChangeRows = changeCache.sync(list)
        var visibleIds = Set<AnyHashable>()
        for index in visibleRange.min ..< visibleRange.max where index >= 0 && index < list.count {
            visibleIds.insert(list[index].stableId)
        }
        let changeViewport = HistoryChangeViewport(visible: visibleIds, following: followsLiveEdge, containsNewest: changeCache.containsNewest)

        func deletionAnimates(_ rdx: Int) -> Bool {
            guard rowsAnimate else { return false }
            return visibleRange.indexIn(rdx) || !transition.animateVisibleOnly
        }

        var fadingOut = Set<AnyHashable>()
        for rdx in deleted where rdx < list.count && deletionAnimates(rdx) && list[rdx].animatable {
            fadingOut.insert(list[rdx].stableId)
        }
        beginMotion(removing: fadingOut, capture: animatesRows && !instantRowGeometry && !transition.isEmpty, reshaping: Set(updated.map { $0.1.stableId }))

        let scale = bridge.scale
        var locations: [AnyHashable: ChangeLocation] = [:]
        for (_, item) in updated {
            guard let previous = self.item(stableId: item.stableId), let anchor = item.resizeAnchor(previous: previous) else { continue }
            locations[item.stableId] = ChatHistoryPositionBridge.location(anchor, oldHeight: ChatLoomHistoryModel.rowHeight(previous), scale: scale)
        }

        let structural = !deleted.isEmpty || !transition.inserted.isEmpty || !ChatHistoryUpdateProbe.allowsSparsePublication
        if structural {
            for item in list {
                item._index = nil
            }
        }

        var inserted: [HostedRowItem] = []
        var removedBefore: [(Int, HostedRowItem)] = []
        var instantFades = Set<AnyHashable>()
        var insertedItems: [HostedRowItem] = []
        var insertSignal = Set<AnyHashable>()
        for rdx in deleted.reversed() {
            guard rdx < list.count else { continue }
            removedBefore.append((rdx, list[rdx]))
            let item = list.remove(at: rdx)
            changeCache.remove(at: rdx)
            listhash[item.stableId] = nil
            item._index = nil
        }
        if structural {
            for (i, item) in list.enumerated() {
                item._index = i
            }
        }
        if list.isEmpty, !transition.inserted.isEmpty {
            list.reserveCapacity(transition.inserted.count)
            inserted.reserveCapacity(transition.inserted.count)
        }
        for (idx, item) in transition.inserted {
            let animates = rowsAnimate && !hasAnimationInterface && (visibleRange.indexIn(idx) || visibleRange.isNone || !transition.animateVisibleOnly)
            if animates && item.animatable {
                insertSignal.insert(item.stableId)
            }
            if animatesRows, instantRowGeometry, transition.animated, item.animatable {
                instantFades.insert(item.stableId)
            }
            insert(item, at: idx)
            changeCache.insert(item, at: idx)
            insertedItems.append(item)
            if item.animatable {
                inserted.append(item)
            }
        }
        if structural {
            for (i, item) in list.enumerated() {
                item._index = i
            }
        }
        invalidateGeometry()

        var morphable = Set<AnyHashable>()
        var replacements: [(Int, HostedRowItem, Bool)] = []
        for (index, item) in updated {
            var animated = visibleRange.indexIn(index) || !transition.animateVisibleOnly
            switch transition.state {
            case .saveVisible, .none(nil):
                animated = transition.animated
            default:
                break
            }
            animated = animated && animatesRows
            if animated, let previous = self.item(stableId: item.stableId), surface?.surfaceRowView(for: previous, interactive: false) == nil, surface?.surfaceIsRealized(previous) != true {
                animated = false
            }
            if animated, morphs(item) {
                morphable.insert(item.stableId)
            }
            replacements.append((index, item, animated))
        }
        for (index, item, animated) in replacements {
            replace(item: item, at: index, animated: animated)
        }

        var appearing = Set<ObjectIdentifier>()
        for item in inserted {
            let index = item.index
            var accept = true
            let current: HostedRowItem?
            if let candidate = removedBefore.first(where: { $0.0 == index })?.1 {
                current = candidate
            } else if let candidate = updated.first(where: { $0.0 == index })?.1 {
                current = candidate
            } else {
                current = nil
            }
            if let current, object_getClassName(current) == object_getClassName(item) {
                accept = false
            }
            if hasAnimationInterface {
                accept = false
            }
            let appears = animatesRows && appearAnimated && accept && !deleted.contains(index)
            if appears {
                appearing.insert(ObjectIdentifier(item))
                insertSignal.insert(item.stableId)
            }
            if animatesRows, hasAnimationInterface, !oldEmpty {
                insertSignal.insert(item.stableId)
            }
        }

        if structural {
            listhash.removeAll(keepingCapacity: true)
            for item in list {
                listhash[item.stableId] = item
            }
        }

        var intents: [Intent] = []
        if let opening {
            if !remainder, let intent = bridge.openingIntent(id: opening.id, offsetBelowTop: opening.offset - contentInsets.top) {
                intents.append(intent)
            }
        } else if !bridge.answersWindowRequest(transition.state), let intent = bridge.intent(for: transition.state, opening: opensHistory) {
            intents.append(intent)
        }
        if opensHistory, intents.isEmpty, !list.isEmpty, let intent = bridge.openingTargetIntent(in: list) {
            intents.append(intent)
        }
        if opensHistory, !intents.isEmpty {
            bridge.openingTarget = nil
        }
        if opensHistory, intents.isEmpty, !list.isEmpty {
            intents.append(bridge.defaultOpening())
        }
        #if DEBUG || LOOM_BENCH
        if ChatHistoryPositionBridge.traces {
            ChatHistoryTrace.log("engine.merge state=\(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) animated=\(transition.animated) opening=\(opening.map { "\($0.id)" } ?? "-") remainder=\(remainder) opens=\(opensHistory) intents=\(intents.map { $0.kind }) updated=\(transition.updated.prefix(6).map { "\($0.1.stableId)" }) prompt=\(promptRole == nil ? "no" : "yes")")
        }
        if ChatHistoryTrace.enabled, LoomView.glideActive {
            ChatHistoryTrace.log("merge during glide state=\(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) animated=\(transition.animated) anchor=\(intents.map { $0.kind }) opening=\(opening.map { "\($0.id)" } ?? "-") remainder=\(remainder)")
        }
        #endif
        if intents.isEmpty, !opensHistory, opening == nil, let promptRole, let intent = bridge.promptIntent(inserted: insertedItems, role: promptRole, liftsSentPrompts: liftsSentPrompts) {
            intents.append(intent)
        }
        let cause: TransactionCause
        if opensHistory || (opening != nil && !remainder) {
            cause = .opening
        } else if remainder {
            cause = .remainder
        } else {
            cause = .history
        }
        let historyChanges = HistoryChangeClassifier.classify(previous: previousChangeRows, next: changeCache.sync(list), viewport: changeViewport)
        let arrivalsAnimate = animatesRows && !instantRowGeometry && changeViewport.following && historyChanges.hasLiveEdgeArrivals
        let engineAnimates = rowsAnimate || arrivalsAnimate
        let changes = ChatHistoryPositionBridge.RowChanges(removed: removedBefore.map { $0.1.stableId }, inserted: insertedItems, updated: replacements.map { $0.1 })
        let decision = bridge.transact(intents: intents, cause: cause, animated: engineAnimates, locations: locations, allowArrivals: !opensHistory, snapshot: preSnapshot, changes: changes)
        let navigates = ChatLoomHistoryModel.movesContent(decision)
        if navigates {
            instantFades.removeAll()
        }
        let followHold = engineAnimates && !navigates ? bridge.followHold(for: decision) : nil
        if let followHold {
            presentForEngine(nil, hold: followHold, anchored: true, inserted: insertSignal, morphing: morphable)
        } else {
            presentForEngine(decision, hold: bridge.hold(for: decision), anchored: bridge.holdsDisplayed(decision), inserted: navigates ? [] : insertSignal, morphing: morphable)
        }
        let plan = changePlan(historyChanges, viewport: changeViewport, decision: decision, animatesRows: animatesRows, animatesChanges: rowsAnimate,
                              navigates: navigates, follows: followHold != nil, bridge: bridge)
        var motion = ChatHistoryChangeEvents.motion(plan, ghosts: fadingOut, maximumTravel: frame.height)
        motion.resizes = motion.resizes && replacements.contains { $0.2 }
        lastChanges = (historyChanges, plan)

        for item in inserted {
            let appears = !navigates && appearing.contains(ObjectIdentifier(item))
            surface?.surfaceRowView(for: item, interactive: false)?.onInsert(animatesRows && !navigates ? .effectFade : .none, appearAnimated: appears)
        }
        if !navigates {
            bridge.perform(decision)
        }

        if oldEmpty != isEmpty || first {
            updateEmpties(animated: !first)
        }
        first = false
        motion.fadeIn.formUnion(instantFades)
        endMotion(motion, then: {
            if navigates {
                bridge.perform(decision)
            }
            if followHold != nil {
                bridge.startFollow(decision)
            }
        })
        changeCache.containsNewest = positionWindow.containsNewest
        resetScroll(visibleRows())
        surface?.surfaceDidChange()
        clipDidChange()
        #if DEBUG
        ChatLoomHistoryListHost.trace?("engineMerge \(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) | mode \(decision.mode.kind) offset \(decision.offsetPx) clip \(clipY) rows \(list.count)")
        #endif
        return true
    }

    private func changePlan(_ changes: HistoryChanges<AnyHashable>, viewport: HistoryChangeViewport<AnyHashable>, decision: Decision, animatesRows: Bool,
                            animatesChanges: Bool, navigates: Bool, follows: Bool, bridge: ChatHistoryPositionBridge) -> HistoryMotionPlan<AnyHashable> {
        let range = visibleRows()
        var visibleAfter = Set<AnyHashable>()
        for index in range.min ..< range.max where index >= 0 && index < list.count {
            visibleAfter.insert(list[index].stableId)
        }
        let suppression = ChatHistoryChangeEvents.suppression(animatesRows: animatesRows, instantGeometry: instantRowGeometry, navigates: navigates, decision: decision)
        let composerGap = min(Double(bridge.bottomSpacer?.composerInset ?? 0), ChatHistoryChangeEvents.composerRise)
        let items = listhash
        let context = HistoryMotionContext<AnyHashable>(suppression: suppression, engineFollows: follows, animatesChanges: animatesChanges, composerGap: composerGap,
                                                        visibleAfter: { visibleAfter.contains($0) },
                                                        height: { id in items[id].map { Double(ChatLoomHistoryModel.rowHeight($0)) } ?? 0 })
        return HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
    }

    static func movesContent(_ decision: Decision) -> Bool {
        switch decision.navigation {
        case .start, .retarget:
            return true
        case .none, .cancel:
            return false
        }
    }

    private func presentForEngine(_ decision: Decision?, hold: (item: HostedRowItem, rowTop: CGFloat)?, anchored: Bool = false, inserted: Set<AnyHashable> = [], morphing: Set<AnyHashable> = []) {
        if anchored, let hold {
            motionAnchor = hold.item.stableId
        }
        applyingSurface += 1
        surface?.surfacePresent(list, animated: false, hold: hold, inserted: inserted, morphing: morphing)
        if let decision {
            positionEngine?.reconcile(decision)
        }
        syncClipFromSurface()
        applyingSurface -= 1
        #if DEBUG || LOOM_BENCH
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("engine.present rows=\(list.count) hold=\(hold.map { "\($0.item.stableId)@\($0.rowTop)" } ?? "-") inserted=\(inserted.count) morphing=\(morphing.count) clip=\(clipY) engine=\(positionEngine?.engine.offsetPx ?? -1)")
            if LoomView.glideActive {
                ChatHistoryTrace.log("present during glide rows=\(list.count) hold=\(hold.map { "\($0.item.stableId)@\($0.rowTop)" } ?? "-") inserted=\(inserted.count) morphing=\(morphing.count) engine=\(positionEngine?.engine.offsetPx ?? -1)")
            }
        }
        #endif
        syncObservables()
        onItems?(list)
    }

    private func syncClipFromSurface() {
        if let distance = surface?.surfaceDistance {
            clipY = minimumY + distance
        } else if let bridge = positionEngine, bridge.hasRows {
            clipY = minimumY + bridge.distance(forEngineOffset: bridge.engine.offsetPx)
        }
    }

    private func presentEngine(cause: TransactionCause, animated: Bool, locations: [AnyHashable: ChangeLocation] = [:], morphing: Set<AnyHashable> = []) {
        guard let bridge = positionEngine else { return }
        let decision = bridge.transact(cause: cause, animated: animated, locations: locations)
        if cause == .insets, animated, bridge.glide == nil, bridge.tracking == nil, decision.mode.kind != .pinned, decision.mode.navigating == nil,
           case .none = decision.navigation, let target = bridge.loomDistance(for: decision.offsetPx), let current = surface?.surfaceDistance, abs(target - current) > 0.5 {
            presentForEngine(nil, hold: nil, morphing: morphing)
            moveEngineOffset(decision, animated: true)
        } else {
            presentForEngine(decision, hold: bridge.hold(for: decision), anchored: bridge.holdsDisplayed(decision), morphing: morphing)
        }
        bridge.perform(decision)
        clipDidChange()
    }

    func resolveEngineWindow(_ resolution: TargetResolution) {
        guard let bridge = positionEngine else { return }
        let decision = bridge.transact(resolutions: [resolution], cause: .history, animated: true)
        presentForEngine(decision, hold: bridge.hold(for: decision))
        bridge.perform(decision)
        clipDidChange()
    }

    func republishForEngine(_ decision: Decision) {
        guard let bridge = positionEngine else { return }
        presentForEngine(decision, hold: bridge.hold(for: decision))
        clipDidChange()
    }

    func startEngineGlide(to distance: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void) {
        guard let distance, let surface else {
            if let distance {
                clipY = minimumY + distance
                clipDidChange()
            }
            completion(false)
            return
        }
        destinationY = minimumY + distance
        applyingSurface += 1
        surface.surfaceAnimate(distance: distance, from: nil, duration: duration, timing: timing, completion: completion)
        syncClipFromSurface()
        applyingSurface -= 1
        clipDidChange()
    }

    func freezeEngineScroll() {
        applyingSurface += 1
        surface?.surfaceFreezeScroll()
        syncClipFromSurface()
        applyingSurface -= 1
    }

    func engineGlideStopped() {
        guard destinationY != nil else { return }
        destinationY = nil
        syncClipFromSurface()
        clipDidChange()
    }

    func moveEngineOffset(_ decision: Decision, animated: Bool) {
        guard let bridge = positionEngine, let distance = bridge.loomDistance(for: decision.offsetPx) else { return }
        guard let surface else {
            clipY = minimumY + distance
            clipDidChange()
            return
        }
        applyingSurface += 1
        if animated {
            surface.surfaceAnimate(distance: distance, from: nil, duration: ChatLoomHistoryModel.duration, timing: .easeOut, completion: { _ in })
        } else {
            surface.surfaceShow(distance: distance)
        }
        syncClipFromSurface()
        applyingSurface -= 1
        clipDidChange()
    }

    private var engineFocusToken = 0
    var defersFocusUntilAppear = false
    private var hasAppeared = false
    private var focusAfterAppear: (() -> Void)?

    func historyDidAppear() {
        hasAppeared = true
        let pending = focusAfterAppear
        focusAfterAppear = nil
        pending?()
    }

    func playEngineFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?, action: ((NSView) -> Void)?) {
        if defersFocusUntilAppear, !hasAppeared {
            focusAfterAppear = { [weak self] in
                self?.playEngineFocus(item, innerId: innerId, text: text, range: range, action: action)
            }
            ChatHistoryTrace.log("engine.focus \(item.stableId) waits for the chat to appear")
            return
        }
        engineFocusToken += 1
        let token = engineFocusToken
        let stableId = item.stableId
        let started = CACurrentMediaTime()
        func attempt(_ number: Int) {
            guard token == engineFocusToken, let current = self.item(stableId: stableId) else { return }
            let played: Bool
            if let index = index(of: current), let view = viewNecessary(at: index, makeIfNecessary: true) {
                playFocus(current, view: view, innerId: innerId, text: text, range: range)
                played = true
            } else {
                played = surface?.surfacePlayFocus(current, innerId: innerId, text: text, range: range) == true
            }
            ChatHistoryTrace.log("engine.focus \(stableId) attempt=\(number) played=\(played)")
            if played {
                action?(focusView(current, innerId: innerId))
            } else if CACurrentMediaTime() - started < 1.5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
                    self?.continueEngineFocus(token: token, attempt: { attempt(number + 1) })
                }
            } else {
                action?(focusView(current, innerId: innerId))
            }
        }
        attempt(0)
    }

    private func continueEngineFocus(token: Int, attempt: () -> Void) {
        guard token == engineFocusToken else { return }
        attempt()
    }

    func containerDidMoveToWindow() {
        guard positionEngine != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let bridge = self.positionEngine else { return }
            bridge.visibility(self.container.window != nil)
        }
    }

    private func submitEngine(_ intent: Intent?) {
        guard let bridge = positionEngine, let intent else { return }
        let before = bridge.engine.offsetPx
        let decision = bridge.transact(intents: [intent], cause: .history, animated: true)
        if bridge.slackChanged {
            presentForEngine(decision, hold: bridge.hold(for: decision))
        }
        var starts = false
        if case .start = decision.navigation {
            starts = true
        }
        if !starts, decision.offsetPx != before {
            moveEngineOffset(decision, animated: false)
        }
        bridge.perform(decision)
    }

    private func morphs(_ item: HostedRowItem) -> Bool {
        guard !instantRowGeometry, !liveScrolling, let previous = self.item(stableId: item.stableId),
              surface?.surfaceRowView(for: previous, interactive: false) == nil, surface?.surfaceIsRealized(previous) == true else { return false }
        return (item as? ChatHistoryMessageRow)?.presentation.bubbled == (previous as? ChatHistoryMessageRow)?.presentation.bubbled
    }

    private func presentationHold(around visible: [(HostedRowItem, CGFloat, CGFloat)]) -> (item: HostedRowItem, rowTop: CGFloat)? {
        guard !visible.isEmpty else { return nil }
        let probe = visible[visible.count / 2]
        guard let item = item(stableId: probe.0.stableId), index(of: item) != nil else { return nil }
        let rect = rectOf(item: item)
        let viewportTop = clipY + frame.height
        return (item, viewportTop - rect.maxY)
    }

    private func insert(_ item: HostedRowItem, at index: Int) {
        listhash[item.stableId] = item
        let at = min(index, list.count)
        list.insert(item, at: at)
        item.owner = self
        item._index = at
        if frame.width > 0 {
            if item.premeasuredWidth != frame.width {
                _ = item.makeSize(frame.width, oldWidth: item.oldWidth)
            }
            item.premeasuredWidth = nil
        }
    }

    private func replace(item: HostedRowItem, at index: Int, animated: Bool) {
        guard index < count else { return }
        let previous = list[index]
        let view = surface?.surfaceRowView(for: previous, interactive: false)
        listhash[previous.stableId] = nil
        list[index] = item
        listhash[item.stableId] = item
        item.owner = self
        item._index = index
        if frame.width > 0 {
            if item.premeasuredWidth != frame.width {
                _ = item.makeSize(frame.width, oldWidth: previous.oldWidth)
            }
            item.premeasuredWidth = nil
        }
        invalidateGeometry()
        if let view, view.isKind(of: item.viewClass()) {
            let animated = animated && view.canAnimateUpdate(item)
            noteInstantContent(item, view: view, animated: animated)
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: ChatLoomHistoryModel.duration, curve: .easeOut) : .immediate
            view.set(item: item, animated: animated)
            view.updateLayout(size: NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item)), transition: transition)
            settleInstantFrame(view, size: NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item)))
        } else {
            if view == nil {
                noteInstantContent(item, view: nil, animated: false)
            } else if instantRowGeometry, animated, visibleRows().contains(index) {
                instantFadeIn.insert(item.stableId)
            }
        }
    }

    private func animate(_ interface: TableAnimationInterface, documentOffset: NSPoint, added: [HostedRowItem], removed: [HostedRowItem], previousRange: NSRange, motion: inout ChatLoomHistoryMotion) -> [TableAnimationInterface.AnimateItem] {
        var height: CGFloat = 0
        let bounds = clipBounds
        var scrollBelow = interface.scrollBelow || (bounds.minY - height) < 0
        var checkBelowAfter = false
        let range = visibleRows(height)
        let added = added.filter { item in
            !(item.index < range.location || item.index > range.location + range.length)
        }
        let removed = removed.filter { item in
            !(item.index < range.location || item.index > range.location + range.length)
        }
        for item in added {
            height += ChatLoomHistoryModel.rowHeight(item)
        }
        for item in removed {
            height -= ChatLoomHistoryModel.rowHeight(item)
        }
        if previousRange.length == 0 {
            return []
        }
        let visible = visibleRows(height)
        if added.isEmpty && removed.isEmpty {
            return []
        }
        if scrollBelow, documentOffset.y >= 0 {
            updateBounds(to: min(0, documentOffset.y))
        } else {
            checkBelowAfter = true
        }
        var animatedItems: [TableAnimationInterface.AnimateItem] = []
        scrollBelow = scrollBelow || (checkBelowAfter && (bounds.minY - height) < 0)
        if height - bounds.height < frame.height || bounds.minY > height, scrollBelow {
            updateBounds(to: min(0, documentOffset.y))
            if let firstAdded = added.first, visible.length >= firstAdded.index {
                for idx in firstAdded.index ..< min(visible.length, list.count) {
                    let rect = rectOf(index: idx)
                    let to = NSMakePoint(0, rect.minY)
                    let from = NSMakePoint(0, rect.minY - height)
                    let row = list[idx]
                    motion.enterOffset[row.stableId] = height
                    if added.contains(where: { $0 === row }) {
                        motion.fadeIn.insert(row.stableId)
                    }
                    animatedItems.append(TableAnimationInterface.AnimateItem(index: firstAdded.index, from: from, to: to))
                }
            }
        } else if !scrollBelow {
            updateBounds(to: bounds.minY + height, cancel: true)
        }
        if !animatedItems.isEmpty {
            interface.notifyAnimated(animatedItems)
        }
        return animatedItems
    }

    private struct PendingResizeAnchor {
        let stableId: AnyHashable
        let anchor: HostedRowResizeAnchor
        let oldRect: NSRect
        let offset: CGFloat
        let animated: Bool
        let hosted: Bool
    }

    private func resizeAnchor(for transition: ChatHistoryTransition) -> PendingResizeAnchor? {
        switch transition.state {
        case let .none(interface):
            if interface != nil, !transition.inserted.isEmpty || !transition.deleted.isEmpty {
                return nil
            }
        case let .saveVisible(side, _):
            if case .aroundIndex = side {
                return nil
            }
        default:
            return nil
        }
        let visibleRange = rows(in: NSMakeRect(0, clipY, frame.width, frame.height))
        func distance(_ index: Int) -> Int {
            guard visibleRange.length > 0 else { return 0 }
            if index < visibleRange.location {
                return visibleRange.location - index
            }
            if index >= visibleRange.location + visibleRange.length {
                return index - (visibleRange.location + visibleRange.length - 1)
            }
            return 0
        }
        let candidates = transition.updated.enumerated().sorted { lhs, rhs in
            let left = distance(lhs.element.0), right = distance(rhs.element.0)
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        for (_, item) in candidates {
            guard let previous = self.item(stableId: item.stableId), let anchor = item.resizeAnchor(previous: previous) else {
                continue
            }
            let oldRect = rectOf(item: previous)
            guard oldRect.height > 0 else {
                continue
            }
            let view = surface?.surfaceRowView(for: previous, interactive: false)
            let transitionAnimates: Bool
            if case .none(.some) = transition.state {
                transitionAnimates = true
            } else {
                transitionAnimates = transition.animated
            }
            var animated = transitionAnimates && !liveScrolling
            if animated {
                animated = view.map { $0.isKind(of: item.viewClass()) && $0.canAnimateUpdate(item) }
                    ?? (surface?.surfaceIsRealized(previous) == true && !isAnimateScrolling)
            }
            return PendingResizeAnchor(stableId: item.stableId, anchor: anchor, oldRect: oldRect, offset: destinationY ?? clipY, animated: animated, hosted: view != nil)
        }
        return nil
    }

    private func apply(_ pending: PendingResizeAnchor) {
        guard let item = self.item(stableId: pending.stableId) else { return }
        let newRect = rectOf(item: item)
        let height = frame.height
        let minimum: CGFloat = 0
        let maximum = max(minimum, documentSize.height - height)
        let target = HostedRowResizeAnchor.offset(anchor: pending.anchor, oldRect: pending.oldRect, newRect: newRect, offset: pending.offset, viewport: height, flipped: false, range: minimum ... maximum)
        let transition: ContainedViewLayoutTransition = pending.animated && !instantRowGeometry ? .animated(duration: ChatLoomHistoryModel.duration, curve: .easeOut) : .immediate
        item.view?.applyResizeAnchor(pending.anchor, transition: transition)
        guard changeCoordinator == nil, pending.hosted || (!liveScrolling && !isAnimateScrolling) else { return }
        let current = destinationY ?? clipY
        if abs(target - current) > 0.25 || isAnimateScrolling {
            updateBounds(to: target, cancel: pending.animated && pending.hosted)
        }
    }

    func historyScroll(to state: TableScrollState, inset: NSEdgeInsets, timingFunction: CAMediaTimingFunctionName, toVisible: Bool, completion: @escaping (Bool) -> Void) {
        if let bridge = positionEngine {
            switch state {
            case let .center(id, _, _, focus, _), let .top(id, _, _, focus, _), let .bottom(id, _, _, focus, _):
                if focus.focus, let item = findItem(id) {
                    surface?.surfaceFocus(item)
                }
            default:
                break
            }
            guard let intent = bridge.intent(for: state, opening: !bridge.hasRows, skipsWhenVisible: toVisible, completion: completion) else {
                completion(false)
                return
            }
            submitEngine(intent)
            return
        }
        scrollHistory(to: state, inset: inset, timingFunction: timingFunction, toVisible: toVisible, completion: completion)
    }

    private func scrollHistory(to state: TableScrollState, inset: NSEdgeInsets = NSEdgeInsets(), timingFunction: CAMediaTimingFunctionName = .spring, toVisible: Bool = false, previousDocumentOffset: CGPoint? = nil, completion: @escaping (Bool) -> Void = { _ in }) {
        var rowRect: NSRect = container.bounds
        let documentOffset = previousDocumentOffset
        var item: HostedRowItem?
        var targetStableId: AnyHashable?
        var animate = false
        var focus: TableScrollFocus = .init(focus: false)
        var relativeInset: CGFloat = 0
        var innerId: AnyHashable?
        var addition: CGFloat = 0
        switch state {
        case let .center(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
        case let .bottom(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
        case let .top(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
            addition = -contentInsets.top
        case let .down(_animate):
            animate = _animate
            rowRect.origin = NSZeroPoint
        case let .up(_animate):
            animate = _animate
            rowRect.origin = NSMakePoint(0, max(documentSize.height, frame.height))
        case let .upOffset(_animate, offset):
            animate = _animate
            rowRect.origin = NSMakePoint(0, max(documentSize.height, frame.height))
            relativeInset = offset
        default:
            completion(false)
            return
        }

        innerId = innerId ?? focus.innerId
        focusRetryToken += 1
        focusAnchor = focus.focus ? targetStableId : nil

        if let item, focus.focus {
            surface?.surfaceFocus(item)
        }

        let bottomInset: CGFloat = 0
        let height: CGFloat = max(0, frame.height)
        let documentHeight = documentSize.height

        if documentHeight < height {
            if focus.focus, let targetStableId {
                playFocusWhenRealized(targetStableId, innerId: innerId, text: focus.string, range: focus.range, action: focus.action)
            }
            completion(item != nil)
            return
        }

        if let item {
            rowRect = rectOf(item: item)
            var state = state
            if case let .center(id, innerId, animated, focus, inset) = state, rowRect.height > height {
                state = .top(id: id, innerId: innerId, animated: animated, focus: focus, inset: inset)
            }
            switch state {
            case .bottom:
                break
            case .top:
                rowRect.origin.y -= (height - rowRect.height) - bottomInset - contentInsets.top
            case .center:
                rowRect.origin.y -= floorToScreenPixels(container.window?.backingScaleFactor ?? System.backingScale, (height - rowRect.height) / 2.0) - bottomInset
            default:
                break
            }
            if toVisible, isVisibleInViewport(row: item.index) {
                if focus.focus {
                    DispatchQueue.main.async { [weak self, weak item] in
                        guard let self, let item else { return }
                        if let index = self.index(of: item), let view = self.viewNecessary(at: index) {
                            self.playFocus(item, view: view, innerId: innerId, text: focus.string, range: focus.range)
                        } else {
                            _ = self.surface?.surfacePlayFocus(item, innerId: innerId, text: focus.string, range: focus.range)
                        }
                        focus.action?(self.focusView(item, innerId: innerId))
                    }
                }
                completion(true)
                return
            }
        }

        rowRect.origin.y = round(min(max(rowRect.minY + relativeInset, 0), documentSize.height - height) + inset.top)

        if let string = focus.string, let item {
            rowRect.origin.y -= item.inset(for: string, range: focus.range)
        }

        if clipY != rowRect.minY {
            var applied = false
            let scrollListener = TableScrollListener({ [weak self, weak item] _ in
                if let item, !applied {
                    DispatchQueue.main.async {
                        guard let self, let index = self.index(of: item) else { return }
                        guard let view = self.viewNecessary(at: index, makeIfNecessary: true) else {
                            if focus.focus, self.surface?.surfacePlayFocus(item, innerId: innerId, text: focus.string, range: focus.range) == true { applied = true }
                            return
                        }
                        let viewport = self.viewportRect(ofRow: index)
                        if min(viewport.maxY, self.frame.height) - max(viewport.minY, 0) > 10 {
                            applied = true
                            if focus.focus {
                                self.playFocus(item, view: view, innerId: innerId, text: focus.string, range: focus.range)
                            }
                        }
                    }
                }
            })
            if let pending = pendingAnimatedScrollListener {
                removeScroll(listener: pending)
                pendingAnimatedScrollListener = nil
            }
            addScroll(listener: scrollListener)
            let target = rowRect.minY + addition
            if animate {
                pendingAnimatedScrollListener = scrollListener
                clipScroll(to: target, animated: true, timingFunction: timingFunction, completion: { [weak self, weak item] completed in
                    guard let self else { return }
                    if completed {
                        scrollListener.handler(self.scrollPosition().current)
                    }
                    self.removeScroll(listener: scrollListener)
                    if self.pendingAnimatedScrollListener === scrollListener {
                        self.pendingAnimatedScrollListener = nil
                    }
                    completion(completed)
                    self.scrollDidChangedBounds()
                    if completed {
                        self.notifyScrollHandlers()
                    }
                    if completed, let action = focus.action, let target = item ?? targetStableId.flatMap(self.findItem) {
                        action(self.focusView(target, innerId: innerId))
                    }
                })
            } else {
                updateBounds(to: target)
                removeScroll(listener: scrollListener)
                scrollListener.handler(scrollPosition().current)
            }
        } else {
            if let targetStableId, item != nil {
                if focus.focus {
                    playFocusWhenRealized(targetStableId, innerId: innerId, text: focus.string, range: focus.range, action: focus.action)
                }
                completion(true)
            } else {
                if let documentOffset, documentOffset != self.documentOffset {
                    updateBounds(to: documentOffset.y)
                    clipScroll(to: rowRect.minY, animated: animate)
                }
            }
        }
    }

    private var focusRetryToken = 0

    private func playFocusWhenRealized(_ stableId: AnyHashable, innerId: AnyHashable?, text: String?, range: NSRange?, action: ((NSView) -> Void)?) {
        focusRetryToken += 1
        let token = focusRetryToken
        DispatchQueue.main.async { [weak self] in
            self?.attemptFocus(stableId, innerId: innerId, text: text, range: range, action: action, token: token, remaining: 40)
        }
    }

    private func attemptFocus(_ stableId: AnyHashable, innerId: AnyHashable?, text: String?, range: NSRange?, action: ((NSView) -> Void)?, token: Int, remaining: Int) {
        guard focusRetryToken == token else { return }
        if let item = findItem(stableId) {
            if let view = viewNecessary(at: item.index, makeIfNecessary: true) {
                playFocus(item, view: view, innerId: innerId, text: text, range: range)
                action?(focusView(item, innerId: innerId))
                return
            }
            if surface?.surfacePlayFocus(item, innerId: innerId, text: text, range: range) == true || remaining == 0 {
                action?(focusView(item, innerId: innerId))
                return
            }
        } else if remaining == 0 {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.attemptFocus(stableId, innerId: innerId, text: text, range: range, action: action, token: token, remaining: remaining - 1)
        }
    }

    private func focusView(_ item: HostedRowItem, innerId: AnyHashable?) -> NSView {
        if let index = index(of: item), let view = viewNecessary(at: index) {
            return view.interactableView
        }
        if let view = (surface as? ChatLoomHistoryListHost)?.list.drawnInteractionView(for: item, innerId: innerId ?? item.stableId) {
            return view
        }
        return container
    }

    func playFocus(_ item: HostedRowItem, view: HostedRowView, innerId: AnyHashable?, text: String?, range: NSRange?) {
        if surface?.surfacePlayFocus(item, innerId: innerId, text: text, range: range) == true {
            return
        }
        view.focusAnimation(innerId, text: text, range: range)
    }

    private func viewForInteraction(_ stableId: AnyHashable) -> HostedRowView? {
        guard let item = findItem(stableId), let index = index(of: item), let view = viewNecessary(at: index) else { return nil }
        let viewport = viewportRect(ofRow: index)
        guard viewport.maxY > 0, viewport.minY < frame.height else { return nil }
        return view
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        if let view = viewForInteraction(stableId) { return view.interactionContentView(for: stableId, animateIn: animateIn) }
        guard let item = findItem(stableId) else { return nil }
        return (surface as? ChatLoomHistoryListHost)?.list.drawnInteractionView(for: item, innerId: stableId)
    }

    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        viewForInteraction(stableId)?.interactionControllerDidFinishAnimation(interactive: interactive, innerId: stableId)
    }

    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
        viewForInteraction(stableId)?.addAccesoryOnCopiedView(innerId: stableId, view: view)
    }

    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        if let view = viewForInteraction(stableId) { return view.videoTimebase(for: stableId) }
        return drawnStickerContent(for: stableId)?.videoTimebase()
    }

    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
        if let view = viewForInteraction(stableId) {
            view.applyTimebase(for: stableId, timebase: timebase)
        } else {
            drawnStickerContent(for: stableId)?.applyTimebase(timebase: timebase)
        }
    }

    private func drawnStickerContent(for stableId: AnyHashable) -> ChatMediaContentView? {
        guard let item = findItem(stableId), let content = (surface as? ChatLoomHistoryListHost)?.list.drawnStickerContent(for: item),
              !NSIsEmptyRect(content.visibleRect) else { return nil }
        return content
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        let index = row(atWindowPoint: point)
        guard index != -1, let item = optionalItem(at: index) else { return nil }
        if let rowView = surface?.surfaceRowView(for: item, interactive: true) {
            guard let view = rowView as? ModalPreviewRowViewProtocol else { return nil }
            return view.fileAtPoint(rowView.convert(point, from: nil))
        }
        return (surface as? ChatLoomHistoryListHost)?.list.drawnFile(atWindow: point)
    }

    func accessibilityRowElements() -> [Any] {
        guard !list.isEmpty else { return [] }
        let visible = visibleRows()
        let center = visible.length == 0 ? 0 : visible.location
        let window = 100
        let lower = max(0, center - window)
        let upper = min(list.count, center + max(visible.length, 0) + window)
        guard lower < upper else { return [] }
        var result: [Any] = []
        var alive: Set<AnyHashable> = []
        for row in lower ..< upper {
            let item = list[row]
            if NSLocationInRange(row, visible), let view = surface?.surfaceRowView(for: item, interactive: false), !view.isHidden, !view.isAccessibilityElement() {
                result.append(contentsOf: NSAccessibility.unignoredChildren(from: [view]))
                continue
            }
            guard item.accessibilityHasContent, !item.accessibilityIsSpacer else { continue }
            alive.insert(item.stableId)
            let proxy: ChatLoomHistoryRowAccessibility
            if let current = accessibilityProxies[item.stableId] {
                proxy = current
            } else {
                proxy = ChatLoomHistoryRowAccessibility(model: self, item: item)
                accessibilityProxies[item.stableId] = proxy
            }
            proxy.item = item
            result.append(proxy)
        }
        accessibilityProxies = accessibilityProxies.filter { alive.contains($0.key) }
        return result.reversed()
    }
}
