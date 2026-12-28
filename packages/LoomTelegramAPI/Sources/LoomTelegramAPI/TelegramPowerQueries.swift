import Foundation
import LoomCore
import TelegramRust

public enum TelegramPowerQueryRecords {
    public static func messageAnalytics(
        peerId: String, scannedCount: Int, truncated: Bool, fromTimestamp: Int?, toTimestamp: Int?, countsByDay: [Value],
        countsByHour: [Value], countsBySender: [Value], topWords: [Value], mediaBreakdown: Value, totalWords: Int,
        avgCharsPerMessage: Double, computeMs: Double
    ) -> Value {
        .record([
            "peerId": .string(peerId), "scannedCount": .int(scannedCount), "truncated": .bool(truncated),
            "fromTimestamp": fromTimestamp.map(Value.int) ?? .null, "toTimestamp": toTimestamp.map(Value.int) ?? .null,
            "countsByDay": .list(countsByDay), "countsByHour": .list(countsByHour), "countsBySender": .list(countsBySender),
            "topWords": .list(topWords), "mediaBreakdown": mediaBreakdown, "totalWords": .int(totalWords),
            "avgCharsPerMessage": .double(avgCharsPerMessage), "computeMs": .double(computeMs),
        ])
    }

    private static let hitShape = LoomShape.builder(["chatTitle", "matchedTerms", "message", "peerId", "score", "snippet"])
    private static let pageShape = LoomShape.builder(["items", "nextCursor", "query", "totalScanned", "truncated"])

    fileprivate static func rankedSearchHit(score: Double, terms: [Value], snippet: String, chatTitle: String,
                                            peerId: String, message: Value) -> Value {
        hitShape.make([.string(chatTitle), .list(terms), message, .string(peerId), .double(score), .string(snippet)])
    }

    public static func rankedSearchPage(
        query: String, items: [Value], totalScanned: Int, truncated: Bool, nextCursor: String? = nil
    ) -> Value {
        pageShape.make([.list(items), nextCursor.map(Value.string) ?? .null, .string(query), .int(totalScanned), .bool(truncated)])
    }

    public static func messageContextWindow(
        peerId: String, anchorId: String, anchor: Value, before: [Value], after: [Value], hasEarlier: Bool, hasLater: Bool,
        earlierCursor: String? = nil, laterCursor: String? = nil
    ) -> Value {
        .record([
            "peerId": .string(peerId), "anchorId": .string(anchorId), "anchor": anchor, "before": .list(before),
            "after": .list(after), "hasEarlier": .bool(hasEarlier), "hasLater": .bool(hasLater),
            "earlierCursor": earlierCursor.map(Value.string) ?? .null, "laterCursor": laterCursor.map(Value.string) ?? .null,
        ])
    }

    public static func threadTreeNode(
        messageId: String, parentId: String?, depth: Int, replyCount: Int, childIds: [String], message: Value
    ) -> Value {
        .record([
            "messageId": .string(messageId), "parentId": parentId.map(Value.string) ?? .null, "depth": .int(depth),
            "replyCount": .int(replyCount), "childIds": .list(childIds.map(Value.string)), "message": message,
        ])
    }

