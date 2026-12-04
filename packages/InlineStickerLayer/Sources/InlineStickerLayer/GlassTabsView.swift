import Cocoa
import LoomNative
import LoomUI
import TelegramCore
import TelegramTheme

public protocol GlassTabCaption: AnyObject {
    var view: NSView { get }
    func updateTitle(_ title: NSAttributedString) -> CGSize
    func placeTitle(in frame: CGRect)
}

public final class GlassTabsView: View, HorizontalScrollConsuming {
    public struct Icon {
        let id: AnyHashable
        let file: TelegramMediaFile

        public init(id: AnyHashable, file: TelegramMediaFile) {
            self.id = id
            self.file = file
        }
    }

    public struct Tab {
        let id: Int64
        let title: String
        let icons: [Icon]
        let accessibilityTitle: String?

        public init(id: Int64, title: String, icons: [Icon] = [], accessibilityTitle: String? = nil) {
            self.id = id
            self.title = title
            self.icons = icons
            self.accessibilityTitle = accessibilityTitle
        }
    }

    public static let height: CGFloat = 40
    public var shouldAnimateSelection: (() -> Bool)?
    public var makeCaption: (() -> (any GlassTabCaption)?)?
    private static let lensInset: CGFloat = 3
    private static let itemInset: CGFloat = 16
    private static let iconSize: CGFloat = 18
    private static let iconSpacing: CGFloat = 1
    private static let titleIconSpacing: CGFloat = 2

    private final class ItemView: View {
        private var textView: LoomAttributedText?
        private var caption: (any GlassTabCaption)?
        private var titleSize: CGSize = .zero
        private var iconViews: [AnyHashable: InlineStickerView] = [:]
        private var iconOrder: [AnyHashable] = []
        private(set) var contentWidth: CGFloat = 0
        var accessibilityTitle: String = ""
        var accessibilityIsCurrent: () -> Bool = { false }
        var accessibilityPress: () -> Void = {}
        var accessibilityMenu: () -> Bool = { false }

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
        }

        func installCaption(_ caption: (any GlassTabCaption)?) {
            if let caption {
                self.caption = caption
                addSubview(caption.view)
            } else {
                let view = LoomAttributedText(frame: .zero)
                textView = view
                addSubview(view)
            }
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func isAccessibilityElement() -> Bool {
            return TGUIKitAccessibility.isEnabled
        }

        override func accessibilityRole() -> NSAccessibility.Role? {
            return .radioButton
        }

        override func accessibilityLabel() -> String? {
            return accessibilityTitle
        }

        override func accessibilityValue() -> Any? {
            return NSNumber(value: accessibilityIsCurrent())
        }

        override func isAccessibilitySelected() -> Bool {
            return accessibilityIsCurrent()
        }

        override func accessibilityChildren() -> [Any]? {
            return []
        }

        override func accessibilityPerformPress() -> Bool {
            accessibilityPress()
            return true
        }

        override func accessibilityPerformShowMenu() -> Bool {
            return accessibilityMenu()
        }

        func update(tab: Tab, account: Account, color: NSColor, animated: Bool) {
            accessibilityTitle = tab.accessibilityTitle ?? tab.title
            let title = NSAttributedString.initialize(string: tab.title, color: color, font: .medium(.title))
            if let caption {
                titleSize = caption.updateTitle(title)
            } else if let textView {
                textView.update(title, width: .greatestFiniteMagnitude, lineLimit: 1)
                titleSize = textView.frame.size
            }

            var validIds: [AnyHashable] = []
            for icon in tab.icons {
                let id = icon.id
                validIds.append(id)
                if iconViews[id] == nil {
                    let size = NSMakeSize(GlassTabsView.iconSize, GlassTabsView.iconSize)
                    let view = InlineStickerView(account: account, file: icon.file, size: size, playPolicy: .playCount(1))
                    addSubview(view)
                    iconViews[id] = view
                    if animated {
                        view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                        view.layer?.animateScaleCenter(from: 0.01, to: 1, duration: 0.2)
                    }
                }
            }
            for (id, view) in iconViews where !validIds.contains(id) {
                iconViews.removeValue(forKey: id)
                if animated {
                    view.layer?.animateScaleCenter(from: 1, to: 0.01, duration: 0.25, removeOnCompletion: false)
                }
                performSubviewRemoval(view, animated: animated, duration: 0.25)
            }
            iconOrder = validIds

            var width = titleSize.width
            if !validIds.isEmpty {
                width += GlassTabsView.iconSpacing + CGFloat(validIds.count) * (GlassTabsView.iconSize + GlassTabsView.iconSpacing)
            }
            contentWidth = width
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let originX = floorToScreenPixels(backingScaleFactor, (frame.width - contentWidth) / 2)
            let titleFrame = CGRect(origin: CGPoint(x: originX, y: floorToScreenPixels(backingScaleFactor, (frame.height - titleSize.height) / 2)), size: titleSize)
            caption?.placeTitle(in: titleFrame)
            textView?.setFrameOrigin(titleFrame.origin)
            var iconX = titleFrame.maxX + GlassTabsView.titleIconSpacing
            for id in iconOrder {
                if let view = iconViews[id] {
                    view.setFrameOrigin(NSMakePoint(iconX, floorToScreenPixels(backingScaleFactor, (frame.height - view.frame.height) / 2)))
                    iconX += GlassTabsView.iconSize + GlassTabsView.iconSpacing
                }
            }
        }
    }

