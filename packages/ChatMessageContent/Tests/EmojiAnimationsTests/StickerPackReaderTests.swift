import AccountTestSupport
import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest
@testable import EmojiAnimations

final class StickerPackReaderTests: XCTestCase {
    private let pack = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)

    private typealias StickerPackRead = (keys: Set<String>, hash: Int32, items: [String: StickerPackItem])

    private func read(_ prepare: @escaping (EngineTestTransaction) -> Void, wanted: Set<String>) throws -> (pack: StickerPackRead?, hash: Int32?) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let account = try OfflineAccount.open(at: root.path).account
        let engine = TelegramEngine(account: account)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(root) }
        let done = expectation(description: "read")
        var result: (StickerPackRead?, Int32?)?
        let request = (engine.messages.debugApplySampleUpdates(prepare) |> map { _ in () } |> then(.single(())) |> mapToSignal { combineLatest(engine.stickers.localStickerPackSlice(reference: .animatedEmoji, keys: wanted), engine.stickers.localStickerPackHash(reference: .animatedEmoji)) } |> deliverOnMainQueue).start(next: { value in
            result = value
            done.fulfill()
        })
        addTeardownBlock { request.dispose() }
        wait(for: [done], timeout: 20)
        return try XCTUnwrap(result)
    }

    private func item(_ id: Int64, _ emoji: String) -> StickerPackItem {
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 0, size: nil, fileReference: nil, fileName: nil)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                     mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        return StickerPackItem(index: EngineItemCollectionItemIndex(index: Int32(id), id: id), file: file, indexKeys: [EngineMemoryBuffer(data: Data(emoji.utf8))])
    }

    private func info(_ hash: Int32) -> StickerPackCollectionInfo {
        return StickerPackCollectionInfo(id: pack, flags: [], accessHash: 0, title: "Kites", shortName: "kites", thumbnail: nil,
                                         thumbnailFileId: nil, immediateThumbnailData: nil, hash: hash, count: 2)
    }

    private func install(_ items: [StickerPackItem], hash: Int32, in transaction: EngineTestTransaction) {
        transaction.replaceItemCollections(namespace: pack.namespace, itemCollections: [(pack, info(hash), items)])
    }

    private func cache(_ items: [StickerPackItem], info: StickerPackCollectionInfo?, hash: Int32, in transaction: EngineTestTransaction) {
        guard let entry = EngineCodableEntry(CachedStickerPack(info: info, items: items, hash: hash)) else { return XCTFail("not encoded") }
        transaction.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(pack)), entry: entry)
    }

    func testAnInstalledPackGivesAllKeysAndOnlyTheWantedItems() throws {
        let read = try read({ self.install([self.item(1, "❤\u{fe0f}"), self.item(2, "🎈")], hash: 5, in: $0); self.cache([], info: self.info(9), hash: 9, in: $0) }, wanted: ["❤", "🪁"])
        XCTAssertEqual(read.pack?.keys, ["❤", "🎈"])
        XCTAssertEqual(read.pack?.items.mapValues(\.file.fileId.id), ["❤": 1])
        XCTAssertEqual(read.pack?.hash, 5)
        XCTAssertEqual(read.hash, 5)
    }

    func testACachedPackGivesAllKeysAndOnlyTheWantedItems() throws {
        let read = try read({ self.cache([self.item(1, "❤\u{fe0f}"), self.item(2, "🎈")], info: self.info(7), hash: 7, in: $0) }, wanted: ["🎈"])
        XCTAssertEqual(read.pack?.keys, ["❤", "🎈"])
        XCTAssertEqual(read.pack?.items.mapValues(\.file.fileId.id), ["🎈": 2])
        XCTAssertEqual(read.pack?.hash, 7)
        XCTAssertEqual(read.hash, 7)
    }

    func testACachedPackWithoutInfoIsNotRead() throws {
        let read = try read({ self.cache([self.item(1, "🎈")], info: nil, hash: 7, in: $0) }, wanted: ["🎈"])
        XCTAssertNil(read.pack)
        XCTAssertEqual(read.hash, 7)
    }

    func testNoStoredPackGivesNothing() throws {
        let read = try read({ _ in }, wanted: ["🎈"])
        XCTAssertNil(read.pack)
        XCTAssertNil(read.hash)
    }

    func testEmojiPayloadDataReadsStoredResourceThroughEngineResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(root) }
        let file = item(42, "🎲").file._parse()
        let bytes = Data("dice-payload".utf8)
        let cache = DicePayloadCache()
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.resource.id), data: bytes, synchronous: true)
        let done = expectation(description: "payload")
        var received: [EmojiPayloadData] = []
        let sub = (emojiPayloadData(files: [("🎲", file)], resources: engine.resources, cache: cache, queue: .mainQueue()) |> take(1)).start(next: { received = $0 }, completed: { done.fulfill() })
        defer { sub.dispose() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(received.map(\.0), ["🎲"])
        XCTAssertEqual(received.first?.1, bytes)
        XCTAssertEqual(cachedEmojiPayloadData(files: [("🎲", file)], cache: cache)?.first?.1, bytes)
    }
}