    public static func threadTree(
        peerId: String, rootMessageId: String, root: Value, totalNodes: Int, maxDepthReached: Int, truncated: Bool,
        nodes: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId), "rootMessageId": .string(rootMessageId), "root": root, "totalNodes": .int(totalNodes),
            "maxDepthReached": .int(maxDepthReached), "truncated": .bool(truncated), "nodes": .list(nodes),
        ])
    }

    public static func reactorItem(
        peer: Value, reaction: Value, timestamp: Int?, isMyReaction: Bool = false, isPaidStars: Bool = false
    ) -> Value {
        .record([
            "peer": peer, "reaction": reaction, "timestamp": timestamp.map(Value.int) ?? .null,
            "isMyReaction": .bool(isMyReaction), "isPaidStars": .bool(isPaidStars),
        ])
    }

    public static func reactorsPage(
        messageId: String, reaction: String?, totalCount: Int, items: [Value], hasMore: Bool, nextCursor: String? = nil
    ) -> Value {
        .record([
            "messageId": .string(messageId), "reaction": reaction.map(Value.string) ?? .null, "totalCount": .int(totalCount),
            "items": .list(items), "hasMore": .bool(hasMore), "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func readReceipts(
        messageId: String, available: Bool, totalReadCount: Int, reactionCount: Int, receipts: [Value]
    ) -> Value {
        .record([
            "messageId": .string(messageId), "available": .bool(available), "totalReadCount": .int(totalReadCount),
            "reactionCount": .int(reactionCount), "receipts": .list(receipts),
        ])
    }

    public static func linkPreviewItem(
        messageId: String, timestamp: Int, url: String, displayUrl: String, siteName: String?, title: String?,
        description: String?, type: String?, hasImage: Bool, image: String?, author: String? = nil
    ) -> Value {
        .record([
            "messageId": .string(messageId), "timestamp": .int(timestamp), "url": .string(url), "displayUrl": .string(displayUrl),
            "siteName": siteName.map(Value.string) ?? .null, "title": title.map(Value.string) ?? .null,
            "description": description.map(Value.string) ?? .null, "type": type.map(Value.string) ?? .null,
            "hasImage": .bool(hasImage), "image": image.map(Value.string) ?? .null, "author": author.map(Value.string) ?? .null,
        ])
    }

    public static func linkPreviewPage(
        peerId: String, items: [Value], hasEarlier: Bool, nextCursor: String? = nil
    ) -> Value {
        .record([
            "peerId": .string(peerId), "items": .list(items), "hasEarlier": .bool(hasEarlier),
            "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func peerSimilarity(
        peerId: String, commonChats: [Value], commonChatCount: Int?, similarPeers: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId), "commonChats": .list(commonChats),
            "commonChatCount": commonChatCount.map(Value.int) ?? .null, "similarPeers": .list(similarPeers),
        ])
    }

    public static func peerUsernames(
        peerId: String, primaryUsername: String?, usernames: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId), "primaryUsername": primaryUsername.map(Value.string) ?? .null,
            "usernames": .list(usernames),
        ])
    }

    public static func collectibleUsernameInfo(
        username: String, purchaseDate: Int, currency: String, amount: String, cryptoCurrency: String, cryptoAmount: String,
        url: String
    ) -> Value {
        .record([
            "username": .string(username), "purchaseDate": .int(purchaseDate), "currency": .string(currency),
            "amount": .string(amount), "cryptoCurrency": .string(cryptoCurrency), "cryptoAmount": .string(cryptoAmount),
            "url": .string(url),
        ])
    }

    public static func chatBoostsAndPremium(
        peerId: String, isPremium: Bool, boostLevel: Int, boosts: Int, currentLevelBoosts: Int, nextLevelBoosts: Int?,
        boostedByMe: Bool, premiumAudiencePercent: Double?, requiresPremiumToMessage: Bool
    ) -> Value {
        .record([
            "peerId": .string(peerId), "isPremium": .bool(isPremium), "boostLevel": .int(boostLevel), "boosts": .int(boosts),
            "currentLevelBoosts": .int(currentLevelBoosts), "nextLevelBoosts": nextLevelBoosts.map(Value.int) ?? .null,
            "boostedByMe": .bool(boostedByMe), "premiumAudiencePercent": premiumAudiencePercent.map(Value.double) ?? .null,
            "requiresPremiumToMessage": .bool(requiresPremiumToMessage),
        ])
    }

    public static func messageTranslation(
        messageId: String, toLang: String, tone: String, originalText: String, translatedText: String?, cached: Bool,
        available: Bool
    ) -> Value {
        .record([
            "messageId": .string(messageId), "toLang": .string(toLang), "tone": .string(tone),
            "originalText": .string(originalText), "translatedText": translatedText.map(Value.string) ?? .null,
            "cached": .bool(cached), "available": .bool(available),
        ])
    }

    public static func messageSummarizeResult(
        messageId: String, toLang: String?, summaryText: String?, fromLang: String?, cached: Bool, available: Bool
    ) -> Value {
        .record([
            "messageId": .string(messageId), "toLang": toLang.map(Value.string) ?? .null,
            "summaryText": summaryText.map(Value.string) ?? .null, "fromLang": fromLang.map(Value.string) ?? .null,
            "cached": .bool(cached), "available": .bool(available),
        ])
    }

    public static func paginationWindowPage(
        peerId: String, anchorId: String?, items: [Value], windowStart: Int, windowEnd: Int, totalKnown: Int,
        hasEarlier: Bool, hasLater: Bool, earlierCursor: String?, laterCursor: String?
    ) -> Value {
        .record([
            "peerId": .string(peerId), "anchorId": anchorId.map(Value.string) ?? .null, "items": .list(items),
            "windowStart": .int(windowStart), "windowEnd": .int(windowEnd), "totalKnown": .int(totalKnown),
            "hasEarlier": .bool(hasEarlier), "hasLater": .bool(hasLater),
            "earlierCursor": earlierCursor.map(Value.string) ?? .null, "laterCursor": laterCursor.map(Value.string) ?? .null,
        ])
    }
}