    private enum ScrollAxis {
        case horizontal
        case vertical
    }

    private struct SelectionGesture {
        let start: NSPoint
        let center: CGFloat
        let range: ClosedRange<CGFloat>
        var position: CGFloat
        var isDragging = false
    }

    private let glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: GlassTabsView.height / 2, hasShadow: true, hasBorder: true)
    private let clipView = View()
    private let contentView = View()
    private let selectionView = View()
    private var itemViews: [Int64: ItemView] = [:]

    private var tabs: [Tab] = []
    private var selectedId: Int64?
    private var selectionPosition: CGFloat?
    private var scrollOffset: CGFloat = 0
    private var scrollAnimation: DisplayLinkAnimator?
    private var scrollAxis: ScrollAxis?
    private var pendingScrollEvents: [NSEvent] = []
    private var currentTheme: TelegramPresentationTheme = theme
    private var account: Account?
    private var focusSelectedOnLayout = false
    private lazy var lens: GlassSelectionLens = {
        let lens = GlassSelectionLens(host: self, selectionView: selectionView)
        lens.onCancel = { [weak self] in
            self?.cancelSelection(animated: true)
        }
        return lens
    }()
    private var gesture: SelectionGesture?

    public var tintColor: NSColor? {
        didSet {
            guard tintColor != oldValue else { return }
            glass.customTint = tintColor
            refreshAppearance()
        }
    }

    public var groupAccessibilityLabel: String?
    public var didSelect: ((Int64) -> Void)?
    public var menuItems: ((Int64, Int) -> [ContextMenuItem])?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        isHidden = true
        addSubview(glass)
        clipView.layer?.masksToBounds = true
        clipView.layer?.cornerRadius = (GlassTabsView.height - GlassTabsView.lensInset * 2) / 2
        addSubview(clipView)
        clipView.addSubview(contentView)
        selectionView.isHidden = true
        selectionView.layer?.cornerRadius = (GlassTabsView.height - GlassTabsView.lensInset * 2) / 2
        contentView.addSubview(selectionView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && !isHidden && !tabs.isEmpty
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        return .tabGroup
    }

    public override func accessibilityLabel() -> String? {
        return groupAccessibilityLabel
    }

    public override func accessibilityChildren() -> [Any]? {
        return isHidden ? [] : tabs.compactMap { itemViews[$0.id] }
    }

    public override var isHidden: Bool {
        didSet {
            if isHidden {
                scrollAnimation = nil
                scrollAxis = nil
                pendingScrollEvents.removeAll()
                cancelSelection(animated: false)
            }
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scrollAnimation = nil
        scrollAxis = nil
        pendingScrollEvents.removeAll()
        cancelSelection(animated: false)
    }

    public func index(of id: Int64) -> Int? {
        return tabs.firstIndex(where: { $0.id == id })
    }

    public func contains(_ id: Int64) -> Bool {
        return index(of: id) != nil
    }

    private var itemFrames: [NSRect] {
        var x: CGFloat = 0
        return tabs.map { tab in
            let width = (itemViews[tab.id]?.contentWidth ?? 0) + GlassTabsView.itemInset * 2
            let frame = NSMakeRect(x, 0, width, GlassTabsView.height - GlassTabsView.lensInset * 2)
            x = frame.maxX
            return frame
        }
    }

    private var contentWidth: CGFloat {
        return itemFrames.last?.maxX ?? 0
    }

    public func size(fitting width: CGFloat) -> NSSize {
        return NSMakeSize(min(width, contentWidth + GlassTabsView.lensInset * 2), GlassTabsView.height)
    }

    public func update(tabs: [Tab], selected: Int64?, account: Account, animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.4, curve: .spring) : .immediate
        let previousIds = Set(self.tabs.map { $0.id })
        if gesture != nil, self.tabs.map({ $0.id }) != tabs.map({ $0.id }) {
            finishGesture()
        }

        self.tabs = tabs
        self.selectedId = selected
        self.account = account
        self.isHidden = tabs.isEmpty

        let validIds = Set(tabs.map { $0.id })
        for (id, view) in itemViews where !validIds.contains(id) {
            itemViews.removeValue(forKey: id)
            if animated {
                view.layer?.animateScaleCenter(from: 1, to: 0.01, duration: 0.25, removeOnCompletion: false)
            }
            performSubviewRemoval(view, animated: animated, duration: 0.25)
        }
        for tab in tabs {
            let view: ItemView
            if let current = itemViews[tab.id] {
                view = current
            } else {
                view = ItemView(frame: .zero)
                view.installCaption(makeCaption?())
                contentView.addSubview(view)
                itemViews[tab.id] = view
            }
            let id = tab.id
            view.accessibilityIsCurrent = { [weak self] in
                guard let self, let position = self.selectionPosition, let index = self.index(of: id) else {
                    return false
                }
                return Int(position.rounded()) == index
            }
            view.accessibilityPress = { [weak self] in
                if let self, let index = self.index(of: id) {
                    self.activateTab(at: index)
                }
            }
            view.accessibilityMenu = { [weak self, weak view] in
                guard let self, self.menuItems != nil, let view, let window = self.window else {
                    return false
                }
                let point = view.convert(NSMakePoint(view.bounds.midX, view.bounds.midY), to: nil)
                guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else {
                    return false
                }
                self.rightMouseDown(with: event)
                return true
            }
            view.update(tab: tab, account: account, color: tintColor == nil ? currentTheme.colors.text : .white, animated: animated && previousIds.contains(tab.id))
        }

        let frames = itemFrames
        for (tab, itemFrame) in zip(tabs, frames) {
            guard let view = itemViews[tab.id] else {
                continue
            }
            if !previousIds.contains(tab.id) {
                view.frame = itemFrame
                if animated, !previousIds.isEmpty {
                    view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    view.layer?.animateScaleCenter(from: 0.01, to: 1, duration: 0.3)
                }
            } else {
                transition.updateFrame(view: view, frame: itemFrame)
            }
            view.needsLayout = true
        }

        let position = selected.flatMap { index(of: $0) }.map { CGFloat($0) }
        if selectionPosition != position {
            focusSelectedOnLayout = true
        }
        selectionPosition = position
    }

    public func apply(frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: self, frame: frame)
        updateLayout(size: frame.size, transition: transition)
    }

    public func setSelection(position: CGFloat, animated: Bool) {
        let animated = animated && shouldAnimateSelection?() != false
        if gesture != nil {
            finishGesture()
        }
        if !animated {
            selectionView.layer?.removeAllAnimations()
        }
        if selectionPosition != position || scrollAnimation == nil {
            focusSelectedOnLayout = true
        }
        selectionPosition = position
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        guard let theme = theme as? TelegramPresentationTheme else {
            return
        }
        currentTheme = theme
        refreshAppearance()
    }

    private func refreshAppearance() {
        if let account {
            let position = selectionPosition
            let focusSelected = focusSelectedOnLayout
            update(tabs: tabs, selected: selectedId, account: account, animated: false)
            selectionPosition = position
            focusSelectedOnLayout = focusSelected
        }
        updateLayout(size: frame.size, transition: .immediate)
    }

    private func selectionFrame(at position: CGFloat, frames: [NSRect]) -> NSRect {
        let clamped = min(max(position, 0), CGFloat(frames.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, frames.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = frames[lower].minX + (frames[upper].minX - frames[lower].minX) * progress
        let width = frames[lower].width + (frames[upper].width - frames[lower].width) * progress
        return NSMakeRect(minX, 0, width, frames[lower].height)
    }

    private func position(at x: CGFloat, frames: [NSRect]) -> CGFloat {
        for index in 0 ..< max(0, frames.count - 1) where x < frames[index + 1].midX {
            let distance = frames[index + 1].midX - frames[index].midX
            return CGFloat(index) + min(1, max(0, (x - frames[index].midX) / max(1, distance)))
        }
        return CGFloat(max(0, frames.count - 1))
    }

    private func clampedScrollOffset(_ offset: CGFloat, visibleWidth: CGFloat) -> CGFloat {
        return max(0, min(offset, contentWidth - visibleWidth))
    }

    private func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if lens.updateMode(content: [clipView]) {
            finishGesture()
        }
        let viewportChanged = clipView.frame.width != max(0, size.width - GlassTabsView.lensInset * 2)
        let focusSelected = focusSelectedOnLayout || (viewportChanged && scrollAnimation != nil)
        focusSelectedOnLayout = false
        if focusSelected {
            scrollAnimation = nil
        }
        selectionView.backgroundColor = tintColor == nil ? currentTheme.colors.text.withAlphaComponent(currentTheme.colors.isDark ? 0.1 : 0.075) : NSColor.white.withAlphaComponent(0.15)

        transition.updateFrame(view: glass, frame: size.bounds)
        glass.updateLayout(size: size, transition: transition)

        let inset = GlassTabsView.lensInset
        let clipFrame = NSMakeRect(inset, inset, max(0, size.width - inset * 2), max(0, size.height - inset * 2))
        transition.updateFrame(view: clipView, frame: clipFrame)

        let frames = itemFrames
        var selection: NSRect?
        if let position = selectionPosition, !frames.isEmpty {
            selection = selectionFrame(at: position, frames: frames)
        }

        scrollOffset = clampedScrollOffset(scrollOffset, visibleWidth: clipFrame.width)
        var targetOffset = scrollOffset
        if focusSelected, let selection {
            let leading = selection.minX
            let trailing = selection.maxX - clipFrame.width
            let revealRange = min(leading, trailing) ... max(leading, trailing)
            targetOffset = clampedScrollOffset(min(max(scrollOffset, revealRange.lowerBound), revealRange.upperBound), visibleWidth: clipFrame.width)
        }
        let revealsSelection = targetOffset != scrollOffset
        contentView.frame = NSMakeRect(-scrollOffset, 0, max(contentWidth, clipFrame.width), clipFrame.height)

        if let selection {
            if revealsSelection {
                selectionView.layer?.removeAllAnimations()
            }
            let selectionTransition: ContainedViewLayoutTransition = selectionView.isHidden || revealsSelection || scrollAnimation != nil ? .immediate : transition
            selectionView.isHidden = false
            selectionTransition.updateFrame(view: selectionView, frame: selection)
        } else {
            selectionView.isHidden = true
        }

        if revealsSelection {
            finishGesture()
            lens.reset()
            if transition.isAnimated, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                scrollAnimation = DisplayLinkAnimator(duration: 0.22, from: scrollOffset, to: targetOffset, update: { [weak self] offset in
                    self?.scroll(to: offset)
                }, completion: { [weak self] in
                    self?.scrollAnimation = nil
                })
            } else {
                scroll(to: targetOffset)
            }
        } else {
            updateLens(transition: scrollAnimation == nil ? transition : .immediate)
        }
    }

    private func scroll(to offset: CGFloat) {
        scrollOffset = clampedScrollOffset(offset, visibleWidth: clipView.frame.width)
        contentView.setFrameOrigin(NSMakePoint(-scrollOffset, 0))
        updateLens(transition: .immediate)
    }

    private func updateLens(transition: ContainedViewLayoutTransition) {
        let frames = itemFrames
        let position = gesture?.position ?? selectionPosition
        let selection = position.flatMap { frames.isEmpty ? nil : contentView.convert(selectionFrame(at: $0, frames: frames), to: self) }
        let visible = clipView.bounds
        let sources: [NSView] = tabs.compactMap { tab in
            guard let view = itemViews[tab.id], visible.contains(view.convert(view.bounds, to: clipView)) else {
                return nil
            }
            return view
        }
        lens.update(selection: selection, clip: clipView.frame, lifted: gesture != nil, sources: sources, appearance: currentTheme.appearance, transition: transition)
    }

    private func beginSelection(at point: NSPoint) -> Bool {
        if lens.updateMode(content: [clipView]) {
            finishGesture()
        }
        guard lens.liftsOnPress, !isHidden, let tab = tabId(at: point) else {
            return false
        }
        finishGesture()
        let frames = itemFrames
        let visible = NSMakeRect(scrollOffset, 0, clipView.frame.width, clipView.frame.height)
        guard visible.contains(frames[tab.index]) else {
            return false
        }
        let fullyVisible = frames.indices.filter { visible.contains(frames[$0]) }
        let lower = fullyVisible.first ?? tab.index
        let upper = fullyVisible.last ?? tab.index
        gesture = SelectionGesture(start: point, center: frames[tab.index].midX, range: CGFloat(lower) ... CGFloat(upper), position: CGFloat(tab.index))
        lens.startTracking()
        updateLens(transition: .animated(duration: 0.4, curve: .spring))
        return true
    }

    private func updateSelection(at point: NSPoint) {
        guard var gesture, gesture.isDragging || abs(point.x - gesture.start.x) >= 3 else {
            return
        }
        gesture.isDragging = true
        let position = min(max(self.position(at: gesture.center + point.x - gesture.start.x, frames: itemFrames), gesture.range.lowerBound), gesture.range.upperBound)
        let changed = gesture.position != position
        gesture.position = position
        self.gesture = gesture
        if changed {
            updateLens(transition: .immediate)
        }
    }

    private func endSelection(at point: NSPoint) {
        guard let current = gesture else {
            return
        }
        if current.isDragging {
            updateSelection(at: point)
        } else if !bounds.contains(point) {
            cancelSelection(animated: true)
            return
        }
        let index = Int((gesture?.position ?? current.position).rounded())
        finishGesture()
        guard tabs.indices.contains(index) else {
            updateLens(transition: .animated(duration: 0.4, curve: .spring))
            return
        }
        activateTab(at: index)
    }

    private func activateTab(at index: Int) {
        let id = tabs[index].id
        setSelection(position: CGFloat(index), animated: true)
        didSelect?(id)
    }

    private func cancelSelection(animated: Bool) {
        guard gesture != nil else {
            return
        }
        finishGesture()
        updateLens(transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    private func finishGesture() {
        gesture = nil
        lens.stopTracking()
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    private func tabId(at point: NSPoint) -> (id: Int64, index: Int)? {
        guard clipView.bounds.contains(clipView.convert(point, from: self)) else {
            return nil
        }
        let location = contentView.convert(point, from: self)
        for (index, itemFrame) in itemFrames.enumerated() where location.x >= itemFrame.minX && location.x < itemFrame.maxX {
            return (tabs[index].id, index)
        }
        return nil
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    public override var mouseDownCanMoveWindow: Bool {
        return false
    }

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            scrollAnimation = nil
            _ = beginSelection(at: convert(event.locationInWindow, from: nil))
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        updateSelection(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if gesture != nil {
            endSelection(at: point)
            return
        }
        guard !event.modifierFlags.contains(.control) else {
            return
        }
        if let tab = tabId(at: point) {
            activateTab(at: tab.index)
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let tab = tabId(at: point), let items = menuItems?(tab.id, tab.index), !items.isEmpty else {
            return
        }
        ContextMenu.show(items: items, view: self, event: event)
    }

    public func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        return !isHidden && contentWidth > clipView.frame.width && bounds.contains(convert(windowPoint, from: nil))
    }

    public override func scrollWheel(with event: NSEvent) {
        let phase = event.phase
        let momentum = event.momentumPhase
        let isDiscrete = phase.isEmpty && momentum.isEmpty
        if isDiscrete || phase.contains(.mayBegin) || phase.contains(.began) {
            scrollAxis = nil
            pendingScrollEvents.removeAll()
        }

        guard scrollAxis != nil || (momentum.isEmpty && contentWidth > clipView.frame.width) else {
            super.scrollWheel(with: event)
            return
        }

        let finished = phase.contains(.ended) || phase.contains(.cancelled)
        var events = [event]
        if scrollAxis == nil {
            if phase.contains(.mayBegin) {
                return
            }
            let hasDelta = event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0
            if hasDelta || phase.contains(.began) {
                pendingScrollEvents.append(event)
                events.removeAll()
            }
            let movement = pendingScrollEvents.reduce(into: NSPoint.zero) { total, sample in
                total.x += abs(sample.scrollingDeltaX)
                total.y += abs(sample.scrollingDeltaY)
            }
            if !isDiscrete, !finished, max(movement.x, movement.y) < 4 {
                return
            }
            scrollAxis = movement.x > movement.y ? .horizontal : .vertical
            events.insert(contentsOf: pendingScrollEvents, at: 0)
            pendingScrollEvents.removeAll()
        }

        let horizontal = scrollAxis == .horizontal
        if isDiscrete || phase.contains(.cancelled) || momentum.contains(.ended) || momentum.contains(.cancelled) {
            scrollAxis = nil
        }

        if horizontal {
            let delta = events.reduce(CGFloat.zero) { total, sample in
                total + sample.scrollingDeltaX * (sample.hasPreciseScrollingDeltas ? 1 : 10)
            }
            if delta != 0 {
                scrollAnimation = nil
                if gesture != nil {
                    finishGesture()
                    lens.reset()
                }
                scroll(to: scrollOffset - delta)
            }
        } else {
            for sample in events {
                super.scrollWheel(with: sample)
            }
        }
    }
}
