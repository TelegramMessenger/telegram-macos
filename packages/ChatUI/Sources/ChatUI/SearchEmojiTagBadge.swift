import Cocoa
import InlineStickerLayer
import TelegramTheme
import TGUIKit

public final class SearchEmojiTagBadge: View {
    let imageView = AnimationLayerContainer(frame: NSMakeRect(0, 0, 16, 16))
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

    public static func countLayout(_ count: Int, selected: Bool, theme: TelegramPresentationTheme) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: "\(count)", color: selected ? theme.colors.underSelectedColor : theme.colors.grayText, font: .normal(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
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
