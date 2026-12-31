import TelegramCore

package func nextChatListPageRequest(after: String?, last: String?, view: EngineChatList) -> (index: EngineChatList.Item.Index?, isTop: Bool) {
    if after == nil, view.hasLater { return (view.items.last?.index, false) }
    if view.hasEarlier, after == nil || after == last { return (view.items.first?.index, false) }
    return (nil, true)
}
