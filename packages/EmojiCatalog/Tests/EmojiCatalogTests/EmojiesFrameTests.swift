import EmojiCatalog
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class EmojiesFrameTests: XCTestCase {
    private func item(_ id: Int64, _ emoji: String = "🪁", premium: Bool = true) -> StickerPackItem {
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 0, size: nil, fileReference: nil, fileName: nil)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil,
                                     attributes: [.CustomEmoji(isPremium: premium, isSingleColor: false, alt: emoji, packReference: nil)], alternativeRepresentations: [])
        return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(id), id: id), file: file, indexKeys: [MemoryBuffer(data: Data(emoji.utf8))])
    }

    private func info(_ id: Int64, _ title: String = "Kites") -> StickerPackCollectionInfo {
        StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: id), flags: [], accessHash: 0, title: title, shortName: "kites", thumbnail: nil,
                                  thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 2)
    }

    private func installed(_ id: Int64, _ items: [StickerPackItem]) -> EmojiesPack {
        EmojiesPack(kind: .installed, info: info(id), items: items.map { EmojiesItem(light: $0, collectionId: info(id).id) }, first: items.first)
    }

    private func featured(_ id: Int64, _ items: [StickerPackItem], title: String = "Kites") -> EmojiesPack {
        EmojiesPack(kind: .featured, info: info(id, title), items: items.map(EmojiesItem.init), first: items.first)
    }

    private func file(_ id: Int64) -> MediaId { MediaId(namespace: Namespaces.Media.CloudFile, id: id) }

    private func values(_ list: Value?, _ field: String) -> [Value?]? {
        list?.asList?.map { value in
            guard case let .record(record) = value else { return nil }
            return record[field]
        }
    }

    func testTheEmojiOfAGroupStayFreeInTheRecentsWhenItsSetIsInstalled() {
        var frame = EmojiesFrame()
        let recent = frame.recent([file(9), file(2), file(3), file(1)], in: [EmojiesPack(group: info(7), [item(1), item(2)]), installed(7, [item(1), item(2)]), installed(8, [item(3)])])
        XCTAssertEqual(values(recent, "id"), ["5_2", "5_3", "5_1"])
        XCTAssertEqual(values(recent, "isPremium"), [false, true, false])
        XCTAssertEqual(frame.items.mapValues(\.isPremium), [file(1): false, file(2): false, file(3): true])
    }

    func testAnEmojiOfAGroupIsFoundAsTheFreeOneWhenItsSetIsInstalledOrTrending() {
        for other in [installed(7, [item(1)]), featured(7, [item(1)])] {
            var frame = EmojiesFrame()
            frame.add([EmojiesPack(group: info(7), [item(1)]), other, featured(8, [item(2)])])
            XCTAssertEqual(frame.items.mapValues(\.isPremium), [file(1): false, file(2): true])
            XCTAssertEqual(frame.items[file(1)]?.attached?.file._parse().isPremiumEmoji, false)
            XCTAssertEqual(frame.packs["7"]?.kind, .group)
        }
    }

    func testWithoutAGroupTheLastSetGivesTheItemAndTheFirstLoadedOneTheSet() {
        var frame = EmojiesFrame()
        frame.add([installed(7, []), installed(8, [item(1)]), featured(7, [item(1)]), featured(8, [item(2, premium: false)])])
        XCTAssertEqual(frame.items.mapValues(\.isPremium), [file(1): true, file(2): false])
        XCTAssertNotNil(frame.items[file(1)]?.attached)
        XCTAssertEqual(frame.packs.mapValues(\.kind), ["7": .featured, "8": .installed])
        XCTAssertEqual(values(frame.recent([file(1)], in: [installed(8, [item(1)])]), "isPremium"), [true])
    }

    func testFoundSetsKeepTheirOrderAndTheirItems() {
        func entry(_ pack: Int64, _ item: StickerPackItem) -> ItemCollectionViewEntry {
            ItemCollectionViewEntry(index: ItemCollectionViewEntryIndex(collectionIndex: 0, collectionId: info(pack).id, itemIndex: item.index), item: item)
        }
        var frame = EmojiesFrame()
        let found = frame.found(FoundStickerSets(infos: [(info(8).id, info(8, "Boats"), nil, true), (info(7).id, info(7), nil, false)], entries: [entry(7, item(2)), entry(8, item(3)), entry(7, item(1))]))
        XCTAssertEqual(found, [
            "infos": [["id": "8", "title": "Boats", "installed": true], ["id": "7", "title": "Kites", "installed": false]],
            "entries": .list([(7, 2), (8, 3), (7, 1)].map { ["pack": .string(String($0.0)), "item": EmojiesItem(item($0.1)).record()] }),
        ])
        XCTAssertEqual(frame.packs.mapValues { $0.items.map(\.fileId) }, ["8": [file(3)], "7": [file(2), file(1)]])
        XCTAssertEqual(Set(frame.items.keys), [file(1), file(2), file(3)])
    }

    func testRecordsFollowAChangedOrRemovedSet() {
        let records = EmojiesPackRecords(), kites = featured(7, [item(1, "🪁"), item(2, "🎈")]), boats = featured(8, [item(3, "⛵")])
        let first = records.update([kites, boats])
        XCTAssertEqual(values(.list(first.values), "id"), ["7", "8"])
        XCTAssertEqual(first.candidates.map(\.1), [["🪁"], ["🎈"], ["⛵"]])
        XCTAssertEqual(records.update([kites, boats]).values, first.values)
        let next = records.update([featured(8, [item(4, "🚤")], title: "Fast boats")])
        XCTAssertEqual(values(.list(next.values), "title"), ["Fast boats"])
        XCTAssertEqual(next.candidates.map(\.0.file.fileId), [file(4)])
        XCTAssertEqual(records.update([installed(7, [item(1)])]).candidates.count, 0)
    }

    func testAKeyGivesTheSameIdBackAndABrokenKeyNone() {
        for id in [MediaId(namespace: 0, id: 5), MediaId(namespace: -1, id: .min), MediaId(namespace: .max, id: -7)] {
            XCTAssertEqual(EmojiesItem.parseKey("\(id.namespace)_\(id.id)"), id)
        }
        for key in ["", "_", "5", "0_", "_5", "a_5", "0_5_6", "3000000000_1", "0_ 5"] {
            XCTAssertNil(EmojiesItem.parseKey(key), key)
        }
        XCTAssertEqual(EmojiesItem.parseKey(EmojiesItem(item(6)).key), file(6))
    }
}
