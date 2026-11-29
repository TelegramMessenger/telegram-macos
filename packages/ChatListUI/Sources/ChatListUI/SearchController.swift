import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import GeneralRows
import Strings
import LocalAnimations
import AlertsUI
import ShortPeerRow
import WebAppUI
import StoriesUI
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import AppAnalytics
import HiddenChats

extension SearchMessagesLocation {
    public func withUpdatedSouce(_ source: SearchController.MessaagesSourceValue) -> SearchMessagesLocation {
        switch self {
        case let .general(_, groupId, tags, minDate, maxDate, folderId, communityId):
            return .general(scope: source.scope, groupId: groupId, tags: tags, minDate: minDate, maxDate: maxDate, folderId: folderId, communityId: communityId)
        default:
            return self
        }
    }
}


private func assertUniqueSearchEntries(_ entries: [ChatListSearchEntry]) {
    #if DEBUG
    var stableIds: Set<ChatListSearchEntryStableId> = Set()
    for entry in entries {
        assert(!stableIds.contains(entry.stableId))
        stableIds.insert(entry.stableId)
    }
    #endif
}


public enum UnreadSearchBadge : Equatable {
    case none
    case muted(Int32)
    case unmuted(Int32)
}

public final class SearchControllerArguments {
    public let context: any AccountContextProtocol
    public let target: SearchController.Target
    public let removeRecentPeerId:(PeerId)->Void
    public let clearRecent:()->Void
    public let openTopPeer:(PopularItemType)->Void
    public let setPeerAsTag:(Peer)->Void
    public let openStory:(StoryInitialIndex?)->Void
    public let openStorySearch:(SearchStoryListContext.State)->Void
    public let toggleMessageSourceValue:(SearchController.MessaagesSourceValue)->Void
    public let removeAd:(AdPeer, Bool)->Void
    public let approveGlobalSearch:(String, StarsAmount?)->Void
    public init(context: any AccountContextProtocol, target: SearchController.Target, removeRecentPeerId:@escaping(PeerId)->Void, clearRecent:@escaping()->Void, openTopPeer:@escaping(PopularItemType)->Void, setPeerAsTag: @escaping(Peer)->Void, openStory:@escaping(StoryInitialIndex?)->Void, openStorySearch:@escaping(SearchStoryListContext.State)->Void, toggleMessageSourceValue:@escaping(SearchController.MessaagesSourceValue)->Void, removeAd:@escaping(AdPeer, Bool)->Void, approveGlobalSearch:@escaping(String, StarsAmount?)->Void) {
        self.context = context
        self.target = target
        self.removeRecentPeerId = removeRecentPeerId
        self.clearRecent = clearRecent
        self.openTopPeer = openTopPeer
        self.setPeerAsTag = setPeerAsTag
        self.openStory = openStory
        self.openStorySearch = openStorySearch
        self.toggleMessageSourceValue = toggleMessageSourceValue
        self.removeAd = removeAd
        self.approveGlobalSearch = approveGlobalSearch
    }
    
}

public enum ChatListSearchEntryStableId: Hashable {
    case localPeerId(PeerId)
    case topic(EngineChatList.Item.Index)
    case secretChat(PeerId)
    case savedMessages
    case recentSearchPeerId(PeerId)
    case globalPeerId(PeerId)
    case messageId(MessageId)
    case topPeers
    case separator(Int)
    case emptySearch
    case foundStories
    case disclaimer
    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .localPeerId(peerId):
            hasher.combine("localPeerId")
            hasher.combine(peerId.hashValue)
        case let .topic(index):
            hasher.combine("topic")
            switch index {
            case let .forum(_, _, threadId, _, _):
                hasher.combine(threadId)
            default:
                break
            }
        case let .secretChat(peerId):
            hasher.combine("secretChat")
            hasher.combine(peerId.hashValue)
        case let .recentSearchPeerId(peerId):
            hasher.combine("recentSearchPeerId")
            hasher.combine(peerId.hashValue)
        case let .globalPeerId(peerId):
            hasher.combine("globalPeerId")
            hasher.combine(peerId.hashValue)
        case .savedMessages:
            hasher.combine("savedMessages")
            hasher.combine(1000)
        case let .messageId(messageId):
            hasher.combine("messageId")
            hasher.combine(messageId.hashValue)
        case let .separator(index):
            hasher.combine("separator")
            hasher.combine(index)
        case .emptySearch:
            hasher.combine("emptySearch")
            hasher.combine(0)
        case .topPeers:
            hasher.combine("topPeers")
            hasher.combine(-1)
        case .foundStories:
            hasher.combine("foundStories")
        case .disclaimer:
            hasher.combine("disclaimer")
        }
    }
}

private struct SearchSecretChatWrapper : Equatable {
    let peerId:PeerId
}


