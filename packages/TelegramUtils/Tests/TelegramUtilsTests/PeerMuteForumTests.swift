import InAppSettings
import Postbox
import TelegramCore
import XCTest
@testable import TelegramUtils

final class PeerMuteForumTests: XCTestCase {
    private func group(broadcast: Bool) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5)), accessHash: nil, title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings {
        TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default)
    }

    func testATopicInTheForumListIsMutedAsItsChatAndTheAccountSettingsSayUnlessItHasASettingOfItsOwn() {
        let now: Int32 = 1_800_000_000
        var groupsMuted = GlobalNotificationSettingsSet.defaultSettings
        groupsMuted.groupChats.enabled = false
        let rows: [(PeerMuteState, PeerMuteState?, GlobalNotificationSettingsSet, Bool)] = [
            (.default, nil, groupsMuted, true), (.default, .default, groupsMuted, true), (.default, nil, .defaultSettings, false),
            (.default, .muted(until: now + 5), .defaultSettings, true), (.default, .muted(until: now - 5), groupsMuted, false),
            (.unmuted, .muted(until: now + 5), .defaultSettings, false), (.unmuted, nil, groupsMuted, false), (.muted(until: now + 5), .unmuted, .defaultSettings, true),
            (.muted(until: now - 5), nil, groupsMuted, false),
        ]
        for (topic, chat, global, muted) in rows {
            XCTAssertEqual(forumTopicIsMuted(topic: settings(topic), chat: chat.map(settings), peer: group(broadcast: false), global: global, serverNow: now), muted, "\(topic) in \(String(describing: chat))")
        }
    }
}
