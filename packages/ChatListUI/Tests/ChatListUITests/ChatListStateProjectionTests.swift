import XCTest
import LoomUI; import Colors
import TelegramTheme
@testable import InAppSettings
import TelegramCore
@testable import ChatListUI

final class ChatListStateProjectionTests: ChatListTestCase {
    func testProjectionTracksOnlyObservedFieldsAndActivities() {
        let state = PeerListState(proxySettings: .defaultSettings, connectionStatus: .online(proxyAddress: nil), splitState: .dual, searchState: .None, peer: nil, forumPeer: nil, mode: .plain, activities: .init(activities: [:]), appear: .normal, controllerAppear: .normal, hiddenItems: .init(archive: .normal, generalTopic: nil, promo: []), selectedForum: nil, stories: nil, isContacts: false, filterData: FilterData(requestTimestamp: 10), presentation: theme)
        var ignored = state
        ignored.connectionStatus = .waitingForNetwork; ignored.searchQuery = "q"; ignored.searchState = .Focus
        ignored.hasDownloads = true; ignored.isContacts = true
        ignored.filterData = FilterData(filter: state.filterData.filter, tabs: state.filterData.tabs, sidebar: true, showTags: state.filterData.showTags, request: .Initial(100, nil), badges: .init(all: .init(filter: .allChats, count: 42, hasUnmutedUnread: true), filters: []), requestTimestamp: state.filterData.requestTimestamp, isTop: false)
        XCTAssertNotEqual(state, ignored); XCTAssertEqual(ChatListStateProjection(state), ChatListStateProjection(ignored))

        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))
        var voice = state; voice.activities = .init(activities: [PeerActivitySpace(peerId: peerId, category: .voiceChat): []])
        XCTAssertEqual(ChatListStateProjection(state), ChatListStateProjection(voice))

        let mutators: [(inout PeerListState) -> Void] = [
            { $0.appear = .short }, { $0.splitState = .single }, { $0.filterData = FilterData(showTags: true, requestTimestamp: 10) },
            { $0.filterData = FilterData(requestTimestamp: 11) }, { $0.controllerAppear = .short },
            { $0.activities = .init(activities: [PeerActivitySpace(peerId: peerId, category: .global): []]) },
        ]
        for mutate in mutators { var copy = state; mutate(&copy); XCTAssertNotEqual(ChatListStateProjection(state), ChatListStateProjection(copy)) }
    }
}