fileprivate enum ChatListSearchEntry: Comparable, Identifiable {
    case localPeer(RenderedPeer, Int, SearchSecretChatWrapper?, UnreadSearchBadge, Bool, Bool, PeerStoryStats?)
    case topic(EngineChatList.Item, Int, UnreadSearchBadge, Bool, Bool)
    case recentlySearch(RenderedPeer, Int, SearchSecretChatWrapper?, PeerStatusStringResult, UnreadSearchBadge, Bool, PeerStoryStats?, Bool, isGrossingApp: Bool, isRecentApp: Bool)
    case globalPeer(FoundPeer, UnreadSearchBadge, Int, AdPeer?)
    case savedMessages(Peer)
    case message(Message, String, CombinedPeerReadState?, MessageHistoryThreadData?, Int)
    case separator(text: String, index:Int, state:SeparatorBlockState)
    case topPeers(Int, articlesEnabled: Bool, unreadArticles: Int32, selfPeer: Peer, peers: [Peer], unread: [PeerId: UnreadSearchBadge], online: [PeerId : Bool])
    case foundStories(StoryListContext.State, index: Int, query: String)
    case emptySearch
    case loadingPlaceholder
    case emptyList(listType: SearchTags.ListType, postState: TelegramGlobalPostSearchState?, isPremium: Bool, query: String)
    case disclaimer(String)
    var stableId: ChatListSearchEntryStableId {
        switch self {
        case let .localPeer(peer, _, secretChat, _, _, _, _):
            if let secretChat = secretChat {
                return .secretChat(secretChat.peerId)
            }
            return .localPeerId(peer.peerId)
        case let .topic(item, _, _, _, _):
            return .topic(item.index)
        case let .globalPeer(found, _, _, _):
            return .globalPeerId(found.peer.id)
        case let .message(message, _, _, _, _):
            return .messageId(message.id)
        case .savedMessages:
            return .savedMessages
        case let .separator(_,index, _):
            return .separator(index)
        case let .recentlySearch(peer, _, secretChat, _, _, _, _, _, _, _):
            if let secretChat = secretChat {
                return .secretChat(secretChat.peerId)
            }
            return .recentSearchPeerId(peer.peerId)
        case .topPeers:
            return .topPeers
        case .emptySearch:
            return .emptySearch
        case .loadingPlaceholder:
            return .emptySearch
        case .emptyList:
            return .emptySearch
        case .foundStories:
            return .foundStories
        case .disclaimer:
            return .disclaimer
        }
    }
    
    var index:Int {
        switch self {
        case let .localPeer(_,index, _, _, _, _, _):
            return index
        case let .topic(_,index, _, _, _):
            return index
        case let .globalPeer(_, _,index, _):
            return index
        case let .message(_, _, _, _, index):
            return index
        case .savedMessages:
            return -1
        case let .separator(_,index, _):
            return index
        case let .recentlySearch(_,index, _, _, _, _, _, _, _, _):
            return index
        case let .topPeers(index, _, _, _, _, _, _):
            return index
        case .emptySearch:
            return 0
        case .loadingPlaceholder:
            return 0
        case .emptyList:
            return 0
        case .foundStories:
            return 0
        case .disclaimer:
            return 100000000
        }
    }
    
    static func ==(lhs: ChatListSearchEntry, rhs: ChatListSearchEntry) -> Bool {
        switch lhs {
        case let .localPeer(peer, index, isSecretChat, badge, drawBorder, canAddAsTag, peerStoryStats):
            if case .localPeer(peer, index, isSecretChat, badge, drawBorder, canAddAsTag, peerStoryStats) = rhs {
                return true
            } else {
                return false
            }
        case let .topic(item, index, badge, drawBorder, canAddAsTag):
            if case .topic(item, index, badge, drawBorder, canAddAsTag) = rhs {
                return true
            } else {
                return false
            }
        case let .recentlySearch(peer, index, isSecretChat, status, badge, drawBorder, storyStats, canRemoveRecent, isGrossingApp, isRecentApp):
            if case .recentlySearch(peer, index, isSecretChat, status, badge, drawBorder, storyStats, canRemoveRecent, isGrossingApp, isRecentApp) = rhs {
                return true
            } else {
                return false
            }
        case let .globalPeer(lhsPeer, badge, index, adPeer):
            if case .globalPeer(let rhsPeer, badge, index, adPeer) = rhs, lhsPeer.peer == rhsPeer.peer && lhsPeer.subscribers == rhsPeer.subscribers {
                return true
            } else {
                return false
            }
        case .savedMessages:
            if case .savedMessages = rhs {
                return true
            } else {
                return false
            }
        case let .message(lhsMessage, text, combinedState, threadInfo, index):
            if case .message(let rhsMessage, text, combinedState, threadInfo, index) = rhs {

                if lhsMessage.id != rhsMessage.id {
                    return false
                }
                if lhsMessage.stableVersion != rhsMessage.stableVersion {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .separator(lhsText, lhsIndex, lhsState):
            if case let .separator(rhsText,rhsIndex, rhsState) = rhs {
                if lhsText != rhsText || lhsIndex != rhsIndex {
                    return false
                }
                return lhsState == rhsState
                
            } else {
                return false
            }
        case .emptySearch:
            if case .emptySearch = rhs {
                return true
            } else {
                return false
            }
        case .loadingPlaceholder:
            if case .loadingPlaceholder = rhs {
                return true
            } else {
                return false
            }
        case let .emptyList(listType, postState, isPremium, query):
            if case .emptyList(listType: listType, postState: postState, isPremium: isPremium, query: query) = rhs {
                return true
            } else {
                return false
            }
        case let .topPeers(index, articlesEnabled, unreadArticles, lhsSelfPeer, lhsPeers, lhsUnread, online):
            if case .topPeers(index, articlesEnabled, unreadArticles, let rhsSelfPeer, let rhsPeers, let rhsUnread, online) = rhs {
                if !lhsSelfPeer.isEqual(rhsSelfPeer) {
                    return false
                }
                
                if lhsUnread != rhsUnread {
                    return false
                }
                
                if lhsPeers.count != rhsPeers.count {
                    return false
                } else {
                    for i in 0 ..< lhsPeers.count {
                        if !lhsPeers[i].isEqual(lhsPeers[i]) {
                            return false
                        }
                    }
                    return true
                }
            } else {
                return false
            }
        case let .foundStories(state, index, query):
            if case .foundStories(state, index, query) = rhs {
                return true
            } else {
                return false
            }
        case let .disclaimer(text):
            if case .disclaimer(text) = rhs {
                return true
            } else {
                return false
            }
        }
    }
    
    static func <(lhs: ChatListSearchEntry, rhs: ChatListSearchEntry) -> Bool {
        return lhs.index < rhs.index
    }
}


private func peerContextMenuItems(peer: Peer, chatPeerId: PeerId? = nil, arguments: SearchControllerArguments, isRecent: Bool, adPeer: AdPeer? = nil) -> Signal<[ContextMenuItem], NoError> {
    let remove: ContextMenuItem?
    if isRecent {
        remove = ContextMenuItem(strings().searchRemoveFromRecent, handler: {
            arguments.removeRecentPeerId(peer.id)
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)
    } else {
        remove = nil
    }
    return searchPeerContextMenuItems(peer: peer, context: arguments.context, target: arguments.target, canPin: true, remove: remove, adPeer: adPeer) |> map { peerItems in
        var items: [ContextMenuItem] = []
        switch arguments.target {
        case .common, .community:
            items.append(ContextMenuItem(strings().accountOpenInWindow, handler: {
                let context = arguments.context
                let openPeerId = chatPeerId ?? peer.id
                if let adPeer {
                    context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
                }
                _ = context.engine.peers.addRecentlySearchedPeer(peerId: openPeerId).start()
                _ = (storedMessageFromSearchPeer(account: context.account, peer: peer) |> deliverOnMainQueue).start(completed: {
                    ChatListUIHooks.shared.openPeerInNewWindow(context, openPeerId)
                })
            }, itemImage: MenuAnimation.menu_open_with.value))
            items.append(ContextSeparatorItem())
        case .forum, .savedMessages:
            break
        }
        return items + peerItems
    }
}


fileprivate func prepareEntries(from:[AppearanceWrapperEntry<ChatListSearchEntry>]?, to:[AppearanceWrapperEntry<ChatListSearchEntry>], arguments:SearchControllerArguments, initialSize:NSSize, animated: Bool, target: SearchController.Target) -> TableEntriesTransition<[AppearanceWrapperEntry<ChatListSearchEntry>]> {
    
    let (deleted, inserted, updated) = proccessEntriesWithoutReverse(from, right: to, { entry -> TableRowItem in
        switch entry.entry {
        case let .message(message, query, combinedState, threadInfo, _):
            var peer = RenderedPeer(message: message)
            if let group = message.peers[message.id.peerId] as? TelegramGroup, let migrationReference = group.migrationReference {
                if let channelPeer = message.peers[migrationReference.peerId] {
                    peer = RenderedPeer(peer: channelPeer)
                }
            }
            let mode: ChatListRowItem.Mode
            let titleMode: ChatListRowItem.TitleMode
            let id: EngineChatList.Item.Id
            if case .savedMessages = target {
                let sourcePeerId = message.threadId.map(PeerId.init) ?? message.sourceReference?.messageId.peerId ?? message.forwardInfo?.source?.id ?? message.forwardInfo?.author?.id ?? (message.forwardInfo == nil ? arguments.context.peerId : PeerId(anonymousSavedMessagesId))
                id = .chatList(sourcePeerId)
                mode = .savedMessages(sourcePeerId.toInt64())
                if let sourcePeer = message.peers[sourcePeerId] {
                    peer = RenderedPeer(peer: sourcePeer)
                } else if sourcePeerId.isAnonymousSavedMessages {
                    peer = RenderedPeer(peer: TelegramUser(id: sourcePeerId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
                }
            } else if let data = threadInfo, let threadId = message.threadId {
                mode = .topic(threadId, data)
                id = .forum(threadId)
            } else {
                id = .chatList(message.id.peerId)
                mode = .chat
            }
            switch arguments.target {
            case .forum, .savedMessages:
                titleMode = .normal
            case .common, .community:
                titleMode = .forumInfo
            }
            let item = ChatListMessageRowItem(initialSize, context: arguments.context, message: message, id: id, query: query, renderedPeer: peer, readState: combinedState, mode: mode, titleMode: titleMode)
            return item
        case let .globalPeer(foundPeer, badge, _, adPeer):
            var status: String? = nil
            if let addressName = foundPeer.peer.addressName {
                status = "@\(addressName)"
            }
            if let subscribers = foundPeer.subscribers, let username = status {
                if foundPeer.peer._asPeer().isChannel {
                    status = strings().searchGlobalChannel1Other(username, Int(subscribers))
                } else if foundPeer.peer._asPeer().isSupergroup || foundPeer.peer._asPeer().isGroup {
                    status = strings().searchGlobalGroup1Other(username, Int(subscribers))
                }
            }
            return RecentPeerRowItem(initialSize, peer: foundPeer.peer._asPeer(), account: arguments.context.account, context: arguments.context, stableId: entry.stableId, statusStyle:ControlStyle(font:.normal(.text), foregroundColor: theme.colors.grayText, highlightColor:.white), status: status, borderType: [.Right], contextMenuItems: {
                return peerContextMenuItems(peer: foundPeer.peer._asPeer(), arguments: arguments, isRecent: false, adPeer: adPeer)
            }, unreadBadge: badge, adPeer: adPeer, removeAd: arguments.removeAd)
        case let .localPeer(renderedPeer, _, secretChat, badge, drawBorder, canAddAsTag, storyStats):
            
            
            guard let peer = renderedPeer.peer else {
                return .init(initialSize)
            }
            
            guard let chatOrMonoforum = renderedPeer.chatOrMonoforumMainPeer else {
                return .init(initialSize)
            }
            
            var customAction: ShortPeerRowItem.CustomAction?
            if peer.botInfo?.flags.contains(.hasWebApp) == true {
                customAction = .init(title: strings().chatListOpenMiniApp, callback: {
                    BrowserStateContext.get(arguments.context).open(tab: .mainapp(bot: .init(peer), source: .generic))
                    _ = arguments.context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
                })
            } else {
                customAction = nil
            }
            
            return RecentPeerRowItem(initialSize, peer: peer, account: arguments.context.account, context: arguments.context, stableId: entry.stableId, titleStyle: ControlStyle(font: .medium(.text), foregroundColor: secretChat != nil ? theme.colors.accent : theme.colors.text, highlightColor:.white), borderType: [.Right], drawCustomSeparator: drawBorder, isLookSavedMessage: true, drawLastSeparator: true, canRemoveFromRecent: false, controlAction: {
                arguments.setPeerAsTag(peer)
            }, contextMenuItems: {
                return peerContextMenuItems(peer: peer, chatPeerId: secretChat?.peerId ?? renderedPeer.peerId, arguments: arguments, isRecent: false)
            }, unreadBadge: badge, canAddAsTag: canAddAsTag, storyStats: storyStats, openStory: arguments.openStory, customAction: customAction, monoforumPeer: chatOrMonoforum)
        case let .topic(item, _, _, _, _):
            return SearchTopicRowItem(initialSize, stableId: entry.stableId, item: item, context: arguments.context)
        case let .recentlySearch(renderedPeer, _, secretChat, status, badge, drawBorder, storyStats, canRemoveRecent, isGrossingApp, isRecentApp):
            
            guard let peer = renderedPeer.peer else {
                return .init(initialSize)
            }
            
            guard let chatOrMonoforum = renderedPeer.chatOrMonoforumMainPeer else {
                return .init(initialSize)
            }
            
            var customAction: ShortPeerRowItem.CustomAction?
            if peer.botInfo?.flags.contains(.hasWebApp) == true {
                customAction = .init(title: strings().chatListOpenMiniApp, callback: {
                    BrowserStateContext.get(arguments.context).open(tab: .mainapp(bot: .init(peer), source: .generic))
                    _ = arguments.context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
                })
            } else {
                customAction = nil
            }
            
            return RecentPeerRowItem(initialSize, peer: peer, account: arguments.context.account, context: arguments.context, stableId: entry.stableId, photoSize: isGrossingApp ? NSMakeSize(30, 36) : NSMakeSize(36, 36), titleStyle: ControlStyle(font: .medium(.text), foregroundColor: secretChat != nil ? theme.colors.accent : theme.colors.text, highlightColor:.white), statusStyle: ControlStyle(font:.normal(.text), foregroundColor: status.status.attribute(NSAttributedString.Key.foregroundColor, at: 0, effectiveRange: nil) as? NSColor ?? theme.colors.grayText, highlightColor:.white), status: status.status.string, borderType: [.Right], drawCustomSeparator: drawBorder, isLookSavedMessage: true, drawLastSeparator: true, canRemoveFromRecent: canRemoveRecent, controlAction: {
                if let secretChat = secretChat {
                    arguments.removeRecentPeerId(secretChat.peerId)
                } else {
                    arguments.removeRecentPeerId(peer.id)
                }
            }, contextMenuItems: {
                return peerContextMenuItems(peer: peer, chatPeerId: secretChat?.peerId ?? renderedPeer.peerId, arguments: arguments, isRecent: true)
            }, unreadBadge: badge, storyStats: storyStats, openStory: arguments.openStory, customAction: customAction, isGrossingApp: isGrossingApp, isRecentApp: isRecentApp, monoforumPeer: chatOrMonoforum)
        case let .savedMessages(peer):
            return RecentPeerRowItem(initialSize, peer: peer, account: arguments.context.account, context: arguments.context, stableId: entry.stableId, titleStyle: ControlStyle(font: .medium(.text), foregroundColor: theme.colors.text, highlightColor:.white), borderType: [.Right], drawCustomSeparator: true, isLookSavedMessage: true, contextMenuItems: {
                return peerContextMenuItems(peer: peer, arguments: arguments, isRecent: false)
            })
        case let .separator(text, index, state):
            let right:String?
            switch state {
            case .short:
                right = strings().separatorShowMore
            case .all:
                right = strings().separatorShowLess
            case .clear:
                right = strings().separatorClear
            case let .custom(text, _):
                right = text
            case let .dropdown(text, _):
                right = text
            default:
                right = nil
            }
            return SeparatorRowItem(initialSize, ChatListSearchEntryStableId.separator(index), string: text.uppercased(), right: right, state: state, border: [.Right], menuItems: {
                var items: [ContextMenuItem] = []
                
                switch state {
                case let .dropdown(_, _items):
                    for item in _items {
                        items.append(ContextMenuItem(item.title, handler: item.action, state: item.selected ? .on : nil))
                    }
                default:
                    break
                }
                return items
            })
        case .emptySearch:
            return SearchEmptyRowItem(initialSize, stableId: ChatListSearchEntryStableId.emptySearch)
        case .loadingPlaceholder:
            return SearchShimmerRowItem(initialSize, stableId: ChatListSearchEntryStableId.emptySearch)
        case let .emptyList(listType, postSearchState, isPremium, query):
            
            if listType == .globalPosts {
                return SearchGlobalApproveItem(initialSize, stableId: ChatListSearchEntryStableId.emptySearch, context: arguments.context, query: query, postState: postSearchState, isPremium: isPremium, approve: arguments.approveGlobalSearch)
            } else {
                let attr = NSMutableAttributedString()
                
                let text1: String
                let text2: String
                switch listType {
                case .bots:
                    text1 = strings().chatListAppsSearchEmptyTitle
                    text2 = strings().chatListAppsSearchEmptyInfo
                case .channels:
                    text1 = strings().chatListChannelSearchEmptyTitle
                    text2 = strings().chatListChannelSearchEmptyInfo
                case .globalPosts:
                    text1 = "-"
                    text2 = "-"
                }
                
                attr.append(string: text1, color: theme.colors.darkGrayText, font: .medium(.header))
                attr.append(string: "\n")
                attr.append(string: text2, color: theme.colors.darkGrayText, font: .normal(.text))
                return ChatListUIHooks.shared.makeStickerHeaderItem(initialSize, ChatListSearchEntryStableId.emptySearch, arguments.context, LocalAnimatedSticker.duck_empty, attr, .clear, true)
            }
           
        case let .topPeers(_, articlesEnabled, unreadArticles, selfPeer, peers, unread, online):
            return PopularPeersRowItem(initialSize, stableId: entry.stableId, context: arguments.context, selfPeer: selfPeer, articlesEnabled: articlesEnabled, unreadArticles: unreadArticles, peers: peers, unread: unread, online: online, action: { type in
                arguments.openTopPeer(type)
            })
        case let .foundStories(state, _, query):
            return SearchStoryFoundItem(initialSize, stableId: entry.stableId, list: state, context: arguments.context, query: query, action: {
                arguments.openStorySearch(state)
            })
        case let .disclaimer(text):
            return GeneralTextRowItem(initialSize, stableId: entry.stableId, height: 50, text: .markdown(text, linkHandler: { link in
                if link == "grossing" {
                    alert(for: arguments.context.window, header: strings().botGrossingDisclaimerAlertHeader, info: strings().botGrossingDisclaimerAlertText, ok: strings().botGrossingDisclaimerAlertOk)
                }
            }), alignment: .center, centerViewAlignment: true)
        }
    })
    
    return TableEntriesTransition(deleted: deleted, inserted: inserted, updated:updated, entries: to, animated: animated, state: .none(nil))

}


public struct AppSearchOptions : OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public init(_ flags: AppSearchOptions) {
        var rawValue: UInt32 = 0
        
        if flags.contains(AppSearchOptions.messages) {
            rawValue |= AppSearchOptions.messages.rawValue
        }
        
        if flags.contains(AppSearchOptions.chats) {
            rawValue |= AppSearchOptions.chats.rawValue
        }
        self.rawValue = rawValue
    }
    
    public static let messages = AppSearchOptions(rawValue: 1)
    public static let chats = AppSearchOptions(rawValue: 2)

}


public struct SearchTags : Hashable {
    
    public enum ListType : Equatable {
        case channels
        case bots
        case globalPosts
    }
    
    public let messageTags:MessageTags?
    public let peerTag: PeerId?
    public let listType: ListType?
    public let text: String?
    public let publicPosts: Bool
    public let myMessages: Bool
    public init(messageTags: MessageTags?, peerTag: PeerId?, listType: ListType? = nil, text: String? = nil, publicPosts: Bool = false, myMessages: Bool = false) {
        self.messageTags = messageTags
        self.peerTag = peerTag
        self.listType = listType
        self.text = text
        self.publicPosts = publicPosts
        self.myMessages = myMessages
    }
    
    public var isEmpty: Bool {
        return messageTags == nil && peerTag == nil && text == nil
    }
    
    public func scope(_ value: SearchController.MessaagesSourceValue, allowPaidStars: Int64? = nil) -> TelegramSearchPeersScope {
        if let listType {
            switch listType {
            case .channels:
                return .channels
            case .bots:
                return .everywhere
            case .globalPosts:
                return .globalPosts(allowPaidStars: allowPaidStars.flatMap(Int.init))
            }
        } else {
            return value.scope
        }
        
    }
    
    public func location(_ value: SearchController.MessaagesSourceValue, allowPaidStars: Int64? = nil, communityId: PeerId? = nil) -> SearchMessagesLocation {
        if let peerTag = peerTag {
            return .peer(peerId: peerTag, fromId: nil, tags: messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
        } else {
            return .general(scope: scope(value, allowPaidStars: allowPaidStars), groupId: nil, tags: messageTags, minDate: nil, maxDate: nil, folderId: nil, communityId: communityId)
        }
    }
    
}

private struct SearchScope : Equatable {
    let query: String
    let tags: SearchTags?
    let approvedGlobalPostQuery: ApprovedGlobalPostQueryState?
    let messagesSource: SearchControllerMessaagesSourceValue
}

private struct SearchMessagesCache : Equatable {
    let scope: SearchScope
    let messages: CachedSearchMessages
}

private struct SearchAdState : Equatable {
    var exclude: Set<Data> = Set()
    var excludeAll: Bool = false
}


public struct ApprovedGlobalPostQueryState: Equatable {
    public var query: String
    public var price: StarsAmount?
    
    public init(query: String, price: StarsAmount?) {
        self.query = query
        self.price = price
    }
}


public enum SearchControllerMessaagesSourceValue {
    case allChats
    case privateChats
    case groupChats
    case channels
    
    public var string: String {
        switch self {
        case .allChats:
            return strings().searchFilterAllChats
        case .privateChats:
            return strings().searchFilterPrivateChats
        case .groupChats:
            return strings().searchFilterGroupChats
        case .channels:
            return strings().searchFilterChannels
        }
    }
    
    public var scope: TelegramSearchPeersScope {
        switch self {
        case .allChats:
            return .everywhere
        case .privateChats:
            return .privateChats
        case .groupChats:
            return .groups
        case .channels:
            return .channels
        }
    }
    
}

public enum SearchControllerTarget {
    case common(PeerGroupId)
    case forum(PeerId)
    case savedMessages(PeerId)
    case community(PeerId)
    public var isCommon: Bool {
        switch self {
        case .common:
            return true
        case .forum:
            return false
        case .savedMessages:
            return false
        case .community:
            return false
        }
    }
    public var isForum: Bool {
        switch self {
        case .common:
            return false
        case .forum:
            return true
        case .savedMessages:
            return true
        case .community:
            return false
        }
    }
}

public class SearchController<Context: AccountContextProtocol>: GenericViewController<TableView>,TableViewDelegate {
    public override var defaultBarTitle: String {
        return localizedString("Telegram.SearchController")
    }
    
    
    public func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        return nil
    }
    
    
    public var defaultQuery: String? = nil
    
    private let context:Context
    private var marked: Bool = false
    private var resultsScope: SearchScope?
    private var searchScope: SearchScope {
        return SearchScope(query: query ?? "", tags: searchTags, approvedGlobalPostQuery: approvedGlobalPostQuery, messagesSource: messagesSource)
    }
    private var hasResultsForScope: Bool {
        return resultsScope == searchScope
    }
    private var arguments:SearchControllerArguments!
    private var open:(UIChatListEntryId?, MessageId?, Bool) -> Void = {_,_,_  in}
    private let target: Target
    private let communityId: PeerId?
    private let searchQuery:ValuePromise<String?> = ValuePromise(nil, ignoreRepeated: true)
    private var query: String? = nil
    private let forumTopicIconId = ValuePromise<Int64?>(nil, ignoreRepeated: true)
    private let openPeerDisposable:MetaDisposable = MetaDisposable()
    private let statePromise:Promise<(SeparatorBlockState,SeparatorBlockState)> = Promise((SeparatorBlockState.short, SeparatorBlockState.short))
    private let disposable:MetaDisposable = MetaDisposable()
    
    private let isRevealed: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    private let isChannelsRevealed: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)

    private let globalTagsValue: ValuePromise<SearchTags> = ValuePromise(ignoreRepeated: true)

    private let refreshGlobalPostSearchStateDisposable = MetaDisposable()
    
    public typealias MessaagesSourceValue = SearchControllerMessaagesSourceValue
    private let messagesSourceValue: ValuePromise<MessaagesSourceValue> = ValuePromise(.allChats, ignoreRepeated: true)
    private var messagesSource: MessaagesSourceValue = .allChats

    private let searchAdState = ValuePromise<SearchAdState>(.init(), ignoreRepeated: true)
    private let approvedGlobalPostQueryState = ValuePromise<ApprovedGlobalPostQueryState?>(nil, ignoreRepeated: true)
    private var approvedGlobalPostQuery: ApprovedGlobalPostQueryState?


    private var isPremium: Bool = false



    
    private var globalStorySearchContext: SearchStoryListContext?
    private let globalStorySearchState:Promise<StoryListContext.State?> = Promise(nil)
    
    private let searchMessagesState: ValuePromise<SearchMessagesCache?> = ValuePromise(nil)
    private let searchMessagesStateValue: Atomic<SearchMessagesCache?> = Atomic(value: nil)

    
    public var setPeerAsTag: ((Peer?)->Void)? = nil
    
    public let isLoading = Promise<Bool>(false)
    public private(set) var searchTags: SearchTags?
    
    public func updateSearchTags(_ globalTags: SearchTags) {
       // self.query = search
        let storySourceChanged = globalTags.peerTag != self.searchTags?.peerTag || globalTags.publicPosts != self.searchTags?.publicPosts
        self._messagesValue.set(.single((ExternalSearchMessages(), false)))
        self.searchTags = globalTags
        if storySourceChanged {
            self.updateGlobalStorySearch()
        }
        self.globalTagsValue.set(globalTags)
        let screen = globalTags.text != nil ? AnalyticsScreen.searchHashtag : AnalyticsScreen.search
        if self.analyticsScreen != screen {
            self.analyticsScreen = screen
            if isLoaded(), view.window != nil {
                Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen)
            }
        }
    }
    
    public func setCachedMessages(_ cached: CachedSearchMessages) {
        let cache = SearchMessagesCache(scope: self.searchScope, messages: cached)
        self.searchMessagesState.set(cache)
        _ = self.searchMessagesStateValue.modify({ _ in return cache })
    }
    
    private var _messagesValue:Promise<(ExternalSearchMessages?, Bool)> = Promise()
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        updateContainerContentInsets(containerContentInsets, transition: .immediate)
        genericView.delegate = self
        genericView.needUpdateVisibleAfterScroll = true
        //genericView.border = [.Right]
        
        request(with: self.defaultQuery)
        
        if let type = self.searchTags?.listType, type == .globalPosts {
            refreshGlobalPostSearchStateDisposable.set(context.engine.messages.refreshGlobalPostSearchState().startStrict())
        }
        
        
        genericView.getBackgroundColor = {
            .clear
        }
        genericView.documentSubviewKeptAboveRows = { $0 is SearchShimmerView }
        
        let context = self.context
        let options = self.options
        let target = self.target
        let communityId = self.communityId

        let searchMessagesState = self.searchMessagesState
        let searchMessagesStateValue = self.searchMessagesStateValue
        
        let messagesSourceValue = messagesSourceValue.get()
        let searchAdState = self.searchAdState.get()
        let approvedGlobalPostQueryState = self.approvedGlobalPostQueryState.get()


        let isRevealed = self.isRevealed.get()
        let isChannelsRevealed = self.isChannelsRevealed.get()

        let arguments = self.arguments!
        let statePromise = self.statePromise.get()
        let atomicSize = self.atomicSize
        let previousSearchItems = Atomic<[AppearanceWrapperEntry<ChatListSearchEntry>]>(value: [])
        let globalStorySearchState = self.globalStorySearchState.get()

        
        let tagsSignal: Signal<SearchTags, NoError> = globalTagsValue.get()
        let querySignal: Signal<String?, NoError> = searchQuery.get()
        let viewOnStageSignal: Signal<Bool, NoError> = viewOnStage |> filter { $0 } |> distinctUntilChanged
        let approvedSignal: Signal<ApprovedGlobalPostQueryState?, NoError> = approvedGlobalPostQueryState
        let combinedInput: Signal<(SearchTags, String?, Bool, ApprovedGlobalPostQueryState?, Int64?), NoError> = combineLatest(tagsSignal, querySignal, viewOnStageSignal, approvedSignal, forumTopicIconId.get())
        let searchItemsForInput = { (globalTags: SearchTags, query: String?, approveGlobalPostState: ApprovedGlobalPostQueryState?, forumTopicIconId: Int64?) -> Signal<([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> in
            let query = query ?? ""
            if case let .forum(peerId) = target, let forumTopicIconId {
                guard options.contains(.chats) else {
                    return .single(([.emptySearch], false, false, nil, nil, nil))
                }
                let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                return .single(([.loadingPlaceholder], true, false, nil, nil, nil))
                |> then(context.engine.messages.searchForumTopics(peerId: peerId, query: cleanQuery.isEmpty ? nil : cleanQuery, iconEmojiId: forumTopicIconId)
                |> map { topics in
                    if topics.isEmpty {
                        return ([.emptySearch], false, false, nil, nil, nil)
                    }
                    var entries: [ChatListSearchEntry] = [.separator(text: strings().searchSeparatorTopics, index: 0, state: .none)]
                    entries.append(contentsOf: topics.enumerated().map { index, topic in
                        .topic(topic, 1000 + index, .none, true, false)
                    })
                    return (entries, false, false, nil, nil, nil)
                })
            }
            var ids:[PeerId:PeerId] = [:]
            if !query.isEmpty || !globalTags.isEmpty, globalTags.listType != .globalPosts {
                

                
                let foundQueryPeers: Promise<Peer?> = Promise()
                
                let callback:(PeerId, Bool, MessageId?, ChatInitialAction?)->Void = { peerId, _, _, _ in }
                
                let link = ChatListUIHooks.shared.inApp(query, context, nil, callback)
                
                switch link {
                case let .followResolvedName(_, username, _, _, context, _, _):
                    foundQueryPeers.set(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in ChatInterfaceHooks.shared.resolveUsername(username, context) })
                default:
                    foundQueryPeers.set(.single(nil))
                }
                
                var all = query.transformKeyboard
                all.insert(query.lowercased(), at: 0)
                all = all.uniqueElements
                let localPeers:Signal<([RenderedPeer], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> = combineLatest(all.map {
                    return context.account.postbox.searchPeers(query: $0) |> map {
                        $0.filter { peer in
                            if let listType = globalTags.listType {
                                switch listType {
                                case .channels:
                                    return peer.peer?.isChannel == true
                                case .bots:
                                    return peer.peer?.botInfo?.flags.contains(.hasWebApp) == true
                                case .globalPosts:
                                    return peer.peer?.isChannel == true
                                }
                            } else {
                                return true
                            }
                        }
                    }
                }) |> map { result in
                    var seen = Set<PeerId>()
                    return Array(result.joined()).filter { seen.insert($0.peerId).inserted }
                } |> mapToSignal { peers in
                    return combineLatest(peers.map { context.account.postbox.peerView(id: $0.peerId) |> take(1) }) |> map { ($0, peers) }
                } |> mapToSignal { peerViews, peers in
                    
                    let items: [UnreadMessageCountsItem] = peers.map { peer in
                        return .peer(id: peer.peerId, handleThreads: peer.peer.map { TelegramUtilsHooks.shared.peerIsForum($0) } == true)
                    }
                    
                    return context.account.postbox.unreadMessageCountsView(items: items) |> take(1) |> map { values -> ([RenderedPeer], [PeerId: UnreadSearchBadge]) in
                        var unread:[PeerId: UnreadSearchBadge] = [:]
                        for peerView in peerViews {
                            let isMuted = peerView.isMuted
                            let unreadCount = values.count(for: .peer(id: peerView.peerId, handleThreads: peerViewMainPeer(peerView).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true))
                            if let unreadCount = unreadCount, unreadCount > 0 {
                                unread[peerView.peerId] = isMuted ? .muted(unreadCount) : .unmuted(unreadCount)
                            }
                        }
                        return (peers, unread)
                    } |> mapToSignal { peers, unread in
                        
                        return context.engine.data.subscribe(
                            EngineDataMap(
                                peers.map { $0.peerId }.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:))
                            )
                        ) |> map { stats in
                            return (peers, unread, stats)
                        }
                    }
                }
                
                
                let foundLocalPeers: Signal<[ChatListSearchEntry], NoError>
                let foundRemotePeers: Signal<([ChatListSearchEntry], [ChatListSearchEntry], Bool), NoError>
                
                
                
                let location: SearchMessagesLocation
                switch target {
                case let .common(groupId):
                    foundLocalPeers = query.hasPrefix("#") || query.hasPrefix("$") || !options.contains(.chats) || !globalTags.isEmpty ? .single([]) : combineLatest(localPeers, context.account.postbox.loadedPeerWithId(context.peerId), foundQueryPeers.get())
                        |> map { peers, accountPeer, inLinkPeer -> [ChatListSearchEntry] in
                            var entries: [ChatListSearchEntry] = []
                            
                            
                            if query.isSavedMessagesText {
                                entries.append(.savedMessages(accountPeer))
                                ids[accountPeer.id] = accountPeer.id
                            }
                            
                            var index = 1
                            
                            if let peer = inLinkPeer {
                                if ids[peer.id] == nil {
                                    ids[peer.id] = peer.id
                                    entries.append(.localPeer(.init(peer: peer), index, nil, .none, true, false, nil))
                                    index += 1
                                }
                            }
                            
                            for rendered in peers.0 {
                                if ids[rendered.peerId] == nil {
                                    ids[rendered.peerId] = rendered.peerId
                                    if let peer = rendered.chatMainPeer {
                                        var wrapper:SearchSecretChatWrapper? = nil
                                        if rendered.peers[rendered.peerId] is TelegramSecretChat {
                                            wrapper = SearchSecretChatWrapper(peerId: rendered.peerId)
                                        }
                                        entries.append(.localPeer(rendered, index, wrapper, peers.1[rendered.peerId] ?? .none, true, true, peers.2[peer.id] ?? nil))
                                        index += 1
                                    }
                                    
                                }
                                
                            }
                            return entries
                    }
                    
                    if groupId != .root {
                        location = .general(scope: .everywhere, groupId: groupId, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
                        foundRemotePeers = .single(([], [], false))
                    } else {
                        location = globalTags.location(.allChats, communityId: communityId)
                        if globalTags.isEmpty {
                        
                            let adPeers: Signal<[AdPeer], NoError>
                            
                            if query.length >= 4 {
                                adPeers = combineLatest(context.engine.peers.searchAdPeers(query: query), searchAdState) |> map { peers, state in
                                    let peers = peers.filter({
                                        !state.exclude.contains($0.opaqueId) && !state.excludeAll
                                    })
                                    return peers
                                }
                            } else {
                                adPeers = .single([])
                            }
                            
                            foundRemotePeers = query.hasPrefix("#") || query.hasPrefix("$") || !options.contains(.chats) || !globalTags.isEmpty || globalTags.listType == .bots ? .single(([], [], false)) : .single(([], [], true)) |> then(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in combineLatest(context.engine.contacts.searchRemotePeers(query: query, scope: globalTags.scope(.allChats)), adPeers) }
                                |> delay(0.2, queue: prepareQueue)
                                |> map { (founds, adPeers) -> ([FoundPeer], [FoundPeer], [AdPeer]) in
                                    return (founds.0.filter { found -> Bool in
                                        let first = ids[found.peer.id] == nil
                                        ids[found.peer.id] = found.peer.id
                                        return first
                                    }, founds.1.filter { found -> Bool in
                                        let first = ids[found.peer.id] == nil
                                        ids[found.peer.id] = found.peer.id
                                        return first
                                    }, adPeers)
                                
                                 }
                                |> mapToSignal { peers -> Signal<([FoundPeer], [FoundPeer], [PeerId : UnreadSearchBadge], [AdPeer]), NoError> in
                                    let all = peers.0 + peers.1
                                    return combineLatest(all.map { context.account.postbox.peerView(id: $0.peer.id) |> take(1) }) |> mapToSignal { peerViews in
                                        return context.account.postbox.unreadMessageCountsView(items: all.map {.peer(id: $0.peer.id, handleThreads: TelegramUtilsHooks.shared.peerIsForum($0.peer._asPeer()))}) |> take(1) |> map { values in
                                            var unread:[PeerId: UnreadSearchBadge] = [:]
                                            outer: for peerView in peerViews {
                                                let isMuted = peerView.isMuted
                                                let unreadCount = values.count(for: .peer(id: peerView.peerId, handleThreads: peerViewMainPeer(peerView).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true))
                                                if let unreadCount = unreadCount, unreadCount > 0 {
                                                    if let peer = peerViewMainPeer(peerView) {
                                                        if let peer = peer as? TelegramChannel {
                                                            inner: switch peer.participationStatus {
                                                            case .member:
                                                                break inner
                                                            default:
                                                                continue outer
                                                            }
                                                        }
                                                        if let peer = peer as? TelegramGroup {
                                                            inner: switch peer.membership {
                                                            case .Member:
                                                                break inner
                                                            default:
                                                                continue outer
                                                            }
                                                        }
                                                    }
                                                    unread[peerView.peerId] = isMuted ? .muted(unreadCount) : .unmuted(unreadCount)
                                                }
                                            }
                                            return (peers.0, peers.1, unread, peers.2)
                                        }
                                    }
                                }
                                |> map { _local, _remote, unread, adPeers -> ([ChatListSearchEntry], [ChatListSearchEntry], Bool) in
                                    var local: [ChatListSearchEntry] = []
                                    var index = 1000
                                    for peer in _local {
                                        local.append(.localPeer(.init(peer), index, nil, unread[peer.peer.id] ?? .none, true, true, nil))
                                        index += 1
                                    }
                                    
                                    var remote: [ChatListSearchEntry] = []
                                    index = 10001
                                    if !adPeers.isEmpty {
                                        for adPeer in adPeers {
                                            remote.append(.globalPeer(.init(peer: adPeer.peer, subscribers: nil), .none, index, adPeer))
                                            index += 1
                                        }
                                    }
                                
                                    for peer in _remote {
                                        remote.append(.globalPeer(peer, unread[peer.peer.id] ?? .none, index, nil))
                                        index += 1
                                    }
                                    return (local, remote, false)
                                })
                        } else {
                            foundRemotePeers = .single(([], [], false))
                        }
                    }
                case let .savedMessages(parentPeerId):
                    let sourcePeers: Signal<[EnginePeer], NoError>
                    if parentPeerId == context.peerId {
                        sourcePeers = context.engine.messages.searchLocalSavedMessagesPeers(peerId: parentPeerId, query: query, indexNameMapping: [:])
                    } else {
                        sourcePeers = chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: parentPeerId), location: .Initial(0, nil), filter: nil, account: context.account) |> take(1) |> map { view in
                            view.list.items.compactMap { $0.renderedPeer.peer }.filter { $0._asPeer().displayTitle.lowercased().contains(query.lowercased()) }
                        }
                    }
                    foundRemotePeers = sourcePeers |> map { peers in
                        let local: [ChatListSearchEntry] = peers.enumerated().map { index, item in
                            .localPeer(.init(peer: item._asPeer()), 1000 + index, nil, .none, false, false, nil)
                        }
                        return (local, [], false)
                    }
                    foundLocalPeers = .single([])
                    location = .peer(peerId: parentPeerId, fromId: nil, tags: globalTags.messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                case let .forum(peerId):
                    location = .peer(peerId: peerId, fromId: nil, tags: globalTags.messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                    foundRemotePeers = .single(([], [], false))
                    
                    let topics: Signal<[EngineChatList.Item], NoError> = chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(0, nil), filter: nil, account: context.account) |> filter { view in
                        return !view.list.isLoading
                    } |> take(1) |> map { view in
                        
                        return view.list.items.reversed().filter { item in
                            let string = item.threadData?.info.title ?? ""
                            
                            var all = query.lowercased().transformKeyboard
                            all.insert(query.lowercased(), at: 0)
                            all = all.uniqueElements
                            
                            return all.contains(where: { value in
                                return string.lowercased().contains(value)
                            })
                        }
                    }
                    foundLocalPeers = topics |> map { items in
                        var local: [ChatListSearchEntry] = []
                        var index = 1000
                        for item in items {
                            let badge: UnreadSearchBadge
                            if let count = item.readCounters?.count, count > 0 {
                                if item.isMuted {
                                    badge = .muted(count)
                                } else {
                                    badge = .unmuted(count)
                                }
                            } else {
                                badge = .none
                            }
                            local.append(.topic(item, index, badge, true, false))
                            index += 1
                        }
                        return local
                    }
                case let .community(peerId):
                    location = globalTags.location(.allChats, communityId: peerId)
                    foundRemotePeers = .single(([], [], false))
                    let communityPeers: Signal<[EnginePeer], NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
                        |> map { ($0 as? CachedCommunityData)?.linkedPeers.map { $0.peerId } ?? [] }
                        |> distinctUntilChanged
                        |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                            if ids.isEmpty { return .single([]) }
                            return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
                                |> map { peerMap in ids.compactMap { peerMap[$0] ?? nil } }
                        }
                    foundLocalPeers = communityPeers |> map { peers in
                        var all = query.lowercased().transformKeyboard
                        all.insert(query.lowercased(), at: 0)
                        all = all.uniqueElements
                        var local: [ChatListSearchEntry] = []
                        var index = 1000
                        for peer in peers {
                            let string = peer._asPeer().displayTitle.lowercased()
                            if !all.contains(where: { string.contains($0) }) {
                                continue
                            }
                            local.append(.localPeer(.init(peer: peer._asPeer()), index, nil, .none, true, false, nil))
                            index += 1
                        }
                        return local
                    }
                }


                let remoteSearch = combineLatest(searchMessagesState.get(), messagesSourceValue) |> mapToSignal { cache, messagesSourceValue -> Signal<([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> in
                    let scope = SearchScope(query: query, tags: globalTags, approvedGlobalPostQuery: approveGlobalPostState, messagesSource: messagesSourceValue)
                    let state = cache?.scope == scope ? cache?.messages : nil
                    
                    var signal: Signal<(SearchMessagesResult, SearchMessagesState), NoError>
                    
                    if globalTags.publicPosts {
                        let text = (globalTags.text ?? query)
                        signal = context.engine.messages.searchHashtagPosts(hashtag: text.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression), state: state?.state, limit: 100)
                        |> delay(0.2, queue: prepareQueue)
                    } else {
                        signal = context.engine.messages.searchMessages(location: location.withUpdatedSouce(messagesSourceValue), query: globalTags.text ?? query, state: state?.state)
                        |> delay(0.2, queue: prepareQueue)
                    }
                    
                    if let state {
                        signal = .single((state.result, state.state)) |> then(signal)
                    }
                    
                    return signal
                        |> mapToSignal { result -> Signal<((SearchMessagesResult, SearchMessagesState), [MessageId: MessageHistoryThreadData]), NoError> in
                            guard case let .forum(peerId) = target else {
                                return .single((result, result.0.threadInfo))
                            }
                            return context.account.postbox.transaction { transaction in
                                var threadInfo = result.0.threadInfo
                                for message in result.0.messages where message.id.peerId == peerId && threadInfo[message.id] == nil {
                                    if let threadId = message.threadId, let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
                                        threadInfo[message.id] = data
                                    }
                                }
                                return (result, threadInfo)
                            }
                        }
                        |> map { result, threadInfo -> ([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                            
                            var entries: [ChatListSearchEntry] = []
                            var index = 20001
                            for message in result.0.messages {
                                switch target {
                                case .forum:
                                    if let threadInfo = threadInfo[message.id] {
                                        entries.append(.message(message, query, result.0.readStates[message.id.peerId], threadInfo, index))
                                        index += 1
                                    }
                                case .common, .community:
                                    entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                    index += 1
                                case .savedMessages:
                                    entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                    index += 1
                                }
                                
                            }
                            
                            return (entries, false, result.1, result.0, scope)
                    }
                }
                
                let foundRemoteMessages: Signal<([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError>
                
                foundRemoteMessages = !options.contains(.messages) ? .single(([], false, nil, nil, nil)) : .single(([], true, nil, nil, nil)) |> then(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in remoteSearch })

                
                
                let hashtagSearch: Signal<([ChatListSearchEntry], Bool, CachedSearchMessages?), NoError>
                if globalTags.isEmpty, query.hasPrefix("#") || query.hasPrefix("$") {
                    hashtagSearch = .single(([], false, nil)) |> then(context.engine.messages.searchHashtagPosts(hashtag: query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression), state: nil, limit: 100) |> map { result in
                        var entries: [ChatListSearchEntry] = []
                        var index = 20001
                        for message in result.0.messages {
                            switch target {
                            case .forum:
                                if let threadInfo = result.0.threadInfo[message.id] {
                                    entries.append(.message(message, query, result.0.readStates[message.id.peerId], threadInfo, index))
                                    index += 1
                                }
                            case .common, .community:
                                entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                index += 1
                            case .savedMessages:
                                entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                index += 1
                            }
                            
                        }
                        return (entries, result.0.totalCount > 3, CachedSearchMessages(result: result.0, state: result.1))
                    } |> delay(0.2, queue: .mainQueue()))
                } else {
                    hashtagSearch = .single(([], false, nil))
                }
                
                return combineLatest(queue: prepareQueue, foundLocalPeers, foundRemotePeers, foundRemoteMessages, isRevealed, globalStorySearchState, hashtagSearch, messagesSourceValue)
                    |> map { localPeers, remotePeers, remoteMessages, isRevealed, storySearchState, hashtagSearch, messagesSourceValue -> ([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                        
                        assertUniqueSearchEntries(remotePeers.0)
                        assertUniqueSearchEntries(remotePeers.1)
                        let (localPeers, remotePeers) = moveHiddenPublicPeers(localPeers: localPeers, remotePeers: remotePeers, query: query, visibility: HiddenChatsContext.context(for: context.account).current)
                        
                       
                        var entries:[ChatListSearchEntry] = []
                        
                        if let storySearchState, !storySearchState.items.isEmpty, globalTags.publicPosts || query.hasPrefix("#") || query.hasPrefix("$") {
                            entries.append(.foundStories(storySearchState, index: 0, query: query))
                        }
                        
                        
                   
                        
                        
                        if !localPeers.isEmpty || !remotePeers.0.isEmpty {
                            
                            let peers = (localPeers + remotePeers.0)

                            switch target {
                            case .forum:
                                entries.append(.separator(text: strings().searchSeparatorTopics, index: 0, state: .none))
                            default:
                                entries.append(.separator(text: strings().searchSeparatorChatsAndContacts, index: 0, state: .none))
                            }
                            if !remoteMessages.0.isEmpty {
                                entries += peers
                            } else {
                                entries += peers
                            }
                        }
                        if !remotePeers.1.isEmpty {
                            
                            let state: SeparatorBlockState
                            if remotePeers.1.count > 5 {
                                if isRevealed {
                                    state = .all
                                } else {
                                    state = .short
                                }
                            } else {
                                state = .none
                            }

                            entries.append(.separator(text: strings().searchSeparatorGlobalPeers, index: 10000, state: state))
                            
                            if !isRevealed {
                                entries += remotePeers.1.prefix(5)
                            } else {
                                entries += remotePeers.1
                            }
                        }
                        
                        if !hashtagSearch.0.isEmpty, let cached = hashtagSearch.2 {
                            entries.append(.separator(text: strings().chatHashtagPublicPosts, index: 15000, state: hashtagSearch.1 ? .custom(strings().separatorShowMore, .showPublicPosts(cached)) : .none))
                            entries += hashtagSearch.0.prefix(3)
                        }
                        
                        
                        if !remoteMessages.0.isEmpty {
                            let blockState: SeparatorBlockState
                            if globalTags.publicPosts || globalTags.myMessages {
                                blockState = .custom(strings().searchSeparatorShowAsMessages, .showAsMessages(onlyMy: globalTags.myMessages))
                            } else {
                                blockState = .dropdown(strings().searchFilterFrom(messagesSourceValue.string), [.init(title: MessaagesSourceValue.allChats.string, selected: messagesSourceValue == .allChats, action: {
                                    arguments.toggleMessageSourceValue(.allChats)
                                }),
                                .init(title: MessaagesSourceValue.privateChats.string, selected: messagesSourceValue == .privateChats, action: {
                                    arguments.toggleMessageSourceValue(.privateChats)
                                }),
                                .init(title: MessaagesSourceValue.groupChats.string, selected: messagesSourceValue == .groupChats, action: {
                                    arguments.toggleMessageSourceValue(.groupChats)
                                }),
                                .init(title: MessaagesSourceValue.channels.string, selected: messagesSourceValue == .channels, action: {
                                    arguments.toggleMessageSourceValue(.channels)
                                })])
                            }
                            entries.append(.separator(text: strings().searchSeparatorMessages, index: 20000, state: blockState))
                            entries += remoteMessages.0
                        }
                        if entries.isEmpty && !remotePeers.2 && !remoteMessages.1 {
                            entries.append(.emptySearch)
                        } else if remotePeers.2 || remoteMessages.1 {
                            entries.append(.loadingPlaceholder)
                        }

                        return (entries, remotePeers.2 || remoteMessages.1, remoteMessages.2, remoteMessages.3, remoteMessages.4)
                    } |> map { value in
                        return (value.0, value.1, false, value.2, value.3, value.4)
                    }
                
            } else if query.isEmpty, let listType = globalTags.listType, listType != .globalPosts {
                let channels: Signal<[FoundPeer], NoError> = context.engine.peers.recommendedChannels(peerId: nil) |> map {
                    $0?.channels.map {
                        .init(peer: $0.peer, subscribers: $0.subscribers)
                    } ?? []
                }
                
                let recentApps = context.engine.peers.recentApps() |> mapToSignal { recentAppIds in
                    return context.engine.data.subscribe(
                        EngineDataMap(
                            recentAppIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.Peer in
                                return TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                            }
                        )) |> map  {
                            (recentAppIds, $0)
                        }
                }
                
                let recommendedApps = context.engine.peers.recommendedAppPeerIds() |> mapToSignal { allRecommendedAppIds in
                    if let allRecommendedAppIds {
                        return context.engine.data.subscribe(
                            EngineDataMap(
                                allRecommendedAppIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.Peer in
                                    return TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                                }
                            )) |> map  {
                                (allRecommendedAppIds, $0)
                            }
                    } else {
                        return .single(([], [:]))
                    }
                }
                
                let localChannels = context.engine.messages.getAllLocalChannels(count: 100) |> mapToSignal { allChannelIds in
                    return context.engine.data.subscribe(
                        EngineDataMap(
                            allChannelIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.Peer in
                                return TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                            }
                        ),
                        EngineDataMap(
                            allChannelIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.NotificationSettings in
                                return TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: peerId)
                            }
                        ),
                        EngineDataMap(
                            allChannelIds.map { peerId -> TelegramEngine.EngineData.Item.Messages.PeerUnreadCount in
                                return TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId)
                            }
                        ),
                        EngineDataMap(
                            allChannelIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.ParticipantCount in
                                return TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId)
                            }
                        ),
                        EngineDataMap(
                            allChannelIds.map { peerId -> TelegramEngine.EngineData.Item.Peer.StoryStats in
                                return TelegramEngine.EngineData.Item.Peer.StoryStats(id: peerId)
                            }
                        )
                    ) |> map { (allChannelIds, $0) }

                }
                     

                
                
                return combineLatest(queue: prepareQueue, channels, isChannelsRevealed, localChannels, recommendedApps, recentApps) |> map { channels, isChannelsRevealed, localChannels, recommendedApps, recentApps -> ([ChatListSearchEntry], Bool) in
                    var entries:[ChatListSearchEntry] = []
                    var i:Int = 0
                    var ids:[PeerId:PeerId] = [:]
                    
                    
                    let header: String
                    let popularText: String
                    switch listType {
                    case .bots:
                        header = strings().searchSeparatorAppsYouUse
                        popularText = strings().searchSeparatorAppsPopular
                        
                        if !recentApps.0.isEmpty {
                            let list = isChannelsRevealed ? recentApps.0 : Array(recentApps.0.prefix(5))
                            
                            if recentApps.0.count > 5 {
                                entries.append(.separator(text: header, index: -1, state: !isChannelsRevealed ? .short : .all))
                                
                                for botId in list {
                                    let peer = recentApps.1[botId] ?? nil

                                    if let peer = peer?._asPeer() as? TelegramUser {
                                        if ids[botId] == nil {
                                            ids[botId] = botId
                                            let stringTheme = PeerStatusStringTheme(titleFont: .medium(.title))
                                            let subCount = Int(peer.subscriberCount ?? 0)
                                            let status = peer.subscriberCount == nil ? strings().presenceBot : strings().peerStatusUsersOther(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
                                            let result = PeerStatusStringResult(.initialize(string: peer.displayTitle, color: stringTheme.titleColor, font: stringTheme.titleFont), .initialize(string: status))

                                            entries.append(.recentlySearch(.init(peer: peer), i, nil, result, .none, true, nil, false, isGrossingApp: false, isRecentApp: true))
                                            i += 1

                                        }
                                    }
                                }
                            }
                        }
                        
                        if recommendedApps.0.count > 0 {
                            entries.append(.separator(text: popularText, index: i, state: .none))
                            i += 1
                            for botId in recommendedApps.0 {
                                let peer = recommendedApps.1[botId] ?? nil

                                if let peer = peer?._asPeer() as? TelegramUser {
                                    if ids[botId] == nil {
                                        ids[botId] = botId
                                        let stringTheme = PeerStatusStringTheme(titleFont: .medium(.title))
                                        let subCount = Int(peer.subscriberCount ?? 0)
                                        let status = peer.subscriberCount == nil ? strings().presenceBot : strings().peerStatusUsersOther(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
                                        let result = PeerStatusStringResult(.initialize(string: peer.displayTitle, color: stringTheme.titleColor, font: stringTheme.titleFont), .initialize(string: status))

                                        entries.append(.recentlySearch(.init(peer: peer), i, nil, result, .none, true, nil, false, isGrossingApp: true, isRecentApp: false))
                                        i += 1

                                    }
                                }
                            }
                        }
                        
                        if entries.isEmpty {
                            entries.append(.emptyList(listType: listType, postState: nil, isPremium: context.isPremium, query: query))
                        } else {
                            entries.append(.disclaimer(strings().botGrossingDisclaimer))
                        }
                        
                    case .channels:
                        header = strings().searchSeparatorChannelsJoined
                        popularText = strings().searchSeparatorRecommended
                        
                        if !localChannels.0.isEmpty {
                            
                            let list = isChannelsRevealed ? localChannels.0 : Array(localChannels.0.prefix(5))
                            
                            if localChannels.0.count > 5 {
                                entries.append(.separator(text: header, index: -1, state: !isChannelsRevealed ? .short : .all))
                            }
                            
                            for channelId in list {
                                let subscribers = localChannels.1.3[channelId] ?? 0
                                let peer = localChannels.1.0[channelId] ?? nil

                                let storyStats = localChannels.1.4[channelId] ?? nil

                                if let peer = peer {
                                    if ids[channelId] == nil {
                                        ids[channelId] = channelId
                                        let stringTheme = PeerStatusStringTheme(titleFont: .medium(.title))
                                        let subCount = Int(subscribers ?? 0)
                                        let status = subscribers == nil ? strings().peerStatusChannel : strings().peerStatusSubscribersOther(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
                                        let result = PeerStatusStringResult(.initialize(string: peer._asPeer().displayTitle, color: stringTheme.titleColor, font: stringTheme.titleFont), .initialize(string: status))

                                        entries.append(.recentlySearch(.init(peer: peer._asPeer()), i, nil, result, .none, true, storyStats, false, isGrossingApp: false, isRecentApp: false))
                                        i += 1

                                    }
                                }
                            }
                        }
                                                                
                        if channels.count > 0 {
                            entries.append(.separator(text: popularText, index: i, state: .none))
                            i += 1
                            for channel in channels {
                                if ids[channel.peer.id] == nil {
                                    ids[channel.peer.id] = channel.peer.id
                                    let stringTheme = PeerStatusStringTheme(titleFont: .medium(.title))
                                    let subCount = Int(channel.subscribers ?? 0)
                                    let status = channel.subscribers == nil ? strings().peerStatusChannel : strings().peerStatusSubscribersOther(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
                                    let result = PeerStatusStringResult(.initialize(string: channel.peer._asPeer().displayTitle, color: stringTheme.titleColor, font: stringTheme.titleFont), .initialize(string: status))

                                    entries.append(.recentlySearch(.init(channel), i, nil, result, .none, true, nil, false, isGrossingApp: false, isRecentApp: false))
                                    i += 1

                                }
                            }
                        }
                        
                        if entries.isEmpty {
                            entries.append(.emptyList(listType: listType, postState: nil, isPremium: context.isPremium, query: query))
                        }
                    case .globalPosts:
                        break
                    }
                    
                    
                    
                    return (entries.sorted(by: <), false)
                } |> map {value in
                    return (value.0, value.1, true, nil, nil, nil)
                }
                
            } else if let listType = globalTags.listType, listType == .globalPosts {
                
                if (!query.isEmpty && approveGlobalPostState?.query != query) || query.isEmpty {
                    
                    let isPremium = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)) |> map {
                        $0?._asPeer().isPremium ?? false
                    }
                    let postSearchState = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState())
                    
                    return combineLatest(postSearchState, isPremium) |> mapToSignal { postSearchState, isPremium in
                        return .single(([.emptyList(listType: .globalPosts, postState: postSearchState, isPremium: isPremium, query: query)], false, false, nil, nil, nil))
                    }
                } else {
                    let location: SearchMessagesLocation = globalTags.location(.allChats, allowPaidStars: approveGlobalPostState?.price?.value, communityId: communityId)
                                        
                    return combineLatest(searchMessagesState.get(), messagesSourceValue) |> mapToSignal { cache, messagesSourceValue in
                        let scope = SearchScope(query: query, tags: globalTags, approvedGlobalPostQuery: approveGlobalPostState, messagesSource: messagesSourceValue)
                        let state = cache?.scope == scope ? cache?.messages : nil
                        var signal = context.engine.messages.searchMessages(location: location, query: query, state: state?.state)
                        
                        
                        if let state {
                            signal = .single((state.result, state.state)) |> then(signal)
                        }
                        
                        let result = signal |> map { result -> ([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                            var entries: [ChatListSearchEntry] = []
                            var index = 20001
                            for message in result.0.messages {
                                switch target {
                                case .forum:
                                    if let threadInfo = result.0.threadInfo[message.id] {
                                        entries.append(.message(message, query, result.0.readStates[message.id.peerId], threadInfo, index))
                                        index += 1
                                    }
                                case .common, .community:
                                    entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                    index += 1
                                case .savedMessages:
                                    entries.append(.message(message, query, result.0.readStates[message.id.peerId], result.0.threadInfo[message.id], index))
                                    index += 1
                                }
                                
                            }
                            if entries.isEmpty {
                                entries.append(.emptySearch)
                            }
                            return (entries, false, false, result.1, result.0, scope)
                        }
                        
                        if state == nil {
                            let placeholder: Signal<([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> = .single(([.loadingPlaceholder], true, false, nil, nil, nil))
                            return placeholder |> then(result |> delay(0.2, queue: prepareQueue))
                        }
                        return result
                    }
                }
                
                            

            } else if options.contains(.chats), target.isCommon {

                let recently = context.engine.peers.recentlySearchedPeers() |> mapToSignal { recently -> Signal<[PeerView], NoError> in
                    return combineLatest(recently.map {context.account.postbox.peerView(id: $0.peer.peerId)})
                } |> map { peerViews -> [PeerView] in
                    return peerViews.filter { peerView in
                        if let group = peerViewMainPeer(peerView) as? TelegramGroup, group.migrationReference != nil {
                            return false
                        }
                        return true
                    }
                } |> mapToSignal { peerViews -> Signal<([PeerView], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> in
                    return context.account.postbox.unreadMessageCountsView(items: peerViews.map {.peer(id: $0.peerId, handleThreads: peerViewMainPeer($0).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true)}) |> map { values -> ([PeerView], [PeerId: UnreadSearchBadge]) in
                            
                            var unread:[PeerId: UnreadSearchBadge] = [:]
                            for peerView in peerViews {
                                let isMuted = peerView.isMuted
                                let unreadCount = values.count(for: .peer(id: peerView.peerId, handleThreads: peerViewMainPeer(peerView).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true))
                                if let unreadCount = unreadCount, unreadCount > 0 {
                                    unread[peerView.peerId] = isMuted ? .muted(unreadCount) : .unmuted(unreadCount)
                                }
                            }
                            return (peerViews, unread)
                    } |> mapToSignal { peerViews, unread in
                        return context.engine.data.subscribe(
                            EngineDataMap(
                                peerViews.map { $0.peerId }.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:))
                            )
                        ) |> map { stats in
                            return (peerViews, unread, stats)
                        }
                    }
                    
                } |> deliverOnPrepareQueue
                
                let top: Signal<([Peer], [PeerId : UnreadSearchBadge], [PeerId : Bool]), NoError> = context.engine.peers.recentPeers() |> mapToSignal { recent in
                    switch recent {
                    case .disabled:
                        return .single(([], [:], [:]))
                    case let .peers(peers):
                        return combineLatest(peers.map {context.account.postbox.peerView(id: $0.id)}) |> mapToSignal { peerViews -> Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId : Bool]), NoError> in
                            return context.account.postbox.unreadMessageCountsView(items: peerViews.map {.peer(id: $0.peerId, handleThreads: peerViewMainPeer($0).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true)}) |> map { values in
                                    
                                    var peers:[Peer] = []
                                    var unread:[PeerId: UnreadSearchBadge] = [:]
                                    var online: [PeerId : Bool] = [:]
                                    for peerView in peerViews {
                                        if let peer = peerViewMainPeer(peerView) {
                                            var isActive:Bool = false
                                            if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence {
                                                let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
                                                (_, isActive, _) = stringAndActivityForUserPresence(presence, timeDifference: context.timeDifference, relativeTo: Int32(timestamp))
                                            }
                                            let isMuted = peerView.isMuted
                                            let unreadCount = values.count(for: .peer(id: peerView.peerId, handleThreads: peerViewMainPeer(peerView).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true))
                                            if let unreadCount = unreadCount, unreadCount > 0 {
                                                unread[peerView.peerId] = isMuted ? .muted(unreadCount) : .unmuted(unreadCount)
                                            }
                                           
                                            online[peer.id] = isActive
                                            peers.append(peer)
                                        }
                                    }
                                    return (peers, unread, online)
                                }
                        }
                    }
                } |> deliverOnPrepareQueue
                
                return combineLatest(queue: prepareQueue, context.account.postbox.loadedPeerWithId(context.peerId), top, recently, statePromise) |> map { user, top, recent, state -> ([ChatListSearchEntry], Bool) in
                    var entries:[ChatListSearchEntry] = []
                    var i:Int = 0
                    var ids:[PeerId:PeerId] = [:]

                    ids[context.peerId] = context.peerId
                    
                    
                    entries.append(ChatListSearchEntry.topPeers(i, articlesEnabled: false, unreadArticles: 0, selfPeer: user, peers: top.0, unread: top.1, online: top.2))
                    
                    if recent.0.count > 0 {
                        entries.append(.separator(text: strings().searchSeparatorRecent, index: i, state: .clear))
                        i += 1
                        for peerView in recent.0 {
                            if ids[peerView.peerId] == nil {
                                ids[peerView.peerId] = peerView.peerId
                                if (peerViewMainPeer(peerView)) != nil {
                                    var wrapper:SearchSecretChatWrapper? = nil
                                    if peerView.peers[peerView.peerId] is TelegramSecretChat {
                                        wrapper = SearchSecretChatWrapper(peerId: peerView.peerId)
                                    }
                                    let result = stringStatus(for: peerView, context: context, theme: PeerStatusStringTheme(titleFont: .medium(.title)))

                                    let dict: SimpleDictionary<PeerId, Peer> = .init(peerView.peers)
                                    
                                    let renderedPeer = RenderedPeer(peerId: peerView.peerId, peers: dict, associatedMedia: peerView.media)
                                    
                                    entries.append(.recentlySearch(renderedPeer, i, wrapper, result, recent.1[peerView.peerId] ?? .none, true, recent.2[peerView.peerId] ?? nil, true, isGrossingApp: false, isRecentApp: false))
                                    i += 1
                                }

                            }
                        }
                    }
                    
                    if entries.isEmpty {
                        entries.append(.emptySearch)
                    }
                    
                    return (entries.sorted(by: <), false)
                } |> map { value in
                    return (value.0, value.1, true, nil, nil, nil)
                }
            } else {
                switch target {
                case let .forum(peerId):
                    let topics: Signal<[EngineChatList.Item], NoError> = chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(0, nil), filter: nil, account: context.account) |> filter { view in
                        return !view.list.isLoading
                    } |> map { view in
                        return view.list.items.reversed()
                    } |> take(1)
                    let foundLocalPeers: Signal<[ChatListSearchEntry], NoError> = topics |> map { items in
                        var local: [ChatListSearchEntry] = []
                        var index = 1000
                        for item in items {
                            let badge: UnreadSearchBadge
                            if let count = item.readCounters?.count, count > 0 {
                                if item.isMuted {
                                    badge = .muted(count)
                                } else {
                                    badge = .unmuted(count)
                                }
                            } else {
                                badge = .none
                            }
                            local.append(.topic(item, index, badge, true, false))
                            index += 1
                        }
                        return local
                    }
                    
                    return foundLocalPeers |> map {
                        return ($0, false, true, nil, nil, nil)
                    }
                case let .community(peerId):
                    let communityPeers: Signal<[EnginePeer], NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
                        |> map { ($0 as? CachedCommunityData)?.linkedPeers.map { $0.peerId } ?? [] }
                        |> distinctUntilChanged
                        |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                            if ids.isEmpty { return .single([]) }
                            return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
                                |> map { peerMap in ids.compactMap { peerMap[$0] ?? nil } }
                        }
                    let foundLocalPeers: Signal<[ChatListSearchEntry], NoError> = communityPeers |> map { peers in
                        var local: [ChatListSearchEntry] = []
                        var index = 1000
                        for peer in peers {
                            local.append(.localPeer(.init(peer: peer._asPeer()), index, nil, .none, true, false, nil))
                            index += 1
                        }
                        return local
                    }
                    return foundLocalPeers |> map {
                        return ($0, false, true, nil, nil, nil)
                    }
                default:
                    return .single(([], false, true, nil, nil, nil))
                }
            }
        }
        let searchItems = combinedInput |> mapToSignal { globalTags, query, _, approveGlobalPostState, forumTopicIconId in
            return combineLatest(queue: prepareQueue, searchItemsForInput(globalTags, query, approveGlobalPostState, forumTopicIconId), messagesSourceValue) |> map { value, messagesSourceValue in
                return (value, value.5 ?? SearchScope(query: query ?? "", tags: globalTags, approvedGlobalPostQuery: approveGlobalPostState, messagesSource: messagesSourceValue))
            }
        }
        
        
        let transition = combineLatest(queue: prepareQueue, searchItems, appearanceSignal, context.globalPeerHandler.get() |> distinctUntilChanged, HiddenChatsContext.context(for: context.account).visibility) |> map { value, appearance, location, visibility in
            return (filterHiddenSearchEntries(value.0.0, visibility: visibility, query: value.1.query).map {AppearanceWrapperEntry(entry: $0, appearance: appearance)}, value.0.1, value.0.2 ? nil : location, value.0.2, value.0.3, value.0.4, value.1)
        }
        |> map { entries, loading, location, animated, searchMessagesState, searchMessagesResult, scope -> (TableUpdateTransition, Bool, ChatLocation?, SearchMessagesState?, SearchMessagesResult?, SearchScope) in
            let transition = prepareEntries(from: previousSearchItems.swap(entries) , to: entries, arguments: arguments, initialSize: atomicSize.modify { $0 }, animated: animated, target: target)
            return (transition, loading, location, searchMessagesState, searchMessagesResult, scope)
        } |> deliverOnMainQueue
        
        
        disposable.set(transition.start(next: { [weak self] (transition, loading, location, searchMessagesState, searchMessagesResult, scope) in
            guard let `self` = self else {return}
            var previousShimmerFrame: NSRect?
            if let item = self.genericView.item(stableId: ChatListSearchEntryStableId.emptySearch) as? SearchShimmerRowItem, item.view != nil {
                previousShimmerFrame = self.genericView.rectOf(index: item.index)
            }
            var approveSnapshot: (CGImage, NSRect)?
            if loading, let item = self.genericView.item(stableId: ChatListSearchEntryStableId.emptySearch) as? SearchGlobalApproveItem, let view = item.view, let image = ModalMorphTransition.snapshotImage(view) {
                approveSnapshot = (image, self.genericView.rectOf(index: item.index))
            }
            self.genericView.merge(with: transition)
            if let (image, frame) = approveSnapshot, let item = self.genericView.item(stableId: ChatListSearchEntryStableId.emptySearch) as? SearchShimmerRowItem {
                self.crossfadeToShimmer(from: image, frame: frame, shimmer: item)
            }
            self.resultsScope = scope
            var shimmerFrame: NSRect?
            if let item = self.genericView.item(stableId: ChatListSearchEntryStableId.emptySearch) as? SearchShimmerRowItem {
                self.genericView.noteHeightOfRow(item.index, false)
                shimmerFrame = self.genericView.rectOf(index: item.index)
            }
            if let previousShimmerFrame, previousShimmerFrame != shimmerFrame {
                self.fadeOutShimmer(frame: previousShimmerFrame)
            }
            self.isLoading.set(.single(loading))
            if self.scrollupOnNextTransition {
                self.scrollup()
            }
            
            
            self.scrollupOnNextTransition = false
            if let searchMessagesResult, let searchMessagesState {
                _ = searchMessagesStateValue.swap(.init(scope: scope, messages: .init(result: searchMessagesResult, state: searchMessagesState)))
            }
            
            if let searchMessagesState, let searchMessagesResult {
                self.currentMessagesSearchState = (searchMessagesResult, searchMessagesState)
            } else {
                self.currentMessagesSearchState = nil
            }
            
            self._messagesValue.set(.single((ExternalSearchMessages(messages: searchMessagesResult?.messages ?? [], count: searchMessagesResult?.totalCount ?? 0), searchMessagesResult != nil)))
            
            if let location = location {
                if !(self.genericView.selectedItem() is ChatListMessageRowItem) {
                    switch location {
                    case let .peer(peerId):
                        let item = self.genericView.item(stableId: ChatListSearchEntryStableId.globalPeerId(peerId)) ?? self.genericView.item(stableId: ChatListSearchEntryStableId.localPeerId(peerId))
                        if let item = item {
                            _ = self.genericView.select(item: item, notify: false, byClick: false)
                        }
                    case .thread:
                        break
                    }
                }
            } else if self.searchTags?.listType == nil || self.searchTags == nil {
                self.genericView.cancelSelection()
            }
            self.readyOnce()
        }))

        
        genericView.setScrollHandler { position in
            switch position.direction {
            case .bottom:
                if !target.isForum {
                    if let cache = searchMessagesStateValue.swap(nil) {
                        searchMessagesState.set(cache)
                    }
                }
            default:
                break
            }
        }
        
        
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        if isLoaded() {
            genericView.contentInsets.bottom = insets.bottom
            genericView.scrollerInsets.bottom = 0
        }
    }
    
    public override func initializer() -> TableView {
        return TableView(frame: NSMakeRect(_frameRect.minX, _frameRect.minY, _frameRect.width, _frameRect.height - bar.height), drawBorder: true);
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLoading.set(.single(false))
        self.window?.remove(object: self, for: .UpArrow)
        self.window?.remove(object: self, for: .DownArrow)
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
       
        self.window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            
            if self.window?.firstResponder?.className != "TGUIKit.SearchTextField" {
                return .rejected
            }
            
            guard self.hasResultsForScope else {
                return .invoked
            }
            
            if let highlighted = self.genericView.highlightedItem() {
                _ = self.genericView.select(item: highlighted)
                self.closeNext = true
                return .invoked
            } else if !self.marked {
                self.genericView.cancelSelection()
                self.genericView.selectNext()
                self.closeNext = true
                return .invoked
            }
            
            return .rejected
        }, with: self, for: .Return, priority: .modal)
        
        
        setHighlightEvents()
        
    }
    
    public func updateHighlightEvents(_ hasChat: Bool) {
        if !hasChat {
            setHighlightEvents()
        } else {
            removeHighlightEvents()
        }
    }
    
    private func setHighlightEvents() {
        
        removeHighlightEvents()
        
      
        self.window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            if self?.window?.firstResponder?.className != "TGUIKit.SearchTextField" {
                return .rejected
            }
            if self?.hasResultsForScope != true {
                return .invoked
            }
            if let item = self?.genericView.highlightedItem(), item.index > 0 {
                self?.genericView.highlightPrev(turnDirection: false)
                while self?.genericView.highlightedItem() is PopularPeersRowItem || self?.genericView.highlightedItem() is SeparatorRowItem {
                    self?.genericView.highlightNext(turnDirection: false)
                }
            }
            return .invoked
        }, with: self, for: .UpArrow, priority: .modal)
        
        
        self.window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            if self?.window?.firstResponder?.className != "TGUIKit.SearchTextField" {
                return .rejected
            }
            if self?.hasResultsForScope != true {
                return .invoked
            }
            self?.genericView.highlightNext(turnDirection: false)
            
            while let item = self?.genericView.highlightedItem(), item is PopularPeersRowItem || item is SeparatorRowItem {
                self?.genericView.highlightNext(turnDirection: false)
                if self?.genericView.highlightedItem() === item {
                    self?.genericView.cancelHighlight()
                }
            }
            
            return .invoked
        }, with: self, for: .DownArrow, priority: .modal)
        
        
        self.window?.set(handler: { _ -> KeyHandlerResult in
            return .rejected
        }, with: self, for: .UpArrow, priority: .modal, modifierFlags: [.command])
        
        self.window?.set(handler: { _ -> KeyHandlerResult in
            return .rejected
        }, with: self, for: .DownArrow, priority: .modal, modifierFlags: [.command])
        
        
    }
    
    private func removeHighlightEvents() {
        genericView.cancelHighlight()
        self.window?.remove(object: self, for: .DownArrow)
        self.window?.remove(object: self, for: .UpArrow)
    }
    

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
    }
    
    private let globalDisposable = MetaDisposable()
    private let options: AppSearchOptions
    
    deinit {
        openPeerDisposable.dispose()
        globalDisposable.dispose()
        disposable.dispose()
        refreshGlobalPostSearchStateDisposable.dispose()
    }
    
    public typealias Target = SearchControllerTarget
    
    public init(context: Context, open:@escaping(UIChatListEntryId?, MessageId?, Bool) ->Void, options: AppSearchOptions = [.chats, .messages], frame:NSRect = NSZeroRect, target: Target = .common(.root), communityId: PeerId? = nil, tags: SearchTags = .init(messageTags: nil, peerTag: nil)) {
        self.context = context
        self.open = open
        self.options = options
        self.target = target
        self.communityId = communityId
        self.searchTags = tags
        
        super.init(frame:frame)
        self.bar = .init(height: 0)
        self.analyticsScreen = tags.text != nil ? AnalyticsScreen.searchHashtag : AnalyticsScreen.search
        
        var setPeerAsTag:((Peer?)->Void)? = nil

        
        let searchAdState = Atomic(value: SearchAdState())
        let updateSearchState: ((SearchAdState) -> SearchAdState) -> Void = { [weak self] f in
            self?.searchAdState.set(searchAdState.modify (f))
        }
        
        let updateApprovedGlobalPostQueryState: ((ApprovedGlobalPostQueryState?) -> ApprovedGlobalPostQueryState?) -> Void = { [weak self] f in
            guard let self else {
                return
            }
            self.approvedGlobalPostQuery = f(self.approvedGlobalPostQuery)
            self.approvedGlobalPostQueryState.set(self.approvedGlobalPostQuery)
        }
        
        self.arguments = SearchControllerArguments(context: context, target: target, removeRecentPeerId: { peerId in
            _ = context.engine.peers.removeRecentlySearchedPeer(peerId: peerId).start()
        }, clearRecent: {
            verifyAlert_button(for: context.window, information: strings().searchConfirmClearHistory, successHandler: { _ in
                _ = (context.engine.peers.recentlySearchedPeers() |> take(1) |> mapToSignal {
                    return combineLatest($0.map {context.engine.peers.removeRecentlySearchedPeer(peerId: $0.peer.peerId)})
                }).start()
            })
           
        }, openTopPeer: { type in
            switch type {
            case let .peer(peer, _, _):
                Analytics.shared.send(AnalyticsEvents.searchResultSelect(resultKind: .recent))
                open(.chatId(.chatList(peer.id), peer.id, -1), nil, false)
                _ = context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
            case let .savedMessages(peer):
                Analytics.shared.send(AnalyticsEvents.searchResultSelect(resultKind: .recent))
                open(.chatId(.chatList(peer.id), peer.id, -1), nil, false)
            case .articles:
                break
            }
        }, setPeerAsTag: { peer in
            setPeerAsTag?(peer)
        }, openStory: { index in
            ChatUIHooks.shared.showStories(context, false, index, true)
        }, openStorySearch: { [weak self] state in
            if let query = self?.query {
                showModal(with: StoryFoundListController(context: context, source: .hashtag(self?.searchTags?.peerTag, query), presentation: theme, existingsContext: self?.globalStorySearchContext), for: context.window)
            }
        }, toggleMessageSourceValue: { [weak self] value in
            self?.messagesSource = value
            self?.messagesSourceValue.set(value)
        }, removeAd: { ad, all in
            updateSearchState { current in
                var current = current
                current.exclude.insert(ad.opaqueId)
                current.excludeAll = all
                return current
            }
        }, approveGlobalSearch: { [weak self] query, stars in
            if let window = self?.window {
                updateApprovedGlobalPostQueryState { _ in
                    return .init(query: query, price: stars)
                }
                
                if let stars {
                    showModalText(for: window, text: strings().globalSearchPayAlertStarsSpent(strings().starListItemCountOther(Int(stars.value))))
                }
            }
            
        })
        
        setPeerAsTag = { [weak self] peer in
            self?.setPeerAsTag?(peer)
        }
        
        globalDisposable.set(context.globalPeerHandler.get().start(next: { [weak self] peerId in
            if peerId == nil {
                self?.genericView.cancelSelection()
            }
        }))
        
        self.globalTagsValue.set(tags)

    }
    
    private var scrollupOnNextTransition: Bool = false
    private var currentMessagesSearchState: (SearchMessagesResult, SearchMessagesState)?

    private func crossfadeToShimmer(from image: CGImage, frame: NSRect, shimmer: SearchShimmerRowItem) {
        let snapshot = ImageView(frame: frame)
        snapshot.image = image
        genericView.documentView?.addSubview(snapshot)
        snapshot.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak snapshot] _ in
            snapshot?.removeFromSuperview()
        })
        shimmer.view?.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
    }

    private func fadeOutShimmer(frame: NSRect) {
        let view = SearchShimmerView(frame: frame)
        view.update(size: frame.size)
        genericView.documentView?.addSubview(view)
        view.layer?.animate(from: 1 as NSNumber, to: 0 as NSNumber, keyPath: "opacity", timingFunction: .easeOut, duration: 0.2, removeOnCompletion: false, completion: { [weak view] _ in
            view?.removeFromSuperview()
        })
    }
    
    func updateForumTopicIcon(_ fileId: Int64?) {
        scrollupOnNextTransition = true
        forumTopicIconId.set(fileId)
    }

    public func request(with query:String?) -> Void {
        
        let prev = self.query
        if query == self.query {
            return
        }
        
        setHighlightEvents()
        marked = false
        
        self.query = query
        if prev == nil && query == "" {
        } else {
            self.scrollupOnNextTransition = true
        }
        
        
        updateGlobalStorySearch()
        
        if let query = query, !query.isEmpty {
            searchQuery.set(query)
            searchMessagesState.set(nil)
        } else {
            searchQuery.set(nil)
        }
    }
    
    private func updateGlobalStorySearch() {
        if let query, query.hasPrefix("#") || query.hasPrefix("$"), query.length > 1, self.searchTags?.publicPosts == true || self.searchTags?.peerTag != nil {
            let globalStorySearchContext = SearchStoryListContext(account: context.account, source: .hashtag(self.searchTags?.peerTag, query))
            
            self.globalStorySearchContext = globalStorySearchContext
            self.globalStorySearchState.set(globalStorySearchContext.state |> map(Optional.init))
        } else {
            self.globalStorySearchState.set(.single(nil))
            self.globalStorySearchContext = nil
        }
    }
    
    public override func scrollup(force: Bool = false) {
        genericView.clipView.scroll(to: NSMakePoint(0, 0), animated: false)
    }
    
    private var closeNext: Bool = false
    
    private var analyticsMessageResultKind: AnalyticsEvents.SearchResultSelectResultKind {
        if self.searchTags?.listType == .globalPosts {
            return .globalPost
        }
        guard let tags = self.searchTags?.messageTags else {
            return .message
        }
        if tags == .webPage {
            return .link
        } else if tags == .file {
            return .file
        } else if tags == .music {
            return .music
        } else if tags == .voiceOrInstantVideo {
            return .voice
        } else {
            return .media
        }
    }
    
    public func selectionDidChange(row:Int, item:TableRowItem, byClick:Bool, isNew:Bool) -> Void {
        var peer:Peer?
        var peerId:PeerId?
        var messageId:MessageId?
        var message: Message?
        var isGlobal = false
        let context = self.context
        var id: UIChatListEntryId?
        var resultKind: AnalyticsEvents.SearchResultSelectResultKind?
        
        if let item = item as? SearchTopicRowItem {
            id = .chatId(item.item.id, item.item.renderedPeer.peerId, -1)
            resultKind = .chat
        } else if let item = item as? ChatListMessageRowItem {
            resultKind = self.analyticsMessageResultKind
            peer = item.peer
            messageId = item.message?.id
            message = item.message
            peerId = item.peerId
            id = item.entryId
            
            if let message = item.message {
                context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
            }
        } else if let item = item as? ShortPeerRowItem {
            if let stableId = item.stableId.base as? ChatListSearchEntryStableId {
                switch stableId {
                case let .localPeerId(pId), let .secretChat(pId):
                    peerId = pId
                    resultKind = .chat
                case let .recentSearchPeerId(pId):
                    peerId = pId
                    resultKind = .recent
                case let .globalPeerId(pId):
                    isGlobal = true
                    peerId = pId
                    resultKind = .globalPeer
                case .savedMessages:
                    peerId = context.peerId
                    resultKind = .chat
                default:
                    break
                }
            }
            peer = item.peer
            
            if let peer = peer {
                if case .savedMessages = target {
                    id = .chatId(.chatList(peer.id), peer.id, -1)
                } else if TelegramUtilsHooks.shared.peerIsForum(peer) {
                    id = .forum(peer.id)
                } else if let peerId = peerId {
                    id = .chatId(.chatList(peerId), peerId, -1)
                }
            }else if let peerId = peerId {
                id = .chatId(.chatList(peerId), peerId, -1)
            }
        } else if let item = item as? SeparatorRowItem {
            if item.stableId == AnyHashable(ChatListSearchEntryStableId.separator(-1)) {
                switch item.state {
                case .short:
                    self.isChannelsRevealed.set(true)
                case .all:
                    self.isChannelsRevealed.set(false)
                default:
                    break
                }
            } else if item.stableId == AnyHashable(ChatListSearchEntryStableId.separator(10000)) {
                switch item.state {
                case .short:
                    self.isRevealed.set(true)
                case .all:
                    self.isRevealed.set(false)
                default:
                    break
                }
            } else if item.stableId == AnyHashable(ChatListSearchEntryStableId.separator(15000)) {
                switch item.state {
                case let .custom(_, action):
                    switch action {
                    case let .showPublicPosts(cached):
                        let query = self.query ?? ""
                        context.bindings.globalSearch(query, nil, self.hasResultsForScope ? cached : nil)
                    default:
                        break
                    }
                default:
                    break
                }
            } else if item.stableId == AnyHashable(ChatListSearchEntryStableId.separator(20000)) {
                switch item.state {
                case let .custom(_, action):
                    switch action {
                    case let .showAsMessages(onlyMy):
                        let query = (self.query ?? "").replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
                        
                        let customChatContents = HashtagSearchGlobalChatContents(context: context, kind: .searchHashtag(hashtag: query, onlyMy: onlyMy), query: query, onlyMy: onlyMy, initialState: self.hasResultsForScope ? self.currentMessagesSearchState : nil)
                        let current = context.bindings.rootNavigation().controller as? ChatController<Context>
                        if case .searchHashtag(query, onlyMy) = current?.mode.customChatContents?.kind {
                            current?.navigationController?.view.shake()
                        } else {
                            context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: customChatContents)))
                        }
                    default:
                        break
                    }
                default:
                    break
                }
            } else {
                switch item.state {
                case .short:
                    statePromise.set(.single((.all, .short)))
                case .all:
                    statePromise.set(.single((.short, .short)))
                case .clear:
                    arguments.clearRecent()
                default:
                    break
                }
            }
            

            return
        } else if item is PopularPeersRowItem {
            peerId = context.peerId
            id = .chatId(.chatList(context.peerId), context.peerId, -1)
            resultKind = .recent
        }
        
        if let resultKind {
            Analytics.shared.send(AnalyticsEvents.searchResultSelect(resultKind: resultKind))
        }
        
        var storedPeer: Signal<PeerId, NoError>
        if let peer = peer {
             storedPeer = storedMessageFromSearchPeer(account: context.account, peer: peer)
        } else if let peerId = peerId {
            storedPeer = .single(peerId)
        } else {
            storedPeer = .complete()
        }
        
        if let query = query, let peerId = peerId, messageId == nil {
            let link = ChatListUIHooks.shared.inApp(query, context, peerId, { _, _, _, _ in })
            switch link {
            case let .followResolvedName(_, _, postId, _, _, _, _):
                if let postId = postId {
                    messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: postId)
                }
            default:
                break
            }
        }

        
        
        
        let recently: Signal<Void, NoError>
        if let peerId = peerId {
            recently = (searchQuery.get() |> take(1)) |> mapToSignal { [weak self] query -> Signal<Void, NoError> in
                if let context = self?.context, !(item is ChatListMessageRowItem) {
                    return context.engine.peers.addRecentlySearchedPeer(peerId: peerId)
                }
                return .single(Void())
            }
        } else {
            recently = .single(Void())
        }
        
        _ = combineLatest(storedPeer, recently).start()
        
        removeHighlightEvents()
        
        marked = true
        
       
        
        let hasScope = searchTags?.listType != nil
        let close = self.closeNext || (messageId == nil && !isGlobal && !hasScope)

        if let message, let tags = self.searchTags {
            let current = context.bindings.rootNavigation().controller as? ChatController<Context>
            let query = (self.query ?? "").replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
            
            if case .searchHashtag(query, tags.myMessages) = current?.mode.customChatContents?.kind, tags.publicPosts || tags.myMessages {
                current?.focusExistingMessage(message)
                return
            }
        }
     
        if let peerId, let tags = self.searchTags, tags.listType == .bots {
            if let item = item as? RecentPeerRowItem {
                if !item.isRecentApp {
                    ChatListUIHooks.shared.pushPeerInfo(context.bindings.rootNavigation(), context, peerId)
                    return
                }
            }
        }
        
        if let item = item as? RecentPeerRowItem, let adPeer = item.adPeer {
            context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
        }
        
        if let id = id {
            self.open(id, messageId, close)
        }
    }

    public func selectionWillChange(row: Int, item: TableRowItem, byClick: Bool) -> Bool {
        
        
        
        var peer: Peer? = nil
        if let item = item as? ChatListMessageRowItem {
            peer = item.peer
        } else if let item = item as? ShortPeerRowItem {
            peer = item.peer
        } else if let item = item as? SeparatorRowItem {
            if byClick {
                switch item.state {
                case .none:
                    return false
                default:
                    return true
                }
            } else {
                return false
            }
        }
        
        if let peer = peer, let modalAction = navigationController?.modalAction {
            
            if !modalAction.isInvokable(for: peer) {
                modalAction.alertError(for: peer, with:window!)
                return false
            }
            modalAction.afterInvoke()
            
            if let modalAction = modalAction as? ChatListForwardAction {
                if peer.id == context.peerId {
                    _ = Sender.forwardMessages(messageIds: modalAction.messages.map{$0.id}, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start()
                    _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.0).start()
                    navigationController?.removeModalAction()
                    return false
                }
            }
            
        }
        
        return !(item is SearchEmptyRowItem || item is SearchShimmerRowItem)
    }
    
    public func isSelectable(row:Int, item:TableRowItem) -> Bool {
        return true
    }
    
    public override var supportSwipes: Bool {
        if let location = window?.mouseLocationOutsideOfEventStream {
            let point = self.genericView.convert(location, from: nil)
            let row = self.genericView.row(at: point)
            if row != -1 {
                let item = self.genericView.item(at: row)
                if item is PopularPeersRowItem {
                    return false
                }
                return true
            }
        }
        return true
    }
    
}

