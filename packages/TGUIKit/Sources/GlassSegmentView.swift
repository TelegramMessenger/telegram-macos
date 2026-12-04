import Cocoa

public final class GlassSegmentView: View {
    public typealias Caption = (view: NSView, update: (NSAttributedString, PresentationTheme) -> Void)

    public static let height: CGFloat = 40
    private static let itemInset: CGFloat = 12
    private static let itemOverlap: CGFloat = 8
    private static let selectionInset: CGFloat = 3

    public let controlHeight: CGFloat
    private let font: NSFont
    private let glass: LiquidGlassView
    private let makeCaption: () -> Caption
    private let selectionView = View()
    private var captions: [Caption] = []
    private var labels: [NSView] { captions.map(\.view) }
    private var currentTheme: PresentationTheme = presentation
    private var selectionPosition: CGFloat?
    private lazy var lens = GlassSelectionLens(host: self, selectionView: selectionView)
    private var lifted = false

    public private(set) var titles: [String] = []
    public private(set) var selectedIndex: Int?
    public var didSelect: ((Int) -> Void)?

    public init(frame frameRect: NSRect, height: CGFloat, font: NSFont, makeCaption: @escaping () -> Caption) {
        self.controlHeight = height
        self.font = font
        self.makeCaption = makeCaption
        self.glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: height / 2, hasShadow: true, hasBorder: true)
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            self.clipsToBounds = false
        }
        self.addSubview(self.glass)
        self.selectionView.isHidden = true
        self.selectionView.layer?.cornerRadius = (height - GlassSegmentView.selectionInset * 2) / 2
        self.addSubview(self.selectionView)
    }

    public convenience init(frame frameRect: NSRect, height: CGFloat, font: NSFont = .medium(.title)) {
        self.init(frame: frameRect, height: height, font: font, makeCaption: {
            let label = TextView()
            label.userInteractionEnabled = false
            label.isSelectable = false
            return (label, { text, _ in
                let layout = TextViewLayout(text)
                layout.measure(width: .greatestFiniteMagnitude)
                label.update(layout)
            })
        })
    }

    public required convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, height: GlassSegmentView.height)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var contentSize: NSSize {
        return NSMakeSize(itemFrames.last?.maxX ?? 0, controlHeight)
    }

    public func set(titles: [String], selected index: Int?, animated: Bool) {
        if self.titles != titles {
            self.titles = titles
            while captions.count > titles.count {
                captions.removeLast().view.removeFromSuperview()
            }
            while captions.count < titles.count {
                let caption = makeCaption()
                (lens.contentView ?? self).addSubview(caption.view)
                captions.append(caption)
            }
            applyTheme()
        }
        self.selectedIndex = index
        self.selectionPosition = index.flatMap { CGFloat($0) }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let animated = animated && !reduceMotion
        if reduceMotion {
            selectionView.layer?.removeAllAnimations()
        }
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    public func setSelection(position: CGFloat, animated: Bool) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated {
            selectionView.layer?.removeAllAnimations()
        }
        self.selectionPosition = position
        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.currentTheme = theme
        applyTheme()
        needsLayout = true
    }

    private func applyTheme() {
        let colors = currentTheme.colors
        selectionView.backgroundColor = colors.text.withAlphaComponent(colors.isDark ? 0.1 : 0.075)
        for (caption, title) in zip(captions, titles) {
            caption.update(.initialize(string: title, color: colors.text, font: font), currentTheme)
        }
    }

    public var itemFrames: [NSRect] {
        var x: CGFloat = 0
        return labels.map { label in
            let frame = NSMakeRect(x, 0, label.frame.width + GlassSegmentView.itemInset * 2, controlHeight)
            x = frame.maxX - GlassSegmentView.itemOverlap
            return frame
        }
    }

    private func selectionFrame(at position: CGFloat, frames: [NSRect]) -> NSRect {
        let clamped = min(max(position, 0), CGFloat(frames.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, frames.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = frames[lower].minX + (frames[upper].minX - frames[lower].minX) * progress
        let width = frames[lower].width + (frames[upper].width - frames[lower].width) * progress
        let inset = GlassSegmentView.selectionInset
        return NSMakeRect(minX + inset, inset, max(0, width - inset * 2), controlHeight - inset * 2)
    }

    private func position(forCenterX x: CGFloat, frames: [NSRect]) -> CGFloat {
        let centers = frames.map { $0.midX }
        for index in 0 ..< max(centers.count - 1, 0) where x < centers[index + 1] {
            return CGFloat(index) + max(0, x - centers[index]) / (centers[index + 1] - centers[index])
        }
        return CGFloat(max(centers.count - 1, 0))
    }

    private func index(at x: CGFloat, frames: [NSRect]) -> Int? {
        return frames.indices.min(by: { abs(frames[$0].midX - x) < abs(frames[$1].midX - x) })
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    public override var mouseDownCanMoveWindow: Bool {
        return false
    }

    public override func mouseDown(with event: NSEvent) {
        let frames = itemFrames
        let start = convert(event.locationInWindow, from: nil)
        guard let window = self.window, let pressedIndex = index(at: start.x, frames: frames) else {
            return
        }
        var position = CGFloat(pressedIndex)
        var moved = false
        lens.updateMode(content: labels)
        lifted = lens.liftsOnPress
        if pressedIndex != selectedIndex || lifted {
            setSelection(position: position, animated: true)
        }
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                let index = Int(position.rounded())
                lifted = false
                setSelection(position: CGFloat(index), animated: true)
                if !moved || index != selectedIndex {
                    didSelect?(index)
                }
                break
            }
            let point = convert(next.locationInWindow, from: nil)
            moved = moved || abs(point.x - start.x) > 2
            if moved {
                position = self.position(forCenterX: frames[pressedIndex].midX + point.x - start.x, frames: frames)
                setSelection(position: position, animated: false)
            }
        }
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    private func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let labels = self.labels
        if lens.updateMode(content: labels) {
            lifted = false
        }
        transition.updateFrame(view: glass, frame: size.bounds)
        glass.updateLayout(size: size, transition: transition)

        let frames = itemFrames
        for (label, itemFrame) in zip(labels, frames) {
            let labelFrame = NSMakeRect(itemFrame.minX + floorToScreenPixels((itemFrame.width - label.frame.width) / 2), floorToScreenPixels((itemFrame.height - label.frame.height) / 2), label.frame.width, label.frame.height)
            transition.updateFrame(view: label, frame: labelFrame)
        }

        var selection: NSRect?
        if let position = selectionPosition, !frames.isEmpty {
            let frame = selectionFrame(at: position, frames: frames)
            let selectionTransition: ContainedViewLayoutTransition = selectionView.isHidden ? .immediate : transition
            selectionView.isHidden = false
            selectionTransition.updateFrame(view: selectionView, frame: frame)
            selection = frame
        } else {
            selectionView.isHidden = true
        }
        lens.update(selection: selection, lifted: lifted, sources: labels, appearance: currentTheme.appearance, transition: transition)
    }
}
