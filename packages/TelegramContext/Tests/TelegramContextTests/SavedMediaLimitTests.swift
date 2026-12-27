import AccountTestSupport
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

    func testOnlyMediaWhoseMessagesHaveAllExpiredLeavesTheDisk() throws {
        let postbox = try openStorage(), box = postbox.mediaBox, user = Namespaces.Peer.CloudUser, expired = TelegramMediaExpiredContent(data: .voiceMessage), kept = ["shared", "waiting", "failed", "playing", "secret-file-1-2"]
        let messages: [(String, PeerId.Namespace, Int32, Media)] = (0 ..< 250).map { ("once\($0)", user, 0, expired) } + [("shared", user, 0, expired), ("shared", user, 0, file(1)), ("waiting", user, 0, file(2)), ("failed", user, 1, file(3)),
            ("playing", user, 0, expired), ("secret-file-1-2", Namespaces.Peer.SecretChat, 1, file(4))]
        let stored = messages.enumerated().map { index, item in
            StoreMessage(id: MessageId(peerId: PeerId(namespace: item.1, id: ._internalFromInt64Value(5)), namespace: item.2, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [],
                         globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [item.3])
        }
        _ = try value(postbox.transaction { $0.addMessages(stored, location: .Random) })
        for (message, item) in zip(stored, messages) {
            guard case let .Id(id) = message.id else { continue }
            for reference in [StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), .init(peerId: id.peerId.toInt64(), messageNamespace: UInt8(id.namespace), messageId: id.id)] { box.storageBox.add(reference: reference, to: Data(item.0.utf8), contentType: 0) }
        }
        for name in Set(messages.map(\.0)).flatMap({ [$0, "cache/\($0):first-frame"] }) + ["cache/secret-file-3-2:first-frame"] { try Data([1]).write(to: URL(fileURLWithPath: box.basePath + "/" + name)) }
        XCTAssertTrue(FileManager.default.createFile(atPath: box.basePath + "/secret-file-3-2_partial", contents: nil))
        func left() throws -> [Set<String>] {
            _ = try value(postbox.removeExpiredMedia() |> map { _ in } |> then(.single(())))
            let names = messages.map(\.0) + ["secret-file-3-2"]
            return [("", ""), ("cache/", ":first-frame")].map { folder, ending in Set(names.filter { FileManager.default.fileExists(atPath: box.basePath + "/" + folder + $0 + ending) }) }
        }
        let playing = box.keepResource(id: MediaResourceId("playing")).start()
        XCTAssertEqual(try left(), [Set(kept), Set(kept)])
        playing.dispose()
        XCTAssertEqual(try left(), [Set(kept).subtracting(["playing"]), Set(kept).subtracting(["playing"])])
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
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        return try OfflineAccount.database(at: root.path)
    }
}
