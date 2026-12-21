import Cocoa
import HostedRows
import InputDataUI
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramMedia
import ChatModeTypes
import LoomUI
import LoomCore
import ChatHistoryPosition
import ChatHistoryChanges

public struct ChatLoomHistoryStableMap<Value> {
    private var messages: [UInt32: Value] = [:]
    private var other: [AnyHashable: Value] = [:]

    public init() {}

    public var count: Int { messages.count + other.count }

    public subscript(id: AnyHashable) -> Value? {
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

    public mutating func removeAll(keepingCapacity: Bool) {
        messages.removeAll(keepingCapacity: keepingCapacity)
        other.removeAll(keepingCapacity: keepingCapacity)
    }
}

public struct ChatHistoryEmptyOverlay {
    fileprivate var item: HostedRowItem
    fileprivate let screen: LoomEmbeddedScreen
    private let publish: (HostedRowItem) -> Void

    public init<Row: HostedRowItem>(_ item: Row, screen: LoomEmbeddedScreen, update: @escaping (Row) -> Void) {
        self.item = item
        self.screen = screen
        self.publish = { value in if let row = value as? Row { update(row) } }
    }

    fileprivate func update() { publish(item) }
}

public protocol ChatHistoryEmptyOverlayItem {
    func makeEmptyOverlay(frame: NSRect) -> ChatHistoryEmptyOverlay?
}

public protocol ChatLoomHistorySurface: AnyObject {
    var surfaceView: NSView { get }
    var surfaceDocumentCoordinates: ChatHistoryDocumentCoordinates? { get }
    var surfaceDistance: CGFloat? { get }
    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>)
    func surfaceShow(distance: CGFloat)
    func surfaceAnimate(distance: CGFloat, from start: CGFloat?, duration: Double, timing: CAMediaTimingFunctionName, completion: @escaping (Bool) -> Void)
    func surfaceFreezeScroll()
    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>)
    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange)
    func surfaceLayout(frame: NSRect, insets: NSEdgeInsets)
    func surfaceRowView(for item: HostedRowItem) -> HostedRowView?
    func surfaceReload(_ item: HostedRowItem)
    func surfaceDidChange()
    func surfaceDidMeasure(width: CGFloat)
    func surfaceIsRealized(_ item: HostedRowItem) -> Bool
    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool
    func surfaceReload(items: [HostedRowItem])
    var surfaceAppliesScrollUpdates: Bool { get }
    var surfaceLayoutGeneration: Int? { get }
    func surfaceDidScrollWithinRows()
    func surfaceScrollsHorizontally(atWindowPoint windowPoint: NSPoint) -> Bool
    func surfaceHistoryDetached()
    func surfaceUpdateStickInset(_ inset: CGFloat, animated: Bool)
    func surfaceDrawnInteractionRegion(for item: HostedRowItem, innerId: AnyHashable) -> InteractionContentAnchor.Region?
    func surfaceDrawnFile(atWindow point: NSPoint) -> QuickPreviewTarget?
    func surfaceLoomOffsets(scale: PixelScale, rowCount: Int) -> (model: Px, presented: Px)?
    func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat?
    var surfaceHasLoomScroll: Bool { get }
    func surfaceTraceRow(_ item: HostedRowItem, seconds: Double)
}

public extension ChatLoomHistorySurface {
    var surfaceAppliesScrollUpdates: Bool { false }
    func surfaceFreezeScroll() {}
    var surfaceLayoutGeneration: Int? { nil }
    func surfaceDidScrollWithinRows() {
        surfaceDidChange()
    }

    func surfaceReload(items: [HostedRowItem]) {
        for item in items {
            surfaceReload(item)
        }
    }

    func surfaceScrollsHorizontally(atWindowPoint windowPoint: NSPoint) -> Bool { false }
    func surfaceHistoryDetached() {}
    func surfaceUpdateStickInset(_ inset: CGFloat, animated: Bool) {}
    func surfaceDrawnInteractionRegion(for item: HostedRowItem, innerId: AnyHashable) -> InteractionContentAnchor.Region? { nil }
    func surfaceDrawnFile(atWindow point: NSPoint) -> QuickPreviewTarget? { nil }
    func surfaceLoomOffsets(scale: PixelScale, rowCount: Int) -> (model: Px, presented: Px)? { nil }
    func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat? { nil }
    var surfaceHasLoomScroll: Bool { false }
    func surfaceTraceRow(_ item: HostedRowItem, seconds: Double) {}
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
        guard let item, let view = model?.surface?.surfaceRowView(for: item), view.item === item, !view.view.isHidden else { return nil }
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
        if model?.surface?.surfaceRowView(for: item) != nil {
            return false
        }
        return item.accessibilityPerformPress()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let model, let row, let item else { return false }
        model.scrollRowToVisible(row)
        guard let view = model.surface?.surfaceRowView(for: item) else { return false }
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

public final class ChatLoomHistoryModel: NSObject, HostedRowOwner, InteractionContentViewProtocol, QuickPreviewSource {
    public static let duration: Double = 0.2
    static let bottomPinTolerance: CGFloat = 0.01

    public static let defaultViewportFrame = NSRect(x: 0, y: 0, width: 100, height: 100)
    private static let viewportOwners = NSMapTable<NSView, ChatLoomHistoryModel>.weakToWeakObjects()
    private var mountedViewport: LoomView?
    private var hasDirectSurface = false
    private let initialViewportFrame: NSRect
    public var onFrameSize: ((NSSize) -> Void)?
    public var onWindowChange: ((NSWindow?) -> Void)?
    public var projectedViewportFrame: NSRect?
    public var mountViewportAccessory: ((LoomSplitSlot, ObjectIdentifier) -> Void)?
    private let viewportAccessories = NSHashTable<NSView>.weakObjects()
    private var liveResizeWidth: CGFloat = 0

