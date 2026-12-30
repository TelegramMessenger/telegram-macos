import TelegramCore
import XCTest
@testable import UniqueGiftBackground

final class UniqueGiftBackgroundContentTests: XCTestCase {
    private let pattern = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 77), partialReference: nil, resource: LocalFileMediaResource(fileId: 77), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
    private let colors = UniqueGiftColors(centerRGB: 0xabcdef, edgeRGB: 0x123456, patternRGB: 0x654321)

    private var attributes: [StarGift.UniqueGift.Attribute] {
        [.pattern(name: "Stars", file: pattern, rarity: .permille(5)), .backdrop(name: "Sky", id: 1, innerColor: 0xabcdef, outerColor: 0x123456, patternColor: 0x654321, textColor: 0, rarity: .permille(5))]
    }

    func testAttributesGiveTheColorsAndThePattern() {
        let content = UniqueGiftBackgroundContent(attributes: attributes)
        XCTAssertEqual(content, UniqueGiftBackgroundContent(colors: colors, pattern: .fileId(77)))
        XCTAssertNil(UniqueGiftBackgroundContent(attributes: Array(attributes.prefix(1))))
        XCTAssertNil(UniqueGiftBackgroundContent(attributes: Array(attributes.suffix(1)))?.pattern)
    }

    func testGiftGivesItsAttributes() {
        let gift = StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: attributes, availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        XCTAssertEqual(UniqueGiftBackgroundContent(gift: .unique(gift)), UniqueGiftBackgroundContent(attributes: attributes))
    }

    func testOnlyACollectibleEmojiStatusHasABackdrop() {
        let gift = PeerEmojiStatus.Content.starGift(id: 1, fileId: 2, title: "", slug: "", patternFileId: 77, innerColor: 0xabcdef, outerColor: 0x123456, patternColor: 0x654321, textColor: 0)
        XCTAssertEqual(UniqueGiftBackgroundContent(emojiStatus: PeerEmojiStatus(content: gift, expirationDate: nil)), UniqueGiftBackgroundContent(colors: colors, pattern: .fileId(77)))
        XCTAssertNil(UniqueGiftBackgroundContent(emojiStatus: PeerEmojiStatus(content: .emoji(fileId: 2), expirationDate: nil)))
    }

    func testColorsIgnoreTheTopByte() {
        let colors = UniqueGiftColors(center: Int32(bitPattern: 0xff336699), edge: -1, pattern: 0x000102)
        XCTAssertEqual([colors.center, colors.edge, colors.pattern], [0x336699, 0xffffff, 0x000102])
    }
}
