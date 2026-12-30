import TelegramCore
import XCTest
@testable import UniqueGiftBackground

final class UniqueGiftBackgroundContentTests: XCTestCase {
    private let expected = UniqueGiftBackgroundContent(colors: UniqueGiftColors(centerRGB: 0x336699, edgeRGB: 0xffffff, patternRGB: 0x000102), pattern: .fileId(77))

    private func content(_ attributes: StarGift.UniqueGift.Attribute...) -> UniqueGiftBackgroundContent? {
        UniqueGiftBackgroundContent(gift: StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: attributes, availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
    }

    func testAttributesOfAGiftGiveTheColorsAndThePatternWithoutTheTopByte() {
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 77), partialReference: nil, resource: LocalFileMediaResource(fileId: 77), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
        let pattern = StarGift.UniqueGift.Attribute.pattern(name: "Stars", file: file, rarity: .permille(5))
        let backdrop = StarGift.UniqueGift.Attribute.backdrop(name: "Sky", id: 1, innerColor: Int32(bitPattern: 0xff336699), outerColor: -1, patternColor: 0x000102, textColor: 0, rarity: .permille(5))
        XCTAssertEqual(content(pattern, backdrop), expected)
        XCTAssertNil(content(pattern))
        XCTAssertNil(content(backdrop)?.pattern)
    }

    func testOnlyACollectibleEmojiStatusHasABackdrop() {
        let gift = PeerEmojiStatus.Content.starGift(id: 1, fileId: 2, title: "", slug: "", patternFileId: 77, innerColor: 0x336699, outerColor: 0xffffff, patternColor: 0x000102, textColor: 0)
        XCTAssertEqual(UniqueGiftBackgroundContent(emojiStatus: PeerEmojiStatus(content: gift, expirationDate: nil)), expected)
        XCTAssertNil(UniqueGiftBackgroundContent(emojiStatus: PeerEmojiStatus(content: .emoji(fileId: 2), expirationDate: nil)))
    }
}
