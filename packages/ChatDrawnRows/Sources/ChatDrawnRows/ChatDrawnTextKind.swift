import InlineStickerLayer
import Foundation; import InputTextView
import LoomUI
import TelegramTheme

public typealias ChatDrawnSelectableText = SelectableChatText

enum ChatDrawnTextKind {
    case hosted(ChatHostSelectableText)
    case label(TelegramTextLayout)

    init(_ text: ChatDrawnSelectableText) {
        if let hosted = text as? ChatHostSelectableText {
            self = .hosted(hosted)
        } else if let label = text as? TelegramTextLayout {
            self = .label(label)
        } else {
            assertionFailure("\(type(of: text)) has no drawing code")
            self = .label(TelegramTextLayout(LoomCoreTextBackend.Label(text.value.string, font: .normal(.text), color: theme.colors.text.cgColor),
                                                          width: text.layoutSize.width))
        }
    }
}
