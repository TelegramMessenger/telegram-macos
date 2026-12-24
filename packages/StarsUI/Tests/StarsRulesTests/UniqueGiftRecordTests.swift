import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import StarsRules

final class UniqueGiftRecordTests: XCTestCase {
    private func file(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
    }

    private func gift(_ attributes: [StarGift.UniqueGift.Attribute], value: Int64? = nil) -> StarGift.UniqueGift {
        StarGift.UniqueGift(id: 1, giftId: 2, title: "Desk Calendar", number: 234, slug: "DeskCalendar-234", owner: .address("owner"),
                            attributes: attributes, availability: .init(issued: 1, total: 1000), giftAddress: nil, resellAmounts: nil,
                            resellForTonOnly: false, releasedBy: nil, valueAmount: value, valueCurrency: "USD", valueUsdAmount: nil, flags: [],
                            themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
    }

    func testAGiftIsDrawnFromItsModelPatternAndBackdrop() {
        let record = gift([
            .backdrop(name: "Night", id: 1, innerColor: 0x112233, outerColor: -1, patternColor: 0x000001, textColor: 0, rarity: .permille(12)),
            .model(name: "Paper", file: file(5), rarity: .legendary, crafted: false),
            .pattern(name: "Stars", file: file(7), rarity: .rare),
        ], value: 1250).loomRecord
        let expected: Value = [
            "slug": "DeskCalendar-234", "name": "Desk Calendar", "number": 234, "sticker": "sticker:5",
            "backdrop": ["center": 0x112233, "edge": 0xFFFFFF, "pattern": 1, "patternId": "7"],
            "attributes": [
                ["id": "backdrop", "value": "Night", "rarity": 12],
                ["id": "model", "value": "Paper", "rarity": "legendary"],
                ["id": "pattern", "value": "Stars", "rarity": "rare"],
            ],
            "value": ["amount": 1250, "currency": "USD"],
        ]
        XCTAssertEqual(record, expected)
    }

    func testAGiftWithoutAttributesHasNoPictureAndNoPrice() {
        guard case let .record(record) = gift([]).loomRecord else { return XCTFail("not a record") }
        for key in ["sticker", "backdrop", "value"] { XCTAssertEqual(record[key], .null, key) }
        XCTAssertEqual(record["attributes"], [])
    }
}
