import InAppSettings
import Postbox
import TelegramCore
import XCTest
@testable import ChatListUI

final class SearchUnreadBadgeTests: XCTestCase {
    func testASearchResultIsGreyWhereTheChatListIsGrey() {
        let now: Int32 = 1_800_000_000
        let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings { TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default) }
        var global = GlobalNotificationSettingsSet.defaultSettings
        global.channels.enabled = false
        let channelsMuted = PeerMuteRules.Defaults(global)
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: nil, peer: channel, defaults: channelsMuted, serverNow: now), .muted(4))
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: settings(.default), peer: channel, defaults: channelsMuted, serverNow: now), .muted(4))
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: settings(.unmuted), peer: channel, defaults: channelsMuted, serverNow: now), .unmuted(4))
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: settings(.muted(until: now - 1)), peer: channel, defaults: channelsMuted, serverNow: now), .unmuted(4))
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: settings(.muted(until: now + 1)), peer: channel, defaults: .none, serverNow: now), .muted(4))
        XCTAssertEqual(searchUnreadBadge(count: 4, settings: nil, peer: channel, defaults: .none, serverNow: now), .unmuted(4))
    }
}
