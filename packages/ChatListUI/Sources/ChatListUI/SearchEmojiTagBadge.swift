import Cocoa
import InlineStickerLayer
import TelegramTheme
import TGUIKit

private final class TagEmojiLayerContainer: View {
    private var imageLayer: InlineStickerItemLayer?
    private var isLite: Bool = false
    private var animatableContentUpdatePending: Bool = false
    private let animatableContentObserver = AnimatableContentObserver()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLayer(_ imageLayer: InlineStickerItemLayer, isLite: Bool, animated: Bool) {
        if let layer = self.imageLayer {
            performSublayerRemoval(layer, animated: animated)
        }
        self.isLite = isLite
        imageLayer.superview = superview
        self.layer?.addSublayer(imageLayer)
        if animated && self.imageLayer != nil {
            imageLayer.animateAlpha(from: 0, to: 1, duration: 0.2)
        }
        self.imageLayer = imageLayer
        updateAnimatableContent()
        updateListeners()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if let imageLayer = self.imageLayer {
            imageLayer.frame = focus(imageLayer.frame.size)
        }
    }

    @objc private func updateAnimatableContent() {
        if self.animatableContentUpdatePending {
            return
        }
        if let value = self.imageLayer, value.superview != nil {
            self.animatableContentUpdatePending = true
            DispatchQueue.main.async {
                self.animatableContentUpdatePending = false
                let isLite = self.isLite
                guard let value = self.imageLayer, let superview = value.superview else {
                    return
                }
                var isKeyWindow: Bool = false
                if let window = self.window {
                    if !window.canBecomeKey {
                        isKeyWindow = true
                    } else {
                        isKeyWindow = window.isKeyWindow
                    }
                }
                value.isPlayable = !superview.visibleRect.isEmpty && isKeyWindow && !isLite
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateListeners()
        self.updateAnimatableContent()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        self.updateListeners()
        self.updateAnimatableContent()
    }

    private func updateListeners() {
        animatableContentObserver.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}

public final class SearchEmojiTagBadge: View {
    private let imageView = TagEmojiLayerContainer(frame: NSMakeRect(0, 0, 16, 16))
    private let backgroundView = NinePathImage()
    private let titleView = TextView()
    private let countView = TextView()

    public static let height: CGFloat = 26
    public static let emojiSize = NSMakeSize(16, 16)

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        backgroundView.capInsets = NSEdgeInsets(top: 3, left: 5, bottom: 3, right: 15)
        addSubview(backgroundView)
        addSubview(imageView)
        for label in [titleView, countView] {
            label.userInteractionEnabled = false
            label.isSelectable = false
            label.isHidden = true
            addSubview(label)
        }
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public static func width(title: TextViewLayout? = nil, count: TextViewLayout?) -> CGFloat {
        return 30 + (title.map { $0.layoutSize.width + 5 } ?? 0) + (count.map { $0.layoutSize.width + 10 } ?? 0)
    }

    public func updateEmoji(_ layer: InlineStickerItemLayer, isLite: Bool, animated: Bool) {
        imageView.updateLayer(layer, isLite: isLite, animated: animated)
    }

    public func update(title: TextViewLayout? = nil, count: TextViewLayout?, fillColor: NSColor) {
        let image = TelegramThemeHooks.shared.image(.iconSavedMessagesPremiumTag)
        backgroundView.image = NSImage(cgImage: generateTintedImage(image: image._cgImage, color: fillColor)!, size: image.size)
        titleView.update(title)
        titleView.isHidden = title == nil
        countView.update(count)
        countView.isHidden = count == nil
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        backgroundView.frame = bounds
        imageView.centerY(x: 5)
        titleView.centerY(x: imageView.frame.maxX + 5)
        countView.centerY(x: (titleView.isHidden ? imageView.frame.maxX : titleView.frame.maxX) + 5)
    }
}