public struct TelegramAnalyticsSample: Equatable {
    public let id: String
    public let peerId: String
    public let authorId: String?
    public let authorTitle: String
    public let text: String
    public let timestamp: Int
    public let mediaKinds: [String]
    public let hasLink: Bool
    public let replyToMessageId: String?

    public init(
        id: String, peerId: String, authorId: String?, authorTitle: String, text: String, timestamp: Int,
        mediaKinds: [String] = [], hasLink: Bool = false, replyToMessageId: String? = nil
    ) {
        self.id = id
        self.peerId = peerId
        self.authorId = authorId
        self.authorTitle = authorTitle
        self.text = text
        self.timestamp = timestamp
        self.mediaKinds = mediaKinds
        self.hasLink = hasLink
        self.replyToMessageId = replyToMessageId
    }
}

private struct MessageSearchWriter {
    var bytes: [UInt8] = []
    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
    mutating func u64(_ v: UInt64) { for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8(truncatingIfNeeded: v >> s)) } }
    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    mutating func optI64(_ v: Int?) { if let v { u8(1); i64(Int64(v)) } else { u8(0) } }
    mutating func str(_ s: String) { u64(UInt64(s.utf8.count)); bytes.append(contentsOf: s.utf8) }
    mutating func optStr(_ s: String?) { if let s { u8(1); str(s) } else { u8(0) } }
    mutating func strList(_ xs: [String]) { u64(UInt64(xs.count)); for x in xs { str(x) } }
}

private struct MessageSearchReader {
    let bytes: [UInt8]; var at = 0
    mutating func u8() -> UInt8? { guard at < bytes.count else { return nil }; defer { at += 1 }; return bytes[at] }
    mutating func bool() -> Bool? { u8().flatMap { $0 == 0 ? false : ($0 == 1 ? true : nil) } }
    mutating func u64() -> UInt64? {
        guard bytes.count - at >= 8 else { return nil }
        let u = UInt64(bytes[at]) | UInt64(bytes[at + 1]) << 8 | UInt64(bytes[at + 2]) << 16 | UInt64(bytes[at + 3]) << 24
            | UInt64(bytes[at + 4]) << 32 | UInt64(bytes[at + 5]) << 40 | UInt64(bytes[at + 6]) << 48 | UInt64(bytes[at + 7]) << 56
        at += 8; return u
    }
    mutating func int() -> Int? { u64().flatMap(Int.init(exactly:)) }
    mutating func i64() -> Int? { u64().map { Int(Int64(bitPattern: $0)) } }
    mutating func optI64() -> Int? { guard let f = u8() else { return nil }; return f == 1 ? i64() : nil }
    mutating func f64() -> Double? { u64().map(Double.init(bitPattern:)) }
    mutating func str() -> String? {
        guard let n = int(), n >= 0, n <= bytes.count - at else { return nil }
        defer { at += n }; return String(decoding: bytes[at ..< at + n], as: UTF8.self)
    }
}

