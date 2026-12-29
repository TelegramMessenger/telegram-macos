import LoomUI
import Foundation
import FoundationUtils
import InputView
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputTextView
import ChatModeTypes

class FactCheckMessageLayout {
    let title: TelegramTextLayout
    let whatThisLayout: TelegramTextLayout
    private(set) var text = TelegramTextLayout(LoomCoreTextBackend.Label.empty)
    private(set) var clarification: TelegramTextLayout?
    let chatInteraction: ChatInteraction
    let presentation: WPLayoutPresentation
    let country: String
    let revealed: Bool
    let message: Message
    private(set) var size: NSSize = .zero
    private let textParagraph: ChatTextSpans.Paragraph
    private let clarificationString: LoomCoreTextBackend.Label?
    private let textInteractions: TextViewInteractions
    private let spoilerColor = theme.colors.text
    private var measuredWidth: CGFloat?

    init(_ message: Message, factCheck: FactCheckMessageAttribute, context: any AccountContextProtocol, presentation: WPLayoutPresentation, chatInteraction: ChatInteraction, revealed: Bool) {
        self.message = message
        self.presentation = presentation
        self.chatInteraction = chatInteraction
        self.revealed = revealed
        switch factCheck.content {
        case .Pending:
            fatalError()
        case let .Loaded(text, entities, country):
            textParagraph = Self.spans(text, entities: entities, message: message, context: context, presentation: presentation, chatInteraction: chatInteraction).paragraph
            textInteractions = LinkHooks.globalLinkExecutor()
            self.country = country
            clarificationString = revealed
                ? LoomCoreTextBackend.Label(L.factCheck.infoSecond(country), font: .normal(.small), color: presentation.activity.main.cgColor) : nil
        }
        title = TelegramTextLayout(LoomCoreTextBackend.Label(L.factCheck.title, font: .medium(.text), color: presentation.activity.main.cgColor))
        whatThisLayout = TelegramTextLayout(LoomCoreTextBackend.Label(L.factCheck.whatThis, font: .normal(.small), color: presentation.activity.main.cgColor), alignment: .center)
    }

    func measure(for width: CGFloat) {
        if measuredWidth != width {
            measuredWidth = width
            measureText(width: width - 20)
        }
        let textHeight: CGFloat
        if revealed || text.lineCount <= 2 {
            textHeight = text.layoutSize.height + (clarification.map { $0.layoutSize.height + 8 } ?? 0)
        } else {
            textHeight = text.lines[1].frame.maxY + 1
        }
        size = NSMakeSize(max(width, title.layoutSize.width + whatThisLayout.layoutSize.width + 30), 2 + title.layoutSize.height + textHeight + 2 + 4)
    }

    private func measureText(width: CGFloat) {
        text = textParagraph.layout(width: width).selectable(interactions: textInteractions, alwaysStaticItems: true, spoilerColor: spoilerColor, replacing: text)
        clarification = clarificationString.map { TelegramTextLayout($0, width: text.layoutSize.width) }
    }

    static func spans(_ text: String, entities: [MessageTextEntity], message: Message, context: any AccountContextProtocol, presentation: WPLayoutPresentation,
                      chatInteraction: ChatInteraction) -> ChatTextSpans {
        let openInfo = chatInteraction.openInfo
        let blocks = ChatTextSpans.Blocks(quote: .init(main: theme.colors.accent), code: theme.chat.bubble(false, theme.bubbled).activity, pre: theme.colors.monospacedPre,
                                          isDark: theme.colors.isDark)
        return ChatMessageEntities.entitySpans(text, entities: entities, message: EngineMessage(message), context: context, fontSize: .text, textColor: presentation.text, linkColor: presentation.link,
                                               codeColor: theme.colors.monospacedCode, emoji: .embedded(message.associatedMedia), blocks: blocks) { type, text in
            ChatMessageEntities.linkValue(type, text: text, message: nil, context: context, openInfo: openInfo, botCommand: { _ in }, hashtag: { _ in },
                                          applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: false)
        }
    }
}
