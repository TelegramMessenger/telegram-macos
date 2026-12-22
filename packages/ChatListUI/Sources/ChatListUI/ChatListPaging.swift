import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import InAppSettings
import TelegramUtils

struct ChatListStateProjection: Equatable {
    struct Filter: Equatable {
        let filter: ChatListFilter
        let tabs: [ChatListFilter]
        let showTags: Bool
        let requestTimestamp: TimeInterval
    }
    let activities: PeerListState.InputActivities
    let appear: PeerListState.AppearMode
    let controllerAppear: PeerListState.AppearMode
    let forumPeer: PeerListState.ForumData?
    let hiddenItems: PeerListHiddenItems
    let mode: PeerListMode
    let selectedForum: PeerId?
    let splitState: SplitViewState
    let filterData: Filter

    init(_ state: PeerListState) {
        self.activities = PeerListState.InputActivities(activities: state.activities.activities.filter { space, _ in
            if case .voiceChat = space.category {
                return false
            }
            return true
        })
        self.appear = state.appear
        self.controllerAppear = state.controllerAppear
        self.forumPeer = state.forumPeer
        self.hiddenItems = state.hiddenItems
        self.mode = state.mode
        self.selectedForum = state.selectedForum
        self.splitState = state.splitState
        self.filterData = Filter(filter: state.filterData.filter, tabs: state.filterData.tabs, showTags: state.filterData.showTags, requestTimestamp: state.filterData.requestTimestamp)
    }
}

struct ChatListQuery: Equatable {
    let filter: ChatListFilter
    let request: ChatListIndexRequest
}

struct ChatListPagingSnapshot {
    let query: ChatListQuery
    let list: EngineChatList
}

public struct FilterData : Equatable {
    public private(set) var filter: ChatListFilter
    public private(set) var tabs: [ChatListFilter]
    public private(set) var sidebar: Bool
    public private(set) var showTags: Bool
    public private(set) var request: ChatListIndexRequest
    public private(set) var badges: ChatListFilterBadges
    public private(set) var requestTimestamp: TimeInterval
    public var isTop: Bool
    public init(filter: ChatListFilter = .allChats, tabs: [ChatListFilter] = [], sidebar: Bool = false, showTags: Bool = false, request: ChatListIndexRequest = .Initial(50, nil), badges: ChatListFilterBadges = .init(total: 0, filters: []), requestTimestamp: TimeInterval = ProcessInfo.processInfo.systemUptime, isTop: Bool = true) {
        self.filter = filter
        self.tabs = tabs
        self.sidebar = sidebar
        self.request = request
        self.badges = badges
        self.showTags = showTags
        self.requestTimestamp = requestTimestamp
        self.isTop = isTop
    }

    var query: ChatListQuery { ChatListQuery(filter: filter, request: request) }

    public var isEmpty: Bool {
        return self.tabs.isEmpty || (self.tabs.count == 1 && self.tabs[0] == .allChats)
    }

    public var isFirst: Bool {
        return self.tabs.firstIndex(of: filter) == 0
    }
    private func updating(_ edit: (inout FilterData) -> Void) -> FilterData {
        var copy = self
        edit(&copy)
        return copy
    }

    public func withUpdatedFilterId(_ filterId: Int32?) -> FilterData {
        withUpdatedFilter(tabs.first { $0.folderSharingId == filterId } ?? .allChats)
    }

    public func withUpdatedFilter(_ filter: ChatListFilter?) -> FilterData {
        updating { $0.filter = filter ?? tabs.first ?? .allChats }
    }

    public func withUpdatedTabs(_ tabs: [ChatListFilter]) -> FilterData { updating { $0.tabs = tabs } }
    public func withUpdatedSidebar(_ sidebar: Bool) -> FilterData { updating { $0.sidebar = sidebar } }
    public func withUpdatedShowTags(_ showTags: Bool) -> FilterData { updating { $0.showTags = showTags } }
    public func withUpdatedIsTop(_ isTop: Bool) -> FilterData { updating { $0.isTop = isTop } }
    public func withUpdatedBadges(_ badges: ChatListFilterBadges) -> FilterData { updating { $0.badges = badges } }

    public func withUpdatedRequest(_ request: ChatListIndexRequest, removeAnimation: Bool) -> FilterData {
        updating {
            $0.request = request
            if removeAnimation { $0.requestTimestamp = ProcessInfo.processInfo.systemUptime }
        }
    }

}

enum ChatListBannerKind: Equatable {
    case hiddenChatsAdd, auction, suspicious, crashReport, buyStars, customLink(Int), grace, setupBirthday, birthdays, frozen, simLimited, systemDeprecated, sharedFolderUpdated