    public var viewportFrame: NSRect { mountedViewport?.frame ?? initialViewportFrame }

    public var container: LoomView {
        if let mountedViewport { return mountedViewport }
        let view = LoomView(document: Document(nodes: [Node(kind: .group)]), frame: initialViewportFrame,
                            trust: .app, startsSources: false, rendersInitially: false)
        view.acceptsFocus = false
        view.autoresizesSubviews = false
        bindViewport(view, direct: false)
        return view
    }

    static func owner(of viewportOrAccessory: NSView) -> ChatLoomHistoryModel? {
        viewportOwners.object(forKey: viewportOrAccessory)
    }

    public func attachViewport(_ view: LoomView) {
        let previous = mountedViewport
        let target = viewportFrame
        view.frame = target
        bindViewport(view, direct: true)
        if let previous, let parent = previous.superview {
            view.autoresizingMask = previous.autoresizingMask
            parent.addSubview(view, positioned: .above, relativeTo: previous)
            previous.removeFromSuperview()
        }
    }

    private func bindViewport(_ view: LoomView, direct: Bool) {
        mountedViewport = view
        hasDirectSurface = direct
        Self.viewportOwners.setObject(self, forKey: view)
        view.horizontalScrollClaim = { [weak self] point in
            self?.surface?.surfaceScrollsHorizontally(atWindowPoint: point) == true
        }
        view.onWindowWillChange = { [weak self] _ in
            self?.surface?.surfaceHistoryDetached()
        }
        view.onWindowChange = { [weak self] event in
            guard let self, case let .attachment(window) = event else { return }
            self.onWindowChange?(window)
            self.containerDidMoveToWindow()
        }
        view.onLiveResize = { [weak self] event in
            guard let self else { return }
            switch event {
            case .began:
                self.liveResizeWidth = self.container.frame.width
            case .ended:
                if self.liveResizeWidth != self.container.frame.width {
                    self.liveResizeWidth = self.container.frame.width
                    self.layoutItemsAfterLiveResize()
                } else {
                    self.scheduleStaleRowsLayout()
                }
            }
        }
        view.onFrameSizeChange = { [weak self] previous, current in
            guard let self else { return }
            self.frameDidChange(from: previous)
            self.onFrameSize?(current)
        }
        view.hostedAccessibilityList = LoomHostedAccessibilityList(
            isEnabled: { Platform.accessibilityTreeEnabled },
            rows: { [weak self] in self?.accessibilityRowElements() ?? [] },
            supplementaryViews: { [weak self, weak view] in
                guard let self, let view else { return [] }
                if !direct {
                    return view.subviews.filter { $0 !== self.surface?.surfaceView }
                }
                return self.mountedViewportAccessories
            }
        )
    }

    public func addViewportAccessory(_ view: NSView, above anchor: NSView) {
        guard let parent = container.superview else { return }
        viewportAccessories.add(view)
        Self.viewportOwners.setObject(self, forKey: view)
        view.setAccessibilityParent(container)
        if let loom = view as? LoomView {
            loom.horizontalScrollClaim = { [weak self] point in
                self?.surface?.surfaceScrollsHorizontally(atWindowPoint: point) == true
            }
        }
        if let mountViewportAccessory {
            mountViewportAccessory(LoomSplitSlot(view), ObjectIdentifier(anchor))
        } else {
            parent.addSubview(view, positioned: .above, relativeTo: anchor)
        }
        view.nextResponder = container.nextResponder
    }

    public var mountedViewportAccessories: [NSView] {
        container.superview?.subviews.filter { viewportAccessories.contains($0) } ?? []
    }

    public func isViewportAccessory(_ view: NSView) -> Bool {
        viewportAccessories.contains(view)
    }
    public weak var surface: ChatLoomHistorySurface? {
        didSet { applyScrollerInsets() }
    }
    public var scrollerInsets = NSEdgeInsets() {
        didSet { applyScrollerInsets() }
    }

    private func applyScrollerInsets() {
        guard let loom = surface?.surfaceView as? LoomView else { return }
        guard !NSEdgeInsetsEqual(loom.scrollerInsets, scrollerInsets) else { return }
        loom.scrollerInsets = scrollerInsets
    }

    public private(set) var list: [HostedRowItem] = []
    private var listhash = ChatLoomHistoryStableMap<HostedRowItem>()
    private var geometry: (offsets: [CGFloat], heights: [CGFloat], total: CGFloat)?

    private var clipY: CGFloat = 0
    private var destinationY: CGFloat?
    private var scrollAnimationId = 0
    private var applyingSurface = 0

    private var currentpos = ScrollPosition()
    private var previousScrollRect: NSRect?
    private var scrollHandler: (ScrollPosition) -> Void = { _ in }
    private var scrollListeners: [TableScrollListener] = []
    private var listenerRanges: [ObjectIdentifier: NSRange] = [:]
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

    private var processed: [Weak<ChatHistoryTransition>] = []
    private var lastAppliedScroll: TableScrollState?
    private var first = true
    public private(set) var mergingTransition: ChatHistoryTransition?
    private let changeCache = ChatHistoryChangeCache()
    public private(set) lazy var positionBridge = ChatHistoryPositionBridge(model: self)

    public var positionWindow: ChatHistoryPositionWindow = .whole {
        didSet {
            positionBridge.windowEdges = positionWindow.edges
        }
    }

    func resolvedStableId(_ stableId: AnyHashable) -> AnyHashable? {
        findItem(stableId)?.stableId
    }

    public var promptRole: ((HostedRowItem) -> ChatHistoryPromptRole)?
    public var liftsSentPrompts = false

    private var emptyPresentation: ChatHistoryEmptyOverlay?
    private var staleRowsLayout: DispatchWorkItem?
    public var hasPendingMeasurement: Bool { staleRowsLayout != nil }
    private var accessibilityProxies: [AnyHashable: ChatLoomHistoryRowAccessibility] = [:]

