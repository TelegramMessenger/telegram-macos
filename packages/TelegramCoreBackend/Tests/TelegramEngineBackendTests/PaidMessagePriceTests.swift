import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PaidMessagePriceTests: XCTestCase {
    private func stars(_ value: Int64) -> StarsAmount { StarsAmount(value: value, nanos: 0) }

    private func channel(broadcast: Bool = false, flags: TelegramChannelFlags = [], admin: Bool = false, price: Int64? = 50) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)), accessHash: nil, title: "Chat", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canBanUsers]) : nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: price.map(stars), linkedMonoforumId: nil)
    }

    private func person() -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), accessHash: nil, firstName: "Ann", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testWhoPaysForAMessage() {
        let charging = CachedUserData().withUpdatedSendPaidMessageStars(stars(100))
        let cases: [(name: String, peer: EngineRawPeer, data: EngineCachedPeerData?, secret: Bool, price: Int64?)] = [
            ("group of the owner", channel(flags: [.isCreator]), nil, false, nil),
            ("group of an admin", channel(admin: true), nil, false, nil),
            ("group of a member", channel(), nil, false, 50),
            ("free group", channel(price: nil), nil, false, nil),
            ("group with price zero", channel(price: 0), nil, false, nil),
            ("broadcast channel of the owner", channel(broadcast: true, flags: [.isCreator]), nil, false, nil),
            ("messages to a channel", channel(flags: [.isMonoforum]), nil, false, 50),
            ("person who charges", person(), charging, false, 100),
            ("person who charges nothing", person(), CachedUserData().withUpdatedSendPaidMessageStars(stars(0)), false, nil),
            ("person without a price", person(), CachedUserData(), false, nil),
            ("person not loaded yet", person(), nil, false, nil),
            ("secret chat with a person who charges", person(), charging, true, nil),
        ]
        for item in cases {
            XCTAssertEqual(paidMessagePrice(peer: item.peer, cachedData: item.data, isSecretChat: item.secret)?.value, item.price, item.name)
        }
    }
}