fileprivate func moveHiddenPublicPeers(localPeers: [ChatListSearchEntry], remotePeers: ([ChatListSearchEntry], [ChatListSearchEntry], Bool), query: String, visibility: HiddenChatsVisibility) -> ([ChatListSearchEntry], ([ChatListSearchEntry], [ChatListSearchEntry], Bool)) {
    guard !visibility.isPrivate, !visibility.hiddenPeerIds.isEmpty else {
        return (localPeers, remotePeers)
    }
    var username = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if username.hasPrefix("@") {
        username.removeFirst()
    }
    var global = remotePeers.1
    var globalIds = Set(global.compactMap { entry -> PeerId? in
        if case let .globalPeer(found, _, _, _) = entry {
            return found.peer.id
        }
        return nil
    })
    var nextIndex = global.compactMap { entry -> Int? in
        if case let .globalPeer(_, _, index, _) = entry {
            return index
        }
        return nil
    }.max().map { $0 + 1 } ?? 10001
    let keep: (ChatListSearchEntry) -> Bool = { entry in
        guard case let .localPeer(rendered, _, _, _, _, _, _) = entry, !visibility.isVisible(rendered.peerId) else {
            return true
        }
        if username.count >= 4, let peer = rendered.peer, let addressName = peer.addressName, addressName.lowercased().hasPrefix(username), !globalIds.contains(peer.id) {
            global.append(.globalPeer(FoundPeer(peer: EnginePeer(peer), subscribers: nil), .none, nextIndex, nil))
            globalIds.insert(peer.id)
            nextIndex += 1
        }
        return false
    }
    let local = localPeers.filter(keep)
    let remoteLocal = remotePeers.0.filter(keep)
    return (local, (remoteLocal, global, remotePeers.2))
}