    public var contentInsets: NSEdgeInsets = NSEdgeInsets() {
        didSet {
            guard !NSEdgeInsetsEqual(oldValue, contentInsets) else { return }
            surface?.surfaceLayout(frame: container.frame, insets: contentInsets)
            if list.isEmpty {
                presentClip()
            } else {
                presentEngine(cause: .insets, animated: true)
            }
        }
    }

    public private(set) var liveScrolling = false
    public var emptyItem: HostedRowItem? {
        didSet {
            emptyItem?.owner = self
            if !first {
                updateEmpties(animated: false)
            }
        }
    }
    public var emptyChecker: (([HostedRowItem]) -> Bool)?
    public weak var delegate: ChatHistoryGroupResolver?
    public var onScroll: (() -> Void)?
    public var instantRowGeometry = false

    private func settleInstantFrame(_ view: HostedRowView, size: NSSize) {
        guard instantRowGeometry, view.view.frame.size != size else { return }
        ContainedViewLayoutTransition.immediate.updateFrame(view: view.view, frame: CGRect(origin: view.view.frame.origin, size: size))
    }

    public override convenience init() {
        self.init(frame: Self.defaultViewportFrame)
    }

    public init(frame: NSRect) {
        initialViewportFrame = frame
        super.init()
        _ = ChatLoomHistoryModel.installTwidgetResolver
    }

    deinit {
        staleRowsLayout?.cancel()
    }

    public var view: NSView { container }
    public var frame: NSRect {
        guard let viewport = projectedViewportFrame else { return viewportFrame }
        return viewportFrame.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
    }
    public var documentCoordinates: ChatHistoryDocumentCoordinates? { surface?.surfaceDocumentCoordinates }
    private var observedViewport: CGRect?
    private lazy var viewportUpdates = ValuePipe<Void>()

    public var viewportChanges: Signal<Void, NoError> {
        observedViewport = clipBounds
        return viewportUpdates.signal()
    }

    public func historyRowIsRealized(_ row: Int) -> Bool {
        guard let item = optionalItem(at: row) else { return false }
        return surface?.surfaceIsRealized(item) ?? false
    }

    private func publishViewportChange() {
        guard let previous = observedViewport, previous != clipBounds else { return }
        observedViewport = clipBounds
        viewportUpdates.putNext(())
    }

    public var count: Int { list.count }

    public var isEmpty: Bool {
        if let emptyChecker {
            return emptyChecker(list)
        }
        return list.isEmpty || list.count == 1
    }

    public func item(at index: Int) -> HostedRowItem { list[index] }

    public func optionalItem(at index: Int) -> HostedRowItem? {
        guard index >= 0, index < list.count else { return nil }
        return list[index]
    }

    public func item(stableId: AnyHashable) -> HostedRowItem? { listhash[stableId] }

