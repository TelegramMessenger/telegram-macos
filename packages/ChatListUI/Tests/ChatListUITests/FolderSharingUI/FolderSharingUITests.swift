import XCTest
import TelegramCore
@testable import ChatListUI

final class FolderSharingUITests: XCTestCase {
    private func group(_ value: Int64, creator: Bool = true) -> TelegramGroup {
        TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(value)), title: "Group \(value)", photo: [], participantCount: 3, role: creator ? .creator(rank: nil) : .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }
    private func channel(_ value: Int64, username: String? = nil, flags: TelegramChannelFlags = [], member: Bool = true) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value)), accessHash: nil, title: "Channel", username: username, photo: [], creationDate: 0, version: 0, participationStatus: member ? .member : .left, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
    private func filter(hasLinks: Bool = false) -> ChatListFilter {
        var includes = ChatListFilterIncludePeers(); includes.setPeers([group(1).id, group(2).id])
        return .filter(id: 10, title: .init(text: "QA", entities: [.init(range: 0..<2, type: .Bold)], enableAnimations: false), emoticon: "📁", data: ChatListFilterData(isShared: true, hasSharedLinks: hasLinks, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: includes, excludePeers: [], color: nil))
    }
    private func link(_ slug: String = "first") -> ExportedChatFolderLink {
        ExportedChatFolderLink(title: "Original", link: "https://t.me/addlist/\(slug)", peerIds: [group(1).id], isRevoked: false)
    }

    func testMetadataEligibilityJoinRemoveAndJoinedChannels() {
        let value = filter()
        XCTAssertEqual(value.folderId, 10); XCTAssertEqual(value.title, "QA")
        XCTAssertEqual(value.entities, [.init(range: 0..<2, type: .Bold)]); XCTAssertTrue(value.data!.isShared)
        XCTAssertEqual(ChatListFilter.allChats.folderId, -1); XCTAssertEqual(ChatListFilter.allChats.id, 0); XCTAssertNil(ChatListFilter.allChats.data)

        for (peer, ok) in [(EnginePeer(group(1)), true), (EnginePeer(group(1, creator: false)), false), (EnginePeer(channel(1, username: "public")), true), (EnginePeer(channel(1)), false), (EnginePeer(channel(1, flags: [.isCreator])), true), (EnginePeer(channel(1, username: "public", flags: [.isCreator, .requestToJoin])), false)] {
            XCTAssertEqual(peerCanBeSharedInFolder(peer), ok)
        }
        let contents = ChatFolderLinkContents(localFilterId: 10, title: .init(text: "Invite", entities: [.init(range: 0..<6, type: .Italic)], enableAnimations: true), peers: [.legacyGroup(group(2)), .legacyGroup(group(1))], alreadyMemberPeerIds: [group(1).id], memberCounts: [:])
        let join = JoinCloudFolderMode.join(slug: "first", content: contents)
        XCTAssertEqual(join.peers.map(\.id), [group(2).id, group(1).id]); XCTAssertEqual(join.title, "Invite")
        XCTAssertEqual(join.titleEntities, contents.title!.entities); XCTAssertEqual(join.alreadyMemberPeerIds, [group(1).id]); XCTAssertEqual(join.localFilterId, 10)
        XCTAssertNil(join.initialSelection); XCTAssertNil(join.inviteLinks)

        let empty = JoinCloudFolderMode.join(slug: "empty", content: ChatFolderLinkContents(localFilterId: nil, title: nil, peers: [], alreadyMemberPeerIds: [], memberCounts: [:]))
        XCTAssertEqual(empty.title, ""); XCTAssertEqual(empty.titleEntities, []); XCTAssertNil(empty.localFilterId)

        let links = JoinCloudFolderMode.sharedLinks(filter: value, links: [link("second"), link()])
        XCTAssertEqual(links.inviteLinks, [link("second"), link()]); XCTAssertTrue(links.peers.isEmpty); XCTAssertEqual(links.title, "QA"); XCTAssertEqual(links.localFilterId, 10)

        let remove = JoinCloudFolderMode.remove(filter: filter(hasLinks: true), peers: [.legacyGroup(group(2)), .legacyGroup(group(1))], default: [group(1).id, group(99).id])
        XCTAssertEqual(remove.initialSelection, [group(1).id, group(99).id]); XCTAssertEqual(remove.peers.map(\.id), [group(2).id, group(1).id])
        XCTAssertEqual(folderSharingJoinedChannelIds([.channel(channel(1)), .channel(channel(2, member: false)), .legacyGroup(group(1))]), [channel(1).id])
    }
}
