import Foundation
import Postbox
import TelegramCore
import FoundationUtils

struct StickerPackRead {
    let keys: Set<String>
    let hash: Int32?
    let items: [String: StickerPackItem]
}

private struct RawCodingKey: CodingKey {
    let stringValue: String

    init(_ stringValue: String) {
        self.stringValue = stringValue
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        return nil
    }

    var intValue: Int? {
        return nil
    }
}

private struct RawCachedStickerPack: Decodable {
    let items: [AdaptedPostboxDecoder.RawObjectData]
    let hash: Int32
    let hasInfo: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: RawCodingKey.self)
        if container.contains(RawCodingKey("ind")) {
            self.hasInfo = true
        } else if container.contains(RawCodingKey("in")) {
            self.hasInfo = !(try container.decodeNil(forKey: RawCodingKey("in")))
        } else {
            self.hasInfo = false
        }
        self.items = try container.decode([AdaptedPostboxDecoder.RawObjectData].self, forKey: RawCodingKey("it"))
        self.hash = try container.decode(Int32.self, forKey: RawCodingKey("h"))
    }
}

private struct RawCachedStickerPackHash: Decodable {
    let hash: Int32

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: RawCodingKey.self)
        self.hash = try container.decode(Int32.self, forKey: RawCodingKey("h"))
    }
}

private func rawStickerPackItemKey(_ data: Data) -> String? {
    return data.withUnsafeBytes { bytes -> String? in
        guard let base = bytes.baseAddress, bytes.count > 0 else {
            return nil
        }
        let buffer = MemoryBuffer(memory: UnsafeMutableRawPointer(mutating: base), capacity: bytes.count, length: bytes.count, freeWhenDone: false)
        guard let first = PostboxDecoder(buffer: buffer).decodeBytesArrayForKey("s").first else {
            return nil
        }
        return String(decoding: UnsafeRawBufferPointer(start: first.memory, count: first.length), as: UTF8.self).withoutColorizer
    }
}

private func stickerPackCacheEntryId(_ collectionId: ItemCollectionId) -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(collectionId))
}

func readStickerPack(transaction: Transaction, collectionId: ItemCollectionId, wanted: Set<String>) -> StickerPackRead? {
    if let info = transaction.getItemCollectionInfo(collectionId: collectionId) as? StickerPackCollectionInfo {
        let items = transaction.getItemCollectionItems(collectionId: collectionId).compactMap { $0 as? StickerPackItem }
        if !items.isEmpty {
            var keys = Set<String>()
            var found: [String: StickerPackItem] = [:]
            for item in items {
                guard let key = item.getStringRepresentationsOfIndexKeys().first?.withoutColorizer else {
                    continue
                }
                keys.insert(key)
                if wanted.contains(key) {
                    found[key] = item
                }
            }
            return StickerPackRead(keys: keys, hash: info.hash, items: found)
        }
    }
    guard let pack = transaction.retrieveItemCacheEntry(id: stickerPackCacheEntryId(collectionId))?.get(RawCachedStickerPack.self), pack.hasInfo else {
        return nil
    }
    var keys = Set<String>()
    keys.reserveCapacity(pack.items.count)
    var found: [String: StickerPackItem] = [:]
    for raw in pack.items {
        guard let key = rawStickerPackItemKey(raw.data) else {
            continue
        }
        keys.insert(key)
        if wanted.contains(key) {
            found[key] = StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: raw.data)))
        }
    }
    return StickerPackRead(keys: keys, hash: pack.hash, items: found)
}

func readStickerPackHash(transaction: Transaction, collectionId: ItemCollectionId) -> Int32? {
    if let info = transaction.getItemCollectionInfo(collectionId: collectionId) as? StickerPackCollectionInfo {
        return info.hash
    }
    return transaction.retrieveItemCacheEntry(id: stickerPackCacheEntryId(collectionId))?.get(RawCachedStickerPackHash.self)?.hash
}
