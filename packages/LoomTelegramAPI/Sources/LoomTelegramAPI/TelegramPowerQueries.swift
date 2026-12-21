import Foundation
import LoomCore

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

public enum TelegramMessageAnalyticsEngine {
    public static let hardMessageCap = 5_000
    public static let hardTopWordsCap = 50
    private static let computeQueue = DispatchQueue(
        label: "org.telegram.loom.analytics.compute",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private static let dayShape = LoomShape.builder(["count", "date"])
    private static let hourShape = LoomShape.builder(["count", "hour"])
    private static let senderShape = LoomShape.builder(["count", "peerId", "share", "title"])
    private static let wordShape = LoomShape.builder(["count", "word"])
    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "from", "have", "are", "was",
        "were", "not", "but", "you", "your", "can", "will", "just", "has", "had",
        "our", "out", "all", "its", "they", "them", "been", "into", "about", "there",
        "what", "when", "where", "which", "who", "how", "more", "some", "also", "than"
    ]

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
        let cappedMax = max(1, min(hardMessageCap, maxMessages))
        let cappedWords = max(1, min(hardTopWordsCap, topWordsLimit))

        var byDay: [Int: Int] = [:]
        var byHour = [Int](repeating: 0, count: 24)
        var bySender: [String: (title: String, count: Int)] = [:]
        var wordFreq: [String: Int] = [:]
        var mediaCounts: [String: Int] = [
            "textOnly": 0, "photo": 0, "video": 0, "file": 0, "voice": 0,
            "music": 0, "link": 0, "gif": 0, "poll": 0, "sticker": 0, "other": 0,
        ]

        var scanned = 0
        var truncated = false
        var minTs: Int?
        var maxTs: Int?
        var totalWords = 0
        var totalChars = 0

        for sample in samples {
            if let from, sample.timestamp < from { continue }
            if let to, sample.timestamp > to { continue }
            if scanned >= cappedMax {
                truncated = true
                break
            }
            scanned += 1
            minTs = minTs.map { min($0, sample.timestamp) } ?? sample.timestamp
            maxTs = maxTs.map { max($0, sample.timestamp) } ?? sample.timestamp

            let seconds = sample.timestamp % 86_400
            let day = sample.timestamp / 86_400 - (seconds < 0 ? 1 : 0)
            byDay[day, default: 0] += 1

            let hour = (seconds < 0 ? seconds + 86_400 : seconds) / 3_600
            byHour[hour] += 1

            let senderKey = sample.authorId ?? "unknown"
            if var existing = bySender[senderKey] {
                existing.count += 1
                bySender[senderKey] = existing
            } else {
                bySender[senderKey] = (sample.authorTitle, 1)
            }

            totalChars += sample.text.count
            forEachWord(sample.text) { token in
                totalWords += 1
                guard token.count >= 3, !stopWords.contains(token) else { return }
                if wordFreq.count < 8_000 || wordFreq[token] != nil {
                    wordFreq[token, default: 0] += 1
                }
            }

            if sample.mediaKinds.isEmpty && !sample.hasLink {
                mediaCounts["textOnly", default: 0] += 1
            } else {
                for kind in sample.mediaKinds {
                    if mediaCounts[kind] != nil {
                        mediaCounts[kind, default: 0] += 1
                    } else {
                        mediaCounts["other", default: 0] += 1
                    }
                }
                if sample.hasLink {
                    mediaCounts["link", default: 0] += 1
                }
            }
        }

        var byDate: [String: Int] = [:]
        byDate.reserveCapacity(byDay.count)
        for (day, count) in byDay {
            byDate[utcDateString(days: day), default: 0] += count
        }
        let dayList: [Value] = byDate.keys.sorted().suffix(180).map { key in
            dayShape.make([.int(byDate[key] ?? 0), .string(key)])
        }
        let hourList: [Value] = (0..<24).map { hour in
            hourShape.make([.int(byHour[hour]), .int(hour)])
        }
        let denom = Double(max(1, scanned))
        let senderList: [Value] = topEntries(bySender, limit: 50) { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
            return lhs.key < rhs.key
        }.map { key, info in
            senderShape.make([.int(info.count), .string(key), .double(Double(info.count) / denom), .string(info.title)])
        }
        let topWordList: [Value] = topEntries(wordFreq, limit: cappedWords) { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.map { word, count in
            wordShape.make([.int(count), .string(word)])
        }

        let mediaRecord = Value.record(Dictionary(uniqueKeysWithValues: mediaCounts.map { ($0.key, Value.int($0.value)) }))
        let avgChars = scanned > 0 ? Double(totalChars) / Double(scanned) : 0.0
        let computeMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0

        return TelegramPowerQueryRecords.messageAnalytics(
            peerId: peerId,
            scannedCount: scanned,
            truncated: truncated,
            fromTimestamp: minTs,
            toTimestamp: maxTs,
            countsByDay: dayList,
            countsByHour: hourList,
            countsBySender: senderList,
            topWords: topWordList,
            mediaBreakdown: mediaRecord,
            totalWords: totalWords,
            avgCharsPerMessage: avgChars,
            computeMs: computeMs
        )
    }

