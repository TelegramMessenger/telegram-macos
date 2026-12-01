import Cocoa
import TGUIKit
import TelegramTheme

final class NewsNewPostsPillView: Control {
    static let height: CGFloat = 36
    private static let horizontalInset: CGFloat = 16
    private static var font: NSFont { .semibold(15) }

    private let glass = LiquidGlassView(frame: NSZeroRect, cornerRadius: NewsNewPostsPillView.height / 2, hasShadow: true, hasBorder: true)
    private let textView = TextView()
    private(set) var title: String?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        scaleOnClick = true
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(glass)
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var size: NSSize {
        return NSMakeSize(textView.frame.width + NewsNewPostsPillView.horizontalInset * 2, NewsNewPostsPillView.height)
    }

    func update(title: String) {
        self.title = title
        applyTitle()
    }

    private func applyTitle() {
        guard let title = title else {
            return
        }
        let layout = TextViewLayout(.initialize(string: title, color: theme.colors.accent, font: NewsNewPostsPillView.font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        textView.update(layout)
        needsLayout = true
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        glass.updateLocalizationAndTheme(theme: theme)
        applyTitle()
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.updateLayout(size: bounds.size, transition: .immediate)
        let font = NewsNewPostsPillView.font
        let baseline = textView.textLayout?.lines.first?.frame.minY ?? font.ascender
        let y = (frame.height - (font.ascender - font.descender)) / 2 + font.ascender - baseline
        textView.setFrameOrigin(NSMakePoint(NewsNewPostsPillView.horizontalInset, floorToScreenPixels(backingScaleFactor, y)))
    }
}