public enum TelegramMessageAnalyticsEngine {
    public static let hardMessageCap = 5_000
    private static let computeQueue = DispatchQueue(
        label: "org.telegram.loom.analytics.compute",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private static let dayShape = LoomShape.builder(["count", "date"])
    private static let hourShape = LoomShape.builder(["count", "hour"])
    private static let senderShape = LoomShape.builder(["count", "peerId", "share", "title"])
    private static let wordShape = LoomShape.builder(["count", "word"])
    private static let mediaKeys = ["textOnly", "photo", "video", "file", "voice", "music", "link", "gif", "poll", "sticker", "other"]

    public static func computeAsync(
        peerId: String, samples: [TelegramAnalyticsSample], from: Int? = nil, to: Int? = nil, maxMessages: Int = 2_000,
        topWordsLimit: Int = 20,
        completion: @escaping (Value) -> Void
    ) {
        computeQueue.async {
            let result = computeSync(
                peerId: peerId,
                samples: samples,
                from: from,
                to: to,
                maxMessages: maxMessages,
                topWordsLimit: topWordsLimit
            )
            completion(result)
        }
    }

    public static func computeSync(
        peerId: String, samples: [TelegramAnalyticsSample], from: Int? = nil, to: Int? = nil, maxMessages: Int = 2_000,
        topWordsLimit: Int = 20
    ) -> Value {
        let startNs = DispatchTime.now().uptimeNanoseconds
        let textBytes = samples.reduce(0) { $0 + $1.text.utf8.count }
        var w = MessageSearchWriter()
        w.bytes.reserveCapacity(64 + textBytes + samples.count * 64)
        w.optI64(from); w.optI64(to); w.i64(Int64(maxMessages)); w.i64(Int64(topWordsLimit))
        w.u64(UInt64(textBytes))
        for sample in samples { w.bytes.append(contentsOf: sample.text.utf8) }
        w.u64(UInt64(samples.count))
        var cursor = 0
        for sample in samples {
            let len = sample.text.utf8.count
            w.u64(UInt64(cursor)); w.u64(UInt64(cursor + len)); cursor += len
            w.i64(Int64(sample.timestamp)); w.optStr(sample.authorId); w.str(sample.authorTitle)
            w.bool(sample.hasLink); w.strList(sample.mediaKinds)
        }
        guard let bytes = telegram_message_search_analytics(0, w.bytes, w.bytes.count).bytes else {
            return emptyAnalytics(peerId: peerId, startNs: startNs)
        }
        var r = MessageSearchReader(bytes: bytes)
        guard let scanned = r.int(), let truncated = r.bool() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
        let minTs = r.optI64(), maxTs = r.optI64()
        guard let dayCount = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
        var dayList: [Value] = []; dayList.reserveCapacity(dayCount)
        for _ in 0 ..< dayCount {
            guard let date = r.str(), let n = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
            dayList.append(dayShape.make([.int(n), .string(date)]))
        }
        var hourList: [Value] = []; hourList.reserveCapacity(24)
        for hour in 0 ..< 24 {
            guard let n = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
            hourList.append(hourShape.make([.int(n), .int(hour)]))
        }
        guard let senderCount = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
        var senderList: [Value] = []; senderList.reserveCapacity(senderCount)
        for _ in 0 ..< senderCount {
            guard let id = r.str(), let title = r.str(), let n = r.int(), let share = r.f64() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
            senderList.append(senderShape.make([.int(n), .string(id), .double(share), .string(title)]))
        }
        guard let wordCount = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
        var topWordList: [Value] = []; topWordList.reserveCapacity(wordCount)
        for _ in 0 ..< wordCount {
            guard let word = r.str(), let n = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
            topWordList.append(wordShape.make([.int(n), .string(word)]))
        }
        var mediaDict: [String: Value] = [:]; mediaDict.reserveCapacity(mediaKeys.count)
        for key in mediaKeys {
            guard let n = r.int() else { return emptyAnalytics(peerId: peerId, startNs: startNs) }
            mediaDict[key] = .int(n)
        }
        guard let totalWords = r.int(), let avgChars = r.f64(), r.at == bytes.count else {
            return emptyAnalytics(peerId: peerId, startNs: startNs)
        }
        let computeMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
        return TelegramPowerQueryRecords.messageAnalytics(
            peerId: peerId, scannedCount: scanned, truncated: truncated, fromTimestamp: minTs, toTimestamp: maxTs,
            countsByDay: dayList, countsByHour: hourList, countsBySender: senderList, topWords: topWordList,
            mediaBreakdown: .record(mediaDict), totalWords: totalWords, avgCharsPerMessage: avgChars, computeMs: computeMs
        )
    }

    private static func emptyAnalytics(peerId: String, startNs: UInt64) -> Value {
        let hours = (0 ..< 24).map { hourShape.make([.int(0), .int($0)]) }
        let media = Dictionary(uniqueKeysWithValues: mediaKeys.map { ($0, Value.int(0)) })
        let ms = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
        return TelegramPowerQueryRecords.messageAnalytics(
            peerId: peerId, scannedCount: 0, truncated: false, fromTimestamp: nil, toTimestamp: nil,
            countsByDay: [], countsByHour: hours, countsBySender: [], topWords: [],
            mediaBreakdown: .record(media), totalWords: 0, avgCharsPerMessage: 0.0, computeMs: ms
        )
    }

    static func tokenizeWords(_ text: String) -> [String] {
        let input = Array(text.utf8)
        guard let bytes = telegram_message_search_words(0, input, input.count).bytes else { return [] }
        var r = MessageSearchReader(bytes: bytes)
        guard let count = r.int() else { return [] }
        var out: [String] = []; out.reserveCapacity(count)
        for _ in 0 ..< count { guard let w = r.str() else { return [] }; out.append(w) }
        return r.at == bytes.count ? out : []
    }
}

public struct TelegramSearchDocument {
    public let peerId: String
    public let chatTitle: String
    public let text: String
    public let timestamp: Int
    public let mediaKinds: [String]
    public let hasLink: Bool

