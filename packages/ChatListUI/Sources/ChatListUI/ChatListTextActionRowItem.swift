import Foundation
import TGUIKit
import Cocoa
import TelegramContext
import InputTextView
import InlineStickerLayer
import LocalAnimations
import TelegramMediaResources

public final class ChatListTextActionRowItem : ChatListRow {
    public let action: () -> Void

    private enum CaptionStyle {
        case standard, suggestion
    }

    struct HostedLayout {
        let title: ChatListPassiveTextLayout
        let info: ChatListPassiveTextLayout

        var height: CGFloat { 24 + title.size.height + info.size.height }
    }

    public let title: NSAttributedString
    public let info: NSAttributedString
    private let captionStyle: CaptionStyle
    private let titleMedia: [(range: NSRange, id: String)]
    private(set) var hostedLayout: HostedLayout?
    private var unhostedHeight: CGFloat = 24
    public let context: any AccountContextProtocol
    public let canDismiss: Bool
    public let icon: CGImage?
    public let dismiss: ()->Void
    public convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, title: NSAttributedString, info: NSAttributedString, icon: CGImage? = nil, canDismiss: Bool, action: @escaping()->Void, dismiss:@escaping()->Void) {
        self.init(initialSize, stableId: stableId, context: context, title: title, info: info, icon: icon, canDismiss: canDismiss,
                  captionStyle: .standard, action: action, dismiss: dismiss)
    }

    convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, suggestion: UICustomLinkAction) {
        self.init(initialSize, stableId: stableId, context: context, title: suggestion.text, info: suggestion.info, icon: suggestion.icon,
                  canDismiss: suggestion.canDismiss, captionStyle: .suggestion, action: suggestion.action, dismiss: suggestion.dismiss)
    }

    private init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, title: NSAttributedString, info: NSAttributedString, icon: CGImage?, canDismiss: Bool, captionStyle: CaptionStyle, action: @escaping()->Void, dismiss:@escaping()->Void) {
        self.context = context
        self.icon = icon
        self.dismiss = dismiss
        self.title = title
        self.info = info
        self.canDismiss = canDismiss
        self.captionStyle = captionStyle
        var titleMedia: [(range: NSRange, id: String)] = []
        if captionStyle == .standard {
            let animation = LocalAnimatedSticker.star_currency_new.rawValue
            title.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: title.length)) { value, range, _ in
                guard let sticker = value as? InlineStickerItem, case let .attribute(emoji) = sticker.source,
                      let resource = emoji.file?.resource as? LocalBundleResource,
                      resource.name == animation else { return }
                titleMedia.append((range, "lottie:" + animation + ":loop:plain"))
            }
        }
        self.titleMedia = titleMedia

        self.action = action
        super.init(initialSize, stableId: stableId)

        _ = self.makeSize(initialSize.width)
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        hostedLayout = measureHostedText(width: width)
        if hostedLayout == nil {
            let textWidth = width - 35 - textInset
            unhostedHeight = 24 + ChatListPassiveTextLayout(title, width: textWidth, lineLimit: 1).size.height + ChatListPassiveTextLayout(info, width: textWidth).size.height
        }
        return true
    }

    func measureHostedText(width: CGFloat) -> HostedLayout? {
        let textWidth = width - 35 - textInset
        switch captionStyle {
        case .standard:
            let title = ChatListPassiveTextLayout(title, width: textWidth, lineLimit: 1, attachments: titleMedia)
            let passiveInfo = NSMutableAttributedString(attributedString: info)
            passiveInfo.removeAttribute(.link, range: passiveInfo.range)
            let info = ChatListPassiveTextLayout(passiveInfo, width: textWidth)
            guard title.host != nil, info.host != nil else { return nil }
            return HostedLayout(title: title, info: info)
        case .suggestion:
            guard let title = ChatListSuggestionCaption.layout(title, width: textWidth, lineLimit: 1),
                  let info = ChatListSuggestionCaption.layout(info, width: textWidth) else { return nil }
            return HostedLayout(title: ChatListPassiveTextLayout(title), info: ChatListPassiveTextLayout(info))
        }
    }

    var textInset: CGFloat {
        return icon != nil ? 40 : 0
    }

    public func invoke() {
        action()
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(info)
    }
    
    public override var height: CGFloat {
        return hostedLayout?.height ?? unhostedHeight
    }
}

