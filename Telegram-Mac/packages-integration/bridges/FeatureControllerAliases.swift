import ChatUI
import ChatListUI
import PeerInfoUI
import StoriesUI

typealias ChatController = ChatUI.ChatController<AccountContext>
typealias ChatListSession = ChatListUI.ChatListSession<AccountContext>
typealias PeerListSession = ChatListUI.PeerListSession<AccountContext>
typealias PeerInfoSession = PeerInfoUI.PeerInfoSession<AccountContext>
typealias StoryMediaSession = StoriesUI.StoryMediaSession<AccountContext>
typealias StoryModalController = StoriesUI.StoryModalController<AccountContext>
