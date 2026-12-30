@testable import AccountTestSupport
import Foundation
@testable import InAppSettings
import SwiftSignalKit
@_spi(Testing) @testable import TelegramCore
import XCTest
@testable import TelegramContext

final class SavedMediaLimitTests: XCTestCase {
    private let gifs = Namespaces.OrderedItemList.CloudRecentGifs, stickers = Namespaces.OrderedItemList.CloudSavedStickers
    private let limits = PremiumLimitConfig(appConfiguration: AppConfiguration(data: .dictionary([:]), hash: 0))
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func value<T>(_ signal: Signal<T, NoError>) throws -> T { try OfflineAccount.first(signal, timeout: 10) }
    override func tearDown() { OfflineAccount.removeAccountDirectory(root) }

    func testFolderAndStickerSettingsKeepTheOtherPreferences() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
        let read = { (key: EngineRawValueBoxKey) in try self.value(engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key))) }
        var other = [ApplicationSpecificPreferencesKeys.instantViewAppearance: EnginePreferencesEntry(InstantViewAppearance.defaultSettings.with(\.fontSerif, true)),
                     ApplicationSpecificPreferencesKeys.someSettings: EnginePreferencesEntry(SomeAccountSettings(lastChatReindexTime: nil, appVersion: "12", focusIntentStatusFallback: nil, focusIntentStatusActive: nil, focusIntentStatusEnabled: true))]
        for (key, entry) in other { try value(engine.preferences.update(id: key) { _ in entry } |> map { _ in } |> then(.single(()))) }
        func check<S: Codable, T>(_ key: EngineRawValueBoxKey, _ initial: S, _ first: @escaping (S) -> S, _ second: @escaping (S) -> S, _ update: (TelegramEngine, @escaping (S) -> S) -> Signal<T, NoError>, emissions: Int) throws {
            XCTAssertNil(try read(key))
            for (change, expected) in [({ $0 }, initial), (first, first(initial)), (second, second(first(initial)))] as [((S) -> S, S)] {
                XCTAssertEqual(try value(update(engine, change) |> map { _ in 1 } |> reduceLeft(value: 0, f: +)), emissions)
                XCTAssertEqual(try read(key), EnginePreferencesEntry(expected))
            }
            XCTAssertNotEqual(try read(key), EnginePreferencesEntry(second(initial)))
            other[key] = EnginePreferencesEntry(second(first(initial)))
        }
        try check(ApplicationSpecificPreferencesKeys.chatListSettings, .defaultValue, { $0.with(\.sidebar, true) }, { $0.with(\.interacted, true) }, updateChatListFolderSettings, emissions: 0)
        try check(ApplicationSpecificPreferencesKeys.stickerSettings, .defaultSettings, { $0.with(\.dynamicPackOrder, false) }, { $0.with(\.emojiStickerSuggestionMode, .none) }, updateStickerSettingsInteractively, emissions: 1)
        for (key, entry) in other { XCTAssertEqual(try read(key), try XCTUnwrap(entry)) }
    }

    func testASettingOfAnAccountStartsWithItsDefaultAndKeepsEveryOther() throws {
        let keys = ApplicationSpecificPreferencesKeys.self
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
        let read = { (key: EngineRawValueBoxKey) in try self.value(engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key))) }
        func check<Setting: Codable>(_ key: EngineRawValueBoxKey, _ initial: Setting, _ first: @escaping (Setting) -> Setting, _ second: @escaping (Setting) -> Setting, _ update: (@escaping (Setting) -> Setting) -> Signal<Void, NoError>) throws -> () throws -> Void {
            XCTAssertNil(try read(key))
            for (change, expected) in [({ $0 }, initial), (first, first(initial)), (second, second(first(initial)))] as [((Setting) -> Setting, Setting)] {
                XCTAssertEqual(try value(update(change) |> map { 1 } |> reduceLeft(value: 0, f: +)), 1)
                XCTAssertEqual(try read(key), EnginePreferencesEntry(expected))
            }
            XCTAssertNotEqual(try read(key), EnginePreferencesEntry(second(initial)))
            return { XCTAssertEqual(try read(key), EnginePreferencesEntry(second(first(initial)))) }
        }
        let kept = [
            try check(keys.instantViewAppearance, InstantViewAppearance.defaultSettings, { $0.with(\.fontSerif, true) }, { $0 }) { updateInstantViewAppearanceSettingsInteractively(engine: engine, $0) },
            try check(keys.someSettings, SomeAccountSettings.defaultSettings, { var settings = $0; settings.appVersion = "12"; return settings }, { var settings = $0; settings.focusIntentStatusEnabled = true; return settings }) { updateSomeSettingsInteractively(engine: engine, $0) },
        ]
        try kept.forEach { try $0() }
        XCTAssertTrue(try value(ivAppearance(engine: engine)).fontSerif)
    }

    func testARecentEmojiKeepsTheOtherPartsOfTheEntry() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
        let files = [EngineMedia.Id(namespace: 0, id: 1), EngineMedia.Id(namespace: 0, id: 2)]
        let first = RecentUsedEmoji.defaultSettings.removingEmoji("👍").removingEmoji("😂").emojies
        let skin = EmojiSkinModifier(emoji: "👋", modifier: "🏽")
        for update in [saveAnimatedUsedEmoji(files, engine: engine), modifySkinEmoji(skin.emoji, modifier: skin.modifier, recentEmoji: nil, engine: engine), saveUsedEmoji(["👍"], engine: engine),
                       removeUsedEmoji("😂", engine: engine), removeAnimatedUsedEmoji(files[0], engine: engine)] { try value(update) }
        let stored = try value(recentUsedEmoji(engine: engine))
        XCTAssertEqual(stored.animated, [files[1]])
        XCTAssertEqual(stored.skinModifiers, [skin])
        XCTAssertEqual(stored.emojies.prefix(9), EnginePreferencesEntry(RecentUsedEmoji(emojies: ["👍"] + first, animated: [], skinModifiers: []))?.get(RecentUsedEmoji.self)?.emojies.prefix(9))
        try value(clearUsedEmoji(engine: engine))
        XCTAssertTrue(try value(recentUsedEmoji(engine: engine)).isValueEqual(to: RecentUsedEmoji(emojies: [], animated: [], skinModifiers: [skin])))
    }

    func testAGifIsSavedAtTheLimitAndTheOldestLeaves() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account), postbox = engine.account.postbox
        let open = PremiumLimitConfig(appConfiguration: AppConfiguration(data: .dictionary(["premium_purchase_blocked": .bool(false)]), hash: 0))
        for (config, premium, count, kept, offered) in [
            (open, false, 199, 200, false), (open, false, 200, 200, true), (open, true, 200, 201, false), (open, true, 400, 400, false), (limits, false, 200, 200, false),
        ] {
            try fill(postbox, gifs, count)
            XCTAssertEqual(config.saveGif(.standalone(media: file(1000)), engine: engine, count: count, isPremium: premium), offered, "\(premium) \(count)")
            XCTAssertEqual(try ids(postbox, gifs), [1000] + (1 ..< Int64(kept)), "\(premium) \(count)")
        }
    }

    func testAStickerIsSavedWithinTheLimitOfTheAccount() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account), postbox = engine.account.postbox
        for (premium, count, kept) in [(false, 4, 5), (false, 5, 5), (true, 5, 6), (true, 9, 10), (true, 10, 10)] {
            try fill(postbox, stickers, count)
            let before = try value(saveFavoriteSticker(file(1000), engine: engine, limit: limits.value(.favoriteStickers, premium: premium)) { _ in .never() })
            XCTAssertEqual(before, count, "\(premium) \(count)")
            XCTAssertEqual(try ids(postbox, stickers), [1000] + (1 ..< Int64(kept)), "\(premium) \(count)")
        }
    }

    func testAStickerOfAPackKeepsItsWords() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account), postbox = engine.account.postbox, reference = StickerPackReference.id(id: 7, accessHash: 8), sticker = file(1000, pack: reference)
        let info = StickerPackCollectionInfo.Accessor(StickerPackCollectionInfo(id: EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 7), flags: [], accessHash: 8, title: "Cats", shortName: "cats",
            thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 2))
        let items = [file(999), sticker].enumerated().map { StickerPackItem(index: .init(index: Int32($0), id: $1.fileId.id), file: $1, indexKeys: [EngineRawValueBoxKey($0 == 0 ? "a" : "b").toMemoryBuffer()]) }
        for (name, answers, words) in [
            ("in the pack", [.fetching, .result(info: info, items: items, installed: true)], ["b"]), ("not in the pack", [.result(info: info, items: [items[0]], installed: true)], []), ("no pack", [.fetching, .none], nil),
        ] as [(String, [LoadedStickerPack], [String]?)] {
            try fill(postbox, stickers, 7)
            var asked: [StickerPackReference] = []
            let before = try value(saveFavoriteSticker(sticker, engine: engine, limit: 10) { asked.append($0); return Signal { answers.forEach($0.putNext); return EmptyDisposable } })
            XCTAssertEqual(asked, [reference], name)
            XCTAssertEqual(before, words.map { _ in 7 }, name)
            XCTAssertEqual(try ids(postbox, stickers), (words == nil ? [] : [1000]) + (1 ... 7), name)
            let saved = try value(postbox.transaction { [stickers] in $0.getOrderedListItems(collectionId: stickers).first?.contents.get(SavedStickerItem.self) })
            XCTAssertEqual(saved?.stringRepresentations, words ?? [], name)
        }
    }

    func testOnlyMediaWhoseMessagesHaveAllExpiredLeavesTheDisk() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account), postbox = engine.account.postbox, box = postbox.mediaBox, user = Namespaces.Peer.CloudUser, expired = TelegramMediaExpiredContent(data: .voiceMessage), kept = ["shared", "waiting", "failed", "playing", "secret-file-1-2"]
        let messages: [(String, EnginePeer.Id.Namespace, Int32, EngineRawMedia)] = (0 ..< 250).map { ("once\($0)", user, 0, expired) } + [("shared", user, 0, expired), ("shared", user, 0, file(1)), ("waiting", user, 0, file(2)), ("failed", user, 1, file(3)),
            ("playing", user, 0, expired), ("secret-file-1-2", Namespaces.Peer.SecretChat, 1, file(4))]
        let stored = messages.enumerated().map { index, item in
            EngineTestStoreMessage(id: EngineMessage.Id(peerId: EnginePeer.Id(namespace: item.1, id: ._internalFromInt64Value(5)), namespace: item.2, id: Int32(index + 1)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [],
                         globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [item.3])
        }
        _ = try value(postbox.transaction { $0.addMessages(stored, location: .Random) })
        for (message, item) in zip(stored, messages) {
            guard case let .Id(id) = message.id else { continue }
            for reference in [EngineTestStorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), .init(peerId: id.peerId.toInt64(), messageNamespace: UInt8(id.namespace), messageId: id.id)] { box.storageBox.add(reference: reference, to: Data(item.0.utf8), contentType: 0) }
        }
        for name in Set(messages.map(\.0)).flatMap({ [$0, "cache/\($0):first-frame"] }) + ["cache/secret-file-3-2:first-frame"] { try Data([1]).write(to: URL(fileURLWithPath: box.basePath + "/" + name)) }
        XCTAssertTrue(FileManager.default.createFile(atPath: box.basePath + "/secret-file-3-2_partial", contents: nil))
        func left() throws -> [Set<String>] {
            _ = try value(engine.resources.removeExpiredMedia() |> map { _ in } |> then(.single(())))
            let names = messages.map(\.0) + ["secret-file-3-2"]
            return [("", ""), ("cache/", ":first-frame")].map { folder, ending in Set(names.filter { FileManager.default.fileExists(atPath: box.basePath + "/" + folder + $0 + ending) }) }
        }
        let playing = box.keepResource(id: EngineRawMediaResourceId("playing")).start()
        XCTAssertEqual(try left(), [Set(kept), Set(kept)])
        playing.dispose()
        XCTAssertEqual(try left(), [Set(kept).subtracting(["playing"]), Set(kept).subtracting(["playing"])])
    }

    private func file(_ id: Int64, pack: StickerPackReference? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id, size: 1, fileReference: nil, fileName: nil), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [.Sticker(displayText: "", packReference: pack, maskData: nil)], alternativeRepresentations: [])
    }

    private func fill(_ postbox: EngineTestDatabase, _ list: Int32, _ count: Int) throws {
        let items = (1 ... Int64(count)).map { id -> EngineOrderedItemListEntry in
            let entry = list == gifs ? EngineCodableEntry(RecentMediaItem(file(id))) : EngineCodableEntry(SavedStickerItem(file: file(id), stringRepresentations: []))
            return EngineOrderedItemListEntry(id: RecentMediaItemId(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id)).rawValue, contents: entry!)
        }
        try value(postbox.transaction { $0.replaceOrderedItemListItems(collectionId: list, items: items) })
    }

    private func ids(_ postbox: EngineTestDatabase, _ list: Int32) throws -> [Int64] {
        try value(postbox.transaction { $0.getOrderedListItemIds(collectionId: list).map { RecentMediaItemId($0).mediaId.id } })
    }
}
