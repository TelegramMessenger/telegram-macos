import XCTest
import AppKit
import Postbox
import TelegramCore
import TelegramUtils
@testable import LoomNative
@testable import ChatUI

final class ReactionPeerModerationMenuTests: XCTestCase {
    private static let menuImages: [NSImage] = ["Icon_Menu_More", "Icon_Menu_Selected"].map { name in
        let image = TestImages.named(name); _ = image.setName(name); return image
    }
    override func setUp() { super.setUp(); UITestBootstrap.install(); applyMacEnglishStrings(); _ = Self.menuImages }

    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let participantId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))

    private func channel(rights: TelegramChatAdminRightsFlags = [], flags: TelegramChannelFlags = [], status: TelegramChannelParticipationStatus = .member, broadcast: Bool = false) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(role: TelegramGroupRole = .creator(rank: nil), membership: TelegramGroupMembership = .Member) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 2, role: role, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func message(peer: Peer?, canViewList: Bool = true, hasReactions: Bool = true, namespace: Int32 = Namespaces.Message.Cloud, id: Int32 = 1, reactions: [MessageReaction] = [], recentPeers: [ReactionsMessageAttribute.RecentPeer] = [], topPeers: [ReactionsMessageAttribute.TopPeer] = []) -> Message {
        let chatId = peer?.id ?? PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
        var peers = SimpleDictionary<PeerId, Peer>(); if let peer { peers[peer.id] = peer }
        let attributes: [MessageAttribute] = hasReactions ? [ReactionsMessageAttribute(canViewList: canViewList, isTags: false, reactions: reactions, recentPeers: recentPeers, topPeers: topPeers)] : []
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chatId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Message", attributes: attributes, media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func canModerate(_ message: Message?, participantId: PeerId? = nil, reaction: MessageReaction.Reaction? = .builtin("👍")) -> Bool {
        ReactionPeerMenu.canModerate(message: message, accountPeerId: accountId, reactionPeerId: participantId ?? self.participantId, reaction: reaction)
    }

    func testAuthorizationMatrixAcrossChannelsGroupsAndReactions() {
        let cases: [(Message?, PeerId?, MessageReaction.Reaction?, Bool)] = [
            (message(peer: channel(flags: [.isCreator])), nil, .builtin("👍"), true),
            (message(peer: channel(rights: [.canDeleteMessages])), nil, .builtin("👍"), true),
            (message(peer: channel(rights: [])), nil, .builtin("👍"), false),
            (message(peer: channel(rights: [.canBanUsers])), nil, .builtin("👍"), false),
            (message(peer: channel(rights: [.canAddAdmins])), nil, .builtin("👍"), false),
            (message(peer: channel(rights: [.canManageRanks])), nil, .builtin("👍"), false),
            (message(peer: channel(flags: [.isCreator])), accountId, .builtin("👍"), false),
            (message(peer: channel(flags: [.isCreator])), nil, nil, false),
            (message(peer: channel(flags: [.isCreator]), canViewList: false), nil, .builtin("👍"), false),
            (nil, nil, .builtin("👍"), false), (message(peer: nil), nil, .builtin("👍"), false),
            (message(peer: channel(flags: [.isCreator]), hasReactions: false), nil, .builtin("👍"), false),
            (message(peer: channel(flags: [.isCreator], broadcast: true)), nil, .builtin("👍"), false),
            (message(peer: channel(rights: [.canDeleteMessages], status: .left)), nil, .builtin("👍"), false),
            (message(peer: channel(rights: [.canDeleteMessages], status: .kicked)), nil, .builtin("👍"), false),
            (message(peer: channel(flags: [.isCreator]), namespace: Namespaces.Message.Local), nil, .builtin("👍"), false),
            (message(peer: group()), nil, .builtin("👍"), true),
            (message(peer: group()), nil, .custom(42), true),
            (message(peer: group()), nil, .stars, false),
            (message(peer: group(role: .admin(.init(rights: [.canDeleteMessages]), rank: nil))), nil, .builtin("👍"), true),
            (message(peer: group(role: .member)), nil, .builtin("👍"), false),
            (message(peer: group(role: .admin(.init(rights: [.canBanUsers]), rank: nil))), nil, .builtin("👍"), false),
            (message(peer: group(membership: .Left)), nil, .builtin("👍"), false),
        ]
        for (msg, who, reaction, expected) in cases { XCTAssertEqual(canModerate(msg, participantId: who, reaction: reaction), expected) }

        let orig = message(peer: channel(rights: [.canDeleteMessages]))
        XCTAssertTrue(canModerate(orig))
        var peers = orig.peers; let updated = channel(rights: [.canBanUsers]); peers[updated.id] = updated
        XCTAssertFalse(canModerate(orig.withUpdatedPeers(peers)))
    }

    func testRefreshedMessageMenuTimestampAndLiveRightsFailClosed() throws {
        let values: [MessageReaction.Reaction] = [.builtin("👍"), .custom(42), .stars]
        let reactions = values.map { MessageReaction(value: $0, count: $0 == .stars ? 10 : 1, chosenOrder: nil) }
        let recent = values.map { ReactionsMessageAttribute.RecentPeer(value: $0, isLarge: false, isUnseen: false, isMy: false, peerId: participantId, timestamp: nil) }
        let top = [ReactionsMessageAttribute.TopPeer(peerId: participantId, count: 10, isTop: true, isMy: false, isAnonymous: false)]
        let orig = message(peer: group(), reactions: reactions, recentPeers: recent, topPeers: top)
        let refreshed = try XCTUnwrap(reactionPeerModerationMessage(messageId: orig.id, message: orig, peer: group()))
        XCTAssertEqual(refreshed.reactionsAttribute?.reactions, reactions)
        XCTAssertTrue(canModerate(refreshed, reaction: .builtin("👍")) && canModerate(refreshed, reaction: .custom(42)) && !canModerate(refreshed, reaction: .stars))
        XCTAssertEqual(reactionPeerModerationConfirmation(peer: group()), L.chat.reactionsDeleteAllFromPeerConfirm("Group"))

        let revoked = try XCTUnwrap(reactionPeerModerationMessage(messageId: orig.id, message: orig, peer: group(role: .member)))
        XCTAssertFalse(canModerate(revoked))
        let restored = try XCTUnwrap(reactionPeerModerationMessage(messageId: orig.id, message: revoked, peer: group()))
        XCTAssertTrue(canModerate(restored) && !canModerate(restored, participantId: accountId))
        for hidden in [message(peer: group(), canViewList: false), message(peer: group(), hasReactions: false)] {
            XCTAssertFalse(canModerate(try XCTUnwrap(reactionPeerModerationMessage(messageId: orig.id, message: hidden, peer: group()))))
        }
        XCTAssertNil(reactionPeerModerationMessage(messageId: orig.id, message: nil, peer: group()))
        XCTAssertNil(reactionPeerModerationMessage(messageId: orig.id, message: orig, peer: nil))
        XCTAssertNil(reactionPeerModerationMessage(messageId: orig.id, message: message(peer: group(), id: 2), peer: group()))
        XCTAssertNil(reactionPeerModerationMessage(messageId: orig.id, message: orig, peer: channel(flags: [.isCreator])))

        var actions: [String] = []
        let ts = "Wednesday, November 18, 2026 at 03:11"
        let menu = reactionPeerModerationMenu(openProfile: { actions.append("profile") }, deleteReaction: { actions.append("reaction") }, timestamp: ts)
        XCTAssertEqual(menu.items.count, 4); XCTAssertTrue(menu.items[2].isSeparatorItem)
        let footer = try XCTUnwrap(menu.items.last)
        XCTAssertEqual(footer.title, ts); XCTAssertFalse(footer.isEnabled); XCTAssertNil(footer.handler); XCTAssertNotNil(footer.itemImage)
        menu.items[0].handler?(); menu.items[1].handler?(); XCTAssertEqual(actions, ["profile", "reaction"])

        var deletions = 0, profiles = 0
        let item = ContextMenuItem("Participant")
        let binding = ReactionPeerModerationBinding(item: item, message: message(peer: channel()), accountPeerId: accountId, reactionPeerId: participantId, reaction: .builtin("👍"), timestamp: "today", openProfile: { profiles += 1 }, deleteReaction: { _ in deletions += 1 })
        XCTAssertNil(item.documentSubmenu)
        binding.update(peer: channel(rights: [.canDeleteMessages]))
        let sub = try XCTUnwrap(item.documentSubmenu)
        XCTAssertEqual(sub.items.last?.title, "today"); XCTAssertNil(item.handler)
        binding.update(peer: channel(rights: [.canDeleteMessages, .canBanUsers]))
        XCTAssertTrue(item.documentSubmenu === sub)
        let del = try XCTUnwrap(sub.items[1] as ContextMenuItem?)
        binding.update(peer: channel()); XCTAssertNil(item.documentSubmenu)
        del.handler?(); XCTAssertEqual(deletions, 0)
        item.handler?(); XCTAssertEqual(profiles, 1)
        binding.update(peer: group()); XCTAssertNil(item.documentSubmenu)
        binding.update(peer: channel(rights: [.canDeleteMessages])); let del2 = try XCTUnwrap(item.documentSubmenu?.items[1])
        binding.update(peer: nil); del2.handler?(); XCTAssertNil(item.documentSubmenu); XCTAssertEqual(deletions, 0)
    }

    func testReadReceiptTimeComesFromTheReadMenuDocument() {
        let noon = Int32(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!.timeIntervalSince1970)
        let lastYear = noon - 366 * 86400
        XCTAssertEqual(readReceiptTime(noon - 3600, relativeTo: noon), "today at " + stringForShortTimestamp(hours: 11, minutes: 0))
        XCTAssertEqual(readReceiptTime(lastYear, relativeTo: noon), DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(lastYear))))
    }
}
