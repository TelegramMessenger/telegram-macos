import Localization
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramMediaUtils

final class LockdownStickerPlaceholderView: ChatMediaContentView {
    private let textView = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(textView)
        layer?.cornerRadius = 12
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func update(with media: Media, size: NSSize, context: any AccountContextProtocol, parent: Message?, table: TableView?, parameters: ChatMediaLayoutParameters? = nil, animated: Bool = false, positionFlags: LayoutPositionFlags? = nil, approximateSynchronousValue: Bool = false) {
        super.update(with: media, size: size, context: context, parent: parent, table: table, parameters: parameters, animated: animated, positionFlags: positionFlags, approximateSynchronousValue: approximateSynchronousValue)
        let emoji = (media as? TelegramMediaFile)?.stickerText.flatMap { $0.isEmpty ? nil : $0 } ?? "🖼"
        let text = NSMutableAttributedString()
        _ = text.append(string: emoji, color: theme.colors.text, font: .normal(min(48, max(18, size.height * 0.3))))
        let subtitle = LockdownContentPolicy.canRevealMedia ? strings().lockdownStickerPlaceholderViewTapToShow : "Blocked in Lockdown settings" //TODOLANG
        _ = text.append(string: "\n" + subtitle, color: theme.colors.grayText, font: .normal(.short))
        let layout = TextViewLayout(text, alignment: .center)
        layout.measure(width: max(10, size.width - 12))
        textView.update(layout)
        backgroundColor = theme.colors.grayBackground
        let label = LockdownContentPolicy.canRevealMedia ? strings().lockdownStickerPlaceholderViewHiddenAccessibility(emoji) : "Sticker blocked by Lockdown Mode settings, \(emoji)" //TODOLANG
        setAccessibilityLabel(label)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        textView.center()
    }
}