    static func topEntries<T>(_ counts: [String: T], limit: Int,
                              by precedes: ((key: String, value: T), (key: String, value: T)) -> Bool) -> [(key: String, value: T)] {
        guard limit > 0 else { return [] }
        guard limit <= counts.count / 2 else {
            var entries = counts.sorted(by: precedes)
            if entries.count > limit { entries.removeLast(entries.count - limit) }
            return entries
        }
        var iterator = counts.makeIterator()
        var heap: [(key: String, value: T)] = []
        heap.reserveCapacity(limit)
        while heap.count < limit, let entry = iterator.next() { heap.append(entry) }
        heap.sort { precedes($1, $0) }
        while let entry = iterator.next() {
            guard precedes(entry, heap[0]) else { continue }
            var index = 0
            while index * 2 + 1 < limit {
                var child = index * 2 + 1
                if child + 1 < limit && precedes(heap[child], heap[child + 1]) { child += 1 }
                guard precedes(entry, heap[child]) else { break }
                heap[index] = heap[child]
                index = child
            }
            heap[index] = entry
        }
        heap.sort(by: precedes)
        return heap
    }

    private static func utcDateString(days: Int) -> String {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let year = y + (m <= 2 ? 1 : 0)
        if (1000...9999).contains(year) {
            let month = m < 10 ? "0\(m)" : String(m)
            let day = d < 10 ? "0\(d)" : String(d)
            return "\(year)-\(month)-\(day)"
        }
        return String(format: "%04d-%02d-%02d", year, m, d)
    }

    static func tokenizeWords(_ text: String) -> [String] {
        var words: [String] = []
        forEachWord(text) { words.append($0) }
        return words
    }

    @discardableResult
    fileprivate static func forEachWord(_ text: String, _ consume: (String) -> Void) -> Bool {
        var isASCII = true
        let alphanumerics = CharacterSet.alphanumerics
        let scalars = text.unicodeScalars
        var start: String.Index?
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let isWord: Bool
            switch scalar.value {
            case 48...57, 65...90, 97...122: isWord = true
            case 0...127: isWord = false
            default:
                isASCII = false
                isWord = alphanumerics.contains(scalar)
            }
            if isWord {
                if start == nil { start = index }
            } else if let first = start {
                consume(String(scalars[first..<index]).lowercased())
                start = nil
            }
            scalars.formIndex(after: &index)
        }
        if let start {
            consume(String(scalars[start...]).lowercased())
        }
        return isASCII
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
    public static let hardScanCap = 10_000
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
        let plainWord = !query.isEmpty && query.utf8.allSatisfy { byte in
            switch byte {
            case 48...57, 65...90, 97...122: return true
            default: return false
            }
        }
        let trimmed = plainWord ? query : query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerQuery = trimmed.lowercased()
        var terms = plainWord ? [lowerQuery] : TelegramMessageAnalyticsEngine.tokenizeWords(trimmed)
        if terms.count > 1 {
            terms.sort()
            var unique = 1
            for i in 1..<terms.count where terms[i] != terms[unique - 1] {
                if unique != i { terms[unique] = terms[i] }
                unique += 1
            }
            terms.removeLast(terms.count - unique)
        }
        guard !terms.isEmpty else {
            return TelegramPowerQueryRecords.rankedSearchPage(query: query, items: [], totalScanned: 0, truncated: false, nextCursor: nil)
        }
        let asciiQuery = plainWord || lowerQuery.utf8.allSatisfy { $0 < 128 }
        let usePatterns = asciiQuery && terms.count <= 4
        let singleWord = terms.count == 1 && terms[0] == lowerQuery
        lazy var phrase = ASCIIPattern(lowerQuery)
        lazy var phraseWords = terms.map(ASCIIPattern.init)
        let cappedCount = max(1, min(200, count))
        let safeOffset = max(0, offset)

        struct Candidate {
            let index: Int
            let length: Int
            let matches: Range<Int>
            let snippetOffset: Int32?
            let hasPhrase: Bool
            var score = 0.0
            var tieBreaker = ""
        }

