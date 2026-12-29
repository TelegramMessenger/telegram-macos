import ChatModeTypes
import PlatformServices
import LoomUI; import FoundationUtils; import Colors
import TelegramCore
import XCTest
@testable import StarsUI

final class GiftAttributeRowsTests: XCTestCase {
    func testTransferRowsKeepAttributeOrderAndRarity() {
        EnglishCatalog.install()
        let rows = transferAttributeRows(gift: sampleGift(), includeValue: true)
        XCTAssertEqual(rows.map(\.title), ["Backdrop", "Model", "Symbol"])
        XCTAssertEqual(rows.map(\.value), ["Sky", "Bird", "Leaf"])
        let numbers = [0.1, 1.7].map { String(format: "%.1f", locale: SystemLanguage.formats, $0) }
        XCTAssertEqual(rows.compactMap { $0.badge?.text }, ["legendary", "<" + numbers[0] + "%", numbers[1] + "%"])
        XCTAssertEqual(rows.map { $0.badge?.color == nil }, [false, true, true])
    }

    #if !os(macOS)
    func testRarityHasTheDecimalMarkOfTheRegion() {
        EnglishCatalog.install()
        defer { SystemLanguage.refresh() }
        for (region, badges) in [("en-US", ["legendary", "<0.1%", "1.7%"]), ("de-DE", ["legendary", "<0,1%", "1,7%"])] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region))
            XCTAssertEqual(transferAttributeRows(gift: sampleGift(), includeValue: true).compactMap { $0.badge?.text }, badges, region)
        }
    }
    #endif

    func testAuthorMenuPreservesTitlesAndSharedAction() {
        let avatar = ContextMenuItem("Avatar")
        var opened = 0
        let items = giftAuthorMenuItems(title: "Owner", username: "handle", about: .known("Owner bio"), avatar: avatar) { opened += 1 }
        XCTAssertEqual(items.map(\.title), ["Avatar", "Owner", "handle", "Owner bio"])
        XCTAssertTrue(items.first === avatar)
        XCTAssertEqual(items.last?.overrideWidth, 200)
        XCTAssertEqual(items.last?.removeTail, false)
        items.dropFirst().forEach { $0.handler?() }
        XCTAssertEqual(opened, 3)
        XCTAssertEqual(giftAuthorMenuItems(title: "Owner", username: nil, about: .known(""), avatar: nil, open: {}).map(\.title), ["Owner"])
    }

    func testGiftModesKeepTheirPayloadAndAnalytics() {
        let gift = sampleGift()
        let user = TelegramUser(id: .init(7), accessHash: nil, firstName: "Alice", lastName: nil, username: nil,
                                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let peer = EnginePeer(user)
        let preview = StarGiftUpgradePreview(attributes: [], prices: [], nextPrices: [])
        let modes: [StarGiftNftSource] = [
            .preview(peer, preview), .previewWear(peer, gift), .upgrade(peer, preview, .slug(slug: gift.slug)),
            .giftUpgrade(peer, preview, prepaidUpgradeHash: "test"), .quickLook(nil, gift), .craftSuccess(gift),
        ]
        XCTAssertEqual(modes.map { $0.screenPresentation.mode }, ["preview", "previewWear", "upgrade", "giftUpgrade", "quickLook", "craftSuccess"])
        XCTAssertEqual(modes.map { $0.screenPresentation.analytics.rawValue }, ["gifts.upgrade", "gifts.wear_preview", "gifts.upgrade", "gifts.upgrade", "gifts.unique", "gifts.unique"])
        XCTAssertEqual(modes.map { $0.peer?.id }, [peer.id, peer.id, peer.id, peer.id, nil, nil])
        XCTAssertEqual(modes.map(\.attributes), [[], gift.attributes, [], [], gift.attributes, gift.attributes])
        XCTAssertEqual(modes.map(\.isWearing), [false, true, false, false, false, false])
    }

    private func sampleGift() -> StarGift.UniqueGift {
        let file = starsBundleStickerFile("star_currency_mono")
        return StarGift.UniqueGift(
            id: 42, giftId: 7, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: .address("owner"),
            attributes: [
                .backdrop(name: "Sky", id: 1, innerColor: 0, outerColor: 0, patternColor: 0, textColor: 0, rarity: .legendary),
                .originalInfo(senderPeerId: nil, recipientPeerId: .init(1), date: 0, text: nil, entities: nil),
                .model(name: "Bird", file: file, rarity: .permille(0), crafted: true),
                .pattern(name: "Leaf", file: file, rarity: .permille(17)),
            ], availability: .init(issued: 1, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false,
            releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil,
            peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        )
    }
}
