import Foundation
import TGUIKit
import Cocoa
import TelegramCore
import InAppSettings
#if SHARE
import TelegramContextShare
#else
import TelegramContext
#endif

public final class InteractiveTextView : Control {
    public let textView = TextView()
    private var context: (any AccountContextProtocol)?

    public var isLite: Bool = false
    private var decreaseAvatar: CGFloat = 0

    private var inlineRenderer: InlineTextRenderer?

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
                self.inlineRenderer = GeneralRowsHooks.shared.makeInlineTextRenderer()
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