        var termIndices: [String: Int] = [:]
        var matches: [(term: Int, frequency: Int)] = []
        var frequencies: [Int] = []
        var docFreq = [Int](repeating: 0, count: terms.count)
        var candidates: [Candidate] = []
        var totalLength = 0
        var scanned = 0
        var truncated = false
        var newestTs = referenceTimestamp ?? 0

        for (index, doc) in documents.enumerated() {
            if let peerIds, !peerIds.contains(doc.peerId) { continue }
            if let minDate, doc.timestamp < minDate { continue }
            if let maxDate, doc.timestamp > maxDate { continue }
            if !matchesFilter(doc, filter: filter) { continue }
            if scanned >= hardScanCap {
                truncated = true
                break
            }
            scanned += 1
            if doc.timestamp > newestTs { newestTs = doc.timestamp }
            if doc.text.isEmpty { continue }
            let start = matches.count
            var length = 0
            let hasPhrase: Bool
            var snippetOffset: Int32?
            if usePatterns && doc.text.utf8.count == doc.text.utf16.count {
                if singleWord {
                    let match = phrase.match(doc.text)
                    guard match.frequency > 0 else { continue }
                    length = match.length
                    matches.append((0, match.frequency))
                    docFreq[0] += 1
                    hasPhrase = true
                } else {
                    for (term, word) in phraseWords.enumerated() {
                        let match = word.match(doc.text)
                        if match.frequency > 0 {
                            length = match.length
                            matches.append((term, match.frequency))
                            docFreq[term] += 1
                        }
                    }
                    guard matches.count > start else { continue }
                    hasPhrase = matches.count - start == terms.count && phrase.contains(doc.text)
                }
            } else {
                if singleWord {
                    var singleFrequency = 0
                    TelegramMessageAnalyticsEngine.forEachWord(doc.text) { token in
                        length += 1
                        if token == lowerQuery { singleFrequency += 1 }
                    }
                    let lowerText = doc.text.lowercased()
                    let range = lowerText.range(of: lowerQuery)
                    hasPhrase = range != nil
                    if let range, doc.text.utf8.count > 140 {
                        snippetOffset = Int32(exactly: lowerText.utf8.distance(from: lowerText.startIndex, to: range.lowerBound))
                    }
                    guard hasPhrase || singleFrequency > 0 else { continue }
                    matches.append((0, max(1, singleFrequency)))
                    docFreq[0] += 1
                } else {
                    if frequencies.isEmpty {
                        frequencies = [Int](repeating: 0, count: terms.count)
                        if terms.count > 1 { termIndices = Dictionary(uniqueKeysWithValues: zip(terms, terms.indices)) }
                    }
                    let asciiText = TelegramMessageAnalyticsEngine.forEachWord(doc.text) { token in
                        length += 1
                        if terms.count == 1 {
                            if token == terms[0] { frequencies[0] += 1 }
                        } else if let term = termIndices[token] {
                            frequencies[term] += 1
                        }
                    }
                    let lowerText = doc.text.lowercased()
                    let options: String.CompareOptions = asciiQuery && asciiText ? .literal : []
                    for term in terms.indices {
                        let frequency = frequencies[term]
                        if frequency > 0 || lowerText.range(of: terms[term], options: options) != nil {
                            matches.append((term, max(1, frequency)))
                            docFreq[term] += 1
                            frequencies[term] = 0
                        }
                    }
                    guard matches.count > start else { continue }
                    hasPhrase = lowerText.range(of: lowerQuery, options: options) != nil
                }
            }
            totalLength += length
            candidates.append(Candidate(index: index, length: length, matches: start..<matches.count, snippetOffset: snippetOffset, hasPhrase: hasPhrase))
        }

        guard !candidates.isEmpty else {
            return TelegramPowerQueryRecords.rankedSearchPage(query: query, items: [], totalScanned: scanned, truncated: truncated, nextCursor: nil)
        }
        let totalDocs = Double(scanned)
        let avgLen = Double(max(1, totalLength)) / Double(candidates.count)
        let k1 = 1.2
        let b = 0.75
        let weights = docFreq.map { count -> Double in
            let df = Double(count)
            return log((totalDocs - df + 0.5) / (df + 0.5) + 1.0)
        }

