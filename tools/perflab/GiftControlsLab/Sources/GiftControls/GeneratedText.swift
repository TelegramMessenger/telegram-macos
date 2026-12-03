import Cocoa
import TGUIKit
final class InteractiveTextView : Control {
    let textView = TextView()
    private var context: (any AccountContextProtocol)?

    var isLite: Bool = false
    private var decreaseAvatar: CGFloat = 0

    private let inlineRenderer: InlineTextRenderer = GeneralRowsHooks.shared.makeInlineTextRenderer()

    private var visualEffect: VisualEffect? = nil

    var hasBackground: Bool {
        return blurBackground != nil
    }

    var blurBackground: NSColor? = nil {
        didSet {
            updateBackgroundBlur()
            if hasBackground {
                self.backgroundColor = .clear
            }
        }
    }

    convenience override init() {
        self.init(frame: .zero)
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)

        textView.userInteractionEnabled = false
        textView.isSelectable = false

        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(text: TextViewLayout?, context: (any AccountContextProtocol)?, insetEmoji: CGFloat = 0, decreaseAvatar: CGFloat = 0, emojiOffset: NSPoint = .init()) {
        self.decreaseAvatar = decreaseAvatar
        self.textView.update(text)
        self.context = context
        if let text {
            self.setFrameSize(text.layoutSize)
        }
        if let context, let text {
            self.isLite = context.isLite(.emoji)
            self.inlineRenderer.update(textView: self.textView, layout: text, context: context, insetEmoji: insetEmoji, emojiOffset: emojiOffset, decreaseAvatar: decreaseAvatar)
        } else {
            self.inlineRenderer.clear()
        }
    }

    func resize(_ width: CGFloat) {
        self.textView.textLayout?.measure(width: width)
        self.set(text: self.textView.textLayout, context: self.context)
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

    override func layout() {
        super.layout()
        self.textView.center()
        visualEffect?.frame = bounds
    }

    @objc func updateAnimatableContent() -> Void {
        self.inlineRenderer.updateAnimatableContent(window: window, isLite: isLite)
    }

    private let animatableContentObserver = AnimatableContentObserver()

    private func updateListeners() {
        animatableContentObserver.update(for: self, target: self, selector: #selector(updateAnimatableContent), options: [.contentBounds, .documentFrame, .ownFrame])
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
