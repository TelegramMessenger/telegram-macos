import Foundation
import LoomCore; import LoomUI; import PlatformServices
import Postbox
import TelegramCore
import InAppSettings; import InputDataUI
import TelegramTheme
import TelegramUtils

public struct PeerListHiddenItems : Equatable {
    public var archive: ItemHideStatus
    public var generalTopic: ItemHideStatus?
    public var promo: Set<PeerId>

    public static var `default`: PeerListHiddenItems {
        return PeerListHiddenItems(archive: FastSettings.archiveStatus, generalTopic: nil, promo: Set())
    }
}

public struct PeerListState : Equatable {

    public enum SelectedSearchTag : Int32 {
        case hashtagThisChat = -7
        case hashtagMyMessages = -6
        case hashtagPublicPosts = -5
        case chats = -4
        case downloads = -3
        case channels = -2
        case apps = -1
        case globalPosts = 0
        case photos = 256
        case videos = 512
        case links = 8
        case music = 4
        case voice = 16
        case gif = 128
        case files = 2

        private var scope: ChatListSlots { ChatListShell.scopes[rawValue] ?? ChatListSlots() }

        public func searchTags(_ peerTag: PeerId?, hashtag: Hashtag?) -> SearchTags {
            let rule = scope
            return SearchTags(messageTags: messageTags, peerTag: rule["peer"] ? peerTag : rule["thisChat"] ? hashtag?.peer?.id : nil,
                              listType: SearchTags.ListType(rawValue: rule.text("list")), text: rule["hashtag"] ? hashtag?.text : nil,
                              publicPosts: rule["public"], myMessages: rule["mine"])
        }

        public var searchOptions: AppSearchOptions { AppSearchOptions(rawValue: UInt32(scope.number("options"))) }
        public var messageTags: MessageTags? { rawValue > 0 ? MessageTags(rawValue: UInt32(rawValue)) : nil }
    }

    public typealias ContactsSort = InAppSettings.ContactsSort

    public enum AppearMode : Equatable {
        case normal
        case short
    }

    public struct InputActivities : Equatable {
        public struct Activity : Equatable {
            public let peer: PeerEquatable
            public let activity: PeerInputActivity
            public init(_ peer: Peer, _ activity: PeerInputActivity) {
                self.peer = PeerEquatable(peer)
                self.activity = activity
            }
        }
        public var activities: [PeerActivitySpace: [Activity]]
    }
    public struct ForumData : Equatable {
        public static func == (lhs: PeerListState.ForumData, rhs: PeerListState.ForumData) -> Bool {
            guard lhs.peer == rhs.peer, lhs.online == rhs.online else { return false }
            guard let cached = lhs.peerView.cachedData else { return rhs.peerView.cachedData == nil }
            return rhs.peerView.cachedData.map { cached.isEqual(to: $0) } ?? false
        }

        public var peer: TelegramChannel
        public var peerView: PeerView
        public var online: Int32

    }

    public var proxySettings: ProxySettings
    public var connectionStatus: ConnectionStatus
    public var splitState: SplitViewState
    public var searchState: SearchFieldState = .None
    public var searchQuery: String = ""
    public var peer: PeerEquatable?
    public var forumPeer: ForumData?
    public var mode: PeerListMode
    public var activities: InputActivities

    public var appear: AppearMode
    public var controllerAppear: AppearMode
    public var hiddenItems: PeerListHiddenItems
    public var selectedForum: PeerId?
    public var stories: EngineStorySubscriptions?
    public var isContacts: Bool
    public var filterData: FilterData
    public var presentation: TelegramPresentationTheme
    public var hasOpenMiniApps: Bool = false

    public var contactsSort: ContactsSort = FastSettings.contactsSort

    public var selectedTag: SelectedSearchTag = .chats
    public var peerTag: EnginePeer? = nil

    public var hasDownloads = false

    public struct Hashtag : Equatable {
        public var mode: SelectedSearchTag
        public var peer: EnginePeer?
        public var text: String
    }

    public var hashtag: Hashtag?

    mutating func clearSearchTags() {
        selectedTag = .chats
        peerTag = nil
        hashtag = nil
    }

    public static func initialize(_ isContacts: Bool) -> PeerListState {
        return .init(proxySettings: .defaultSettings, connectionStatus: .waitingForNetwork, splitState: .dual, searchState: .None, peer: nil, forumPeer: nil, mode: .plain, activities: .init(activities: [:]), appear: .normal, controllerAppear: .normal, hiddenItems: .default, selectedForum: nil, stories: nil, isContacts: isContacts, filterData: FilterData(), presentation: theme)

    }
}

public enum PeerListMode : Equatable {
    case plain
    case folder(EngineChatList.Group)
    case filter(Int32)
    case forum(PeerId, Bool, Bool)
    case savedMessagesChats(peerId: PeerId)
    case community(PeerId)

    public var isCommunity: Bool { communityId != nil }
    public var communityId: PeerId? {
        if case let .community(id) = self { return id }
        return nil
    }

    public var isForumLike: Bool { isForum || isSavedMessages }
    public var isPlain: Bool { self == .plain || isForumLike || groupId == .archive }

    public var groupId: EngineChatList.Group {
        if case let .folder(group) = self { return group }
        return .root
    }

    public var isSavedMessages: Bool {
        if case .savedMessagesChats = self { return true }
        return false
    }

    public var isForum: Bool {
        if case .forum = self { return true }
        return false
    }

    public var isFullForum: Bool {
        if case .forum(_, true, _) = self { return true }
        return false
    }

    public var location: ChatListControllerLocation {
        switch self {
        case .plain:
            return .chatList(groupId: .root)
        case let .folder(group):
            return .chatList(groupId: group._asGroup())
        case let .forum(peerId, _, _):
            return .forum(peerId: peerId)
        case let .filter(filterId):
            return .chatList(groupId: .group(filterId))
        case let .savedMessagesChats(peerId):
            return .savedMessagesChats(peerId: peerId)
        case .community:
            return .chatList(groupId: .root)
        }
    }
}

func peersListNavigationBarLeftPosition(sidebar: Bool, isFilterEmpty: Bool, mode: PeerListMode, splitState: SplitViewState) -> CGFloat {
    if sidebar && !isFilterEmpty { return 0 }
    if case .forum = mode { return 0 }
    return splitState != .minimisize ? windowControlsInset() : 0
}

func mergePeerListInputActivities(current: PeerListState.InputActivities?, next activities: [PeerActivitySpace: [PeerListState.InputActivities.Activity]]) -> PeerListState.InputActivities? {
    return (current?.activities ?? [:]) != activities ? .init(activities: activities) : current
}