    static let named: [String: Self] = [
        "hiddenChatsAdd": .hiddenChatsAdd, "auction": .auction, "suspicious": .suspicious, "crashReport": .crashReport,
        "buyStars": .buyStars, "grace": .grace, "setupBirthday": .setupBirthday, "birthdays": .birthdays,
        "simLimited": .simLimited, "frozen": .frozen, "systemDeprecated": .systemDeprecated, "sharedFolderUpdated": .sharedFolderUpdated
    ]
}

func selectChatListBanner(mode: PeerListMode, state: ChatListStateProjection, filter: ChatListFilter,
                          hasLater: Bool, hasSuspicious: Bool, hasCrashReport: Bool, suggestions: [ServerProvidedSuggestion],
                          hasMissingBalance: Bool, hasBirthdays: Bool, hasMyBirthday: Bool, freezeTime: Int32,
                          systemUnsupported: Bool, hasFolderUpdates: Bool, hasAuctionBids: Bool, isPrivateHidden: Bool,
                          hiddenAddHintDismissed: Bool, shell: ChatListShell = ChatListShell(),
                          empty: Bool = false, loading: Bool = false, agents: Bool = false, simLimited: Bool = false) -> ChatListBannerKind? {
    let link = suggestions.firstIndex { if case .link = $0 { return true }; return false }
    let banner = shell.listState(.record([
        "mode": .string(mode.shellMode), "plain": .bool(state.mode == .plain), "forum": .bool(state.forumPeer != nil),
        "single": .bool(state.splitState == .single), "mini": .bool(state.splitState == .minimisize),
        "all": .bool(filter == .allChats), "later": .bool(hasLater), "suspicious": .bool(hasSuspicious),
        "crash": .bool(hasCrashReport), "balance": .bool(hasMissingBalance), "stars": .bool(suggestions.contains(.starsSubscriptionLowBalance)),
        "link": .bool(link != nil), "grace": .bool(suggestions.contains(.gracePremium)), "setup": .bool(suggestions.contains(.setupBirthday)),
        "birthdays": .bool(hasBirthdays), "birthday": .bool(hasMyBirthday), "frozen": .bool(freezeTime != 0), "simLimited": .bool(simLimited),
        "unsupported": .bool(systemUnsupported), "updates": .bool(hasFolderUpdates), "bids": .bool(hasAuctionBids),
        "hidden": .bool(isPrivateHidden), "dismissed": .bool(hiddenAddHintDismissed),
        "empty": .bool(empty), "loading": .bool(loading), "agents": .bool(agents)
    ]))
    return banner == "customLink" ? link.map(ChatListBannerKind.customLink) : ChatListBannerKind.named[banner]
}

func filterAIChatsForWindow(_ aiChats: [ChatListAIChatItem], list: EngineChatList) -> [ChatListAIChatItem] {
    var lowerBound: ChatListIndex?
    var upperBound: ChatListIndex?
    if list.hasEarlier || list.hasLater {
        let indices: [ChatListIndex] = list.items.compactMap { if case let .chatList(index) = $0.index { return index }; return nil }
        guard !indices.isEmpty else { return [] }
        lowerBound = list.hasEarlier ? indices.min() : nil
        upperBound = list.hasLater ? indices.max() : nil
    }
    return aiChats.filter { item in
        let index = UIChatListEntry.aiChatIndex(item)
        if let lowerBound, index < lowerBound { return false }
        if let upperBound, upperBound < index { return false }
        return true
    }
}

func nextChatListPageRequest(direction: ScrollDirection, view: EngineChatList) -> (index: EngineChatList.Item.Index?, isTop: Bool) {
    switch direction {
    case .bottom:
        return view.hasEarlier ? (view.items.first?.index, false) : (nil, true)
    case .top:
        return view.hasLater ? (view.items.last?.index, false) : (nil, true)
    case .none:
        return (nil, true)
    }
}

func resolveChatListScrollTransition(ignoreFlags: Bool, layoutUpdated: Bool, requestTimestamp: TimeInterval, now: TimeInterval, initialAnimated: Bool, updateScroll: TableScrollState?, hasLater: Bool, isLoading: Bool, filterRequest: ChatListIndexRequest, currentScroll: inout TableScrollState?, appliedTopRequest: inout ChatListIndexRequest?) -> (animated: Bool, scrollToTop: Bool?) {
    if !ignoreFlags { currentScroll = nil }
    var animated = initialAnimated
    if requestTimestamp + 2 > now { animated = false }
    if layoutUpdated {
        currentScroll = .up(false)
        animated = false
    }
    let scrollToTop: Bool?
    if case let .up(animate)? = currentScroll {
        scrollToTop = animate
    } else if case let .up(animate)? = updateScroll, !hasLater, !isLoading, appliedTopRequest != filterRequest {
        appliedTopRequest = filterRequest
        scrollToTop = animate
    } else {
        scrollToTop = nil
    }
    if updateScroll == nil { appliedTopRequest = nil }
    return (animated, scrollToTop)
}
