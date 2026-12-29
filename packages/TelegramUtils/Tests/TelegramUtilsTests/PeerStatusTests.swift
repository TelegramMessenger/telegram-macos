import Colors
import Localization
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramUtils

final class PeerStatusTests: XCTestCase {
    func testGroupStatusJoinsOnlineCountAndBroadcastOmitsIt() throws {
        let storage = try openFixturePostbox()
        let group = channel(1, info: .group(.init(flags: [])))
        let broadcast = channel(2, info: .broadcast(.init(flags: [])))
        let summary = CachedChannelParticipantsSummary(memberCount: 42, adminCount: nil, bannedCount: nil, kickedCount: nil)
        _ = awaitSignal(storage.transaction { transaction in
            transaction.updatePeersInternal([group, broadcast], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [group.id, broadcast.id]) { _, _ in
                CachedChannelData().withUpdatedParticipantsSummary(summary)
            }
        })

        let style = PeerStatusStringTheme(titleColor: .black, statusColor: PlatformColor(white: 0.5, alpha: 1), highlightColor: PlatformColor(0x0000ff))
        let cases = [
            (group, Int32(1), TelegramUtils.L.peer.statusMember(42)),
            (group, Int32(3), TelegramUtils.L.peer.statusMember(42) + ", " + TelegramUtils.L.peer.statusMemberOnline(3)),
            (broadcast, Int32(3), TelegramUtils.L.peer.statusSubscribers(42)),
        ]
        for (channel, online, expected) in cases {
            let view = try XCTUnwrap(awaitSignal(storage.peerView(id: channel.id) |> take(1)))
            let result = stringStatus(for: view, timeDifference: { 0 }, theme: style, onlineMemberCount: online)
            XCTAssertEqual(result.title, "Fixture")
            XCTAssertEqual(result.status, expected)
            XCTAssertEqual(result.statusColor, style.statusColor)
            XCTAssertNil(result.presence)
        }
    }

    func testTheFactsFormGivesTheSameLineAsThePeerViewForm() throws {
        let storage = try openFixturePostbox(), now = Int32(Date().timeIntervalSince1970), style = PeerStatusStringTheme()
        let online = EnginePeer.Presence(status: .present(until: now + 600), lastActivity: now), away = EnginePeer.Presence(status: .lastWeek(isHidden: false), lastActivity: 0)
        let user = { (id: Int64, bot: Bool, support: Bool) in TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: support ? [.isSupport] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil) }
        let users = [user(11, false, false), user(12, false, false), user(13, false, false), user(14, true, false), user(15, false, true)], group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(21)), title: "Fixture", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let supergroup = channel(31, info: .group(.init(flags: []))), broadcast = channel(32, info: .broadcast(.init(flags: []))), bare = channel(33, info: .broadcast(.init(flags: []))), monoforum = channel(34, info: .group(.init(flags: [])), linked: broadcast.id)
        _ = awaitSignal(storage.transaction { transaction in
            transaction.updatePeersInternal(users + [group, supergroup, broadcast, bare, monoforum], update: { _, updated in updated })
            transaction.updatePeerPresencesInternal(presences: [users[0].id: online._asPresence(), users[1].id: online._asPresence(), users[2].id: away._asPresence()], merge: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [supergroup.id, broadcast.id]) { _, _ in CachedChannelData().withUpdatedParticipantsSummary(.init(memberCount: 1042, adminCount: nil, bannedCount: nil, kickedCount: nil)) }
            transaction.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedParticipants(.init(participants: users.prefix(3).map { .member(id: $0.id, invitedBy: $0.id, invitedAt: 0, rank: nil) }, version: 1)) }
        })
        let cases: [(EnginePeer.Id, EnginePeer?, EnginePeer.Presence?, [EnginePeer.Presence], Int32?, Int32?, Int32?)] = [
            (users[0].id, .user(users[0]), online, [], nil, nil, nil), (users[2].id, .user(users[2]), away, [], nil, nil, nil), (users[3].id, .user(users[3]), nil, [], nil, nil, nil), (users[4].id, .user(users[4]), nil, [], nil, nil, nil),
            (group.id, .legacyGroup(group), nil, [online, online, away], nil, nil, nil), (supergroup.id, .channel(supergroup), nil, [], 1042, 3, nil), (supergroup.id, .channel(supergroup), nil, [], 7, 3, 7),
            (broadcast.id, .channel(broadcast), nil, [], 1042, nil, nil), (bare.id, .channel(bare), nil, [], nil, nil, 9), (monoforum.id, .channel(broadcast), nil, [], nil, nil, nil)]
        for (shown, peer, presence, participants, count, onlineCount, precise) in cases {
            let view = try XCTUnwrap(awaitSignal(storage.peerView(id: shown) |> take(1)))
            for (expanded, ignoreActivity) in [(false, false), (true, false), (false, true)] {
                XCTAssertTrue(stringStatus(for: view, timeDifference: { 0 }, theme: style, onlineMemberCount: onlineCount, memberCount: precise, expanded: expanded, ignoreActivity: ignoreActivity).isValueEqual(to: stringStatus(peer: peer, presence: presence, participantPresences: participants, memberCount: count, onlineMemberCount: onlineCount, timeDifference: 0, theme: style, expanded: expanded, ignoreActivity: ignoreActivity)), "\(shown) \(expanded) \(ignoreActivity)")
            }
        }
    }

    private func channel(_ id: Int64, info: TelegramChannelInfo, linked: EnginePeer.Id? = nil) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Fixture", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: linked == nil ? [] : [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: linked)
    }
}