    public func index(of item: HostedRowItem) -> Int? {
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

    static func rowHeight(_ item: HostedRowItem) -> CGFloat {
        let h = item.height
        if h.isNaN || h.isInfinite { return 1 }
        return max(ceil(h), 1)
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

    public func rectOf(index: Int) -> NSRect {
        let rows = self.rows
        guard index >= 0, index < rows.offsets.count else { return .zero }
        return NSMakeRect(0, rows.offsets[index], frame.width, rows.heights[index])
    }

    public func rectOf(item: HostedRowItem) -> NSRect {
        guard let index = index(of: item) else { return .zero }
        return rectOf(index: index)
    }

    public var listHeight: CGFloat { rows.total }

    private var minimumY: CGFloat { -contentInsets.bottom }

    public var documentHeight: CGFloat {
        max(rows.total, frame.height - contentInsets.top - contentInsets.bottom)
    }

    private var maximumY: CGFloat {
        max(minimumY, documentHeight + contentInsets.top - frame.height)
    }

    public var documentSize: NSSize { NSMakeSize(frame.width, documentHeight) }

    public func constrain(_ y: CGFloat) -> CGFloat {
        min(max(y, minimumY), maximumY)
    }

    public var clipBounds: NSRect { NSMakeRect(0, clipY, frame.width, frame.height) }
    public var documentOffset: NSPoint { NSMakePoint(0, destinationY ?? clipY) }
    public var isAnimateScrolling: Bool { destinationY != nil }

    public var isAtBottom: Bool {
        (destinationY ?? clipY) <= 0.5
    }

    public var followsLiveEdge: Bool {
        if positionBridge.isPinned {
            return true
        }
        let distance = surface?.surfaceDistance ?? max(0, (destinationY ?? clipY) - minimumY)
        return distance <= ChatHistoryChangeEvents.followTolerance
    }

    private func firstRow(endingAfter y: CGFloat) -> Int {
        let rows = self.rows
        var a = 0
        var b = rows.offsets.count
        while a < b {
            let m = (a + b) / 2
            if rows.offsets[m] + rows.heights[m] <= y { a = m + 1 } else { b = m }
        }
        return a
    }

    private func rows(in rect: NSRect) -> NSRange {
        let rows = self.rows
        let count = rows.offsets.count
        let lower = max(rect.minY, 0)
        let upper = min(rect.maxY, documentHeight)
        guard count > 0, upper > lower else { return NSMakeRange(0, 0) }
        let first = firstRow(endingAfter: lower)
        var end = first
        while end < count, rows.offsets[end] < upper {
            end += 1
        }
        return end > first ? NSMakeRange(first, end - first) : NSMakeRange(0, 0)
    }

    public func visibleRows(_ insetHeight: CGFloat = 0) -> NSRange {
        var rect = NSMakeRect(0, documentOffset.y, frame.width, frame.height).insetBy(dx: 0, dy: -insetHeight)
        if insetHeight == 0, contentInsets.top > 0 {
            rect.size.height -= contentInsets.top
        }
        return rows(in: rect)
    }

    public func rowOwnerVisibleRows() -> NSRange { visibleRows() }

    public func visibleItems() -> [(HostedRowItem, CGFloat, CGFloat)] {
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

    public var topVisibleRow: Int? {
        let visible = visibleRows()
        return visible.length > 0 ? list[visible.location].index : nil
    }

    public func viewportRect(ofRow row: Int) -> NSRect {
        let rect = rectOf(index: row)
        return NSMakeRect(0, rect.minY - clipY, rect.width, rect.height)
    }

    public func visibleRect(of item: HostedRowItem) -> NSRect {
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

    public func visibleHeight(of item: HostedRowItem) -> CGFloat {
        visibleRect(of: item).height
    }

    public func row(at point: NSPoint) -> Int {
        let rows = self.rows
        let y = point.y
        guard y >= 0, y < rows.total else { return -1 }
        let row = firstRow(endingAfter: y)
        return row < rows.offsets.count ? row : -1
    }

    public func documentPoint(fromWindow point: NSPoint) -> NSPoint {
        if let document = documentCoordinates, document.view.window != nil {
            return document.point(fromWindow: point)
        }
        let local = container.convert(point, from: nil)
        return NSMakePoint(local.x, clipY + (container.bounds.height - local.y))
    }

    public func enumerateItems(reversed: Bool = false, with callback: (HostedRowItem) -> Bool) {
        if reversed {
            for item in list.reversed() where !callback(item) { break }
        } else {
            for item in list where !callback(item) { break }
        }
    }

    public func enumerateVisibleItems(reversed: Bool = false, inset: CGFloat = 0, with callback: (HostedRowItem) -> Bool) {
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

    public var rowOwnerWidth: CGFloat { frame.width }

    public func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options _: NSTableView.AnimationOptions, presentAsNew: Bool) {
        guard let index = index(of: item) else { return }
        reloadRow(index, animated: animated, presentAsNew: presentAsNew)
    }

    public func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard let index = index(of: item) else { return }
        noteHeightOfRow(index, animated)
    }

    public func rowOwnerView(for item: HostedRowItem, makeIfNecessary _: Bool) -> HostedRowView? {
        guard item !== emptyItem, index(of: item) != nil else { return nil }
        return surface?.surfaceRowView(for: item)
    }

    public func prepareEngineRepublish(cause: TransactionCause) -> (hold: (item: HostedRowItem, rowTop: CGFloat)?, decision: Decision)? {
        let bridge = positionBridge
        guard !list.isEmpty, bridge.hasRows, mergingTransition == nil else { return nil }
        let decision = bridge.transact(cause: cause, animated: false)
        return (bridge.hold(for: decision), decision)
    }

    public func finishEngineRepublish(_ decision: Decision) {
        applyingSurface += 1
        positionBridge.reconcile(decision)
        applyingSurface -= 1
        syncClipFromSurface()
        positionBridge.perform(decision)
        clipDidChange()
    }

    public func presentClip() {
        syncClipFromSurface()
    }

    public func surfaceDidScroll() {
        guard applyingSurface == 0, let distance = surface?.surfaceDistance else { return }
        let reported = ChatLoomHistoryModel.reportedY(distance: distance, minimum: minimumY, current: clipY)
        guard reported != clipY else { return }
        clipY = reported
        positionBridge.didScroll(leavingGlide: destinationY.map { abs(reported - $0) > 1 } ?? false)
        clipDidChange(updateSurface: false)
    }

    public static func reportedY(distance: CGFloat, minimum: CGFloat, current: CGFloat) -> CGFloat {
        if distance <= bottomPinTolerance, current < minimum - bottomPinTolerance {
            return current
        }
        return minimum + distance
    }

    private func clipDidChange(updateSurface: Bool = true) {
        publishViewportChange()
        onScroll?()
        if updateSurface {
            scrollCrossing = nil
            surface?.surfaceDidChange()
        }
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

    public func surfaceDidApplyScroll(withinRows: Bool) {
        guard appliedScrollPending else { return }
        appliedScrollPending = false
        if withinRows, !scrollUpdateScheduled {
            updateScroll()
        } else {
            scheduleScrollUpdate()
        }
    }

    public func setClipOrigin(_ point: NSPoint, cancel: Bool) {
        let bridge = positionBridge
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
    }

    private func clipScroll(to y: CGFloat) {
        guard y != destinationY else { return }
        scrollAnimationId &+= 1
        guard y >= 0, let surface else {
            destinationY = nil
            let target = max(y, 0)
            guard clipY != target else { return }
            clipY = constrain(target)
            presentClip()
            clipDidChange()
            return
        }
        let animationId = scrollAnimationId
        destinationY = y
        let current = clipY
        let start: CGFloat? = abs(current - y) <= frame.height ? nil : (current < y ? y - frame.height : y + frame.height)
        if let start {
            clipY = start
        }
        surface.surfaceAnimate(distance: max(0, constrain(y) - minimumY), from: start.map { max(0, constrain($0) - minimumY) }, duration: 0.35,
                               timing: start == nil ? .linear : .spring, completion: { [weak self] completed in
            guard let self, self.scrollAnimationId == animationId else { return }
            self.destinationY = nil
            if completed {
                self.clipY = min(y, self.maximumY)
                self.presentClip()
            }
            self.clipDidChange()
        })
        clipDidChange()
    }

    public func surfaceLiveScroll(started: Bool) {
        let bridge = positionBridge
        if started {
            guard !liveScrolling else { return }
            liveScrolling = true
            bridge.inputBegan(.trackpad)
        } else if liveScrolling {
            liveScrolling = false
            bridge.inputEnded(.trackpad)
        }
    }

    public func addScroll(listener: TableScrollListener) {
        guard !scrollListeners.contains(where: { $0 === listener }) else { return }
        scrollListeners.append(listener)
        listenerRanges[ObjectIdentifier(listener)] = nil
    }

    public func removeScroll(listener: TableScrollListener) {
        scrollListeners.removeAll { $0 === listener }
        listenerRanges.removeValue(forKey: ObjectIdentifier(listener))
    }

    public func setScrollHandler(_ handler: @escaping (ScrollPosition) -> Void) {
        scrollHandler = handler
    }

    public func scrollPosition(_ visibleRange: NSRange = NSMakeRange(NSNotFound, 0)) -> (current: ScrollPosition, previous: ScrollPosition) {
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

    public func notifyScrollHandlers() {
        let scroll = scrollPosition(visibleRows()).current
        for listener in scrollListeners {
            listener.handler(scroll)
        }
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
            guard range.location != NSNotFound else { return }
            if scroll.current.rect != previousScrollRect {
                let notifies: Bool
                switch scroll.current.direction {
                case .top: notifies = range.location <= reqCount
                case .bottom: notifies = count - (range.location + range.length) <= reqCount
                case .none: notifies = true
                }
                if notifies {
                    if !isNextCallLocked {
                        scrollHandler(scroll.current)
                    }
                    previousScrollRect = scroll.current.rect
                }
            }
        }
        for listener in scrollListeners {
            let id = ObjectIdentifier(listener)
            if !listener.dispatchWhenVisibleRangeUpdated || listenerRanges[id] != scroll.current.visibleRows {
                listener.handler(scroll.current)
                listenerRanges[id] = scroll.current.visibleRows
            }
        }
    }

    public func updateStickInset(_ inset: CGFloat, animated: Bool) {
        surface?.surfaceUpdateStickInset(inset, animated: animated)
    }

    public func scrollUp(offset: CGFloat = 30) {
        positionBridge.inputStep(.keyboard, settleAfter: 0.4)
        clipScroll(to: min(documentOffset.y + offset, clipBounds.maxY))
    }

    public func scrollDown(offset: CGFloat = 30) {
        positionBridge.inputStep(.keyboard, settleAfter: 0.4)
        clipScroll(to: max(documentOffset.y - offset, 0))
    }

    func scrollRowToVisible(_ row: Int) {
        guard row >= 0, row < count else { return }
        let key = positionBridge.key(list[row])
        submitEngine(positionBridge.makeIntent(.reveal(key, animated: false)))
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

    public func noteHeightOfRow(_ row: Int, _ animated: Bool = true) {
        guard row >= 0, row < count else { return }
        withMotion(animated && !instantRowGeometry, ChatLoomHistoryMotion(slides: true, resizes: true)) {
            applyNoteHeight(row: row, animated: animated)
        }
    }

    private func startsWithSentPrompt(_ transition: ChatHistoryTransition) -> Bool {
        guard case .none(liveUpdate: true) = transition.state else { return false }
        return liftsSentPrompts && promptRole != nil && transition.animated
    }

    public func noteStructuralHeight(of item: HostedRowItem, redraw: () -> Void) {
        guard let row = index(of: item) else {
            redraw()
            return
        }
        withMotion(!liveScrolling, ChatLoomHistoryMotion(slides: true, resizes: true, clips: [item.stableId])) {
            applyNoteHeight(row: row, animated: true)
            redraw()
        }
    }

    private func update(_ view: HostedRowView, with item: HostedRowItem, animated: Bool) {
        let size = NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item))
        view.set(item: item, animated: animated)
        settleInstantFrame(view, size: size)
    }

    private func applyNoteHeight(row: Int, animated: Bool) {
        invalidateGeometry()
        let item = self.item(at: row)
        if let view = surface?.surfaceRowView(for: item) {
            update(view, with: item, animated: animated)
        }
        presentEngine(cause: .history, animated: animated, locations: [item.stableId: .end])
    }

    public func noteHeightOfRowWithVerticalAnimation(_ row: Int) {
        guard row >= 0, row < count else { return }
        withMotion(true, ChatLoomHistoryMotion(slides: true)) {
            invalidateGeometry()
            presentEngine(cause: .insets, animated: true, locations: [list[row].stableId: .start])
        }
    }

    func reloadRow(_ row: Int, animated: Bool = false, presentAsNew: Bool = false) {
        guard row >= 0, row < count else { return }
        if instantRowGeometry {
            let item = list[row]
            let view = surface?.surfaceRowView(for: item)
            let replaced = view.map { _ in presentAsNew || !item.hostsRowView } ?? false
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
        if let view = surface?.surfaceRowView(for: item), item.hostsRowView, !presentAsNew {
            update(view, with: item, animated: animated || view.view.layer?.animation(forKey: "position") != nil)
        } else {
            surface?.surfaceReload(item)
        }
        presentEngine(cause: .history, animated: animated && visibleRows().contains(row), locations: [item.stableId: .whole])
    }

    public func reloadData() {
        guard !list.isEmpty else { return }
        for item in list {
            _ = item.makeSize(frame.width)
        }
        invalidateGeometry()
        var reloads: [HostedRowItem] = []
        for item in list {
            if let view = surface?.surfaceRowView(for: item), item.hostsRowView {
                update(view, with: item, animated: view.view.layer?.animation(forKey: "position") != nil)
            } else {
                reloads.append(item)
            }
        }
        if !reloads.isEmpty {
            surface?.surfaceReload(items: reloads)
        }
        presentEngine(cause: .theme, animated: false, locations: reflowLocations())
    }

    private func reflowLocations() -> [AnyHashable: ChangeLocation] {
        var locations: [AnyHashable: ChangeLocation] = [:]
        locations.reserveCapacity(list.count)
        for item in list {
            locations[item.stableId] = .reflow
        }
        return locations
    }

    func frameDidChange(from old: NSSize) {
        surface?.surfaceLayout(frame: container.frame, insets: contentInsets)
        let size = frame.size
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
                surface?.surfaceRowView(for: item)?.set(item: item, animated: false)
            } else if oldWidth != frame.width, let view = surface?.surfaceRowView(for: item) {
                view.view.setFrameSize(NSSize(width: frame.width, height: after))
            }
        }
        if changed {
            invalidateGeometry()
        }
    }

    public var scheduleStaleLayout: (DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: $0) }

    func scheduleStaleRowsLayout() {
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
        let stale = list.filter { $0.oldWidth > 0 && $0.oldWidth != width }
        guard !stale.isEmpty else { return }
        for item in stale {
            _ = item.makeSize(width, oldWidth: item.oldWidth)
            layoutView(of: item)
        }
        finishWidthLayout(width)
    }

    private func layoutView(of item: HostedRowItem) {
        surface?.surfaceRowView(for: item)?.set(item: item, animated: false)
    }

    private func finishWidthLayout(_ width: CGFloat) {
        invalidateGeometry()
        presentEngine(cause: .width, animated: false, locations: reflowLocations())
        if width > 0, width == frame.width, !list.isEmpty { surface?.surfaceDidMeasure(width: width) }
    }

    func layoutItemsAfterLiveResize() {
        let width = frame.width
        for item in list {
            _ = item.makeSize(width, oldWidth: item.width)
            layoutView(of: item)
        }
        finishWidthLayout(width)
    }

    public func updateEmpties(animated: Bool = false) {
        guard let emptyItem else { return }
        let surfaceView = surface?.surfaceView
        if isEmpty {
            let previous = emptyPresentation?.item
            let entering = previous.map { $0 != emptyItem || type(of: $0) != type(of: emptyItem) } ?? true
            if entering {
                emptyPresentation?.screen.view.removeFromSuperview()
                emptyPresentation = (emptyItem as? ChatHistoryEmptyOverlayItem)?.makeEmptyOverlay(frame: container.bounds)
            } else {
                emptyPresentation?.item = emptyItem
            }
            guard let emptyView = emptyPresentation?.screen.view else { return }
            if animated {
                publishEmptyMotion(entering ? "enter" : "rise", on: emptyView)
            } else if entering {
                emptyView.publish("historyMotion", .null)
            }
            if emptyView.superview == nil {
                if hasDirectSurface {
                    addViewportAccessory(emptyView, above: mountedViewportAccessories.last ?? container)
                } else {
                    container.addSubview(emptyView)
                }
            }
            updateEmptyFrame()
            surfaceView?._change(opacity: 0, animated: animated)
        } else {
            if let emptyView = emptyPresentation?.screen.view {
                emptyPresentation = nil
                if animated {
                    publishEmptyMotion("leave", on: emptyView)
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { [weak self, weak emptyView] in
                        guard let emptyView, emptyView !== self?.emptyPresentation?.screen.view else { return }
                        emptyView.removeFromSuperview()
                    }
                } else {
                    emptyView.removeFromSuperview()
                }
            }
            surfaceView?._change(opacity: 1, animated: animated)
        }
    }

    private func publishEmptyMotion(_ kind: String, on view: LoomView) {
        view.publish("historyMotion", .record(["kind": .string(kind), "since": .double(CACurrentMediaTime())]))
    }

    public func updateEmptyFrame(transition: ContainedViewLayoutTransition = .immediate) {
        guard let emptyPresentation else { return }
        let view = emptyPresentation.screen.view
        var frame = container.bounds
        if let viewportHeight = projectedViewportFrame?.height ?? container.superview?.frame.height {
            frame.origin.y = viewportHeight - frame.height
        }
        if hasDirectSurface, let parent = container.superview {
            if view.superview !== parent { addViewportAccessory(view, above: mountedViewportAccessories.last ?? container) }
            frame = container.convert(frame, to: parent)
        }
        transition.updateFrame(view: view, frame: frame)
        emptyPresentation.update()
    }

    public func updateEmptyLayout(transition _: ContainedViewLayoutTransition) {
        emptyPresentation?.update()
    }

    @discardableResult public func merge(with transition: ChatHistoryTransition, appearAnimated: Bool = false) -> Bool {
        applyEngineMerge(transition, appearAnimated: appearAnimated, opening: nil, remainder: false, bridge: positionBridge)
    }

    public func mergeOpening(_ transition: ChatHistoryTransition, appearAnimated: Bool, id: AnyHashable, offset: CGFloat, remainder: Bool = false) {
        _ = applyEngineMerge(transition, appearAnimated: appearAnimated, opening: (id, offset), remainder: remainder, bridge: positionBridge)
    }

    private func applyEngineMerge(_ transition: ChatHistoryTransition, appearAnimated: Bool, opening: (id: AnyHashable, offset: CGFloat)?, remainder: Bool, bridge: ChatHistoryPositionBridge) -> Bool {
        if processed.contains(where: { $0.value === transition }) {
            return false
        }
        processed.append(Weak(transition))
        if processed.count > 32 {
            processed.removeFirst(processed.count - 32)
        }
        if transition.isEmpty, opening == nil, lastAppliedScroll == transition.state {
            return false
        }
        lastAppliedScroll = transition.state
        assert(Thread.isMainThread)

        let outer = mergingTransition
        mergingTransition = transition
        defer { mergingTransition = outer }

        let deleted = transition.deleted
        let updated = transition.updated
        previousScrollRect = nil
        resetScroll()

        let preSnapshot = bridge.snapshot()
        let oldEmpty = isEmpty
        let visibleRange = visibleRows()
        let opensHistory = !bridge.hasRows && !startsWithSentPrompt(transition)
        let animatesRows = !first && opening == nil && !transition.isPartOfTransition && !opensHistory
        let isLiveUpdate = transition.state == .none(liveUpdate: true)
        let rowsAnimate = animatesRows && !instantRowGeometry && (transition.animated || isLiveUpdate)
        let previousChangeRows = changeCache.sync(list)
        let changeViewport = HistoryChangeViewport(visible: visibleStableIds(in: visibleRange), following: followsLiveEdge, containsNewest: changeCache.containsNewest)

        var fadingOut = Set<AnyHashable>()
        if rowsAnimate {
            for index in deleted where index < list.count && (visibleRange.indexIn(index) || !transition.animateVisibleOnly) && list[index].animatable {
                fadingOut.insert(list[index].stableId)
            }
        }
        beginMotion(removing: fadingOut, capture: animatesRows && !instantRowGeometry && !transition.isEmpty, reshaping: Set(updated.map { $0.1.stableId }))

        let scale = bridge.scale
        var locations: [AnyHashable: ChangeLocation] = [:]
        for (_, item) in updated {
            guard let previous = self.item(stableId: item.stableId), let anchor = item.resizeAnchor(previous: previous) else { continue }
            locations[item.stableId] = ChatHistoryPositionBridge.location(anchor, oldHeight: ChatLoomHistoryModel.rowHeight(previous), scale: scale)
        }

        let structural = !deleted.isEmpty || !transition.inserted.isEmpty
        if structural {
            for item in list {
                item._index = nil
            }
        }

        var inserted: [HostedRowItem] = []
        var removed: [HostedRowItem] = []
        var instantFades = Set<AnyHashable>()
        var insertedItems: [HostedRowItem] = []
        var insertSignal = Set<AnyHashable>()
        for rdx in deleted.reversed() {
            guard rdx < list.count else { continue }
            let item = list.remove(at: rdx)
            removed.append(item)
            changeCache.remove(at: rdx)
            listhash[item.stableId] = nil
            item._index = nil
        }
        if structural {
            reindexRows()
        }
        if list.isEmpty, !transition.inserted.isEmpty {
            list.reserveCapacity(transition.inserted.count)
            inserted.reserveCapacity(transition.inserted.count)
        }
        for (idx, item) in transition.inserted {
            let animates = rowsAnimate && !isLiveUpdate && (visibleRange.indexIn(idx) || visibleRange.isNone || !transition.animateVisibleOnly)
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
            reindexRows()
        }
        invalidateGeometry()

        var morphable = Set<AnyHashable>()
        var replacements: [(Int, HostedRowItem, Bool)] = []
        for (index, item) in updated {
            var animated = visibleRange.indexIn(index) || !transition.animateVisibleOnly
            switch transition.state {
            case .saveVisible, .none(liveUpdate: false):
                animated = transition.animated
            default:
                break
            }
            animated = animated && animatesRows
            if animated, let previous = self.item(stableId: item.stableId), surface?.surfaceRowView(for: previous) == nil {
                animated = surface?.surfaceIsRealized(previous) == true
                if animated, !instantRowGeometry, !liveScrolling,
                   (item as? ChatHistoryMessageRow)?.presentation.bubbled == (previous as? ChatHistoryMessageRow)?.presentation.bubbled {
                    morphable.insert(item.stableId)
                }
            }
            replacements.append((index, item, animated))
        }
        for (index, item, animated) in replacements {
            replace(item: item, at: index, animated: animated)
        }

        if animatesRows, isLiveUpdate, !oldEmpty {
            insertSignal.formUnion(inserted.lazy.map { $0.stableId })
        } else if animatesRows, !isLiveUpdate, appearAnimated {
            for item in inserted {
                let index = item.index
                guard !deleted.contains(index) else { continue }
                if let current = updated.first(where: { $0.0 == index })?.1, object_getClassName(current) == object_getClassName(item) {
                    continue
                }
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
        #if DEBUG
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
        let changes = ChatHistoryPositionBridge.RowChanges(removed: removed.map { $0.stableId }, inserted: insertedItems, updated: replacements.map { $0.1 })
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
        return true
    }

    private func reindexRows() {
        for (index, item) in list.enumerated() {
            item._index = index
        }
    }

    private func visibleStableIds(in range: NSRange) -> Set<AnyHashable> {
        var ids = Set<AnyHashable>()
        for index in range.min ..< range.max where list.indices.contains(index) {
            ids.insert(list[index].stableId)
        }
        return ids
    }

    private func changePlan(_ changes: HistoryChanges<AnyHashable>, viewport: HistoryChangeViewport<AnyHashable>, decision: Decision, animatesRows: Bool,
                            animatesChanges: Bool, navigates: Bool, follows: Bool, bridge: ChatHistoryPositionBridge) -> HistoryMotionPlan<AnyHashable> {
        let visibleAfter = visibleStableIds(in: visibleRows())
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
            positionBridge.reconcile(decision)
        }
        syncClipFromSurface()
        applyingSurface -= 1
        #if DEBUG
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("engine.present rows=\(list.count) hold=\(hold.map { "\($0.item.stableId)@\($0.rowTop)" } ?? "-") inserted=\(inserted.count) morphing=\(morphing.count) clip=\(clipY) engine=\(positionBridge.engine.offsetPx)")
            if LoomView.glideActive {
                ChatHistoryTrace.log("present during glide rows=\(list.count) hold=\(hold.map { "\($0.item.stableId)@\($0.rowTop)" } ?? "-") inserted=\(inserted.count) morphing=\(morphing.count) engine=\(positionBridge.engine.offsetPx)")
            }
        }
        #endif
        publishViewportChange()
    }

    private func syncClipFromSurface() {
        if let distance = surface?.surfaceDistance {
            clipY = minimumY + distance
        } else if positionBridge.hasRows {
            clipY = minimumY + positionBridge.distance(forEngineOffset: positionBridge.engine.offsetPx)
        }
    }

    private func presentEngine(cause: TransactionCause, animated: Bool, locations: [AnyHashable: ChangeLocation] = [:]) {
        let bridge = positionBridge
        let decision = bridge.transact(cause: cause, animated: animated, locations: locations)
        if cause == .insets, animated, bridge.glide == nil, bridge.tracking == nil, decision.mode.kind != .pinned, decision.mode.navigating == nil,
           case .none = decision.navigation, let target = bridge.loomDistance(for: decision.offsetPx), let current = surface?.surfaceDistance, abs(target - current) > 0.5 {
            presentForEngine(nil, hold: nil)
            moveEngineOffset(decision, animated: true)
        } else {
            presentForEngine(decision, hold: bridge.hold(for: decision), anchored: bridge.holdsDisplayed(decision))
        }
        bridge.perform(decision)
        clipDidChange()
    }

    func resolveEngineWindow(_ resolution: TargetResolution) {
        let bridge = positionBridge
        let decision = bridge.transact(resolutions: [resolution], cause: .history, animated: true)
        presentForEngine(decision, hold: bridge.hold(for: decision))
        bridge.perform(decision)
        clipDidChange()
    }

    func republishForEngine(_ decision: Decision) {
        let bridge = positionBridge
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
        guard let distance = positionBridge.loomDistance(for: decision.offsetPx) else { return }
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
    public var defersFocusUntilAppear = false
    private var hasAppeared = false
    private var focusAfterAppear: (() -> Void)?

    public func historyDidAppear() {
        hasAppeared = true
        let pending = focusAfterAppear
        focusAfterAppear = nil
        pending?()
    }

    func playEngineFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?, action: (() -> Void)?) {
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
            if index(of: current) != nil, let view = surface?.surfaceRowView(for: current) {
                playFocus(current, view: view, innerId: innerId, text: text, range: range)
                played = true
            } else {
                played = surface?.surfacePlayFocus(current, innerId: innerId, text: text, range: range) == true
            }
            ChatHistoryTrace.log("engine.focus \(stableId) attempt=\(number) played=\(played)")
            if played || CACurrentMediaTime() - started >= 1.5 {
                action?()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { attempt(number + 1) }
            }
        }
        attempt(0)
    }