    private enum Message {
        case value(String, Value)
        case projected(String, () -> Value)
        case read(TelegramReadMessageID?, (Value) -> Value)
    }

    private let message: Message

    public var messageId: String {
        switch message {
        case let .value(id, _), let .projected(id, _): return id
        case let .read(id, _): return id?.string ?? ""
        }
    }

    public var messageValue: Value { projectMessage(tieBreaker: "") }

    fileprivate func projectMessage(tieBreaker: String) -> Value {
        switch message {
        case let .value(_, value): return value
        case let .projected(_, project): return project()
        case let .read(id, project):
            guard let id else { return project(.null) }
            return project(.string(tieBreaker.isEmpty ? id.string : tieBreaker))
        }
    }

    public init(peerId: String, chatTitle: String, messageId: String, text: String, timestamp: Int,
                mediaKinds: [String] = [], hasLink: Bool = false, messageValue: Value) {
        self.init(peerId: peerId, chatTitle: chatTitle, text: text, timestamp: timestamp, mediaKinds: mediaKinds, hasLink: hasLink,
                  message: .value(messageId, messageValue))
    }

    init(peerId: String, chatTitle: String, messageId: String, text: String, timestamp: Int,
         projectMessage: @escaping () -> Value) {
        self.init(peerId: peerId, chatTitle: chatTitle, text: text, timestamp: timestamp, message: .projected(messageId, projectMessage))
    }

    public init(peerId: String, chatTitle: String, readId: TelegramReadMessageID?, text: String, timestamp: Int,
                projectMessage: @escaping (Value) -> Value) {
        self.init(peerId: peerId, chatTitle: chatTitle, text: text, timestamp: timestamp, message: .read(readId, projectMessage))
    }