        var lastTitle: String?
        var titleMatches = false
        for i in candidates.indices {
            let candidate = candidates[i]
            let doc = documents[candidate.index]
            let dl = Double(max(1, candidate.length))
            var score = 0.0
            for match in matches[candidate.matches] {
                let tf = Double(match.frequency)
                score += weights[match.term] * (tf * (k1 + 1.0)) / (tf + k1 * (1.0 - b + b * dl / avgLen))
            }
            if candidate.hasPhrase { score += 2.5 }
            if candidate.matches.count == terms.count && terms.count > 1 { score += 1.5 }
            let title = doc.chatTitle
            if lastTitle != title || lastTitle?.utf8.elementsEqual(title.utf8) != true {
                lastTitle = title
                if asciiQuery && title.utf8.count == title.utf16.count {
                    titleMatches = phrase.contains(title)
                } else {
                    titleMatches = title.lowercased().contains(lowerQuery)
                }
            }
            if titleMatches { score += 0.5 }
            let ageDays = Double(max(0, newestTs - doc.timestamp)) / 86_400.0
            score += 0.5 / (1.0 + ageDays / 30.0)
            candidates[i].score = (score * 1000).rounded() / 1000
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return documents[lhs.index].timestamp > documents[rhs.index].timestamp
        }

        let start = min(safeOffset, candidates.count)
        let end = min(start + cappedCount, candidates.count)
        var lower = 0
        while lower < end {
            var upper = lower + 1
            while upper < candidates.count, candidates[lower].score == candidates[upper].score,
                  documents[candidates[lower].index].timestamp == documents[candidates[upper].index].timestamp {
                upper += 1
            }
            if upper > start && upper - lower > 1 {
                for i in lower..<upper {
                    candidates[i].tieBreaker = documents[candidates[i].index].messageId
                }
                candidates[lower..<upper].sort { $0.tieBreaker > $1.tieBreaker }
            }
            lower = upper
        }
        let allTerms = start < end && terms.count == 1 ? terms.map(Value.string) : nil
        let pageItems: [Value] = candidates[start..<end].map { hit in
            let doc = documents[hit.index]
            let first = matches[hit.matches.lowerBound].term
            return TelegramPowerQueryRecords.rankedSearchHit(
                score: hit.score,
                terms: allTerms ?? matches[hit.matches].map { .string(terms[$0.term]) },
                snippet: buildSnippet(text: doc.text, needle: terms[first], offset: hit.snippetOffset,
                                      pattern: usePatterns ? (singleWord ? phrase : phraseWords[first]) : nil),
                chatTitle: doc.chatTitle,
                peerId: doc.peerId,
                message: doc.projectMessage(tieBreaker: hit.tieBreaker)
            )
        }
        let nextCursor: String? = end < candidates.count ? "r:\(end)" : nil