    func containerDidMoveToWindow() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.positionBridge.visibility(self.container.window != nil)
            self.updateEmptyFrame()
        }
    }

    private func submitEngine(_ intent: Intent?) {
        guard let intent else { return }
        let bridge = positionBridge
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

    private func measure(_ item: HostedRowItem, oldWidth: CGFloat) {
        guard frame.width > 0 else { return }
        if item.premeasuredWidth != frame.width {
            _ = item.makeSize(frame.width, oldWidth: oldWidth)
        }
        item.premeasuredWidth = nil
    }

    private func insert(_ item: HostedRowItem, at index: Int) {
        listhash[item.stableId] = item
        let at = min(index, list.count)
        list.insert(item, at: at)
        item.owner = self
        item._index = at
        measure(item, oldWidth: item.oldWidth)
    }

    private func replace(item: HostedRowItem, at index: Int, animated: Bool) {
        guard index < count else { return }
        let previous = list[index]
        let view = surface?.surfaceRowView(for: previous)
        listhash[previous.stableId] = nil
        list[index] = item
        listhash[item.stableId] = item
        item.owner = self
        item._index = index
        measure(item, oldWidth: previous.oldWidth)
        invalidateGeometry()
        if let view, item.hostsRowView {
            view.set(item: item, animated: animated)
            settleInstantFrame(view, size: NSMakeSize(frame.width, ChatLoomHistoryModel.rowHeight(item)))
        }
    }

    public func scroll(to state: TableScrollState, toVisible: Bool = false, completion: @escaping (Bool) -> Void = { _ in }) {
        let bridge = positionBridge
        guard let intent = bridge.intent(for: state, opening: !bridge.hasRows, skipsWhenVisible: toVisible, completion: completion) else {
            completion(false)
            return
        }
        submitEngine(intent)
    }

    public func playFocus(_ item: HostedRowItem, view: HostedRowView, innerId: AnyHashable?, text: String?, range: NSRange?) {
        if surface?.surfacePlayFocus(item, innerId: innerId, text: text, range: range) == true {
            return
        }
        view.focusAnimation(innerId, text: text, range: range)
    }

    private func viewForInteraction(_ stableId: AnyHashable) -> HostedRowView? {
        guard let item = findItem(stableId), let index = index(of: item), let view = surface?.surfaceRowView(for: item) else { return nil }
        let viewport = viewportRect(ofRow: index)
        guard viewport.maxY > 0, viewport.minY < frame.height else { return nil }
        return view
    }

    public func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        viewForInteraction(stableId)?.view
    }

    public func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        if let view = contentInteractionView(for: stableId, animateIn: animateIn) {
            return InteractionContentAnchor(view: view)
        }
        return InteractionContentAnchor(region: { [weak self] in
            guard let self, let item = self.findItem(stableId) else { return nil }
            return self.surface?.surfaceDrawnInteractionRegion(for: item, innerId: stableId)
        })
    }

    public func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}

    public func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

    public func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget? {
        let index = row(atWindowPoint: point)
        guard index != -1, let item = optionalItem(at: index) else { return nil }
        if surface?.surfaceRowView(for: item) != nil {
            return nil
        }
        return surface?.surfaceDrawnFile(atWindow: point)
    }

    public func accessibilityRowElements() -> [Any] {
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
            if NSLocationInRange(row, visible), let view = surface?.surfaceRowView(for: item), !view.view.isHidden, !view.isAccessibilityElement() {
                result.append(contentsOf: NSAccessibility.unignoredChildren(from: [view.view]))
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
