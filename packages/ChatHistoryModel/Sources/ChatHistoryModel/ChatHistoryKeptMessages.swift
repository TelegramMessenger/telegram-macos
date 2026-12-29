import TelegramCore

extension ChatHistoryLocationInput {
    public func afterHoleChange(visibleAnchor: EngineMessage.Index?, shownMessages: [EngineMessage.Index], count: Int, id: Int32) -> ChatHistoryLocationInput {
        guard let anchor = visibleAnchor ?? shownMessages.first else {
            var next = self
            next.id = id
            return next
        }
        let content: ChatHistoryLocation = .Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: count, side: .upper)
        return ChatHistoryLocationInput(content: content, chatLocation: chatLocation, tag: tag, id: id, keptMessageIds: Set(shownMessages.map(\.id)))
    }
}
