import Localization
import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatModeTypes

final class PaymentServiceTextTests: XCTestCase {
    func testOwnPaidMessageRefundNamesTheOtherUser() {
        applyStrings([.string(key: "Notification.PaidMessageRefundYou", value: "You refunded %1$@ to %2$@")])
        defer { applyStrings([]) }
        let account = MessageTextTestFixtures.user(id: 1, firstName: "Alex")
        let peer = MessageTextTestFixtures.user(id: 2, firstName: "Ada")
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[account.id] = account
        peers[peer.id] = peer
        let message = MessageTextTestFixtures.message(peerId: peer.id, author: account, media: [TelegramMediaAction(action: .paidMessagesRefunded(count: 1, stars: 10))], peers: peers)

        let text = serviceMessageText(message, accountPeerId: account.id).0
        XCTAssertTrue(text.hasPrefix("You refunded "), text)
        XCTAssertTrue(text.hasSuffix(" to Ada"), text)
    }

    func testPaidStarsCarryTheMarkOfTheStarIcon() {
        XCTAssertEqual(paymentServiceAmount(42, currency: XTR), XTR + "42")
    }

    private func applyStrings(_ entries: [LocalizationEntry]) {
        MessageTextTestFixtures.applyStrings(entries)
    }
}
