import Cocoa
import TGUIKit
import TelegramTheme
import Localization

final class NewsSegmentView: View {
    static let height: CGFloat = 36
    private static let selectionInset: CGFloat = 3

    private let glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: NewsSegmentView.height / 2, hasShadow: false, hasBorder: true)
    private let selectionView = View()
    private var labels: [TextView] = []

    private(set) var titles: [String] = []
    private(set) var selectedIndex: Int = 0
    private var selectionPosition: CGFloat = 0
    private lazy var lens = GlassSelectionLens(host: self, selectionView: selectionView)
    private var lifted = false
    private var accessibilityTabs: [NewsSegmentAccessibilityElement] = []
    var didSelect: ((Int) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        self.addSubview(self.glass)
        self.selectionView.layer?.cornerRadius = (NewsSegmentView.height - NewsSegmentView.selectionInset * 2) / 2
        self.addSubview(self.selectionView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(titles: [String], selected index: Int, animated: Bool) {
        if self.titles != titles {
            self.titles = titles
            while labels.count > titles.count {
                labels.removeLast().removeFromSuperview()
            }
            while labels.count < titles.count {
                let label = TextView()
                label.userInteractionEnabled = false
                label.isSelectable = false
                (lens.contentView ?? self).addSubview(label)
                labels.append(label)
            }
            applyTheme()
        }
        self.selectedIndex = index
        self.selectionPosition = CGFloat(index)
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.35, curve: .spring) : .immediate)
    }

    func updateSelection(position: CGFloat, animated: Bool) {
        let index = Int(position.rounded())
        if CGFloat(index) == position {
            selectedIndex = index
        }
        selectionPosition = position
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        applyTheme()
        needsLayout = true
    }

    private func applyTheme() {
        let colors = theme.colors
        selectionView.backgroundColor = colors.text.withAlphaComponent(colors.isDark ? 0.1 : 0.075)
        for (label, title) in zip(labels, titles) {
            let layout = TextViewLayout(.initialize(string: title, color: colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            label.update(layout)
        }
    }

    private var itemWidth: CGFloat {
        return frame.width / CGFloat(max(labels.count, 1))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func mouseDown(with event: NSEvent) {
        guard !labels.isEmpty, let window else {
            return
        }
        let width = itemWidth
        let start = convert(event.locationInWindow, from: nil)
        let pressedIndex = min(max(Int(start.x / width), 0), labels.count - 1)
        lens.updateMode(content: labels)
        guard lens.liftsOnPress else {
            didSelect?(pressedIndex)
            return
        }
        let restingPosition = selectionPosition
        var position = CGFloat(pressedIndex)
        var moved = false
        lifted = true
        selectionPosition = position
        updateLayout(size: frame.size, transition: .animated(duration: 0.4, curve: .spring))
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseUp {
                lifted = false
                let index = Int(position.rounded())
                if moved || bounds.contains(point) {
                    selectionPosition = CGFloat(index)
                    updateLayout(size: frame.size, transition: .animated(duration: 0.4, curve: .spring))
                    didSelect?(index)
                } else {
                    selectionPosition = restingPosition
                    updateLayout(size: frame.size, transition: .animated(duration: 0.4, curve: .spring))
                }
                break
            }
            moved = moved || abs(point.x - start.x) > 2
            if moved {
                position = min(max(CGFloat(pressedIndex) + (point.x - start.x) / width, 0), CGFloat(labels.count - 1))
                selectionPosition = position
                updateLayout(size: frame.size, transition: .immediate)
            }
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && !titles.isEmpty && !TGUIKitAccessibility.isVisuallyHidden(self)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .tabGroup
    }

    override func accessibilityLabel() -> String? {
        return strings().voiceOverNewsFeeds
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        while accessibilityTabs.count > titles.count {
            accessibilityTabs.removeLast()
        }
        while accessibilityTabs.count < titles.count {
            let element = NewsSegmentAccessibilityElement()
            element.setAccessibilityElement(true)
            element.setAccessibilityRole(.radioButton)
            accessibilityTabs.append(element)
        }
        let width = itemWidth
        for (index, element) in accessibilityTabs.enumerated() {
            element.view = self
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel(titles[index])
            element.setAccessibilityValue(NSNumber(value: index == selectedIndex))
            element.frameInView = NSMakeRect(width * CGFloat(index), 0, width, frame.height)
            element.press = { [weak self] in
                guard let self, self.titles.indices.contains(index) else {
                    return false
                }
                self.didSelect?(index)
                return true
            }
        }
        return accessibilityTabs
    }

    private func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if lens.updateMode(content: labels) {
            lifted = false
        }
        transition.updateFrame(view: glass, frame: size.bounds)
        glass.updateLayout(size: size, transition: transition)

        let width = itemWidth
        for (index, label) in labels.enumerated() {
            let itemFrame = NSMakeRect(width * CGFloat(index), 0, width, size.height)
            let labelFrame = NSMakeRect(itemFrame.minX + floorToScreenPixels(backingScaleFactor, (itemFrame.width - label.frame.width) / 2), floorToScreenPixels(backingScaleFactor, (itemFrame.height - label.frame.height) / 2), label.frame.width, label.frame.height)
            transition.updateFrame(view: label, frame: labelFrame)
        }

        let inset = NewsSegmentView.selectionInset
        selectionView.isHidden = labels.isEmpty
        let selectionFrame = NSMakeRect(width * selectionPosition + inset, inset, max(0, width - inset * 2), size.height - inset * 2)
        transition.updateFrame(view: selectionView, frame: selectionFrame)
        lens.update(selection: labels.isEmpty ? nil : selectionFrame, lifted: lifted, sources: labels, appearance: theme.appearance, transition: transition)
    }
}

private final class NewsSegmentAccessibilityElement: NSAccessibilityElement {
    weak var view: NSView?
    var frameInView: NSRect = .zero
    var press: (() -> Bool)?

    override func accessibilityFrame() -> NSRect {
        guard let view else {
            return .zero
        }
        return NSAccessibility.screenRect(fromView: view, rect: frameInView)
    }

    override func accessibilityPerformPress() -> Bool {
        return press?() ?? false
    }
}
