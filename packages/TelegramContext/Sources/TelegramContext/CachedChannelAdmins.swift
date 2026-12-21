import Postbox
import TelegramCore

import SwiftSignalKit


public enum CachedChannelAdminRank: Codable, Equatable {
    case owner(String?)
    case admin(String?)
    case member(String?)

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        let value: Int32 = try container.decode(Int32.self, forKey: "v")
        let rank = try container.decodeIfPresent(String.self, forKey: "s")
        switch value {
        case 0:
            self = .owner(rank)
        case 1:
            self = .admin(rank)
        case 2:
            self = .owner(rank)
        case 3:
            self = .member(rank)
        default:
            self = .admin(rank)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        switch self {
        case let .owner(rank):
            try container.encode(0 as Int32, forKey: "v")
            try container.encodeIfPresent(rank, forKey: "s")
        case let .admin(rank):
            try container.encode(1 as Int32, forKey: "v")
            try container.encodeIfPresent(rank, forKey: "s")
        case let .member(rank):
            try container.encode(3 as Int32, forKey: "v")
            try container.encodeIfPresent(rank, forKey: "s")
        }
    }
}

public final class CachedChannelAdminRanks: Codable {
    private struct DictionaryKey: Codable, Hashable {
        public var key: PeerId

        public init(_ key: PeerId) {
            self.key = key
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)

            self.key = PeerId(try container.decode(Int64.self, forKey: "k"))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)

            try container.encode(self.key.toInt64(), forKey: "k")
        }
    }
    
    public let ranks: [PeerId: CachedChannelAdminRank]
    
    public init(ranks: [PeerId: CachedChannelAdminRank]) {
        self.ranks = ranks
    }
    
    private struct DecodedRanks: Decodable {
        let values: [PeerId: CachedChannelAdminRank]

        init(from decoder: Decoder) throws {
            var entries = try decoder.unkeyedContainer()
            var ranks: [PeerId: CachedChannelAdminRank] = [:]
            if let count = entries.count, count > 2 {
                ranks.reserveCapacity(count / 2)
            }
            while !entries.isAtEnd {
                let id = try entries.decode(DictionaryKey.self).key
                guard !entries.isAtEnd else {
                    throw DecodingError.dataCorruptedError(in: entries, debugDescription: "Missing admin rank")
                }
                ranks[id] = try entries.decode(CachedChannelAdminRank.self)
            }
            values = ranks
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        ranks = try container.decode(DecodedRanks.self, forKey: "ranks").values
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        var mappedDict: [DictionaryKey: CachedChannelAdminRank] = [:]
        if self.ranks.count > 1 {
            mappedDict.reserveCapacity(self.ranks.count)
        }
        for (k, v) in self.ranks {
            mappedDict[DictionaryKey(k)] = v
        }
        try container.encode(mappedDict, forKey: "ranks")
    }
    
    public static func cacheKey(peerId: PeerId) -> ValueBoxKey {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: peerId.toInt64())
        return key
    }
}


public func cachedChannelAdminRanksEntryId(peerId: PeerId) -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: 100, key: CachedChannelAdminRanks.cacheKey(peerId: peerId))
}

func updateCachedChannelAdminRanks(postbox: Postbox, peerId: PeerId, ranks: Dictionary<PeerId, CachedChannelAdminRank>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if let entry = CodableEntry(CachedChannelAdminRanks(ranks: ranks)) {
            transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: 100, key: CachedChannelAdminRanks.cacheKey(peerId: peerId)), entry: entry)
        }
    }
}