    private init(peerId: String, chatTitle: String, text: String, timestamp: Int, mediaKinds: [String] = [], hasLink: Bool = false, message: Message) {
        self.peerId = peerId
        self.chatTitle = chatTitle
        self.text = text
        self.timestamp = timestamp
        self.mediaKinds = mediaKinds
        self.hasLink = hasLink
        self.message = message
    }
}

public enum TelegramRankedSearchEngine {
    public static let maxQueryBytes = 1_024
    private static let searchQueue = DispatchQueue(
        label: "org.telegram.loom.search.ranked",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public static func searchAsync(
        query: String, documents: [TelegramSearchDocument], peerIds: Set<String>? = nil, filter: String = "all",
        minDate: Int? = nil, maxDate: Int? = nil, count: Int = 30, offset: Int = 0, referenceTimestamp: Int? = nil,
        completion: @escaping (Value) -> Void
    ) {
        searchQueue.async {
            let result = searchSync(
                query: query,
                documents: documents,
                peerIds: peerIds,
                filter: filter,
                minDate: minDate,
                maxDate: maxDate,
                count: count,
                offset: offset,
                referenceTimestamp: referenceTimestamp
            )
            completion(result)
        }
    }

    public static func searchSync(
        query: String, documents: [TelegramSearchDocument], peerIds: Set<String>? = nil, filter: String = "all",
        minDate: Int? = nil, maxDate: Int? = nil, count: Int = 30, offset: Int = 0, referenceTimestamp: Int? = nil
    ) -> Value {
        let empty = { TelegramPowerQueryRecords.rankedSearchPage(query: query, items: [], totalScanned: 0, truncated: false, nextCursor: nil) }
        guard query.utf8.count <= maxQueryBytes else { return empty() }
        let textBytes = documents.reduce(0) { $0 + $1.text.utf8.count }
        var w = MessageSearchWriter()
        w.bytes.reserveCapacity(96 + query.utf8.count + textBytes + documents.count * 88)
        w.str(query)
        if let peerIds { w.u8(1); w.strList(Array(peerIds)) } else { w.u8(0) }
        w.str(filter); w.optI64(minDate); w.optI64(maxDate); w.i64(Int64(count)); w.i64(Int64(offset)); w.optI64(referenceTimestamp)
        w.u64(UInt64(textBytes))
        for doc in documents { w.bytes.append(contentsOf: doc.text.utf8) }
        w.u64(UInt64(documents.count))
        var cursor = 0
        for doc in documents {
            let len = doc.text.utf8.count
            w.u64(UInt64(cursor)); w.u64(UInt64(cursor + len)); cursor += len
            w.i64(Int64(doc.timestamp)); w.str(doc.peerId); w.str(doc.chatTitle); w.str(doc.messageId)
            w.bool(doc.hasLink); w.strList(doc.mediaKinds)
        }
        guard let bytes = telegram_message_search_rank(0, w.bytes, w.bytes.count).bytes else { return empty() }
        var r = MessageSearchReader(bytes: bytes)
        guard let scanned = r.int(), let truncated = r.bool(), let hasNext = r.bool() else { return empty() }
        let nextOffset = hasNext ? r.int() : nil
        guard !hasNext || nextOffset != nil, let termCount = r.int() else { return empty() }
        var termValues: [Value] = []; termValues.reserveCapacity(termCount)
        for _ in 0 ..< termCount { guard let t = r.str() else { return empty() }; termValues.append(.string(t)) }
        guard let hitCount = r.int() else { return empty() }
        let allTerms = termValues.count == 1 ? termValues : nil
        var items: [Value] = []; items.reserveCapacity(hitCount)
        for _ in 0 ..< hitCount {
            guard let index = r.int(), index < documents.count, let score = r.f64(), let matchedCount = r.int() else { return empty() }
            var matched: [Value] = []
            if allTerms == nil { matched.reserveCapacity(matchedCount) }
            for _ in 0 ..< matchedCount {
                guard let ti = r.int(), ti < termValues.count else { return empty() }
                if allTerms == nil { matched.append(termValues[ti]) }
            }
            guard let snippet = r.str() else { return empty() }
            let doc = documents[index]
            items.append(TelegramPowerQueryRecords.rankedSearchHit(
                score: score, terms: allTerms ?? matched, snippet: snippet,
                chatTitle: doc.chatTitle, peerId: doc.peerId, message: doc.projectMessage(tieBreaker: "")
            ))
        }
        guard r.at == bytes.count else { return empty() }
        return TelegramPowerQueryRecords.rankedSearchPage(
            query: query, items: items, totalScanned: scanned, truncated: truncated,
            nextCursor: nextOffset.map { "r:\($0)" }
        )
    }
}

public enum TelegramThreadTreeBuilder {
    public struct NodeInput {
        public let messageId: String
        public let replyToMessageId: String?
        public let timestamp: Int
        public let value: Value

        public init(messageId: String, replyToMessageId: String?, timestamp: Int, value: Value) {
            self.messageId = messageId
            self.replyToMessageId = replyToMessageId
            self.timestamp = timestamp
            self.value = value
        }
    }

