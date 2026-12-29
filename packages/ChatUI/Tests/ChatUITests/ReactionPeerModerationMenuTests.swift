import XCTest
import Foundation
import InputDataUI
import LoomCore
import TelegramCore
import TelegramUtils
import ThemeTestSupport
@testable import LoomUI; import PlatformServices; import LoomSignalBridge
@testable import ChatUI

final class ReactionPeerModerationMenuTests: XCTestCase {
    private static let menuImages: Void = ["Icon_Menu_More", "Icon_Menu_Selected"].forEach(TestImages.install)
    override func setUp() { super.setUp(); UITestBootstrap.install(); applyMacEnglishStrings(); _ = Self.menuImages }

    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let participantId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))

    private func channel(rights: TelegramChatAdminRightsFlags = [], flags: TelegramChannelFlags = [], status: TelegramChannelParticipationStatus = .member, broadcast: Bool = false) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func group(role: TelegramGroupRole = .creator(rank: nil), membership: TelegramGroupMembership = .Member) -> TelegramGroup {
        TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 2, role: role, membership: membership, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func message(peer: EngineRawPeer?, canViewList: Bool = true, hasReactions: Bool = true, namespace: Int32 = Namespaces.Message.Cloud, id: Int32 = 1, reactions: [MessageReaction] = [], recentPeers: [ReactionsMessageAttribute.RecentPeer] = [], topPeers: [ReactionsMessageAttribute.TopPeer] = []) -> EngineRawMessage {
        let chatId = peer?.id ?? EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>(); if let peer { peers[peer.id] = peer }
        let attributes: [EngineMessage.Attribute] = hasReactions ? [ReactionsMessageAttribute(canViewList: canViewList, isTags: false, reactions: reactions, recentPeers: recentPeers, topPeers: topPeers)] : []
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: chatId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Message", attributes: attributes, media: [], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func canModerate(_ message: EngineRawMessage?, participantId: EnginePeer.Id? = nil, reaction: MessageReaction.Reaction? = .builtin("👍")) -> Bool {
        ChatPeerMenuItem.canModerate(message: message, accountPeerId: accountId, reactionPeerId: participantId ?? self.participantId, reaction: reaction)
    }

    func testAuthorizationMatrixAcrossChannelsGroupsAndReactions() {
        let cases: [(EngineRawMessage?, EnginePeer.Id?, MessageReaction.Reaction?, Bool)] = [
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

    func testRefreshedMessageAndLiveRightsFailClosed() throws {
        let values: [MessageReaction.Reaction] = [.builtin("👍"), .custom(42), .stars]
        let reactions = values.map { MessageReaction(value: $0, count: $0 == .stars ? 10 : 1, chosenOrder: nil) }
        let recent = values.map { ReactionsMessageAttribute.RecentPeer(value: $0, isLarge: false, isUnseen: false, isMy: false, peerId: participantId, timestamp: nil) }
        let top = [ReactionsMessageAttribute.TopPeer(peerId: participantId, count: 10, isTop: true, isMy: false, isAnonymous: false)]
        let orig = message(peer: group(), reactions: reactions, recentPeers: recent, topPeers: top)
        let refreshed = try XCTUnwrap(reactionPeerModerationMessage(messageId: orig.id, message: orig, peer: group()))
        XCTAssertEqual(refreshed.reactionsAttribute?.reactions, reactions)
        XCTAssertTrue(canModerate(refreshed, reaction: .builtin("👍")) && canModerate(refreshed, reaction: .custom(42)) && !canModerate(refreshed, reaction: .stars))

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
    }

    func testReadReceiptTimeComesFromTheReadMenuDocument() {
        let noon = Int32(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!.timeIntervalSince1970)
        let lastYear = noon - 366 * 86400
        func readReceiptTime(_ time: Int32, relativeTo now: Int32) -> String? {
            LoomMenuHost.evaluate("chat.read.menu", bundle: LoomChatRows.bundle, handler: "receipt", arguments: [["timestamp": .int(Int(time)), "now": .int(Int(now))]], slot: "time")?.asString
        }
        XCTAssertEqual(readReceiptTime(noon - 3600, relativeTo: noon), "today at " + DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(noon - 3600)), dateStyle: .none, timeStyle: .short))
        XCTAssertEqual(readReceiptTime(lastYear, relativeTo: noon), DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(lastYear))).replacingOccurrences(of: "\u{A0}", with: "\u{202F}"))
    }
}
