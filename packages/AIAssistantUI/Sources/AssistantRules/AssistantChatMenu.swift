package enum AssistantMenuEntry: Equatable {
    case newChat
    case newTemporaryChat
    case shortcuts
    case recoverRequest
    case clearChat
    case separator
}

package struct AssistantChatMenu {
    package var isEmbedded: Bool
    package var hasNewChatButton: Bool
    package var hasRecoverableRequest: Bool
    package var hasSomethingToClear: Bool

    package init(isEmbedded: Bool, hasNewChatButton: Bool, hasRecoverableRequest: Bool, hasSomethingToClear: Bool) {
        self.isEmbedded = isEmbedded
        self.hasNewChatButton = hasNewChatButton
        self.hasRecoverableRequest = hasRecoverableRequest
        self.hasSomethingToClear = hasSomethingToClear
    }

    package func entries<Chat: AssistantListedChat>(for chat: Chat?) -> [AssistantMenuEntry] {
        let clear: [AssistantMenuEntry] = hasSomethingToClear ? [.separator, .clearChat] : []
        if isEmbedded { return [.newChat] + clear }
        let isOrdinary = chat.map { $0.isMain || $0.isDisposable } ?? true
        var entries: [AssistantMenuEntry] = []
        if !hasNewChatButton, isOrdinary || chat?.isTemporary == true { entries.append(.newChat) }
        if isOrdinary { entries.append(.newTemporaryChat) }
        if !entries.isEmpty { entries.append(.separator) }
        entries.append(.shortcuts)
        if hasRecoverableRequest { entries.append(.recoverRequest) }
        return entries + clear
    }
}
