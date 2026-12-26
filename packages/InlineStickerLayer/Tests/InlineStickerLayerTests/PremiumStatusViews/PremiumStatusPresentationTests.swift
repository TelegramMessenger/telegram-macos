import XCTest
import Postbox
import TelegramCore
@testable import InlineStickerLayer

final class PremiumStatusPresentationTests: XCTestCase {
    private func user(_ flags: UserInfoFlags, verificationIconFileId: Int64? = nil) -> TelegramUser {
        TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)),
            accessHash: nil,
            firstName: "Status",
            lastName: nil,
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: flags,
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: verificationIconFileId
        )
    }

    func testPrefetchedTableGivesTheDocumentsPresentations() {
        PremiumStatusPresentation.prefetch()

        let plain = PremiumStatusPresentation.forPeer(user([]), left: false)
        XCTAssertFalse(plain.shown)
        XCTAssertNil(plain.size(big: false))

        let verified = PremiumStatusPresentation.forPeer(user([.isVerified]), left: false)
        XCTAssertTrue(verified.shown)
        XCTAssertEqual(verified.size(big: false), CGSize(width: 16, height: 16))
        XCTAssertEqual(verified.size(big: true), CGSize(width: 20, height: 20))
        XCTAssertEqual(verified.trust, .verified)
        XCTAssertEqual(verified.label, .verified)

        let scam = PremiumStatusPresentation.forPeer(user([.isScam]), left: false)
        XCTAssertEqual(scam.size(big: false), CGSize(width: 36, height: 16))
        XCTAssertEqual(scam.trust, .scam)
        XCTAssertEqual(scam.label, .scam)

        let premium = PremiumStatusPresentation.forPeer(user([.isPremium]), left: false)
        XCTAssertTrue(premium.shown)
        XCTAssertEqual(premium.trust, .none)
        XCTAssertEqual(premium.label, .premium)

        XCTAssertFalse(PremiumStatusPresentation.forPeer(user([.isVerified]), left: true).shown)
        let left = PremiumStatusPresentation.forPeer(user([], verificationIconFileId: 5), left: true)
        XCTAssertTrue(left.shown)
        XCTAssertEqual(left.label, .verified)
    }

    func testEveryScreenGetsTheSameBadgeAndTheCheckMarkComesFirst() {
        let expected: [(UserInfoFlags, String?)] = [([], nil), (.isVerified, "Verified"), (.isPremium, "Premium"), (.isScam, "Scam"), (.isFake, "Fake"), ([.isVerified, .isPremium], "Verified"),
                                                    ([.isVerified, .isScam], "Verified"), ([.isVerified, .isFake, .isPremium], "Verified"), ([.isScam, .isFake], "Scam")]
        for (flags, badge) in expected { XCTAssertEqual(PremiumStatusControl.badge(user(flags))?.icon, badge.map { "icon.peer" + $0 }, "\(flags)") }
        XCTAssertNil(PremiumStatusControl.badge(user([], verificationIconFileId: 5)))
    }
}
