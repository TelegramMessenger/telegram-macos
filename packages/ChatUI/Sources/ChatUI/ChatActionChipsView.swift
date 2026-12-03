import Localization
import Cocoa
import TGUIKit
import TelegramTheme
import ChatModeTypes
import TelegramContext
import InlineStickers
import InlineStickerLayer
import InputView

final class ChatActionChipsView: View {
    static let height: CGFloat = 34
    static let gap: CGFloat = 6
    private static let chipHeight: CGFloat = 28
    private static let spacing: CGFloat = 8
    private static let inset: CGFloat = 2

    private final class ChipView: Control {
        private let glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: ChatActionChipsView.chipHeight / 2, hasShadow: true, hasBorder: true)
        private let textView = TextView()
        private let plusView = ImageView()
        private var emojiLayer: InlineStickerItemLayer?
        private var emojiFileId: Int64?
        private(set) var chip: ChatCustomActionChip?
        var onLaunch: ((ChipView) -> Void)?
        var solidTint: NSColor?
        private static let emojiSize: CGFloat = 16
        private static let emojiGap: CGFloat = 5

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scaleOnClick = true
            layer?.masksToBounds = false
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            textView.disableBackgroundDrawing = true
            addSubview(glass)
            addSubview(textView)
            plusView.isAccessibilityDecorative = true
            addSubview(plusView)
            stretchReferenceView = glass
            set(handler: { [weak self] control in
                guard let self, let chip = self.chip else {
                    return
                }
                if chip.style != .add, !chip.isRunning {
                    self.onLaunch?(self)
                }
                chip.tap(control)
            }, for: .Click)
            contextMenu = { [weak self] in
                guard let self, let chip = self.chip else {
                    return nil
                }
                let items = chip.menu(self)
                guard !items.isEmpty else {
                    return nil
                }
                let menu = ContextMenu()
                for item in items {
                    menu.addItem(item)
                }
                return menu
            }
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func flightSource() -> ChatTextSendFlightSource? {
            guard window != nil, let image = snapshot._cgImage else {
                return nil
            }
            let rect = convert(bounds, to: nil)
            let line = textView.textLayout?.lines.first
            let baseline = textView.convert(NSMakePoint(line?.frame.minX ?? 0, line?.frame.minY ?? textView.frame.height), to: nil)
            return ChatTextSendFlightSource(contents: image, fieldRect: rect, textRect: rect, baseline: baseline)
        }

