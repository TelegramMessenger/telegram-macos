import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import LocalAnimations
import BasicAlerts
import ShortPeerRow
import ChatHistoryModel
import ChatModeTypes
import AppAnalytics
import HiddenChats
import LoomCore
import LoomUI
import FeatureNavigation
import InputDataUI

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


private func searchUnreadBadges(postbox: Postbox, peers: [(PeerId, Peer?)], requiresMembership: Bool) -> Signal<[PeerId: UnreadSearchBadge], NoError> {
    guard !peers.isEmpty else { return .single([:]) }
    let keys = peers.map { PostboxViewKey.peer(peerId: $0.0, components: []) }
    let items = peers.map { id, peer in
        UnreadMessageCountsItem.peer(id: id, handleThreads: peer.map(TelegramUtilsHooks.shared.peerIsForum) == true)
    }
    let unreadKey = PostboxViewKey.unreadCounts(items: items)
    return postbox.combinedView(keys: keys + [unreadKey]) |> take(1) |> map { view in
        guard let counts = view.views[unreadKey] as? UnreadMessageCountsView else { return [:] }
        var badges: [PeerId: UnreadSearchBadge] = [:]
        for (key, item) in zip(keys, items) {
            guard let peerView = view.views[key] as? PeerView else { continue }
            let peer = peerViewMainPeer(peerView)
            let unreadItem = UnreadMessageCountsItem.peer(id: peerView.peerId, handleThreads: peer.map(TelegramUtilsHooks.shared.peerIsForum) == true)
            guard item == unreadItem, let count = counts.count(for: unreadItem), count > 0 else { continue }
            if requiresMembership {
                if let channel = peer as? TelegramChannel, channel.participationStatus != .member { continue }
                if let group = peer as? TelegramGroup, group.membership != .Member { continue }
            }
            badges[peerView.peerId] = peerView.isMuted ? .muted(count) : .unmuted(count)
        }
        return badges
    }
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

struct SearchSecretChatWrapper : Equatable {
    let peerId:PeerId
}


enum ChatListSearchEntry: Comparable, Identifiable {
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
                        if !lhsPeers[i].isEqual(rhsPeers[i]) {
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
        remove = ContextMenuItem(L.search.removeFromRecent, handler: {
            arguments.removeRecentPeerId(peer.id)
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)
    } else {
        remove = nil
    }
    return searchPeerContextMenuItems(peer: peer, context: arguments.context, target: arguments.target, canPin: true, remove: remove, adPeer: adPeer) |> map { peerItems in
        var items: [ContextMenuItem] = []
        switch arguments.target {
        case .common, .community:
            items.append(ContextMenuItem(L.account.openInWindow, handler: {
                let context = arguments.context
                let openPeerId = chatPeerId ?? peer.id
                if let adPeer {
                    context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
                }
                _ = context.engine.peers.addRecentlySearchedPeer(peerId: openPeerId).start()
                _ = (storedMessageFromSearchPeer(account: context.account, peer: peer) |> deliverOnMainQueue).start(completed: {
                    AppActions.perform(.chatListOpenPeerInNewWindow, context, openPeerId)
                })
            }, itemImage: MenuAnimation.menu_open_with.value))
            items.append(ContextSeparatorItem())
        case .forum, .savedMessages:
            break
        }
        return items + peerItems
    }
}


func searchMessagePeer(_ message: Message, target: SearchController.Target, accountPeerId: PeerId) -> (RenderedPeer, PeerId?) {
    var peer = RenderedPeer(message: message)
    if let group = message.peers[message.id.peerId] as? TelegramGroup, let migrationReference = group.migrationReference {
        if let channelPeer = message.peers[migrationReference.peerId] {
            peer = RenderedPeer(peer: channelPeer)
        }
    }
    guard case .savedMessages = target else { return (peer, nil) }
    let sourcePeerId = message.threadId.map(PeerId.init) ?? message.sourceReference?.messageId.peerId ?? message.forwardInfo?.source?.id ?? message.forwardInfo?.author?.id ?? (message.forwardInfo == nil ? accountPeerId : PeerId(anonymousSavedMessagesId))
    if let sourcePeer = message.peers[sourcePeerId] {
        peer = RenderedPeer(peer: sourcePeer)
    } else if sourcePeerId.isAnonymousSavedMessages {
        peer = RenderedPeer(peer: TelegramUser(id: sourcePeerId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }
    return (peer, sourcePeerId)
}

func makeSearchMessageRow(_ entry: ChatListSearchEntry, arguments: SearchControllerArguments, initialSize: NSSize) -> ChatListMessageRowItem? {
    guard case let .message(message, query, combinedState, threadInfo, _) = entry else { return nil }
    let (peer, savedSource) = searchMessagePeer(message, target: arguments.target, accountPeerId: arguments.context.peerId)
    let mode: ChatListRowItem.Mode
    let titleMode: ChatListRowItem.TitleMode
    let id: EngineChatList.Item.Id
    if let sourcePeerId = savedSource {
        id = .chatList(sourcePeerId)
        mode = .savedMessages(sourcePeerId.toInt64())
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
    return ChatListMessageRowItem(initialSize, context: arguments.context, message: message, id: id, query: query, renderedPeer: peer, readState: combinedState, mode: mode, titleMode: titleMode)
}

extension ChatListSearchEntry {
    var searchPeer: Peer? {
        switch self {
        case let .localPeer(rendered, _, _, _, _, _, _), let .recentlySearch(rendered, _, _, _, _, _, _, _, _, _):
            guard rendered.chatOrMonoforumMainPeer != nil else { return nil }
            return rendered.peer
        case let .globalPeer(found, _, _, _):
            return found.peer._asPeer()
        case let .savedMessages(peer):
            return peer
        default:
            return nil
        }
    }
}

func searchEntryMenuItems(_ entry: ChatListSearchEntry, arguments: SearchControllerArguments, initialSize: NSSize) -> Signal<[ContextMenuItem], NoError> {
    switch entry {
    case let .localPeer(rendered, _, secretChat, _, _, _, _):
        guard let peer = entry.searchPeer else { return .single([]) }
        return peerContextMenuItems(peer: peer, chatPeerId: secretChat?.peerId ?? rendered.peerId, arguments: arguments, isRecent: false)
    case let .recentlySearch(rendered, _, secretChat, _, _, _, _, _, _, _):
        guard let peer = entry.searchPeer else { return .single([]) }
        return peerContextMenuItems(peer: peer, chatPeerId: secretChat?.peerId ?? rendered.peerId, arguments: arguments, isRecent: true)
    case let .globalPeer(found, _, _, adPeer):
        return peerContextMenuItems(peer: found.peer._asPeer(), arguments: arguments, isRecent: false, adPeer: adPeer)
    case let .savedMessages(peer):
        return peerContextMenuItems(peer: peer, arguments: arguments, isRecent: false)
    case .message:
        return makeSearchMessageRow(entry, arguments: arguments, initialSize: initialSize)?.menuItems(in: .zero) ?? .single([])
    case let .separator(_, _, .dropdown(_, items)):
        return .single(items.map { ContextMenuItem($0.title, handler: $0.action, state: $0.selected ? .on : nil) })
    default:
        return .single([])
    }
}

func openSearchMiniApp(_ entry: ChatListSearchEntry, arguments: SearchControllerArguments) {
    switch entry {
    case .localPeer, .recentlySearch:
        guard let peer = entry.searchPeer, peer.botInfo?.flags.contains(.hasWebApp) == true else { return }
        AppActions.perform(.featureOpenMainMiniApp, arguments.context, .init(peer))
        _ = arguments.context.engine.peers.addRecentlySearchedPeer(peerId: peer.id).start()
    case .message:
        guard let item = makeSearchMessageRow(entry, arguments: arguments, initialSize: .zero), item.miniAppCaption != nil else { return }
        item.openWebApp()
    default:
        break
    }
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

struct SearchScope : Equatable {
    let query: String
    let tags: SearchTags?
    let approvedGlobalPostQuery: ApprovedGlobalPostQueryState?
    let messagesSource: SearchControllerMessaagesSourceValue
}

private struct SearchRenderUpdate {
    let results: [ChatListSearchLoomResults.Row]
    let loading: Bool
    let location: ChatLocation?
    let messageState: SearchMessagesState?
    let messageResult: SearchMessagesResult?
    let scope: SearchScope
    let revision: Int
}

private struct SearchMessagesCache : Equatable {
    let scope: SearchScope
    let messages: CachedSearchMessages
    var pageRequest: Int? = nil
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
            return L.search.filterAllChats
        case .privateChats:
            return L.search.filterPrivateChats
        case .groupChats:
            return L.search.filterGroupChats
        case .channels:
            return L.search.filterChannels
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

private func forumSearchThreadInfo(context: any AccountContextProtocol, target: SearchControllerTarget, result: SearchMessagesResult) -> Signal<[MessageId: MessageHistoryThreadData], NoError> {
    guard case let .forum(peerId) = target else {
        return .single(result.threadInfo)
    }
    let missing = result.messages.filter { $0.id.peerId == peerId && result.threadInfo[$0.id] == nil && $0.threadId != nil }
    let threadIds = Set(missing.compactMap { $0.threadId })
    guard !threadIds.isEmpty else {
        return .single(result.threadInfo)
    }
    let lookups = threadIds.map { threadId in
        context.engine.data.get(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: peerId, threadId: threadId)) |> map { (threadId, $0) }
    }
    return combineLatest(lookups) |> map { pairs in
        var threadInfo = result.threadInfo
        var byThread: [Int64: MessageHistoryThreadData] = [:]
        for (threadId, data) in pairs {
            if let data {
                byThread[threadId] = data
            }
        }
        for message in missing {
            if let threadId = message.threadId, let data = byThread[threadId] {
                threadInfo[message.id] = data
            }
        }
        return threadInfo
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

public class SearchController<Context: AccountContextProtocol>: GenericViewController<NSView> {
    public override var defaultBarTitle: String {
        return localizedString("Telegram.SearchController")
    }
    
    
    
    
    private let context:Context
    private let loomSearch: ChatListSearchLoomResults
    private let loomInput = ValuePromise<ChatListSearchInput>(ignoreRepeated: true)
    private var revision = 0
    private var selectedForumIcon: Int64?
    private var highlightEnabled = true
    private var requestedPage: SearchMessagesState?
    private var pendingPage: Int?
    private var lastPageRequest = 0
    private let searchMenu = MetaDisposable()
    private var pendingCachedSearch: (query: String, messages: CachedSearchMessages)?

    weak var owningSearchField: ChatListSearchField?
    var hasInteractiveLoomResults: Bool { loomSearch.isInteractive }

    private func reviseLoomInput(keepApproval: Bool = false) {
        revision += 1
        if !keepApproval { approvedGlobalPostQuery = nil }
        resultsScope = nil
        marked = false
        searchMenu.set(nil)
        requestedPage = nil
        pendingPage = nil
        currentMessagesSearchState = nil
        _ = searchMessagesStateValue.swap(nil)
        searchMessagesState.set(nil)
        loomSearch.invalidate(keepVisible: true)
        awaitingRows = true
        pendingReturn = false
        let scope = searchScope
        if let cached = pendingCachedSearch, cached.query == scope.query, scope.tags?.publicPosts == true {
            pendingCachedSearch = nil
            setCachedMessages(cached.messages)
        }
        loomInput.set(.init(revision: revision, scope: scope, forumIcon: selectedForumIcon))
    }
    private var marked: Bool = false
    private var awaitingRows = false
    private var pendingReturn = false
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
        let changed = self.searchTags != globalTags
        self.searchTags = globalTags
        if storySourceChanged {
            self.updateGlobalStorySearch()
        }
        if changed { reviseLoomInput() }
        self.globalTagsValue.set(globalTags)
        let screen = globalTags.text != nil ? AnalyticsScreen.searchHashtag : AnalyticsScreen.search
        if self.analyticsScreen != screen {
            self.analyticsScreen = screen
            if isLoaded(), view.window != nil {
                Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen)
            }
        }
    }
    
    public func setCachedMessages(_ cached: CachedSearchMessages, query: String? = nil) {
        if let query, query != self.query || searchTags?.publicPosts != true {
            pendingCachedSearch = (query, cached)
            return
        }
        let cache = SearchMessagesCache(scope: self.searchScope, messages: cached)
        self.searchMessagesState.set(cache)
        _ = self.searchMessagesStateValue.modify({ _ in return cache })
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        updateContainerContentInsets(containerContentInsets, transition: .immediate)
        loomSearch.onAction = { [weak self] action, key, token, detail in
            self?.handleLoomResult(action, key: key, token: token, detail: detail)
        }
        loomSearch.onLeaveEnd = { [weak self] in
            guard let self, self.pendingPage == nil else { return }
            self.requestedPage = nil
        }
        loomSearch.onAdImpression = { [weak self] id in
            self?.context.engine.messages.markAdAsSeen(opaqueId: id)
        }
        loomSearch.onApprovalUnlock = { [weak self] in
            guard let self else { return }
            self.refreshGlobalPostSearchStateDisposable.set(self.context.engine.messages.refreshGlobalPostSearchState().startStrict())
        }
        loomSearch.onWindowChanged = { [weak self] old, new in
            self?.installLoomKeys(from: old, to: new)
        }
        loomSearch.mount(in: genericView, arguments: arguments)
        
        request(with: nil)
        
        if let type = self.searchTags?.listType, type == .globalPosts {
            refreshGlobalPostSearchStateDisposable.set(context.engine.messages.refreshGlobalPostSearchState().startStrict())
        }
        
        
        let context = self.context
        let options = self.options
        let target = self.target
        let communityId = self.communityId

        let searchMessagesState = self.searchMessagesState

        let searchAdState = self.searchAdState.get()


        let isRevealed = self.isRevealed.get()
        let isChannelsRevealed = self.isChannelsRevealed.get()

        let arguments = self.arguments!
        let statePromise = self.statePromise.get()
        let globalStorySearchState = self.globalStorySearchState.get()
        let loomInput = self.loomInput.get()

        
        let pageDidComplete: (Int) -> Void = { [weak self] request in
            guard let self, self.pendingPage == request else { return }
            self.pendingPage = nil
            self.loomSearch.scheduleVisibilityCheck()
        }
        let completePage: (Int) -> Void = { request in
            DispatchQueue.main.async { pageDidComplete(request) }
        }
        let viewOnStageSignal: Signal<Bool, NoError> = viewOnStage |> filter { $0 } |> distinctUntilChanged
        func searchItemsForInput(_ globalTags: SearchTags, _ query: String?, _ approveGlobalPostState: ApprovedGlobalPostQueryState?, _ forumTopicIconId: Int64?, _ messagesSourceValue: Signal<MessaagesSourceValue, NoError>) -> Signal<([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> {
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
                    var entries: [ChatListSearchEntry] = [.separator(text: L.search.separatorTopics, index: 0, state: .none)]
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
                
                let link = AppActions.perform(.chatListInApp, context, (query, nil, callback)) ?? .other
                
                switch link {
                case let .followResolvedName(_, username, _, _, context, _, _):
                    foundQueryPeers.set(HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in AppActions.perform(.chatResolveUsername, context, username) ?? .single(nil) })
                default:
                    foundQueryPeers.set(.single(nil))
                }
                
                var all = query.transformKeyboard
                all.insert(query.lowercased(), at: 0)
                all = all.uniqueElements
                let perQuerySignals: [Signal<[RenderedPeer], NoError>] = all.map { (term: String) -> Signal<[RenderedPeer], NoError> in
                    let raw: Signal<[RenderedPeer], NoError> = context.account.postbox.searchPeers(query: term)
                    return raw |> map { (peers: [RenderedPeer]) -> [RenderedPeer] in
                        peers.filter { peer in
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
                }
                let uniqueLocalPeers: Signal<[RenderedPeer], NoError> = combineLatest(perQuerySignals) |> map { (result: [[RenderedPeer]]) -> [RenderedPeer] in
                    var seen = Set<PeerId>()
                    return Array(result.joined()).filter { seen.insert($0.peerId).inserted }
                }
                let localPeersWithUnread: Signal<([RenderedPeer], [PeerId: UnreadSearchBadge]), NoError> = uniqueLocalPeers |> mapToSignal { (peers: [RenderedPeer]) -> Signal<([RenderedPeer], [PeerId: UnreadSearchBadge]), NoError> in
                    let badges: Signal<[PeerId: UnreadSearchBadge], NoError> = searchUnreadBadges(postbox: context.account.postbox, peers: peers.map { ($0.peerId, $0.peer) }, requiresMembership: false)
                    return badges |> map { (unread: [PeerId: UnreadSearchBadge]) -> ([RenderedPeer], [PeerId: UnreadSearchBadge]) in
                        (peers, unread)
                    }
                }
                let localPeers: Signal<([RenderedPeer], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> = localPeersWithUnread |> mapToSignal { (peers: [RenderedPeer], unread: [PeerId: UnreadSearchBadge]) -> Signal<([RenderedPeer], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> in
                    let storyStats: Signal<EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result, NoError> = context.engine.data.subscribe(
                        EngineDataMap(
                            peers.map { $0.peerId }.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:))
                        )
                    )
                    return storyStats |> map { (stats: EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result) -> ([RenderedPeer], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result) in
                        (peers, unread, stats)
                    }
                }
                
                
                let foundLocalPeers: Signal<[ChatListSearchEntry], NoError>
                let foundRemotePeers: Signal<([ChatListSearchEntry], [ChatListSearchEntry], Bool), NoError>
                
                
                
                let location: SearchMessagesLocation
                switch target {
                case let .common(groupId):
                    if query.hasPrefix("#") || query.hasPrefix("$") || !options.contains(.chats) || !globalTags.isEmpty {
                        foundLocalPeers = .single([])
                    } else {
                        let localInput = combineLatest(localPeers, context.account.postbox.loadedPeerWithId(context.peerId), foundQueryPeers.get())
                        foundLocalPeers = localInput |> map { peers, accountPeer, inLinkPeer -> [ChatListSearchEntry] in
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
                                        var wrapper: SearchSecretChatWrapper? = nil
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
                                    peers.filter { !state.exclude.contains($0.opaqueId) && !state.excludeAll }
                                }
                            } else {
                                adPeers = .single([])
                            }

                            if query.hasPrefix("#") || query.hasPrefix("$") || !options.contains(.chats) || !globalTags.isEmpty || globalTags.listType == .bots {
                                foundRemotePeers = .single(([], [], false))
                            } else {
                                let rawRemote: Signal<(([FoundPeer], [FoundPeer]), [AdPeer]), NoError> = HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in
                                    combineLatest(context.engine.contacts.searchRemotePeers(query: query, scope: globalTags.scope(.allChats)), adPeers)
                                }
                                let delayedRemote: Signal<(([FoundPeer], [FoundPeer]), [AdPeer]), NoError> = rawRemote |> delay(0.2, queue: prepareQueue)
                                let dedupedRemote: Signal<([FoundPeer], [FoundPeer], [AdPeer]), NoError> = delayedRemote |> map { (founds, adPeers) -> ([FoundPeer], [FoundPeer], [AdPeer]) in
                                    let localFiltered = founds.0.filter { found -> Bool in
                                        let first = ids[found.peer.id] == nil
                                        ids[found.peer.id] = found.peer.id
                                        return first
                                    }
                                    let globalFiltered = founds.1.filter { found -> Bool in
                                        let first = ids[found.peer.id] == nil
                                        ids[found.peer.id] = found.peer.id
                                        return first
                                    }
                                    return (localFiltered, globalFiltered, adPeers)
                                }
                                let remoteWithUnread: Signal<([FoundPeer], [FoundPeer], [PeerId: UnreadSearchBadge], [AdPeer]), NoError> = dedupedRemote |> mapToSignal { peers -> Signal<([FoundPeer], [FoundPeer], [PeerId: UnreadSearchBadge], [AdPeer]), NoError> in
                                    let all = peers.0 + peers.1
                                    let badges: Signal<[PeerId: UnreadSearchBadge], NoError> = searchUnreadBadges(postbox: context.account.postbox, peers: all.map { ($0.peer.id, $0.peer._asPeer()) }, requiresMembership: true)
                                    return badges |> map { (peers.0, peers.1, $0, peers.2) }
                                }
                                let remoteMapped: Signal<([ChatListSearchEntry], [ChatListSearchEntry], Bool), NoError> = remoteWithUnread |> map { _local, _remote, unread, adPeers -> ([ChatListSearchEntry], [ChatListSearchEntry], Bool) in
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
                                }
                                let initialRemote: Signal<([ChatListSearchEntry], [ChatListSearchEntry], Bool), NoError> = .single(([], [], true))
                                foundRemotePeers = initialRemote |> then(remoteMapped)
                            }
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
                    
                    if cache?.scope == scope, let request = cache?.pageRequest {
                        signal = signal |> afterCompleted { completePage(request) }
                    }
                    if let state {
                        signal = .single((state.result, state.state)) |> then(signal)
                    }
                    
                    return signal
                        |> mapToSignal { result -> Signal<((SearchMessagesResult, SearchMessagesState), [MessageId: MessageHistoryThreadData]), NoError> in
                            return forumSearchThreadInfo(context: context, target: target, result: result.0) |> map { (result, $0) }
                        }
                        |> map { result, forumThreadInfo -> ([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                            
                            var entries: [ChatListSearchEntry] = []
                            var index = 20001
                            for message in result.0.messages {
                                switch target {
                                case .forum:
                                    if let threadInfo = forumThreadInfo[message.id] {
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
                if !options.contains(.messages) {
                    foundRemoteMessages = .single(([], false, nil, nil, nil))
                } else {
                    let initialMessages: Signal<([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> = .single(([], true, nil, nil, nil))
                    let clearedRemote: Signal<([ChatListSearchEntry], Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?), NoError> = HiddenChatsEntry.shared.cleared(for: query) |> mapToSignal { _ in remoteSearch }
                    foundRemoteMessages = initialMessages |> then(clearedRemote)
                }

                let hashtagSearch: Signal<([ChatListSearchEntry], Bool, CachedSearchMessages?), NoError>
                if globalTags.isEmpty, query.hasPrefix("#") || query.hasPrefix("$") {
                    let rawHashtag = context.engine.messages.searchHashtagPosts(hashtag: query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression), state: nil, limit: 100)
                    let mappedHashtag: Signal<([ChatListSearchEntry], Bool, CachedSearchMessages?), NoError> = rawHashtag |> map { result -> ([ChatListSearchEntry], Bool, CachedSearchMessages?) in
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
                    }
                    let delayedHashtag: Signal<([ChatListSearchEntry], Bool, CachedSearchMessages?), NoError> = mappedHashtag |> delay(0.2, queue: .mainQueue())
                    let initialHashtag: Signal<([ChatListSearchEntry], Bool, CachedSearchMessages?), NoError> = .single(([], false, nil))
                    hashtagSearch = initialHashtag |> then(delayedHashtag)
                } else {
                    hashtagSearch = .single(([], false, nil))
                }

                let combinedSearch = combineLatest(queue: prepareQueue, foundLocalPeers, foundRemotePeers, foundRemoteMessages, isRevealed, globalStorySearchState, hashtagSearch, messagesSourceValue)
                return combinedSearch
                    |> map { localPeers, remotePeers, remoteMessages, isRevealed, storySearchState, hashtagSearch, messagesSourceValue -> ([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                        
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
                                entries.append(.separator(text: L.search.separatorTopics, index: 0, state: .none))
                            default:
                                entries.append(.separator(text: L.search.separatorChatsAndContacts, index: 0, state: .none))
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

                            entries.append(.separator(text: L.search.separatorGlobalPeers, index: 10000, state: state))
                            
                            if !isRevealed {
                                entries += remotePeers.1.prefix(5)
                            } else {
                                entries += remotePeers.1
                            }
                        }
                        
                        if !hashtagSearch.0.isEmpty, let cached = hashtagSearch.2 {
                            entries.append(.separator(text: L.chat.hashtagPublicPosts, index: 15000, state: hashtagSearch.1 ? .custom(L.separator.showMore, .showPublicPosts(cached)) : .none))
                            entries += hashtagSearch.0.prefix(3)
                        }
                        
                        
                        if !remoteMessages.0.isEmpty {
                            let blockState: SeparatorBlockState
                            if globalTags.publicPosts || globalTags.myMessages {
                                blockState = .custom(L.search.separatorShowAsMessages, .showAsMessages(onlyMy: globalTags.myMessages))
                            } else {
                                blockState = .dropdown(L.search.filterFrom(messagesSourceValue.string), [.init(title: MessaagesSourceValue.allChats.string, selected: messagesSourceValue == .allChats, action: {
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
                            entries.append(.separator(text: L.search.separatorMessages, index: 20000, state: blockState))
                            entries += remoteMessages.0
                        }
                        if entries.isEmpty && !remotePeers.2 && !remoteMessages.1 {
                            entries.append(.emptySearch)
                        } else if remotePeers.2 || remoteMessages.1 {
                            entries.append(.loadingPlaceholder)
                        }

                        return (entries, remotePeers.2 || remoteMessages.1, false, remoteMessages.2, remoteMessages.3, remoteMessages.4)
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
                     

                
                
                let combinedDirectory = combineLatest(queue: prepareQueue, channels, isChannelsRevealed, localChannels, recommendedApps, recentApps)
                return combinedDirectory |> map { channels, isChannelsRevealed, localChannels, recommendedApps, recentApps -> ([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                    var entries:[ChatListSearchEntry] = []
                    var i:Int = 0
                    var ids:[PeerId:PeerId] = [:]
                    
                    
                    let header: String
                    let popularText: String
                    switch listType {
                    case .bots:
                        header = L.search.separatorAppsYouUse
                        popularText = L.search.separatorAppsPopular
                        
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
                                            let status = peer.subscriberCount == nil ? L.presence.bot : L.peer.statusUsers(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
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
                                        let status = peer.subscriberCount == nil ? L.presence.bot : L.peer.statusUsers(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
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
                            entries.append(.disclaimer(L.bot.grossingDisclaimer))
                        }
                        
                    case .channels:
                        header = L.search.separatorChannelsJoined
                        popularText = L.search.separatorRecommended
                        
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
                                        let status = subscribers == nil ? L.peer.statusChannel : L.peer.statusSubscribers(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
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
                                    let status = channel.subscribers == nil ? L.peer.statusChannel : L.peer.statusSubscribers(subCount).replacingOccurrences(of: "\(subCount)", with: subCount.formattedWithSeparator)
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
                    
                    
                    
                    return (entries.sorted(by: <), false, true, nil, nil, nil)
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
                        
                        
                        if cache?.scope == scope, let request = cache?.pageRequest {
                            signal = signal |> afterCompleted { completePage(request) }
                        }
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

                let recentViews: Signal<[PeerView], NoError> = context.engine.peers.recentlySearchedPeers() |> mapToSignal { recently -> Signal<[PeerView], NoError> in
                    combineLatest(recently.map { context.account.postbox.peerView(id: $0.peer.peerId) })
                }
                let filteredRecentViews: Signal<[PeerView], NoError> = recentViews |> map { peerViews -> [PeerView] in
                    peerViews.filter { peerView in
                        if let group = peerViewMainPeer(peerView) as? TelegramGroup, group.migrationReference != nil {
                            return false
                        }
                        return true
                    }
                }
                let recentWithStats: Signal<([PeerView], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> = filteredRecentViews |> mapToSignal { peerViews -> Signal<([PeerView], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> in
                    let unreadItems: [UnreadMessageCountsItem] = peerViews.map { .peer(id: $0.peerId, handleThreads: peerViewMainPeer($0).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true) }
                    let unreadMapped: Signal<([PeerView], [PeerId: UnreadSearchBadge]), NoError> = context.account.postbox.unreadMessageCountsView(items: unreadItems) |> map { values -> ([PeerView], [PeerId: UnreadSearchBadge]) in
                        var unread: [PeerId: UnreadSearchBadge] = [:]
                        for peerView in peerViews {
                            let isMuted = peerView.isMuted
                            let unreadCount = values.count(for: .peer(id: peerView.peerId, handleThreads: peerViewMainPeer(peerView).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true))
                            if let unreadCount = unreadCount, unreadCount > 0 {
                                unread[peerView.peerId] = isMuted ? .muted(unreadCount) : .unmuted(unreadCount)
                            }
                        }
                        return (peerViews, unread)
                    }
                    return unreadMapped |> mapToSignal { peerViews, unread -> Signal<([PeerView], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> in
                        let statsSignal = context.engine.data.subscribe(
                            EngineDataMap(
                                peerViews.map { $0.peerId }.map(TelegramEngine.EngineData.Item.Peer.StoryStats.init(id:))
                            )
                        )
                        return statsSignal |> map { stats in
                            (peerViews, unread, stats)
                        }
                    }
                }
                let recently: Signal<([PeerView], [PeerId: UnreadSearchBadge], EngineDataMap<TelegramEngine.EngineData.Item.Peer.StoryStats>.Result), NoError> = recentWithStats |> deliverOnPrepareQueue

                let topRaw: Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]), NoError> = context.engine.peers.recentPeers() |> mapToSignal { recent -> Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]), NoError> in
                    switch recent {
                    case .disabled:
                        return .single(([], [:], [:]))
                    case let .peers(peers):
                        let viewsSignal: Signal<[PeerView], NoError> = combineLatest(peers.map { context.account.postbox.peerView(id: $0.id) })
                        return viewsSignal |> mapToSignal { peerViews -> Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]), NoError> in
                            let unreadItems: [UnreadMessageCountsItem] = peerViews.map { .peer(id: $0.peerId, handleThreads: peerViewMainPeer($0).map { TelegramUtilsHooks.shared.peerIsForum($0) } == true) }
                            return context.account.postbox.unreadMessageCountsView(items: unreadItems) |> map { values -> ([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]) in
                                var peers: [Peer] = []
                                var unread: [PeerId: UnreadSearchBadge] = [:]
                                var online: [PeerId: Bool] = [:]
                                for peerView in peerViews {
                                    if let peer = peerViewMainPeer(peerView) {
                                        var isActive: Bool = false
                                        if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence {
                                            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
                                            (_, isActive, _) = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(timestamp))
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
                }
                let top: Signal<([Peer], [PeerId: UnreadSearchBadge], [PeerId: Bool]), NoError> = topRaw |> deliverOnPrepareQueue

                let combinedRecent = combineLatest(queue: prepareQueue, context.account.postbox.loadedPeerWithId(context.peerId), top, recently, statePromise)
                return combinedRecent |> map { user, top, recent, state -> ([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?) in
                    var entries:[ChatListSearchEntry] = []
                    var i:Int = 0
                    var ids:[PeerId:PeerId] = [:]

                    ids[context.peerId] = context.peerId
                    
                    
                    entries.append(ChatListSearchEntry.topPeers(i, articlesEnabled: false, unreadArticles: 0, selfPeer: user, peers: top.0, unread: top.1, online: top.2))
                    
                    if recent.0.count > 0 {
                        entries.append(.separator(text: L.search.separatorRecent, index: i, state: .clear))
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
                    
                    return (entries.sorted(by: <), false, true, nil, nil, nil)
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
        typealias SearchOutput = ([ChatListSearchEntry], Bool, Bool, SearchMessagesState?, SearchMessagesResult?, SearchScope?)
        let searchItems: Signal<(SearchOutput, SearchScope, Int), NoError> = combineLatest(viewOnStageSignal, loomInput) |> mapToSignal { _, input in
            searchItemsForInput(input.scope.tags ?? .init(messageTags: nil, peerTag: nil), input.scope.query, input.scope.approvedGlobalPostQuery, input.forumIcon, .single(input.scope.messagesSource))
            |> map { ($0, input.scope, input.revision) }
        }

        let transition = combineLatest(queue: prepareQueue, searchItems, appearanceSignal, context.globalPeerHandler.get() |> distinctUntilChanged, HiddenChatsContext.context(for: context.account).visibility) |> map { value, appearance, location, visibility -> SearchRenderUpdate in
            let entries = filterHiddenSearchEntries(value.0.0, visibility: visibility, query: value.1.query)
            let location = value.0.2 ? nil : location
            let results = ChatListSearchLoomResults.prepare(entries, context: arguments.context, target: arguments.target, appearance: appearance)
            return SearchRenderUpdate(results: results, loading: value.0.1, location: location, messageState: value.0.3, messageResult: value.0.4, scope: value.1, revision: value.2)
        } |> deliverOnMainQueue

        disposable.set(transition.start(next: { [weak self] update in
            guard let self else { return }
            let loading = update.loading
            let location = update.location
            let searchMessagesState = update.messageState
            let searchMessagesResult = update.messageResult
            let scope = update.scope
            let loomSearch = self.loomSearch
            guard update.revision == self.revision, scope == self.searchScope else { return }
            self.resultsScope = scope
            self.isLoading.set(.single(loading))
            let previousPage = self.currentMessagesSearchState
            if let searchMessagesResult, let searchMessagesState {
                self.currentMessagesSearchState = (searchMessagesResult, searchMessagesState)
            } else {
                self.currentMessagesSearchState = nil
            }
            let canPage = !self.target.isForum && searchMessagesState != nil && searchMessagesResult?.completed == false
            loomSearch.onNearEnd = canPage ? { [weak self] in self?.pageLoomSearch() } : nil
            loomSearch.apply(update.results, location: location, scrollToTop: self.scrollupOnNextTransition, keepSelection: self.searchTags?.listType != nil)
            if !update.results.allSatisfy({ $0.key == "loading" }) {
                self.awaitingRows = false
                if self.pendingReturn {
                    self.pendingReturn = false
                    self.openKeyboardSelection(loomSearch)
                }
            }
            if canPage && (previousPage?.1 != searchMessagesState || previousPage?.0.completed != false) {
                loomSearch.scheduleVisibilityCheck()
            }
            self.scrollupOnNextTransition = false
            self.readyOnce()
        }))
    }

    private func pageLoomSearch() {
        guard loomSearch.isInteractive, hasResultsForScope, !target.isForum, pendingPage == nil,
              let (result, cursor) = currentMessagesSearchState, !result.completed,
              requestedPage != cursor else { return }
        lastPageRequest += 1
        pendingPage = lastPageRequest
        requestedPage = cursor
        searchMessagesState.set(.init(scope: searchScope, messages: .init(result: result, state: cursor), pageRequest: lastPageRequest))
    }

    private func installLoomKeys(from old: Window?, to new: Window?) {
        old?.removeAllHandlers(for: self)
        guard let new else { return }
        func arrow(_ direction: Int) -> (NSEvent) -> KeyHandlerResult {
            return { [weak self] event in
                guard let self, case let results = self.loomSearch, results.isInteractive,
                      event.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty,
                      self.highlightEnabled, self.searchFieldIsFirstResponder else { return .rejected }
                if self.hasResultsForScope { results.moveHighlight(direction) }
                return .invoked
            }
        }
        new.set(handler: arrow(-1), with: self, for: .UpArrow, priority: .modal)
        new.set(handler: arrow(1), with: self, for: .DownArrow, priority: .modal)
        new.set(handler: { [weak self] event in
            guard let self, case let results = self.loomSearch, results.isInteractive, self.searchFieldIsFirstResponder,
                  event.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty else { return .rejected }
            guard self.hasResultsForScope, !self.awaitingRows else {
                self.pendingReturn = true
                return .invoked
            }
            if self.marked, results.keyboardSelection(first: false) == nil { return .rejected }
            self.openKeyboardSelection(results)
            return .invoked
        }, with: self, for: .Return, priority: .modal)
    }

    func openKeyboardSelection() {
        openKeyboardSelection(loomSearch)
    }

    private func openKeyboardSelection(_ results: ChatListSearchLoomResults) {
        guard let placement = results.keyboardSelection(first: !marked) else { return }
        handleLoomResult("open", key: placement.key, token: placement.token, detail: "", forceClose: true)
    }

    private var searchFieldIsFirstResponder: Bool {
        if let field = owningSearchField {
            return field.state == .Focus && (loomSearch.currentWindow ?? window)?.firstResponder === field.input
        }
        return window?.firstResponder is SearchTextField
    }

    func moveLoomSearchSelection(_ direction: Int, wraps: Bool) {
        guard case let results = loomSearch, results.isInteractive, hasResultsForScope,
              let placement = results.keyboardSelection(direction: direction, wraps: wraps) else { return }
        handleLoomResult("open", key: placement.key, token: placement.token, detail: "")
        results.menuView?.revealWhenReady(id: placement.key, flash: false)
    }

    private func handleLoomResult(_ action: String, key: String, token: Int, detail: String, forceClose: Bool = false) {
        guard case let results = loomSearch, hasResultsForScope, let row = results.current(key, token: token) else { return }
        let valid = results.activation(key, token: token)
        let event = results.menuView?.menuEvent ?? NSApp.currentEvent

        switch action {
        case "open":
            guard row.selectable else { return }
            if case let .foundStories(state, _, _) = row.entry {
                arguments.openStorySearch(state)
                return
            }
            guard searchSelectionWillChange(row.entry, byClick: true) else { return }
            results.select(key)
            activateSearchEntry(row.entry, forceClose: forceClose)
        case "separator":
            guard case let .separator(_, _, state) = row.entry, state != .none else { return }
            if case .dropdown = state {
                showLoomSearchMenu(searchEntryMenuItems(row.entry, arguments: arguments, initialSize: atomicSize.with { $0 }), event: event, valid: valid)
            } else {
                activateSearchEntry(row.entry, forceClose: false)
            }
        case "control":
            switch row.entry {
            case let .localPeer(rendered, _, _, _, _, add, _) where add:
                if let peer = rendered.peer { arguments.setPeerAsTag(peer) }
            case let .recentlySearch(rendered, _, secret, _, _, _, _, remove, _, _) where remove:
                arguments.removeRecentPeerId(secret?.peerId ?? rendered.peerId)
            default: break
            }
        case "miniApp", "story", "menu":
            if action == "miniApp" {
                openSearchMiniApp(row.entry, arguments: arguments)
            } else if action == "story" {
                guard let peer = row.entry.searchPeer else { return }
                arguments.openStory(results.storyIndex(peerId: peer.id, key: key, token: token))
            } else {
                showLoomSearchMenu(searchEntryMenuItems(row.entry, arguments: arguments, initialSize: atomicSize.with { $0 }), event: event, valid: valid)
            }
        case "popular", "popularMenu":
            guard case let .topPeers(_, _, _, selfPeer, peers, unread, online) = row.entry,
                  let rawId = Int64(detail),
                  let peer = ([selfPeer] + peers).first(where: { $0.id.toInt64() == rawId }) else { return }
            let saved = peer.id == selfPeer.id
            if action == "popular" {
                arguments.openTopPeer(saved ? .savedMessages(peer) : .peer(peer, unread[peer.id], online[peer.id] == true))
            } else {
                let type: PopularItemType = saved ? .savedMessages(peer) : .peer(peer, unread[peer.id], online[peer.id] == true)
                showLoomSearchMenu(popularPeerMenuItems(for: type, context: context), event: event, valid: valid)
            }
        case "ad":
            if let ad = row.ad {
                let menu = searchSponsoredMenu(ad, context: context, removeAd: arguments.removeAd)
                showLoomSearchMenu(.single(menu.items.compactMap { $0 as? ContextMenuItem }), event: event, valid: valid)
            }
        case "approve":
            guard case let .emptyList(.globalPosts, postState, _, query) = row.entry, !query.isEmpty else { return }
            approveLoomSearch(query: query, postState: postState, valid: valid)
        case "disclaimer":
            alert(for: context.window, header: L.bot.grossingDisclaimerAlertHeader, info: L.bot.grossingDisclaimerAlertText, ok: L.bot.grossingDisclaimerAlertOk)
        default: break
        }
    }

    private func approveLoomSearch(query: String, postState: TelegramGlobalPostSearchState?, valid: @escaping () -> Bool) {
        guard let postState else {
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .settings, false, nil, nil))
            return
        }
        if postState.remainingFreeSearches > 0 {
            arguments.approveGlobalSearch(query, nil)
            return
        }
        let price = postState.price
        let context = self.context
        let balance = context.starsContext.state |> take(1) |> deliverOnMainQueue
        _ = balance.startStandalone(next: { [weak self] state in
            if let state, state.balance.value >= price.value {
                guard valid() else { return }
                self?.arguments.approveGlobalSearch(query, price)
            } else {
                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, "global_search", price.value, nil))
            }
        })
    }

    private func showLoomSearchMenu(_ signal: Signal<[ContextMenuItem], NoError>, event: NSEvent?, valid: @escaping () -> Bool) {
        searchMenu.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] items in
            guard valid(), !items.isEmpty, let self, let view = self.loomSearch.menuView else { return }
            let event = event.flatMap { $0.window === view.window ? $0 : nil } ?? view.window.flatMap { window in
                NSEvent.mouseEvent(with: .rightMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            guard let event else { return }
            func guardActions(_ items: [ContextMenuItem]) {
                for item in items {
                    if let handler = item.handler {
                        item.handler = { if valid() { handler() } }
                    }
                    if let submenu = item.submenu as? ContextMenu { guardActions(submenu.items.compactMap { $0 as? ContextMenuItem }) }
                }
            }
            guardActions(items)
            self.loomSearch.showMenu(items, event: event)
        }))
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        loomSearch.bottomInset = insets.bottom
    }
    
    public override func initializer() -> NSView {
        let view = loomSearch.hostView
        view.frame = initializationRect
        return view
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLoading.set(.single(false))
        loomSearch.onStage = false
        pendingReturn = false
        searchMenu.set(nil)
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        loomSearch.onStage = true
    }
    
    public func updateHighlightEvents(_ hasChat: Bool) {
        highlightEnabled = !hasChat
        if hasChat { loomSearch.clearHighlight() }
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
        searchMenu.dispose()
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
        self.loomSearch = ChatListSearchLoomResults(context: context)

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
            self.reviseLoomInput(keepApproval: true)
            self.approvedGlobalPostQueryState.set(self.approvedGlobalPostQuery)
        }
        
        self.arguments = SearchControllerArguments(context: context, target: target, removeRecentPeerId: { peerId in
            _ = context.engine.peers.removeRecentlySearchedPeer(peerId: peerId).start()
        }, clearRecent: {
            verifyAlert_button(for: context.window, information: L.search.confirmClearHistory, successHandler: { _ in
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
            AppActions.perform(.chatShowStories, context, (false, index, true))
        }, openStorySearch: { [weak self] state in
            if let query = self?.query {
                if let controller = AppActions.perform(.featureMakeStoryFoundListController, context, (.hashtag(self?.searchTags?.peerTag, query), theme, self?.globalStorySearchContext, nil)) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            }
        }, toggleMessageSourceValue: { [weak self] value in
            guard let self else { return }
            let changed = self.messagesSource != value
            self.messagesSource = value
            if changed { self.reviseLoomInput() }
            self.messagesSourceValue.set(value)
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
                    showModalText(for: window, text: L.globalSearch.payAlertStarsSpent(L.star.listItemCount(Int(stars.value))))
                }
            }
            
        })
        
        setPeerAsTag = { [weak self] peer in
            self?.setPeerAsTag?(peer)
        }
        
        globalDisposable.set((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] peerId in
            if peerId == nil {
                self?.loomSearch.clearSelection()
            }
        }))
        
        self.globalTagsValue.set(tags)
        reviseLoomInput()
    }
    
    private var scrollupOnNextTransition: Bool = false
    private var currentMessagesSearchState: (SearchMessagesResult, SearchMessagesState)?

    func updateForumTopicIcon(_ fileId: Int64?) {
        scrollupOnNextTransition = true
        if selectedForumIcon != fileId {
            selectedForumIcon = fileId
            reviseLoomInput()
        }
        forumTopicIconId.set(fileId)
    }

    public func request(with query:String?) -> Void {
        
        let prev = self.query
        if query == self.query {
            return
        }
        
        highlightEnabled = true
        marked = false
        
        self.query = query
        if prev == nil && query == "" {
        } else {
            self.scrollupOnNextTransition = true
        }
        
        
        updateGlobalStorySearch()
        reviseLoomInput()

        if let query = query, !query.isEmpty {
            searchQuery.set(query)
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
        loomSearch.scrollToTop()
    }
    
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
    
    private func activateSearchEntry(_ entry: ChatListSearchEntry, forceClose: Bool) {
        var peer:Peer?
        var peerId:PeerId?
        var messageId:MessageId?
        var message: Message?
        var isGlobal = false
        let context = self.context
        var id: UIChatListEntryId?
        var resultKind: AnalyticsEvents.SearchResultSelectResultKind?
        var isMessage = false
        var isRecentApp = false
        var adPeer: AdPeer?

        switch entry {
        case let .topic(item, _, _, _, _):
            id = .chatId(item.id, item.renderedPeer.peerId, -1)
            resultKind = .chat
        case .message:
            guard let item = makeSearchMessageRow(entry, arguments: arguments, initialSize: atomicSize.with { $0 }) else { return }
            isMessage = true
            resultKind = self.analyticsMessageResultKind
            peer = item.peer
            messageId = item.message?.id
            message = item.message
            peerId = item.peerId
            id = item.entryId
            if let message = item.message {
                context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
            }
        case .localPeer, .recentlySearch, .globalPeer, .savedMessages:
            switch entry {
            case let .globalPeer(_, _, _, ad):
                adPeer = ad
            case let .recentlySearch(_, _, _, _, _, _, _, _, _, recentApp):
                isRecentApp = recentApp
            default:
                break
            }
            peer = entry.searchPeer
            if peer != nil {
                switch entry.stableId {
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
            if let peer = peer {
                if case .savedMessages = target {
                    id = .chatId(.chatList(peer.id), peer.id, -1)
                } else if TelegramUtilsHooks.shared.peerIsForum(peer) {
                    id = .forum(peer.id)
                } else if let peerId = peerId {
                    id = .chatId(.chatList(peerId), peerId, -1)
                }
            }
        case let .separator(_, index, state):
            if index == -1 {
                switch state {
                case .short:
                    self.isChannelsRevealed.set(true)
                case .all:
                    self.isChannelsRevealed.set(false)
                default:
                    break
                }
            } else if index == 10000 {
                switch state {
                case .short:
                    self.isRevealed.set(true)
                case .all:
                    self.isRevealed.set(false)
                default:
                    break
                }
            } else if index == 15000 {
                if case let .custom(_, .showPublicPosts(cached)) = state {
                    let query = self.query ?? ""
                    context.bindings.globalSearch(query, nil, self.hasResultsForScope ? cached : nil)
                }
            } else if index == 20000 {
                if case let .custom(_, .showAsMessages(onlyMy)) = state {
                    let query = (self.query ?? "").replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
                    AppActions.perform(.chatShowHashtagSearchMessages, context, (context.bindings.rootNavigation(), query, onlyMy, self.hasResultsForScope ? self.currentMessagesSearchState : nil))
                }
            } else {
                switch state {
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
        case .topPeers:
            peerId = context.peerId
            id = .chatId(.chatList(context.peerId), context.peerId, -1)
            resultKind = .recent
        default:
            break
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
            let link = AppActions.perform(.chatListInApp, context, (query, peerId, { _, _, _, _ in })) ?? .other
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
        if let peerId, !isMessage {
            recently = context.engine.peers.addRecentlySearchedPeer(peerId: peerId)
        } else {
            recently = .single(Void())
        }
        
        _ = combineLatest(storedPeer, recently).start()
        
        highlightEnabled = false
        loomSearch.clearHighlight()
        
        marked = true
        
       
        
        let hasScope = searchTags?.listType != nil
        let close = forceClose || (messageId == nil && !isGlobal && !hasScope)

        if let message, let tags = self.searchTags, tags.publicPosts || tags.myMessages {
            let query = (self.query ?? "").replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
            if AppActions.perform(.chatFocusHashtagSearchMessage, context, (context.bindings.rootNavigation().controller, query, tags.myMessages, message)) == true {
                return
            }
        }
     
        if let peerId, let tags = self.searchTags, tags.listType == .bots {
            if entry.searchPeer != nil, !isRecentApp {
                AppActions.perform(.chatListPushPeerInfo, context, (context.bindings.rootNavigation(), peerId))
                return
            }
        }
        
        if let adPeer {
            context.engine.messages.markAdAction(opaqueId: adPeer.opaqueId, media: false, fullscreen: false)
        }
        
        if let id = id {
            self.open(id, messageId, close)
        }
    }

    private func searchSelectionWillChange(_ entry: ChatListSearchEntry, byClick: Bool) -> Bool {
        var peer: Peer? = nil
        switch entry {
        case .message:
            peer = makeSearchMessageRow(entry, arguments: arguments, initialSize: atomicSize.with { $0 })?.peer
        case let .separator(_, _, state):
            if byClick {
                switch state {
                case .none:
                    return false
                default:
                    return true
                }
            } else {
                return false
            }
        default:
            peer = entry.searchPeer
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
        
        switch entry {
        case .emptySearch, .loadingPlaceholder:
            return false
        default:
            return true
        }
    }
    
    public override var supportSwipes: Bool {
        return !loomSearch.isPointerOverPopular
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
