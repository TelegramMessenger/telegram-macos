import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes

public struct QuickSwitcherChatListUpdate {
    public let list: EngineChatList
    public init(list: EngineChatList) {
        self.list = list
    }
}

public enum QuickSwitcherInAppLink {
    case followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case other
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation), Output == Void {
    static var quickSwitcherNavigateToChat: Self { .init("quickSwitcher.navigateToChat") }
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation, MessageId?), Output == Void {
    static var quickSwitcherNavigateToChatWithFocus: Self { .init("quickSwitcher.navigateToChatWithFocus") }
}

public extension AppAction where Input == Void, Output == [PeerId] {
    static var quickSwitcherRecentlyPeerUsed: Self { .init("quickSwitcher.recentlyPeerUsed") }
}

public extension AppAction where Input == (Int64, PeerId, Bool), Output == Signal<Bool, NoError> {
    static var quickSwitcherOpenForumTopic: Self { .init("quickSwitcher.openForumTopic") }
}

public extension AppAction where Input == (NSString, PeerId), Output == QuickSwitcherInAppLink {
    static var quickSwitcherInAppLink: Self { .init("quickSwitcher.inAppLink") }
}

public extension AppAction where Input == PeerId, Output == Signal<QuickSwitcherChatListUpdate, NoError> {
    static var quickSwitcherForumChatListView: Self { .init("quickSwitcher.forumChatListView") }
}

public extension AppAction where Input == Int, Output == Void {
    static var quickSwitcherShowAccountsLimit: Self { .init("quickSwitcher.showAccountsLimit") }
}

public extension AppAction where Input == (String, Int32, Bool), Output == TelegramMediaFile {
    static var quickSwitcherMakeTopicIconFile: Self { .init("quickSwitcher.makeTopicIconFile") }
}
