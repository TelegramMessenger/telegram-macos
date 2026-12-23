import InputDataUI
import XCTest
import Postbox
import TelegramCore
import TelegramTheme
@testable import ChatListUI

final class SearchControllerEntriesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testSearchResultsBindTheirRowContentToTheScreen() {
        let host: Any.Type = ChatListSearchLoomResults.self
        XCTAssertTrue(host is LoomScreenLibrary.Type)
    }

    func testSearchTagsScopeLocationAndTargetFlags() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let communityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(99))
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

        let targetCases: [(SearchControllerTarget, Bool, Bool)] = [
            (.common(.root), true, false), (.common(Namespaces.PeerGroup.archive), true, false),
            (.forum(communityId), false, true), (.savedMessages(communityId), false, true), (.community(communityId), false, false),
        ]
        for (target, isCommon, isForum) in targetCases {
            XCTAssertEqual(target.isCommon, isCommon)
            XCTAssertEqual(target.isForum, isForum)
        }

        XCTAssertEqual(SearchControllerMessaagesSourceValue(id: SearchControllerMessaagesSourceValue.channels.id), .channels)
        XCTAssertNil(SearchControllerMessaagesSourceValue(id: "everything"))
    }
}
