import XCTest
import Foundation
import LoomCore
import TelegramCore
@testable import ChatUI
@testable import ChatInputPanel

final class SavedMessagesPollAvailabilityTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func user(_ id: Int64, premium: Bool = false, bot: Bool = false) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    private func group(banned: TelegramChatBannedRightsFlags = [], role: TelegramGroupRole = .member) -> TelegramGroup {
        TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), title: "Group", photo: [], participantCount: 2, role: role, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), migrationReference: nil, creationDate: 0, version: 0)
    }
    private func channel(broadcast: Bool = false, rights: TelegramChatAdminRightsFlags = [], banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testPollAttachmentEligibilityMatrix() {
        let u1 = user(1), u1p = user(1, premium: true), u2 = user(2), u2p = user(2, premium: true), bot = user(2, bot: true)
        let cases: [(EngineRawPeer, EngineRawPeer?, EnginePeer.Id, Bool)] = [
            (u1, u1, accountPeerId, true), (u1p, u1p, accountPeerId, true), (u1, nil, accountPeerId, true), (u1, u2, accountPeerId, true),
            (u2, u1, accountPeerId, false), (u2, u2, accountPeerId, false), (u2p, u2p, accountPeerId, false), (u1, u1, u2.id, false), (bot, bot, accountPeerId, true),
            (group(), group(), accountPeerId, true), (group(banned: .banSendPolls), group(banned: .banSendPolls), accountPeerId, false),
            (group(banned: .banSendMedia), group(banned: .banSendMedia), accountPeerId, false),
            (group(banned: .banSendPolls, role: .creator(rank: nil)), group(banned: .banSendPolls, role: .creator(rank: nil)), accountPeerId, true),
            (channel(), channel(), accountPeerId, true), (channel(banned: .banSendPolls), channel(banned: .banSendPolls), accountPeerId, false),
            (channel(banned: .banSendMedia), channel(banned: .banSendMedia), accountPeerId, false),
            (channel(broadcast: true), channel(broadcast: true), accountPeerId, false),
            (channel(broadcast: true, rights: [.canPostMessages]), channel(broadcast: true, rights: [.canPostMessages]), accountPeerId, true),
        ]
        for (peer, main, account, expected) in cases {
            let facts = ChatInputAttachMenu.pollFacts(peer: peer, mainPeer: main, accountPeerId: account, cachedData: nil)
            let plan = ChatInputRootPlanner.shared.resolve("attachmentMenu", [.record(LoomRecord(["peer": .record(facts)])), .list([])], document: nil)
            let hasPoll = plan["rows"]?.asList?.contains { if case let .record(row) = $0 { return row["id"]?.asString == "poll" }; return false } == true
            XCTAssertEqual(hasPoll, expected)
        }
    }
}
