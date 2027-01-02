import ChatCore
import ChatMessageContent
import ChatModeTypes
import InputView
import LoomApp
import LoomUI
import PlatformServices
import TelegramCore
import TelegramTheme
import TelegramUtils

final class ChatHistoryEmpty {
    private enum State { case hidden, shown, leaving }
    private unowned let pins: ChatHistoryPins
    private var shown = false
    private var sent: Value = .null
    private var state: State = .hidden
    private weak var interaction: ChatInteraction?
    private var paid: (peer: EnginePeer, stars: Int64)?
    private var compact: (spans: Value, label: String, theme: TelegramPresentationTheme)?
    private(set) var card: ChatEmptyPeerItem?

    init(_ pins: ChatHistoryPins) { self.pins = pins }

    func configure(_ chat: ChatInteraction, theme: TelegramPresentationTheme) {
        interaction = chat
        card?.changed = nil
        card = nil
        compact = nil
        paid = ChatEmptyPeerItem.paidMessages(chatInteraction: chat)
        if paid == nil {
            if let text = ChatEmptyPeerItem.compactText(chatInteraction: chat, presentation: theme) {
                var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
                compact = (text.displayRecords(emojis: &emojis), text.string, theme)
            } else {
                card = ChatEmptyPeerItem(chatInteraction: chat, theme: theme)
                card?.changed = { [weak self] in self?.update() }
            }
        }
        if shown { show(true, animated: false) }
    }

    private func facts(over view: any LoomPageView) -> Value {
        if let card { return card.facts(width: view.bounds.width, view: view) ?? .null }
        let metrics = ChatHistoryMetrics.current
        let vertical = interaction?.presentation.monoforumState == .vertical
        if let paid {
            let peer = paid.peer._asPeer()
            return [
                "peer": .string(peer.displayTitle), "stars": .int(Int(paid.stars)),
                "user": .bool(peer is TelegramUser), "monoforum": .bool(peer.isMonoForum), "channel": .bool(peer.isChannel),
                "gap": .double(metrics.emptyPeerObstructionGap),
                "vertical": .bool(vertical), "verticalOffset": .double(metrics.serviceVerticalTopicOffset)
            ]
        }
        guard let compact else { return .null }
        return [
            "spans": compact.spans, "label": .string(compact.label),
            "widthInset": .double(metrics.emptyPeerTextWidthInset), "widthLimit": .double(metrics.emptyPeerTextMaximumWidth),
            "vertical": .bool(vertical), "assistant": .bool(interaction?.assistantLayout == true),
            "verticalOffset": .double(metrics.serviceVerticalTopicOffset), "outerPadding": .double(metrics.emptyPeerCardPadding),
            "multilineRadius": .double(metrics.emptyPeerCardRadius), "gap": .double(metrics.emptyPeerObstructionGap),
            "tint": .string(ChatLoomTextBubble.color(compact.theme.colors.background))
        ]
    }

    func show(_ shown: Bool, animated: Bool) {
        self.shown = shown
        guard let view = pins.view else { return }
        let kind = shown ? (paid != nil ? "paid" : compact != nil ? "compact" : card?.kind) : nil
        if kind == nil, state == .hidden || (state == .leaving && animated) { return }
        state = kind != nil ? .shown : animated ? .leaving : .hidden
        sent = kind == nil ? .null : facts(over: view)
        pins.send("historyEmpty", [kind.map(Value.string) ?? .null, sent, .bool(animated), .double(PlatformClock.now)], always: true)
    }

    func update() {
        guard shown, state == .shown, let view = pins.view else { return }
        let next = facts(over: view)
        guard next != sent else { return }
        sent = next
        pins.send("emptyFacts", [next], always: true)
    }

    func perform(_ name: String, _ arguments: [Value]) -> Bool { pins.view.map { card?.perform(name, arguments, over: $0) == true } ?? false }
}
