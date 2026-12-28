import TelegramCore

extension ChatListFilter {
    var customTitle: ChatFolderTitle? { if case let .filter(_, title, _, _) = self { title } else { nil } }
    func withUpdatedTitle(string: String, entities: [MessageTextEntity], enableAnimations: Bool) -> ChatListFilter {
        withUpdatedTitle(.init(text: string, entities: entities, enableAnimations: enableAnimations))
    }
    func withUpdatedTitle(_ title: ChatFolderTitle) -> ChatListFilter {
        guard case let .filter(id, _, emoticon, data) = self else { return self }
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }
}