fileprivate func filterHiddenSearchEntries(_ entries: [ChatListSearchEntry], visibility: HiddenChatsVisibility, query: String) -> [ChatListSearchEntry] {
    guard visibility.isPrivate || !visibility.hiddenPeerIds.isEmpty else {
        return entries
    }
    var filtered: [ChatListSearchEntry] = []
    for entry in entries {
        switch entry {
        case let .localPeer(peer, _, _, _, _, _, _):
            if visibility.isVisible(peer.peerId) {
                filtered.append(entry)
            }
        case let .topic(item, _, _, _, _):
            if visibility.isVisible(item.renderedPeer.peerId) {
                filtered.append(entry)
            }
        case let .recentlySearch(peer, _, _, _, _, _, _, _, _, _):
            if visibility.isVisible(peer.peerId) {
                filtered.append(entry)
            }
        case let .globalPeer(found, _, index, adPeer):
            if visibility.isVisible(found.peer.id) {
                filtered.append(entry)
            } else if visibility.showsAsStranger(found.peer._asPeer(), query: query) {
                filtered.append(.globalPeer(found, .none, index, adPeer))
            }
        case let .savedMessages(peer):
            if visibility.isVisible(peer.id) {
                filtered.append(entry)
            }
        case let .message(message, _, _, _, _):
            if visibility.isVisible(message) {
                filtered.append(entry)
            }
        case let .topPeers(index, articlesEnabled, unreadArticles, selfPeer, peers, unread, online):
            if !visibility.isPrivate {
                filtered.append(.topPeers(index, articlesEnabled: articlesEnabled, unreadArticles: unreadArticles, selfPeer: selfPeer, peers: peers.filter { visibility.isVisible($0.id) }, unread: unread, online: online))
            }
        case .foundStories:
            if !visibility.isPrivate {
                filtered.append(entry)
            }
        default:
            filtered.append(entry)
        }
    }
    var result: [ChatListSearchEntry] = []
    let hasContent: ([ChatListSearchEntry]) -> Bool = { entries in
        return entries.contains { entry in
            switch entry {
            case .localPeer, .topic, .recentlySearch, .globalPeer, .savedMessages, .message, .foundStories:
                return true
            default:
                return false
            }
        }
    }
    let isRecentList = entries.contains { entry in
        if case .topPeers = entry {
            return true
        }
        return false
    }
    for (index, entry) in filtered.enumerated() {
        if case .separator = entry {
            let next = index + 1 < filtered.count ? filtered[index + 1] : nil
            if next == nil {
                continue
            }
            if case .separator? = next {
                continue
            }
        }
        result.append(entry)
    }
    if !isRecentList, hasContent(entries), !hasContent(result), !result.contains(where: { if case .emptySearch = $0 { return true } else { return false } }) {
        result.append(.emptySearch)
    }
    return result
}
