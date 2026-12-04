import Foundation
import TGUIKit
import Cocoa
import TelegramCore
import InAppSettings
import TelegramContext
import InlineStickers
import TelegramTheme
import InlineStickerLayer

public final class InteractiveTextView : Control {
    public let textView = TextView()
    private var context: (any AccountContextProtocol)?

    public var isLite: Bool = false
    private var decreaseAvatar: CGFloat = 0

    private var inlineRenderer: InteractiveInlineTextRenderer?

    private var visualEffect: VisualEffect? = nil

    public var hasBackground: Bool {
        return blurBackground != nil
    }

    public var blurBackground: NSColor? = nil {
        didSet {
            updateBackgroundBlur()
            if hasBackground {
                self.backgroundColor = .clear
            }
        }
    }

    public convenience override init() {
        self.init(frame: .zero)
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)

        textView.userInteractionEnabled = false
        textView.isSelectable = false

        layer?.masksToBounds = false
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var accessibilityDefaultLabel: String? {
        guard let attributed = textView.textLayout?.attributedString else {
            return nil
        }
        let text = TGUIKitAccessibility.spokenText(attributed)
        guard !text.isEmpty else {
            return nil
        }
        return text
    }

    public func set(text: TextViewLayout?, context: (any AccountContextProtocol)?, insetEmoji: CGFloat = 0, decreaseAvatar: CGFloat = 0, emojiOffset: NSPoint = .init()) {
        let hasInlineContent = context != nil && text?.embeddedItems.isEmpty == false
        if !hasInlineContent {
            self.inlineRenderer?.updateAnimatableContent(window: nil, isLite: true)
            self.inlineRenderer?.clear()
            self.inlineRenderer = nil
            self.animatableContentObserver = nil
        }
        self.decreaseAvatar = decreaseAvatar
        self.textView.update(text)
        self.context = context
        if let text {
            self.setFrameSize(text.layoutSize)
        }
        if let context, text != nil {
            self.isLite = context.isLite(.emoji)
        }
        if hasInlineContent, let context, let text {
            if self.inlineRenderer == nil {
                self.inlineRenderer = InteractiveInlineTextRenderer()
            }
            self.inlineRenderer?.update(textView: self.textView, layout: text, context: context, insetEmoji: insetEmoji, emojiOffset: emojiOffset, decreaseAvatar: decreaseAvatar)
        }
        self.updateListeners()
        self.updateAnimatableContent()
    }

    public func resize(_ width: CGFloat) {
        self.textView.textLayout?.measure(width: width)
        self.set(text: self.textView.textLayout, context: self.context)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateListeners()
        self.updateAnimatableContent()
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        self.updateListeners()
        self.updateAnimatableContent()
    }

    public override func layout() {
        super.layout()
        self.textView.center()
        visualEffect?.frame = bounds
        self.updateAnimatableContent()
    }

    @objc func updateAnimatableContent() -> Void {
        guard let inlineRenderer = inlineRenderer else { return }
        inlineRenderer.updateAnimatableContent(window: window, isLite: isLite)
    }

    private var animatableContentObserver: AnimatableContentObserver?

    private func updateListeners() {
        guard window != nil, inlineRenderer != nil else {
            animatableContentObserver = nil
            return
        }
        if animatableContentObserver == nil {
            animatableContentObserver = AnimatableContentObserver()
        }
        animatableContentObserver?.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
    }

    private func updateBackgroundBlur() {

        self.layer?.masksToBounds = blurBackground != nil
        if let blurBackground = blurBackground {
            if self.visualEffect == nil {
                self.visualEffect = VisualEffect(frame: self.bounds)
                addSubview(self.visualEffect!, positioned: .below, relativeTo: nil)
            }
            self.visualEffect?.bgColor = blurBackground

        }  else {
            self.visualEffect?.removeFromSuperview()
            self.visualEffect = nil
        }

        needsLayout = true
    }

}

private final class InteractiveInlineTextRenderer {
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: SimpleLayer] = [:]

    func update(textView: TextView, layout: TextViewLayout, context: any AccountContextProtocol, insetEmoji: CGFloat, emojiOffset: NSPoint, decreaseAvatar: CGFloat) {
        var validIds = InlineStickerKeyCollection()
        var index: Int = textView.hashValue

        let textColor: NSColor
        if layout.attributedString.length > 0 {
            var range: NSRange = NSMakeRange(NSNotFound, 0)
            let attrs = layout.attributedString.attributes(at: max(0, layout.attributedString.length - 1), effectiveRange: &range)
            textColor = attrs[.foregroundColor] as? NSColor ?? theme.colors.text
        } else {
            textColor = theme.colors.text
        }

        for item in layout.embeddedItems {
            if let stickerItem = item.value as? InlineStickerItem, item.rect.width > 10 {
                if case let .attribute(emoji) = stickerItem.source {

                    let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index, color: emoji.color ?? textColor)
                    validIds.append(id)

                    let rect = item.rect.insetBy(dx: insetEmoji, dy: insetEmoji).offsetBy(dx: emojiOffset.x, dy: emojiOffset.y)

                    let view: InlineStickerItemLayer
                    if let current = inlineStickerItemViews[id] as? InlineStickerItemLayer, current.frame.size == rect.size && current.textColor == id.color {
                        view = current
                    } else {
                        inlineStickerItemViews[id]?.removeFromSuperlayer()
                        view = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, playPolicy: stickerItem.playPolicy ?? .loop, textColor: textColor)
                        inlineStickerItemViews[id] = view
                        view.superview = textView
                        textView.addEmbeddedLayer(view)
                    }
                    index += 1

                    view.frame = rect
                } else if case let .avatar(peer) = stickerItem.source {
                    let id = InlineStickerItemLayer.Key(id: peer.id.toInt64(), index: index)
                    validIds.append(id)
                    let rect = NSMakeRect(item.rect.minX, item.rect.minY + 3, item.rect.width - 3 - decreaseAvatar, item.rect.width - 3 - decreaseAvatar).offsetBy(dx: emojiOffset.x, dy: emojiOffset.y)

                    let view: any InputInlineAvatarLayer
                    if let current = inlineStickerItemViews[id] as? any InputInlineAvatarLayer {
                        view = current
                    } else if let created = AppActions.perform(.inputTextViewMakeInlineAvatarLayer, context, (rect, peer)) {
                        inlineStickerItemViews[id]?.removeFromSuperlayer()
                        view = created
                        inlineStickerItemViews[id] = view
                        textView.addEmbeddedLayer(view)
                    } else {
                        index += 1
                        continue
                    }
                    index += 1
                    view.frame = rect
                }
            }
        }

        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, itemLayer) in inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            inlineStickerItemViews.removeValue(forKey: key)
        }
    }

    func clear() {
        for (_, itemLayer) in inlineStickerItemViews {
            itemLayer.removeFromSuperlayer()
        }
        inlineStickerItemViews.removeAll()
    }

    func updateAnimatableContent(window: NSWindow?, isLite: Bool) {
        updateInlineStickerPlayback(inlineStickerItemViews.values, window: window, isLite: isLite)
    }
}
