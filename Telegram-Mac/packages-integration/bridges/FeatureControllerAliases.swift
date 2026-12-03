import TelegramCore
import WidgetUI
import ChatUI
import EntertainmentUI
import ChatListUI
import PeerInfoUI
import StoriesUI

typealias EmptyChatViewController = WidgetUI.EmptyChatViewController<AccountContext>
typealias ChatController = ChatUI.ChatController<AccountContext>
typealias ChatAdditionController = ChatUI.ChatAdditionController<AccountContext>
typealias ChatScheduleController = ChatUI.ChatScheduleController<AccountContext>
typealias EntertainmentViewController = EntertainmentUI.EntertainmentViewController<AccountContext>
typealias PeersListController = ChatListUI.PeersListController<AccountContext>
typealias ChatListController = ChatListUI.ChatListController<AccountContext>
typealias ContactsController = ChatListUI.ContactsController<AccountContext>
typealias PeerInfoController = PeerInfoUI.PeerInfoController<AccountContext>
typealias StoryMediaController = StoriesUI.StoryMediaController<AccountContext>
typealias StoryModalController = StoriesUI.StoryModalController<AccountContext>

func makeForumTopicIconFile(title: String, iconColor: Int32, isGeneral: Bool) -> TelegramMediaFile {
    ForumUI.makeIconFile(title: title, iconColor: iconColor, isGeneral: isGeneral)
}
