import XCTest
import Postbox
import TelegramCore
@testable import FolderSharingUI

final class FolderSharingUITests: XCTestCase {
    private func group(_ value: Int64, creator: Bool = true) -> TelegramGroup {
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(value)), title: "Group \(value)", photo: [], participantCount: 3, role: creator ? .creator(rank: nil) : .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func channel(_ value: Int64, username: String? = nil, flags: TelegramChannelFlags = [], member: Bool = true) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value)), accessHash: nil, title: "Channel", username: username, photo: [], creationDate: 0, version: 0, participationStatus: member ? .member : .left, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func filter(hasLinks: Bool = false) -> ChatListFilter {
        var includes = ChatListFilterIncludePeers()
        includes.setPeers([group(1).id, group(2).id])
        return .filter(id: 10, title: .init(text: "QA", entities: [.init(range: 0..<2, type: .Bold)], enableAnimations: false), emoticon: "📁", data: ChatListFilterData(isShared: true, hasSharedLinks: hasLinks, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: includes, excludePeers: [], color: nil))
    }

    private func link(_ slug: String = "first", title: String = "Original", ids: [PeerId]? = nil) -> ExportedChatFolderLink {
        return ExportedChatFolderLink(title: title, link: "https://t.me/addlist/\(slug)", peerIds: ids ?? [group(1).id], isRevoked: false)
    }

    func testFolderMetadataAndAllChatsIdentity() {
        let value = filter()
        XCTAssertEqual(value.folderSharingId, 10)
        XCTAssertEqual(value.title, "QA")
        XCTAssertEqual(value.entities, [.init(range: 0..<2, type: .Bold)])
        XCTAssertTrue(value.data!.isShared)
        XCTAssertEqual(ChatListFilter.allChats.folderSharingId, -1)
        XCTAssertEqual(ChatListFilter.allChats.id, 0)
        XCTAssertNil(ChatListFilter.allChats.data)
    }

    func testSharingEligibilityUsesAccessAndRejectsRequestToJoin() {
        XCTAssertTrue(peerCanBeSharedInFolder(group(1)))
        XCTAssertFalse(peerCanBeSharedInFolder(group(1, creator: false)))
        XCTAssertTrue(peerCanBeSharedInFolder(channel(1, username: "public")))
        XCTAssertFalse(peerCanBeSharedInFolder(channel(1)))
        XCTAssertFalse(peerCanBeSharedInFolder(channel(1, flags: [.isCreator])))
        XCTAssertFalse(peerCanBeSharedInFolder(channel(1, username: "public", flags: [.isCreator, .requestToJoin])))
    }

    func testInvitationModePreservesContentMetadataAndPeerOrder() {
        let contents = ChatFolderLinkContents(localFilterId: 10, title: .init(text: "Invite", entities: [.init(range: 0..<6, type: .Italic)], enableAnimations: true), peers: [.legacyGroup(group(2)), .legacyGroup(group(1))], alreadyMemberPeerIds: [group(1).id], memberCounts: [:])
        let mode = JoinCloudFolderMode.join(slug: "first", content: contents)
        XCTAssertEqual(mode.peers.map { $0.id }, [group(2).id, group(1).id])
        XCTAssertEqual(mode.title, "Invite")
        XCTAssertEqual(mode.titleEntities, contents.title!.entities)
        XCTAssertEqual(mode.alreadyMemberPeerIds, [group(1).id])
        XCTAssertEqual(mode.localFilterId, 10)
        XCTAssertNil(mode.initialSelection)
        XCTAssertNil(mode.inviteLinks)
    }

    func testInvitationWithoutMetadataAndLinkManagementMode() {
        let invitation = JoinCloudFolderMode.join(slug: "empty", content: ChatFolderLinkContents(localFilterId: nil, title: nil, peers: [], alreadyMemberPeerIds: [], memberCounts: [:]))
        XCTAssertEqual(invitation.title, "")
        XCTAssertEqual(invitation.titleEntities, [])
        XCTAssertNil(invitation.localFilterId)
        let mode = JoinCloudFolderMode.sharedLinks(filter: filter(), links: [link("second"), link()])
        XCTAssertEqual(mode.inviteLinks, [link("second"), link()])
        XCTAssertTrue(mode.peers.isEmpty)
        XCTAssertEqual(mode.title, "QA")
        XCTAssertEqual(mode.titleEntities, filter().entities)
        XCTAssertEqual(mode.localFilterId, 10)
        XCTAssertTrue(mode.alreadyMemberPeerIds.isEmpty)
    }

    func testRemovalModePreservesInitialSelectionAndPeerOrder() {
        let mode = JoinCloudFolderMode.remove(filter: filter(hasLinks: true), peers: [group(2), group(1)], default: [group(1).id, group(99).id])
        XCTAssertEqual(mode.initialSelection, [group(1).id, group(99).id])
        XCTAssertEqual(mode.peers.map { $0.id }, [group(2).id, group(1).id])
        XCTAssertEqual(mode.titleEntities, filter().entities)
        XCTAssertTrue(mode.alreadyMemberPeerIds.isEmpty)
    }

    func testAddedChatsRecognizesOnlyJoinedChannels() {
        let peers: [EnginePeer] = [.channel(channel(1)), .channel(channel(2, member: false)), .legacyGroup(group(1))]
        XCTAssertEqual(folderSharingJoinedChannelIds(peers), [channel(1).id])
    }
}
