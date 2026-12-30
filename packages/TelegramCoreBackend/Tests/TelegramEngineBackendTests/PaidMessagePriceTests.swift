import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PaidMessagePriceTests: XCTestCase {
    private func stars(_ value: Int64) -> StarsAmount { StarsAmount(value: value, nanos: 0) }

    private func channel(broadcast: Bool = false, flags: TelegramChannelFlags = [], admin: Bool = false, price: Int64? = 50) -> TelegramChannel {
        PickerPeers.channel(1, "Chat", group: !broadcast, flags: flags, rights: admin ? [.canBanUsers] : nil, paidStars: price.map(stars))
    }

    func testWhoPaysForAMessage() {
        let charging = CachedUserData().withUpdatedSendPaidMessageStars(stars(100))
        let person = PickerPeers.user(2, "Ann")
        let cases: [(name: String, peer: EngineRawPeer, data: EngineCachedPeerData?, secret: Bool, price: Int64?)] = [
            ("group of the owner", channel(flags: [.isCreator]), nil, false, nil),
            ("group of an admin", channel(admin: true), nil, false, nil),
            ("group of a member", channel(), nil, false, 50),
            ("free group", channel(price: nil), nil, false, nil),
            ("group with price zero", channel(price: 0), nil, false, nil),
            ("broadcast channel of the owner", channel(broadcast: true, flags: [.isCreator]), nil, false, nil),
            ("messages to a channel", channel(flags: [.isMonoforum]), nil, false, 50),
            ("person who charges", person, charging, false, 100),
            ("person who charges nothing", person, CachedUserData().withUpdatedSendPaidMessageStars(stars(0)), false, nil),
            ("person without a price", person, CachedUserData(), false, nil),
            ("person not loaded yet", person, nil, false, nil),
            ("secret chat with a person who charges", person, charging, true, nil),
        ]
        for item in cases {
            XCTAssertEqual(paidMessagePrice(peer: item.peer, cachedData: item.data, isSecretChat: item.secret)?.value, item.price, item.name)
        }
    }
}
