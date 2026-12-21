import TelegramCore

extension ChatListFilter {
    var data: ChatListFilterData? { if case let .filter(_, _, _, data) = self { data } else { nil } }
    var isAllChats: Bool { if case .allChats = self { true } else { false } }
    var customTitle: ChatFolderTitle? { if case let .filter(_, title, _, _) = self { title } else { nil } }
    var title: String { customTitle?.text ?? L.chatList.filterAllChats }
    var entities: [MessageTextEntity] { customTitle?.entities ?? [] }
    var enableAnimations: Bool { customTitle?.enableAnimations ?? false }
    var sidebarId: Int32 { if case let .filter(id, _, _, _) = self { id } else { -1 } }
    func withUpdatedTitle(string: String, entities: [MessageTextEntity], enableAnimations: Bool) -> ChatListFilter {
        withUpdatedTitle(.init(text: string, entities: entities, enableAnimations: enableAnimations))
    }
    func withUpdatedTitle(_ title: ChatFolderTitle) -> ChatListFilter {
        guard case let .filter(id, _, emoticon, data) = self else { return self }
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }
    func withUpdatedData(_ data: ChatListFilterData) -> ChatListFilter {
        guard case let .filter(id, title, emoticon, _) = self else { return self }
        return .filter(id: id, title: title, emoticon: emoticon, data: data)
    }
}
