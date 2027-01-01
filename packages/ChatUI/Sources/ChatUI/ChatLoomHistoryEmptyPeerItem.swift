import ChatCore
import ChatMessageContent
import ChatModeTypes
import Foundation
import InputView
import LoomApp
import LoomUI
import TelegramTheme

final class ChatLoomHistoryEmptyPeerItem: ChatHistoryEmptyCard {
    let kind = "compact"
    var changed: (() -> Void)?
    private let spans: Value
    private let label: String
    private weak var interaction: ChatInteraction?
    private let presentation: TelegramPresentationTheme

    init(text: ChatTextSpans, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        spans = text.displayRecords(emojis: &emojis)
        label = text.string
        self.interaction = interaction
        self.presentation = presentation
    }

    func facts(width _: CGFloat, view _: any LoomPageView) -> Value? {
        let metrics = ChatHistoryMetrics.current
        return [
            "spans": spans, "label": .string(label), "widthInset": .double(metrics.emptyPeerTextWidthInset), "widthLimit": .double(metrics.emptyPeerTextMaximumWidth),
            "vertical": .bool(interaction?.presentation.monoforumState == .vertical), "assistant": .bool(interaction?.assistantLayout == true),
            "verticalOffset": .double(metrics.serviceVerticalTopicOffset), "outerPadding": .double(metrics.emptyPeerCardPadding),
            "multilineRadius": .double(metrics.emptyPeerCardRadius), "gap": .double(metrics.emptyPeerObstructionGap),
            "tint": .string(ChatLoomTextBubble.color(presentation.colors.background))
        ]
    }
}
