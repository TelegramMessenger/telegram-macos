import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListSearchScopeTests: XCTestCase {
    func testSearchTagsScopeLocationAndTargetFlags() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let communityId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(99))
        let scopeCases: [(SearchTags, SearchControllerMessaagesSourceValue, Int64?, TelegramSearchPeersScope)] = [
            (.init(messageTags: nil, peerTag: nil, listType: .channels), .privateChats, nil, .channels),
            (.init(messageTags: nil, peerTag: nil, listType: .bots), .groupChats, nil, .everywhere),
            (.init(messageTags: nil, peerTag: nil, listType: .globalPosts), .allChats, 15, .globalPosts(allowPaidStars: 15)),
            (.init(messageTags: nil, peerTag: nil, listType: nil), .allChats, nil, .everywhere),
            (.init(messageTags: nil, peerTag: nil, listType: nil), .privateChats, nil, .privateChats),
            (.init(messageTags: nil, peerTag: nil, listType: nil), .groupChats, nil, .groups),
            (.init(messageTags: nil, peerTag: nil, listType: nil), .channels, nil, .channels),
        ]
        for (tags, source, stars, expected) in scopeCases {
            XCTAssertEqual(tags.scope(source, allowPaidStars: stars), expected)
        }
        let peerTags = SearchTags(messageTags: .photoOrVideo, peerTag: peerId)
        XCTAssertFalse(peerTags.isEmpty)
        XCTAssertEqual(peerTags.location(.allChats, communityId: communityId), .peer(peerId: peerId, fromId: nil, tags: .photoOrVideo, reactions: nil, threadId: nil, minDate: nil, maxDate: nil))
        let generalTags = SearchTags(messageTags: nil, peerTag: nil, listType: .channels)
        XCTAssertTrue(generalTags.isEmpty)
        let generalLocation = generalTags.location(.privateChats, communityId: communityId)
        XCTAssertEqual(generalLocation, .general(scope: .channels, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: communityId))
        XCTAssertEqual(generalLocation.withUpdatedSouce(.groupChats), .general(scope: .groups, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: communityId))
        XCTAssertEqual(peerTags.location(.allChats).withUpdatedSouce(.channels), peerTags.location(.allChats))
        XCTAssertTrue(SearchTags(messageTags: nil, peerTag: nil).location(.allChats).usesMessagesSource)
        XCTAssertTrue(SearchMessagesLocation.general(scope: .everywhere, groupId: Namespaces.PeerGroup.archive, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil).usesMessagesSource)
        XCTAssertFalse(generalLocation.usesMessagesSource)
        XCTAssertFalse(peerTags.location(.allChats).usesMessagesSource)
        XCTAssertFalse(SearchMessagesLocation.sentMedia(tags: nil).usesMessagesSource)

        let targetCases: [(SearchControllerTarget, Bool)] = [
            (.common(.root), false), (.common(Namespaces.PeerGroup.archive), false),
            (.forum(communityId), true), (.savedMessages(communityId), true), (.community(communityId), false),
        ]
        for (target, isForum) in targetCases {
            XCTAssertEqual(target.isForum, isForum)
        }

        XCTAssertEqual(SearchControllerMessaagesSourceValue(id: SearchControllerMessaagesSourceValue.channels.id), .channels)
        XCTAssertNil(SearchControllerMessaagesSourceValue(id: "everything"))
    }

    func testThePageFollowsTheTypedTextAndTheTab() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(99))
        let chats = SearchTags(messageTags: nil, peerTag: nil), photos = SearchTags(messageTags: .photoOrVideo, peerTag: nil)
        func list(_ type: SearchTags.ListType) -> SearchTags { .init(messageTags: nil, peerTag: nil, listType: type) }
        let all: AppSearchOptions = [.chats, .messages], home = SearchControllerTarget.common(.root)
        let cases: [(SearchTags?, SearchControllerTarget, AppSearchOptions, Int64?, empty: SearchPage, typed: SearchPage)] = [
            (nil, home, all, nil, .recent, .results),
            (chats, home, all, nil, .recent, .results),
            (chats, home, .messages, nil, .nothing, .results),
            (list(.channels), home, all, nil, .channels, .results),
            (list(.bots), home, all, nil, .bots, .results),
            (list(.globalPosts), home, all, nil, .posts, .posts),
            (photos, home, all, nil, .results, .results),
            (chats, .common(Namespaces.PeerGroup.archive), all, nil, .nothing, .results),
            (chats, .savedMessages(peerId), all, nil, .nothing, .results),
            (chats, .community(peerId), all, nil, .target, .results),
            (chats, .forum(peerId), all, nil, .target, .results),
            (chats, .forum(peerId), all, 7, .topics, .topics),
        ]
        for (index, (tags, target, options, icon, empty, typed)) in cases.enumerated() {
            for (query, page) in [("", empty), ("lab", typed), ("#lab", typed)] {
                let scope = SearchScope(query: query, tags: tags, approvedGlobalPostQuery: nil, messagesSource: .allChats)
                XCTAssertEqual(SearchPage(scope, target: target, options: options, forumIcon: icon), page, "\(index) \(query)")
            }
        }
    }

    func testOnlyResultsKeepTheRowsOfEarlierResults() {
        let pages: [SearchPage] = [.results, .recent, .bots, .channels, .posts, .topics, .target, .nothing]
        for shown in pages {
            XCTAssertEqual(pages.filter { $0.keepsRows(of: shown) }, shown == .results ? [.results] : [])
        }
        XCTAssertFalse(pages.contains { $0.keepsRows(of: nil) })
    }

    func testSearchPagesWhileTheServerHasMoreResultsWhateverTheTarget() {
        XCTAssertTrue(canPageSearch(hasCursor: true, completed: false))
        XCTAssertFalse(canPageSearch(hasCursor: true, completed: true))
        XCTAssertFalse(canPageSearch(hasCursor: false, completed: false))
    }
}