        func update(_ chip: ChatCustomActionChip, context: (any AccountContextProtocol)?) -> NSSize {
            self.chip = chip
            let customEmoji = chip.style == .add ? nil : chip.iconFileId.flatMap { id in context.map { (id, $0) } }
            if let (fileId, context) = customEmoji {
                if emojiFileId != fileId {
                    emojiLayer?.removeFromSuperlayer()
                    let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: chip.icon), size: NSMakeSize(ChipView.emojiSize, ChipView.emojiSize))
                    layer.isPlayable = true
                    self.layer?.addSublayer(layer)
                    emojiLayer = layer
                    emojiFileId = fileId
                }
            } else {
                emojiLayer?.removeFromSuperlayer()
                emojiLayer = nil
                emojiFileId = nil
            }
            glass.updateLocalizationAndTheme(theme: theme)
            glass.customTint = solidTint
            setAccessibilityLabel(chip.style == .add ? L.chat.actionChipsViewNewShortcut : chip.title)
            toolTip = chip.style == .add ? L.chat.actionChipsViewNewShortcut : chip.title
            let string: String
            let color: NSColor
            switch chip.style {
            case .add:
                string = ""
                color = theme.colors.text
            case .pinned:
                string = chip.icon.isEmpty || emojiLayer != nil ? chip.title : chip.icon + "  " + chip.title
                color = theme.colors.text
            case .suggested:
                string = chip.icon.isEmpty || emojiLayer != nil ? chip.title : chip.icon + "  " + chip.title
                color = theme.colors.accent
            }
            let isAdd = chip.style == .add
            let layout = TextViewLayout(.initialize(string: string, color: color, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: 220)
            textView.update(layout)
            textView.isHidden = isAdd
            plusView.isHidden = !isAdd
            if isAdd {
                plusView.image = ChipView.plus(color)
                plusView.sizeToFit()
            }
            let emojiWidth = emojiLayer != nil ? ChipView.emojiSize + ChipView.emojiGap : 0
            let width = chip.style == .add ? ChatActionChipsView.chipHeight : layout.layoutSize.width + 26 + emojiWidth
            if chip.isRunning {
                if layer?.animation(forKey: "running") == nil {
                    let pulse = CABasicAnimation(keyPath: "opacity")
                    pulse.fromValue = 1
                    pulse.toValue = 0.45
                    pulse.duration = 0.7
                    pulse.autoreverses = true
                    pulse.repeatCount = .infinity
                    layer?.add(pulse, forKey: "running")
                }
            } else {
                layer?.removeAnimation(forKey: "running")
            }
            needsLayout = true
            return NSMakeSize(width, ChatActionChipsView.chipHeight)
        }

        override func layout() {
            super.layout()
            glass.frame = bounds
            if let emojiLayer {
                let total = ChipView.emojiSize + ChipView.emojiGap + textView.frame.width
                let x = floor((frame.width - total) / 2)
                emojiLayer.frame = NSMakeRect(x, floor((frame.height - ChipView.emojiSize) / 2), ChipView.emojiSize, ChipView.emojiSize)
                textView.centerY(x: x + ChipView.emojiSize + ChipView.emojiGap)
            } else {
                textView.centerY(x: floor((frame.width - textView.frame.width) / 2))
            }
            plusView.center()
        }

        static func plus(_ color: NSColor) -> CGImage? {
            return ChatActionChipsView.plusIcon(color)
        }
    }

    static func plusIcon(_ color: NSColor) -> CGImage? {
        return generateImage(NSMakeSize(14, 14), rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: size.width / 2, y: 1))
            context.addLine(to: CGPoint(x: size.width / 2, y: size.height - 1))
            context.move(to: CGPoint(x: 1, y: size.height / 2))
            context.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
            context.strokePath()
        })
    }

    private let scrollView = HorizontalScrollView()
    private let documentView = View()
    private var chipViews: [ChipView] = []
    private var sizes: [NSSize] = []
    private(set) var chips: [ChatCustomActionChip] = []
    var context: (any AccountContextProtocol)?
    var launch: ((ChatTextSendFlightSource) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        scrollView.drawsBackground = false
        scrollView.background = .clear
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = documentView
        scrollView.layer?.masksToBounds = false
        scrollView.contentView.layer?.masksToBounds = false
        documentView.layer?.masksToBounds = false
        addSubview(scrollView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return true
    }

    func update(_ chips: [ChatCustomActionChip], animated: Bool) {
        let previous = Set(self.chips.map(\.id))
        self.chips = chips
        let reused = Dictionary(chipViews.compactMap { view in view.chip.map { ($0.id, view) } }, uniquingKeysWith: { first, _ in first })
        var next: [ChipView] = []
        var nextSizes: [NSSize] = []
        for chip in chips {
            let view = reused[chip.id] ?? {
                let view = ChipView(frame: NSMakeRect(0, 0, ChatActionChipsView.chipHeight, ChatActionChipsView.chipHeight))
                view.onLaunch = { [weak self] chip in
                    guard let launch = self?.launch, let source = chip.flightSource() else {
                        return
                    }
                    launch(source)
                    chip.layer?.opacity = 0
                }
                documentView.addSubview(view)
                return view
            }()
            view.solidTint = solidTint
            nextSizes.append(view.update(chip, context: context))
            next.append(view)
        }
        let kept = Set(next.map { ObjectIdentifier($0) })
        for view in chipViews where !kept.contains(ObjectIdentifier(view)) {
            performSubviewRemoval(view, animated: animated, scale: true)
        }
        chipViews = next
        sizes = nextSizes
        layoutChips(animated: animated)
        if animated {
            for view in next where !previous.contains(view.chip?.id ?? "") {
                view.layer?.animateScaleSpring(from: 0.6, to: 1, duration: 0.35)
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
    }

    var isVertical = false
    var solidTint: NSColor?

    var contentSize: NSSize {
        let inset = ChatActionChipsView.inset * 2
        let gaps = CGFloat(max(0, sizes.count - 1)) * ChatActionChipsView.spacing
        if isVertical {
            return NSMakeSize((sizes.map(\.width).max() ?? 0) + inset, sizes.reduce(inset) { $0 + $1.height } + gaps)
        }
        return NSMakeSize(sizes.reduce(inset) { $0 + $1.width } + gaps, ChatActionChipsView.height)
    }

    private func layoutChips(animated: Bool) {
        var x = ChatActionChipsView.inset
        var y = isVertical ? ChatActionChipsView.inset : floor((ChatActionChipsView.height - ChatActionChipsView.chipHeight) / 2)
        for (view, size) in zip(chipViews, sizes) {
            let frame = NSMakeRect(x, y, size.width, size.height)
            if animated, view.frame.width > 0, view.frame.origin != .zero {
                view.change(pos: frame.origin, animated: true)
                view.change(size: frame.size, animated: true)
            } else {
                view.frame = frame
            }
            if isVertical {
                y += size.height + ChatActionChipsView.spacing
            } else {
                x += size.width + ChatActionChipsView.spacing
            }
        }
        if isVertical {
            documentView.setFrameSize(NSMakeSize(scrollView.frame.width, max(y, scrollView.frame.height)))
        } else {
            documentView.setFrameSize(NSMakeSize(max(x, scrollView.frame.width), ChatActionChipsView.height))
        }
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        layoutChips(animated: false)
    }
}