        return TelegramPowerQueryRecords.rankedSearchPage(
            query: query,
            items: pageItems,
            totalScanned: scanned,
            truncated: truncated,
            nextCursor: nextCursor
        )
    }

    private struct ASCIIPattern {
        let bytes: [UInt8]
        let prefixes: [Int]

        init(_ pattern: String) {
            let bytes = Array(pattern.utf8)
            var prefixes = [Int](repeating: 0, count: bytes.count)
            var matched = 0
            for i in bytes.indices.dropFirst() {
                while matched > 0 && bytes[matched] != bytes[i] { matched = prefixes[matched - 1] }
                if bytes[matched] == bytes[i] { matched += 1 }
                prefixes[i] = matched
            }
            self.bytes = bytes
            self.prefixes = prefixes
        }

        func contains(_ text: String) -> Bool {
            firstOffset(in: text) != nil
        }

        func firstOffset(in text: String) -> Int? {
            guard text.utf8.count >= bytes.count else { return nil }
            var matched = 0
            var position = 0
            for byte in text.utf8 {
                let lower = (65...90).contains(byte) ? byte + 32 : byte
                while matched > 0 && bytes[matched] != lower { matched = prefixes[matched - 1] }
                if bytes[matched] == lower { matched += 1 }
                position += 1
                if matched == bytes.count { return position - matched }
            }
            return nil
        }

        func match(_ text: String) -> (length: Int, frequency: Int) {
            var length = 0
            var frequency = 0
            var wordLength = 0
            var matched = 0
            var substring = false
            for byte in text.utf8 {
                let lower: UInt8
                switch byte {
                case 65...90: lower = byte + 32
                case 48...57, 97...122: lower = byte
                default:
                    if matched == bytes.count && wordLength == bytes.count { frequency += 1 }
                    wordLength = 0
                    matched = 0
                    continue
                }
                if wordLength == 0 { length += 1 }
                wordLength += 1
                while matched > 0 && (matched == bytes.count || bytes[matched] != lower) {
                    matched = prefixes[matched - 1]
                }
                if bytes[matched] == lower { matched += 1 }
                if matched == bytes.count { substring = true }
            }
            if matched == bytes.count && wordLength == bytes.count { frequency += 1 }
            return (length, max(frequency, substring ? 1 : 0))
        }
    }

    private static func matchesFilter(_ doc: TelegramSearchDocument, filter: String) -> Bool {
        switch filter {
        case "all": return true
        case "photos": return doc.mediaKinds.contains("photo")
        case "videos": return doc.mediaKinds.contains("video")
        case "media": return doc.mediaKinds.contains("photo") || doc.mediaKinds.contains("video")
        case "files": return doc.mediaKinds.contains("file")
        case "music": return doc.mediaKinds.contains("music")
        case "voice", "voiceOrVideo": return doc.mediaKinds.contains("voice")
        case "links": return doc.hasLink || doc.text.contains("http://") || doc.text.contains("https://")
        case "gifs": return doc.mediaKinds.contains("gif")
        case "polls": return doc.mediaKinds.contains("poll")
        default: return true
        }
    }

    private static func buildSnippet(text: String, needle: String, offset: Int32?, pattern: @autoclosure () -> ASCIIPattern?) -> String {
        guard text.utf8.count > 140,
              let firstEnd = text.index(text.startIndex, offsetBy: 140, limitedBy: text.endIndex),
              firstEnd < text.endIndex else { return text }
        if let offset, offset <= 40 { return String(text[..<firstEnd]) + "…" }
        let start: String.Index
        if offset == nil, text.utf8.count == text.utf16.count, let pattern = pattern(),
           let position = pattern.firstOffset(in: text) {
            let match = text.utf8.index(text.startIndex, offsetBy: position)
            start = text.index(match, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        } else {
            let lower = text.lowercased()
            let matchStart: String.Index
            if let offset {
                matchStart = lower.utf8.index(lower.startIndex, offsetBy: Int(offset))
            } else if let range = lower.range(of: needle) {
                matchStart = range.lowerBound
            } else {
                return String(text[..<firstEnd]) + "…"
            }
            let matchPos = lower.distance(from: lower.startIndex, to: matchStart)
            start = text.index(text.startIndex, offsetBy: max(0, matchPos - 40), limitedBy: text.endIndex) ?? text.endIndex
        }
        guard start > text.startIndex else { return String(text[..<firstEnd]) + "…" }
        let end = text.index(start, offsetBy: 140, limitedBy: text.endIndex) ?? text.endIndex
        return "…" + String(text[start..<end]) + (end < text.endIndex ? "…" : "")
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
        let depthCap = max(1, min(8, maxDepth))
        let nodeCap = max(1, min(200, maxNodes))

        var byId: [String: NodeInput] = [:]
        var childrenByParent: [String: [NodeInput]] = [:]
        for msg in messages {
            byId[msg.messageId] = msg
            if let parent = msg.replyToMessageId, parent != msg.messageId {
                childrenByParent[parent, default: []].append(msg)
            }
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
                return lhs.messageId < rhs.messageId
            }
        }

        guard let root = byId[rootMessageId] else {
            return TelegramPowerQueryRecords.threadTree(
                peerId: peerId,
                rootMessageId: rootMessageId,
                root: .null,
                totalNodes: 0,
                maxDepthReached: 0,
                truncated: false,
                nodes: []
            )
        }

        var visited = Set<String>([rootMessageId])
        var queue: [(input: NodeInput, parentId: String?, depth: Int)] = [(root, nil, 0)]
        var cursor = 0
        var nodes: [Value] = []
        var maxReached = 0
        var truncated = false

        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            let directChildren = (childrenByParent[current.input.messageId] ?? []).filter { !visited.contains($0.messageId) }
            var admittedChildIds: [String] = []
            if current.depth < depthCap {
                for child in directChildren {
                    if visited.count >= nodeCap {
                        truncated = true
                        break
                    }
                    visited.insert(child.messageId)
                    admittedChildIds.append(child.messageId)
                    queue.append((child, current.input.messageId, current.depth + 1))
                }
            } else if !directChildren.isEmpty {
                truncated = true
            }
            if current.depth > maxReached { maxReached = current.depth }
            nodes.append(TelegramPowerQueryRecords.threadTreeNode(
                messageId: current.input.messageId,
                parentId: current.parentId,
                depth: current.depth,
                replyCount: directChildren.count,
                childIds: admittedChildIds,
                message: current.input.value
            ))
        }

        return TelegramPowerQueryRecords.threadTree(
            peerId: peerId,
            rootMessageId: rootMessageId,
            root: root.value,
            totalNodes: nodes.count,
            maxDepthReached: maxReached,
            truncated: truncated,
            nodes: nodes
        )
    }
}
