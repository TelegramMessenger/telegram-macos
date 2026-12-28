import LoomCore
import TelegramCore

package func nextChatListPageRequest(direction: ScrollDirection, view: EngineChatList) -> (index: EngineChatList.Item.Index?, isTop: Bool) {
    switch direction {
    case .bottom:
        return view.hasEarlier ? (view.items.first?.index, false) : (nil, true)
    case .top:
        return view.hasLater ? (view.items.last?.index, false) : (nil, true)
    case .none:
        return (nil, true)
    }
}

package func chatListPageDirection(view: EngineChatList, offset: Double, remaining: Double) -> ScrollDirection {
    let top = view.hasLater && offset < 1200
    let bottom = view.hasEarlier && remaining < 1200
    if top && (!bottom || offset <= max(0, remaining)) { return .top }
    return bottom ? .bottom : .none
}
