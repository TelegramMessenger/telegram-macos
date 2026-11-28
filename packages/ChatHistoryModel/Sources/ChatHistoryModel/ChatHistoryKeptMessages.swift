import Postbox
import TelegramCore
import TelegramContext

extension ChatHistoryLocation {
    public var keepsShownMessages: Bool {
        switch self {
        case .Navigation:
            return true
        case .Initial, .InitialSearch, .Scroll:
            return false
        }
    }
}

extension ChatHistoryLocationInput {
    public static func next(_ content: ChatHistoryLocation, chatLocation: ChatLocation, after current: ChatHistoryLocationInput?, id: Int32, shownMessageIds: () -> Set<MessageId>) -> ChatHistoryLocationInput {
        let keeps = content.keepsShownMessages && current?.chatLocation == chatLocation
        return ChatHistoryLocationInput(content: content, chatLocation: chatLocation, tag: current?.tag, id: id, keptMessageIds: keeps ? shownMessageIds() : [])
    }

    public func afterHoleChange(visibleAnchor: MessageIndex?, shownMessages: [MessageIndex], count: Int, id: Int32) -> ChatHistoryLocationInput {
        guard let anchor = visibleAnchor ?? shownMessages.first else {
            var next = self
            next.id = id
            return next
        }
        let content: ChatHistoryLocation = .Navigation(index: .message(anchor), anchorIndex: .message(anchor), count: count, side: .upper)
        return ChatHistoryLocationInput(content: content, chatLocation: self.chatLocation, tag: self.tag, id: id, keptMessageIds: Set(shownMessages.map { $0.id }))
    }
}

public func chatHistoryShowsLoadingProgress(awaitsMessages: Bool, viewIsLoading: Bool, viewHasEntries: Bool) -> Bool {
    return awaitsMessages && !(viewIsLoading && viewHasEntries)
}
