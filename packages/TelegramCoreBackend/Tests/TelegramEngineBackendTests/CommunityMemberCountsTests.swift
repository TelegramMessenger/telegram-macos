import Postbox
import TelegramCore
import TelegramEngineBackend
import XCTest

final class CommunityMemberCountsTests: XCTestCase {
    func testOnlyGroupsThatNeedAnInviteShowAMemberCount() {
        let peers = [channel(1, .member), channel(2, .left), channel(3, .left, address: "public"), channel(4, .left), channel(5, .kicked), group(6)]
        let community = data([(1, false), (2, false), (3, false), (4, true), (5, false), (6, false), (7, false)])
        XCTAssertEqual(community.peerIdsShowingMemberCount(known(peers)), [id(2), id(5), group(6).id])
    }

    func testEachMemberCountIsRequestedOnce() {
        let requests = CommunityMemberCountRequests()
        let community = data([(1, false), (2, false)])
        XCTAssertEqual(requests.next(nil, peers: [:]), [])
        XCTAssertEqual(requests.next(community, peers: [:]), [])
        XCTAssertEqual(requests.next(community, peers: known([channel(1, .member), channel(2, .left)])), [id(2)])
        XCTAssertEqual(requests.next(community, peers: known([channel(1, .member), channel(2, .left)])), [])
        XCTAssertEqual(requests.next(community, peers: known([channel(1, .left), channel(2, .left)])), [id(1)])
    }

    private func id(_ value: Int64) -> PeerId {
        PeerId(namespace: value == 6 ? Namespaces.Peer.CloudGroup : Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value))
    }

    private func channel(_ value: Int64, _ status: TelegramChannelParticipationStatus, address: String? = nil) -> Peer {
        TelegramChannel(id: id(value), accessHash: nil, title: "Group", username: address, photo: [], creationDate: 0, version: 0, participationStatus: status, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(_ value: Int64) -> Peer {
        TelegramGroup(id: id(value), title: "Group", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func known(_ peers: [Peer]) -> [PeerId: EnginePeer] {
        Dictionary(uniqueKeysWithValues: peers.map { ($0.id, EnginePeer($0)) })
    }

    private func data(_ links: [(Int64, Bool)]) -> CachedCommunityData {
        CachedCommunityData().withUpdatedLinkedPeers(links.map { .init(peerId: id($0.0), visible: nil, canViewHistory: $0.1) })
    }
}
