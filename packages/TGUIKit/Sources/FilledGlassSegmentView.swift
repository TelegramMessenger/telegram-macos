import Cocoa
import ColorPalette

public final class FilledGlassSegmentView: View {
    public static let height: CGFloat = 40
    public static let compactHeight: CGFloat = 30
    private static let lensInset: CGFloat = 3
    private static let itemInset: CGFloat = 16

    private var glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: FilledGlassSegmentView.height / 2, hasShadow: true, hasBorder: true)
    private let viewport = View()
    private let selectionView = View()
    private var labels: [TextView] = []
    private var titles: [String] = []
    private var selectedIndex: Int?
    private var selectionPosition: CGFloat?
    private lazy var lens = GlassSelectionLens(host: viewport, selectionView: selectionView)
    private var lifted = false

    private var scrollOffset: CGFloat = 0

    public var didSelect: ((Int) -> Void)?
    public var isCompact = false {
        didSet {
            guard oldValue != isCompact else { return }
            glass.cornerRadius = controlHeight / 2
            selectionView.layer?.cornerRadius = (controlHeight - Self.lensInset * 2) / 2
            updateTheme()
        }
    }
    public var controlHeight: CGFloat {
        return isCompact ? Self.compactHeight : Self.height
    }
    public var allowsReselection = false
    public var isEnabled = true {
        didSet {
            alphaValue = isEnabled ? 1 : 0.45
            setAccessibilityEnabled(isEnabled)
        }
    }
    private var currentTheme = presentation
    private var usesDarkAppearance = false

    public func useDarkAppearance() {
        guard !usesDarkAppearance else { return }
        usesDarkAppearance = true
        appearance = darkPalette.appearance
        glass.removeFromSuperview()
        glass = LiquidGlassView(frame: bounds, cornerRadius: controlHeight / 2, hasShadow: true, hasBorder: true, forceAppearance: .forceDark)
        addSubview(glass, positioned: .below, relativeTo: viewport)
        updateTheme()
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        addSubview(glass)
        selectionView.isHidden = true
        selectionView.layer?.cornerRadius = (FilledGlassSegmentView.height - FilledGlassSegmentView.lensInset * 2) / 2
        addSubview(viewport)
        viewport.addSubview(selectionView)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(titles: [String], selectedIndex: Int, animated: Bool) {
        if self.titles != titles {
            self.titles = titles
            while labels.count > titles.count {
                labels.removeLast().removeFromSuperview()
            }
            while labels.count < titles.count {
                let label = TextView()
                label.userInteractionEnabled = false
                label.isSelectable = false
                (lens.contentView ?? viewport).addSubview(label)
                labels.append(label)
            }
            updateTheme()
        }
        setSelected(selectedIndex, animated: animated)
        updateAccessibilityValue()
        setAccessibilityCustomActions(titles.enumerated().map { index, title in
            NSAccessibilityCustomAction(name: title) { [weak self] in
                guard let self, self.isEnabled else { return false }
                self.setSelected(index, animated: true)
                self.didSelect?(index)
                return true
            }
        })
    }

    private func updateAccessibilityValue() {
        if let selectedIndex, titles.indices.contains(selectedIndex) {
            setAccessibilityValue(titles[selectedIndex])
        }
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        currentTheme = theme
        updateTheme()
    }

    private func updateTheme() {
        let colors = currentTheme.colors
        let dark = usesDarkAppearance
        let textColor = dark ? NSColor.white : colors.text
        selectionView.backgroundColor = textColor.withAlphaComponent(dark || colors.isDark ? 0.1 : 0.075)
        for (label, title) in zip(labels, titles) {
            let layout = TextViewLayout(.initialize(string: title, color: textColor, font: isCompact ? .medium(.text) : .medium(.title)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            label.update(layout)
        }
        needsLayout = true
    }

    private func setSelected(_ index: Int, animated: Bool) {
        guard selectedIndex != index else {
            return
        }
        selectedIndex = index
        updateAccessibilityValue()
        revealSegment(at: index)
        setSelection(position: CGFloat(index), animated: animated)
    }

    private func setSelection(position: CGFloat, animated: Bool) {
        if !animated {
            selectionView.layer?.removeAllAnimations()
        }
        selectionPosition = position
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    private func selectionFrame(at position: CGFloat, slots: [NSRect]) -> NSRect {
        let clamped = min(max(position, 0), CGFloat(slots.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, slots.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = slots[lower].minX + (slots[upper].minX - slots[lower].minX) * progress
        let width = slots[lower].width + (slots[upper].width - slots[lower].width) * progress
        return NSMakeRect(minX, slots[lower].minY, width, slots[lower].height)
    }

    private func position(forCenterX x: CGFloat, slots: [NSRect]) -> CGFloat {
        let centers = slots.map { $0.midX }
        for index in 0 ..< max(centers.count - 1, 0) where x < centers[index + 1] {
            return CGFloat(index) + max(0, x - centers[index]) / (centers[index + 1] - centers[index])
        }
        return CGFloat(max(centers.count - 1, 0))
    }

    private var availableWidth: CGFloat {
        return max(0, bounds.width - Self.lensInset * 2)
    }

    private var slotWidths: [CGFloat] {
        let itemWidths = labels.map { $0.frame.width + Self.itemInset * 2 }
        return filledGlassSegmentSlotWidths(itemWidths: itemWidths, availableWidth: availableWidth, paddingAllowance: Self.lensInset * 2) ?? itemWidths
    }

    private var maximumScrollOffset: CGFloat {
        return max(0, slotWidths.reduce(0, +) - availableWidth)
    }

    private var slotFrames: [NSRect] {
        var x = Self.lensInset - scrollOffset
        return slotWidths.map { width in
            let slot = NSMakeRect(x, Self.lensInset, width, controlHeight - Self.lensInset * 2)
            x = slot.maxX
            return slot
        }
    }

    public func visibleFrame(forSegmentAt index: Int) -> NSRect? {
        let slots = slotFrames
        guard slots.indices.contains(index) else { return nil }
        let visibleFrame = slots[index].intersection(bounds)
        return visibleFrame.isEmpty ? nil : visibleFrame
    }

    private func revealSegment(at index: Int) {
        let slots = slotFrames
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        let leadingEdge = Self.lensInset
        let trailingEdge = bounds.width - Self.lensInset
        if slot.minX < leadingEdge || slot.width > availableWidth {
            scrollOffset += slot.minX - leadingEdge
        } else if slot.maxX > trailingEdge {
            scrollOffset += slot.maxX - trailingEdge
        }
    }

    private func scrollSegments(to offset: CGFloat) {
        let offset = min(max(0, offset), maximumScrollOffset)
        guard scrollOffset != offset else { return }
        scrollOffset = offset
        updateLayout(size: bounds.size, transition: .immediate)
    }

    private func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if lens.updateMode(content: labels) {
            lifted = false
        }
        transition.updateFrame(view: glass, frame: size.bounds)
        glass.updateLayout(size: size, transition: transition)

        let maximumOffset = maximumScrollOffset
        if viewport.frame.width != size.width, let selectedIndex {
            revealSegment(at: selectedIndex)
        }
        scrollOffset = min(max(0, scrollOffset), maximumOffset)
        viewport.frame = size.bounds
        viewport.layer?.masksToBounds = maximumOffset > 0
        viewport.layer?.cornerRadius = maximumOffset > 0 ? size.height / 2 : 0

        let slots = slotFrames
        for (label, slot) in zip(labels, slots) {
            label.setFrameOrigin(NSMakePoint(slot.minX + floorToScreenPixels(backingScaleFactor, (slot.width - label.frame.width) / 2), floorToScreenPixels(backingScaleFactor, (size.height - label.frame.height) / 2)))
        }

        var selection: NSRect?
        if let selectionPosition, !slots.isEmpty {
            let frame = selectionFrame(at: selectionPosition, slots: slots)
            let selectionTransition: ContainedViewLayoutTransition = selectionView.isHidden ? .immediate : transition
            selectionView.isHidden = false
            selectionTransition.updateFrame(view: selectionView, frame: frame)
            selection = frame
        } else {
            selectionView.isHidden = true
        }
        lens.update(selection: selection, lifted: lifted, sources: labels, appearance: usesDarkAppearance ? (appearance ?? currentTheme.appearance) : currentTheme.appearance, transition: transition)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    public override var mouseDownCanMoveWindow: Bool {
        return false
    }

    public override func scrollWheel(with event: NSEvent) {
        let horizontal = event.scrollingDeltaX
        let delta = event.modifierFlags.contains(.shift) && horizontal == 0 ? event.scrollingDeltaY : horizontal
        guard maximumScrollOffset > 0, delta != 0, abs(delta) >= abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        scrollSegments(to: scrollOffset - delta)
    }

    public override func mouseDown(with event: NSEvent) {
        let slots = slotFrames
        let start = convert(event.locationInWindow, from: nil)
        guard isEnabled, let window, !slots.isEmpty else {
            return
        }
        let pressedIndex = slots.firstIndex(where: { start.x < $0.maxX }) ?? slots.count - 1
        let startOffset = scrollOffset
        let canScroll = maximumScrollOffset > 0
        var position = CGFloat(pressedIndex)
        var moved = false
        lens.updateMode(content: labels)
        lifted = !canScroll && lens.liftsOnPress
        if !canScroll && (pressedIndex != selectedIndex || lifted) {
            setSelection(position: position, animated: true)
        }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .pressure]) {
            if next.type == .leftMouseUp {
                if canScroll && moved {
                    break
                }
                let index = Int(position.rounded())
                lifted = false
                if moved || bounds.contains(convert(next.locationInWindow, from: nil)) {
                    let shouldNotify = index != selectedIndex || allowsReselection
                    selectedIndex = index
                    revealSegment(at: index)
                    setSelection(position: CGFloat(index), animated: true)
                    updateAccessibilityValue()
                    if shouldNotify {
                        didSelect?(index)
                    }
                } else if let selectedIndex {
                    setSelection(position: CGFloat(selectedIndex), animated: true)
                } else {
                    updateLayout(size: frame.size, transition: .animated(duration: 0.4, curve: .spring))
                }
                break
            }
            guard next.type == .leftMouseDragged else {
                continue
            }
            let point = convert(next.locationInWindow, from: nil)
            moved = moved || abs(point.x - start.x) > 2
            if moved && canScroll {
                scrollSegments(to: startOffset + start.x - point.x)
            } else if moved {
                position = self.position(forCenterX: slots[pressedIndex].midX + point.x - start.x, slots: slots)
                setSelection(position: position, animated: false)
            }
        }
    }
}

private func filledGlassSegmentSlotWidths(itemWidths: [CGFloat], availableWidth: CGFloat, paddingAllowance: CGFloat) -> [CGFloat]? {
    if itemWidths.isEmpty {
        return []
    }
    let totalWidth = itemWidths.reduce(0, +)
    if totalWidth > availableWidth + paddingAllowance {
        return nil
    }

    let exactWidths: [CGFloat]
    if totalWidth > availableWidth {
        let paddingReduction = (totalWidth - availableWidth) / CGFloat(itemWidths.count)
        exactWidths = itemWidths.map { $0 - paddingReduction }
    } else {
        var remainingWidth = availableWidth
        var remainingCount = itemWidths.count
        var commonWidth = availableWidth
        for itemWidth in itemWidths.sorted(by: >) {
            commonWidth = remainingWidth / CGFloat(remainingCount)
            if itemWidth <= commonWidth {
                break
            }
            remainingWidth -= itemWidth
            remainingCount -= 1
        }
        exactWidths = itemWidths.map { max($0, commonWidth) }
    }

    var slotWidths: [CGFloat] = []
    var exactEdge: CGFloat = 0
    var edge: CGFloat = 0
    for (index, exactWidth) in exactWidths.enumerated() {
        exactEdge += exactWidth
        let nextEdge = index == exactWidths.count - 1 ? availableWidth : exactEdge.rounded()
        slotWidths.append(nextEdge - edge)
        edge = nextEdge
    }
    return slotWidths
}