    public static func build(
        peerId: String, rootMessageId: String, messages: [NodeInput], maxDepth: Int = 4, maxNodes: Int = 100
    ) -> Value {
        func empty() -> Value {
            TelegramPowerQueryRecords.threadTree(peerId: peerId, rootMessageId: rootMessageId, root: .null,
                totalNodes: 0, maxDepthReached: 0, truncated: false, nodes: [])
        }
        func ascii(_ id: String) -> Bool { id.utf8.allSatisfy { $0 < 128 } }
        guard ascii(rootMessageId), messages.allSatisfy({ ascii($0.messageId) && ($0.replyToMessageId.map(ascii) ?? true) }) else {
            return unicodeTree(peerId: peerId, rootMessageId: rootMessageId, messages: messages, maxDepth: maxDepth, maxNodes: maxNodes) ?? empty()
        }
        var w = MessageSearchWriter(); w.bytes.reserveCapacity(64 + messages.count * 48)
        w.str(rootMessageId); w.i64(Int64(maxDepth)); w.i64(Int64(maxNodes)); w.u64(UInt64(messages.count))
        for message in messages { w.str(message.messageId); w.optStr(message.replyToMessageId); w.i64(Int64(message.timestamp)) }
        guard let bytes = telegram_message_search_thread(0, w.bytes, w.bytes.count).bytes else { return empty() }
        var r = MessageSearchReader(bytes: bytes)
        guard let root = r.int(), root < messages.count, let count = r.int(), count <= messages.count,
              let depth = r.int(), let truncated = r.bool() else { return empty() }
        var nodes: [Value] = []; nodes.reserveCapacity(count)
        for _ in 0..<count {
            guard let index = r.int(), index < messages.count, let parent = r.u64(), let level = r.int(),
                  let replies = r.int(), let childCount = r.int(), childCount <= messages.count else { return empty() }
            var parentId: String? = nil
            if parent != .max { guard let index = Int(exactly: parent), index < messages.count else { return empty() }; parentId = messages[index].messageId }
            var children: [String] = []; children.reserveCapacity(childCount)
            for _ in 0..<childCount {
                guard let child = r.int(), child < messages.count else { return empty() }
                children.append(messages[child].messageId)
            }
            let message = messages[index]
            nodes.append(TelegramPowerQueryRecords.threadTreeNode(messageId: message.messageId, parentId: parentId,
                depth: level, replyCount: replies, childIds: children, message: message.value))
        }
        return TelegramPowerQueryRecords.threadTree(peerId: peerId, rootMessageId: rootMessageId, root: messages[root].value,
            totalNodes: nodes.count, maxDepthReached: depth, truncated: truncated, nodes: nodes)
    }

    private static func unicodeTree(peerId: String, rootMessageId: String, messages: [NodeInput], maxDepth: Int, maxNodes: Int) -> Value? {
        var root: NodeInput?, childrenByParent: [String: [NodeInput]] = [:]
        for message in messages {
            if message.messageId == rootMessageId { root = message }
            if let parent = message.replyToMessageId, parent != message.messageId { childrenByParent[parent, default: []].append(message) }
        }
        guard let root else { return nil }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { $0.timestamp == $1.timestamp ? $0.messageId < $1.messageId : $0.timestamp < $1.timestamp }
        }
        let depthCap = max(1, min(8, maxDepth)), nodeCap = max(1, min(200, maxNodes))
        var visited = Set([rootMessageId]), queue: [(input: NodeInput, parentId: String?, depth: Int)] = [(root, nil, 0)]
        var cursor = 0, maxReached = 0, truncated = false, nodes: [Value] = []
        while cursor < queue.count {
            let current = queue[cursor]; cursor += 1
            let direct = (childrenByParent[current.input.messageId] ?? []).filter { !visited.contains($0.messageId) }
            var admitted: [String] = []
            if current.depth < depthCap {
                for child in direct {
                    if visited.count >= nodeCap { truncated = true; break }
                    visited.insert(child.messageId); admitted.append(child.messageId)
                    queue.append((child, current.input.messageId, current.depth + 1))
                }
            } else if !direct.isEmpty { truncated = true }
            maxReached = max(maxReached, current.depth)
            nodes.append(TelegramPowerQueryRecords.threadTreeNode(messageId: current.input.messageId, parentId: current.parentId,
                depth: current.depth, replyCount: direct.count, childIds: admitted, message: current.input.value))
        }
        return TelegramPowerQueryRecords.threadTree(peerId: peerId, rootMessageId: rootMessageId, root: root.value,
            totalNodes: nodes.count, maxDepthReached: maxReached, truncated: truncated, nodes: nodes)
    }

}
