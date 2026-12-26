import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class SavedMediaLimitTests: XCTestCase {
    private let gifs = Namespaces.OrderedItemList.CloudRecentGifs, stickers = Namespaces.OrderedItemList.CloudSavedStickers

    func testAGifIsSavedAtTheLimitAndTheOldestLeaves() throws {
        let postbox = try openStorage(), open = limits(["premium_purchase_blocked": .bool(false)])
        for (config, premium, count, kept, offered) in [
            (open, false, 199, 200, false), (open, false, 200, 200, true), (open, true, 200, 201, false), (open, true, 400, 400, false), (limits([:]), false, 200, 200, false),
        ] {
            try fill(postbox, gifs, count)
            XCTAssertEqual(config.saveGif(.standalone(media: file(1000)), postbox: postbox, count: count, isPremium: premium), offered, "\(premium) \(count)")
            XCTAssertEqual(try ids(postbox, gifs), [1000] + (1 ..< Int64(kept)), "\(premium) \(count)")
        }
    }

    func testAStickerIsSavedWithinTheLimitOfTheAccount() throws {
        let postbox = try openStorage(), limits = limits([:])
        for (premium, count, kept) in [(false, 4, 5), (false, 5, 5), (true, 5, 6), (true, 9, 10), (true, 10, 10)] {
            try fill(postbox, stickers, count)
            let before = try value(saveFavoriteSticker(file(1000), postbox: postbox, limit: limits.value(.favoriteStickers, premium: premium)) { _ in .never() })
            XCTAssertEqual(before, count, "\(premium) \(count)")
            XCTAssertEqual(try ids(postbox, stickers), [1000] + (1 ..< Int64(kept)), "\(premium) \(count)")
        }
    }

    func testAStickerOfAPackKeepsItsWords() throws {
        let postbox = try openStorage(), reference = StickerPackReference.id(id: 7, accessHash: 8), sticker = file(1000, pack: reference)
        let info = StickerPackCollectionInfo.Accessor(StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 7), flags: [], accessHash: 8, title: "Cats", shortName: "cats",
            thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 2))
        let items = [file(999), sticker].enumerated().map { StickerPackItem(index: .init(index: Int32($0), id: $1.fileId.id), file: $1, indexKeys: [ValueBoxKey($0 == 0 ? "a" : "b").toMemoryBuffer()]) }
        for (name, answers, words) in [
            ("in the pack", [.fetching, .result(info: info, items: items, installed: true)], ["b"]), ("not in the pack", [.result(info: info, items: [items[0]], installed: true)], []), ("no pack", [.fetching, .none], nil),
        ] as [(String, [LoadedStickerPack], [String]?)] {
            try fill(postbox, stickers, 7)
            var asked: [StickerPackReference] = []
            let before = try value(saveFavoriteSticker(sticker, postbox: postbox, limit: 10) { asked.append($0); return Signal { answers.forEach($0.putNext); return EmptyDisposable } })
            XCTAssertEqual(asked, [reference], name)
            XCTAssertEqual(before, words.map { _ in 7 }, name)
            XCTAssertEqual(try ids(postbox, stickers), (words == nil ? [] : [1000]) + (1 ... 7), name)
            let saved = try value(postbox.transaction { [stickers] in $0.getOrderedListItems(collectionId: stickers).first?.contents.get(SavedStickerItem.self) })
            XCTAssertEqual(saved?.stringRepresentations, words ?? [], name)
        }
    }

    private func limits(_ served: [String: JSON]) -> PremiumLimitConfig {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(served)
        return PremiumLimitConfig(appConfiguration: configuration)
    }

    private func file(_ id: Int64, pack: StickerPackReference? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id, size: 1, fileReference: nil, fileName: nil), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [.Sticker(displayText: "", packReference: pack, maskData: nil)], alternativeRepresentations: [])
    }

    private func fill(_ postbox: Postbox, _ list: Int32, _ count: Int) throws {
        let items = (1 ... Int64(count)).map { id -> OrderedItemListEntry in
            let entry = list == gifs ? CodableEntry(RecentMediaItem(file(id))) : CodableEntry(SavedStickerItem(file: file(id), stringRepresentations: []))
            return OrderedItemListEntry(id: RecentMediaItemId(MediaId(namespace: Namespaces.Media.CloudFile, id: id)).rawValue, contents: entry!)
        }
        try value(postbox.transaction { $0.replaceOrderedItemListItems(collectionId: list, items: items) })
    }

    private func ids(_ postbox: Postbox, _ list: Int32) throws -> [Int64] {
        try value(postbox.transaction { $0.getOrderedListItemIds(collectionId: list).map { RecentMediaItemId($0).mediaId.id } })
    }

    @discardableResult private func value<T>(_ signal: Signal<T, NoError>) throws -> T {
        let done = expectation(description: "Read the storage")
        var value: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0; done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 10)
        return try XCTUnwrap(value)
    }

    private func openStorage() throws -> Postbox {
        initializeAccountManagement()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let opening = openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
            isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try value(opening |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) }; return .complete() })
        _ = try value(combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize()))
        addTeardownBlock { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        return postbox
    }
}
