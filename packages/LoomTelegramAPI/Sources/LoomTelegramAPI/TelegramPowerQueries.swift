import Foundation
import LoomCore

public enum TelegramPowerQueryRecords {
    public static func messageAnalytics(
        peerId: String,
        scannedCount: Int,
        truncated: Bool,
        fromTimestamp: Int?,
        toTimestamp: Int?,
        countsByDay: [Value],
        countsByHour: [Value],
        countsBySender: [Value],
        topWords: [Value],
        mediaBreakdown: Value,
        totalWords: Int,
        avgCharsPerMessage: Double,
        computeMs: Double
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "scannedCount": .int(scannedCount),
            "truncated": .bool(truncated),
            "fromTimestamp": fromTimestamp.map(Value.int) ?? .null,
            "toTimestamp": toTimestamp.map(Value.int) ?? .null,
            "countsByDay": .list(countsByDay),
            "countsByHour": .list(countsByHour),
            "countsBySender": .list(countsBySender),
            "topWords": .list(topWords),
            "mediaBreakdown": mediaBreakdown,
            "totalWords": .int(totalWords),
            "avgCharsPerMessage": .double(avgCharsPerMessage),
            "computeMs": .double(computeMs),
        ])
    }

    public static func rankedSearchHit(
        score: Double,
        matchedTerms: [String],
        snippet: String,
        chatTitle: String,
        peerId: String,
        message: Value
    ) -> Value {
        .record([
            "score": .double(score),
            "matchedTerms": .list(matchedTerms.map(Value.string)),
            "snippet": .string(snippet),
            "chatTitle": .string(chatTitle),
            "peerId": .string(peerId),
            "message": message,
        ])
    }

    public static func rankedSearchPage(
        query: String,
        items: [Value],
        totalScanned: Int,
        truncated: Bool,
        nextCursor: String? = nil
    ) -> Value {
        .record([
            "query": .string(query),
            "items": .list(items),
            "totalScanned": .int(totalScanned),
            "truncated": .bool(truncated),
            "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func messageContextWindow(
        peerId: String,
        anchorId: String,
        anchor: Value,
        before: [Value],
        after: [Value],
        hasEarlier: Bool,
        hasLater: Bool,
        earlierCursor: String? = nil,
        laterCursor: String? = nil
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "anchorId": .string(anchorId),
            "anchor": anchor,
            "before": .list(before),
            "after": .list(after),
            "hasEarlier": .bool(hasEarlier),
            "hasLater": .bool(hasLater),
            "earlierCursor": earlierCursor.map(Value.string) ?? .null,
            "laterCursor": laterCursor.map(Value.string) ?? .null,
        ])
    }

    public static func threadTreeNode(
        messageId: String,
        parentId: String?,
        depth: Int,
        replyCount: Int,
        childIds: [String],
        message: Value
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "parentId": parentId.map(Value.string) ?? .null,
            "depth": .int(depth),
            "replyCount": .int(replyCount),
            "childIds": .list(childIds.map(Value.string)),
            "message": message,
        ])
    }

    public static func threadTree(
        peerId: String,
        rootMessageId: String,
        root: Value,
        totalNodes: Int,
        maxDepthReached: Int,
        truncated: Bool,
        nodes: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "rootMessageId": .string(rootMessageId),
            "root": root,
            "totalNodes": .int(totalNodes),
            "maxDepthReached": .int(maxDepthReached),
            "truncated": .bool(truncated),
            "nodes": .list(nodes),
        ])
    }

    public static func reactorItem(
        peer: Value,
        reaction: Value,
        timestamp: Int?,
        isMyReaction: Bool = false,
        isPaidStars: Bool = false
    ) -> Value {
        .record([
            "peer": peer,
            "reaction": reaction,
            "timestamp": timestamp.map(Value.int) ?? .null,
            "isMyReaction": .bool(isMyReaction),
            "isPaidStars": .bool(isPaidStars),
        ])
    }

    public static func reactorsPage(
        messageId: String,
        reaction: String?,
        totalCount: Int,
        items: [Value],
        hasMore: Bool,
        nextCursor: String? = nil
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "reaction": reaction.map(Value.string) ?? .null,
            "totalCount": .int(totalCount),
            "items": .list(items),
            "hasMore": .bool(hasMore),
            "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func readReceipts(
        messageId: String,
        available: Bool,
        totalReadCount: Int,
        reactionCount: Int,
        receipts: [Value]
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "available": .bool(available),
            "totalReadCount": .int(totalReadCount),
            "reactionCount": .int(reactionCount),
            "receipts": .list(receipts),
        ])
    }

    public static func linkPreviewItem(
        messageId: String,
        timestamp: Int,
        url: String,
        displayUrl: String,
        siteName: String?,
        title: String?,
        description: String?,
        type: String?,
        hasImage: Bool,
        image: String?,
        author: String? = nil
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "timestamp": .int(timestamp),
            "url": .string(url),
            "displayUrl": .string(displayUrl),
            "siteName": siteName.map(Value.string) ?? .null,
            "title": title.map(Value.string) ?? .null,
            "description": description.map(Value.string) ?? .null,
            "type": type.map(Value.string) ?? .null,
            "hasImage": .bool(hasImage),
            "image": image.map(Value.string) ?? .null,
            "author": author.map(Value.string) ?? .null,
        ])
    }

    public static func linkPreviewPage(
        peerId: String,
        items: [Value],
        hasEarlier: Bool,
        nextCursor: String? = nil
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "items": .list(items),
            "hasEarlier": .bool(hasEarlier),
            "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func peerSimilarity(
        peerId: String,
        commonChats: [Value],
        commonChatCount: Int?,
        similarPeers: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "commonChats": .list(commonChats),
            "commonChatCount": commonChatCount.map(Value.int) ?? .null,
            "similarPeers": .list(similarPeers),
        ])
    }

    public static func peerUsernames(
        peerId: String,
        primaryUsername: String?,
        usernames: [Value]
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "primaryUsername": primaryUsername.map(Value.string) ?? .null,
            "usernames": .list(usernames),
        ])
    }

    public static func collectibleUsernameInfo(
        username: String,
        purchaseDate: Int,
        currency: String,
        amount: String,
        cryptoCurrency: String,
        cryptoAmount: String,
        url: String
    ) -> Value {
        .record([
            "username": .string(username),
            "purchaseDate": .int(purchaseDate),
            "currency": .string(currency),
            "amount": .string(amount),
            "cryptoCurrency": .string(cryptoCurrency),
            "cryptoAmount": .string(cryptoAmount),
            "url": .string(url),
        ])
    }

    public static func chatBoostsAndPremium(
        peerId: String,
        isPremium: Bool,
        boostLevel: Int,
        boosts: Int,
        currentLevelBoosts: Int,
        nextLevelBoosts: Int?,
        boostedByMe: Bool,
        premiumAudiencePercent: Double?,
        requiresPremiumToMessage: Bool
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "isPremium": .bool(isPremium),
            "boostLevel": .int(boostLevel),
            "boosts": .int(boosts),
            "currentLevelBoosts": .int(currentLevelBoosts),
            "nextLevelBoosts": nextLevelBoosts.map(Value.int) ?? .null,
            "boostedByMe": .bool(boostedByMe),
            "premiumAudiencePercent": premiumAudiencePercent.map(Value.double) ?? .null,
            "requiresPremiumToMessage": .bool(requiresPremiumToMessage),
        ])
    }

    public static func messageTranslation(
        messageId: String,
        toLang: String,
        tone: String,
        originalText: String,
        translatedText: String?,
        cached: Bool,
        available: Bool
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "toLang": .string(toLang),
            "tone": .string(tone),
            "originalText": .string(originalText),
            "translatedText": translatedText.map(Value.string) ?? .null,
            "cached": .bool(cached),
            "available": .bool(available),
        ])
    }

    public static func messageSummarizeResult(
        messageId: String,
        toLang: String?,
        summaryText: String?,
        fromLang: String?,
        cached: Bool,
        available: Bool
    ) -> Value {
        .record([
            "messageId": .string(messageId),
            "toLang": toLang.map(Value.string) ?? .null,
            "summaryText": summaryText.map(Value.string) ?? .null,
            "fromLang": fromLang.map(Value.string) ?? .null,
            "cached": .bool(cached),
            "available": .bool(available),
        ])
    }

    public static func paginationWindowPage(
        peerId: String,
        anchorId: String?,
        items: [Value],
        windowStart: Int,
        windowEnd: Int,
        totalKnown: Int,
        hasEarlier: Bool,
        hasLater: Bool,
        earlierCursor: String?,
        laterCursor: String?
    ) -> Value {
        .record([
            "peerId": .string(peerId),
            "anchorId": anchorId.map(Value.string) ?? .null,
            "items": .list(items),
            "windowStart": .int(windowStart),
            "windowEnd": .int(windowEnd),
            "totalKnown": .int(totalKnown),
            "hasEarlier": .bool(hasEarlier),
            "hasLater": .bool(hasLater),
            "earlierCursor": earlierCursor.map(Value.string) ?? .null,
            "laterCursor": laterCursor.map(Value.string) ?? .null,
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
        id: String,
        peerId: String,
        authorId: String?,
        authorTitle: String,
        text: String,
        timestamp: Int,
        mediaKinds: [String] = [],
        hasLink: Bool = false,
        replyToMessageId: String? = nil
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
    private static let stopWords: Set<String> = [
        "the", "and", "for", "that", "this", "with", "from", "have", "are", "was",
        "were", "not", "but", "you", "your", "can", "will", "just", "has", "had",
        "our", "out", "all", "its", "they", "them", "been", "into", "about", "there",
        "what", "when", "where", "which", "who", "how", "more", "some", "also", "than"
    ]

    public static func computeAsync(
        peerId: String,
        samples: [TelegramAnalyticsSample],
        from: Int? = nil,
        to: Int? = nil,
        maxMessages: Int = 2_000,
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
        peerId: String,
        samples: [TelegramAnalyticsSample],
        from: Int? = nil,
        to: Int? = nil,
        maxMessages: Int = 2_000,
        topWordsLimit: Int = 20
    ) -> Value {
        let startNs = DispatchTime.now().uptimeNanoseconds
        let cappedMax = max(1, min(hardMessageCap, maxMessages))
        let cappedWords = max(1, min(hardTopWordsCap, topWordsLimit))

        var byDay: [String: Int] = [:]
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

            let dayStr = utcDateString(timestamp: sample.timestamp)
            byDay[dayStr, default: 0] += 1

            let hour = ((sample.timestamp % 86_400) + 86_400) % 86_400 / 3_600
            byHour[hour] += 1

            let senderKey = sample.authorId ?? "unknown"
            if var existing = bySender[senderKey] {
                existing.count += 1
                bySender[senderKey] = existing
            } else {
                bySender[senderKey] = (sample.authorTitle, 1)
            }

            totalChars += sample.text.count
            let tokens = tokenizeWords(sample.text)
            totalWords += tokens.count
            for token in tokens where token.count >= 3 && !stopWords.contains(token) {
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

        let dayList: [Value] = byDay.keys.sorted().suffix(180).map { key in
            .record(["date": .string(key), "count": .int(byDay[key] ?? 0)])
        }
        let hourList: [Value] = (0..<24).map { hour in
            .record(["hour": .int(hour), "count": .int(byHour[hour])])
        }
        let denom = Double(max(1, scanned))
        let senderList: [Value] = bySender.sorted { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
            return lhs.key < rhs.key
        }.prefix(50).map { key, info in
            .record([
                "peerId": .string(key),
                "title": .string(info.title),
                "count": .int(info.count),
                "share": .double(Double(info.count) / denom),
            ])
        }
        let topWordList: [Value] = wordFreq.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.prefix(cappedWords).map { word, count in
            .record(["word": .string(word), "count": .int(count)])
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

    private static func utcDateString(timestamp: Int) -> String {
        let days = timestamp >= 0 ? timestamp / 86_400 : (timestamp - 86_399) / 86_400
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
        return String(format: "%04d-%02d-%02d", year, m, d)
    }

    static func tokenizeWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current.lowercased())
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty {
            words.append(current.lowercased())
        }
        return words
    }
}

public struct TelegramSearchDocument {
    public let peerId: String
    public let chatTitle: String
    public let messageId: String
    public let text: String
    public let timestamp: Int
    public let mediaKinds: [String]
    public let hasLink: Bool
    public let messageValue: Value

    public init(
        peerId: String,
        chatTitle: String,
        messageId: String,
        text: String,
        timestamp: Int,
        mediaKinds: [String] = [],
        hasLink: Bool = false,
        messageValue: Value
    ) {
        self.peerId = peerId
        self.chatTitle = chatTitle
        self.messageId = messageId
        self.text = text
        self.timestamp = timestamp
        self.mediaKinds = mediaKinds
        self.hasLink = hasLink
        self.messageValue = messageValue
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
        query: String,
        documents: [TelegramSearchDocument],
        peerIds: Set<String>? = nil,
        filter: String = "all",
        minDate: Int? = nil,
        maxDate: Int? = nil,
        count: Int = 30,
        offset: Int = 0,
        referenceTimestamp: Int? = nil,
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
        query: String,
        documents: [TelegramSearchDocument],
        peerIds: Set<String>? = nil,
        filter: String = "all",
        minDate: Int? = nil,
        maxDate: Int? = nil,
        count: Int = 30,
        offset: Int = 0,
        referenceTimestamp: Int? = nil
    ) -> Value {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = Array(Set(TelegramMessageAnalyticsEngine.tokenizeWords(trimmed))).sorted()
        guard !terms.isEmpty else {
            return TelegramPowerQueryRecords.rankedSearchPage(query: query, items: [], totalScanned: 0, truncated: false, nextCursor: nil)
        }
        let lowerQuery = trimmed.lowercased()
        let cappedCount = max(1, min(200, count))
        let safeOffset = max(0, offset)

        var candidates: [(doc: TelegramSearchDocument, tokens: [String])] = []
        var docFreq: [String: Int] = [:]
        var scanned = 0
        var truncated = false
        var newestTs = referenceTimestamp ?? 0

        for doc in documents {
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
            let tokens = TelegramMessageAnalyticsEngine.tokenizeWords(doc.text)
            let tokenSet = Set(tokens)
            var hasMatch = false
            for term in terms {
                if tokenSet.contains(term) || doc.text.lowercased().contains(term) {
                    docFreq[term, default: 0] += 1
                    hasMatch = true
                }
            }
            if hasMatch {
                candidates.append((doc, tokens))
            }
        }

        let totalDocs = Double(max(1, scanned))
        let avgLen = Double(max(1, candidates.reduce(0) { $0 + $1.tokens.count })) / Double(max(1, candidates.count))
        let k1 = 1.2
        let b = 0.75

        struct Scored {
            let score: Double
            let matchedTerms: [String]
            let snippet: String
            let doc: TelegramSearchDocument
        }

        var scored: [Scored] = []
        scored.reserveCapacity(candidates.count)

        for (doc, tokens) in candidates {
            let lowerText = doc.text.lowercased()
            var tfMap: [String: Int] = [:]
            for tok in tokens { tfMap[tok, default: 0] += 1 }
            let dl = Double(max(1, tokens.count))

            var bm25 = 0.0
            var matched: [String] = []
            for term in terms {
                let tf = Double(tfMap[term] ?? (lowerText.contains(term) ? 1 : 0))
                if tf > 0 {
                    matched.append(term)
                    let df = Double(docFreq[term] ?? 1)
                    let idf = log((totalDocs - df + 0.5) / (df + 0.5) + 1.0)
                    bm25 += idf * (tf * (k1 + 1.0)) / (tf + k1 * (1.0 - b + b * dl / avgLen))
                }
            }
            guard !matched.isEmpty else { continue }
            var score = bm25
            if lowerText.contains(lowerQuery) { score += 2.5 }
            if matched.count == terms.count && terms.count > 1 { score += 1.5 }
            if doc.chatTitle.lowercased().contains(lowerQuery) { score += 0.5 }
            let ageDays = Double(max(0, newestTs - doc.timestamp)) / 86_400.0
            score += 0.5 / (1.0 + ageDays / 30.0)

            let snippet = buildSnippet(text: doc.text, needle: matched[0])
            scored.append(Scored(score: (score * 1000).rounded() / 1000, matchedTerms: matched, snippet: snippet, doc: doc))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.doc.timestamp != rhs.doc.timestamp { return lhs.doc.timestamp > rhs.doc.timestamp }
            return lhs.doc.messageId > rhs.doc.messageId
        }

        let start = min(safeOffset, scored.count)
        let end = min(start + cappedCount, scored.count)
        let pageItems: [Value] = scored[start..<end].map { hit in
            TelegramPowerQueryRecords.rankedSearchHit(
                score: hit.score,
                matchedTerms: hit.matchedTerms,
                snippet: hit.snippet,
                chatTitle: hit.doc.chatTitle,
                peerId: hit.doc.peerId,
                message: hit.doc.messageValue
            )
        }
        let nextCursor: String? = end < scored.count ? "r:\(end)" : nil

        return TelegramPowerQueryRecords.rankedSearchPage(
            query: query,
            items: pageItems,
            totalScanned: scanned,
            truncated: truncated,
            nextCursor: nextCursor
        )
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

    private static func buildSnippet(text: String, needle: String) -> String {
        guard text.count > 140 else { return text }
        let lower = text.lowercased()
        guard let range = lower.range(of: needle) else {
            return String(text.prefix(140)) + "…"
        }
        let matchPos = lower.distance(from: lower.startIndex, to: range.lowerBound)
        let startOffset = max(0, matchPos - 40)
        let endOffset = min(text.count, startOffset + 140)
        let startIdx = text.index(text.startIndex, offsetBy: startOffset)
        let endIdx = text.index(text.startIndex, offsetBy: endOffset)
        let prefix = startOffset > 0 ? "…" : ""
        let suffix = endOffset < text.count ? "…" : ""
        return prefix + String(text[startIdx..<endIdx]) + suffix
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
        peerId: String,
        rootMessageId: String,
        messages: [NodeInput],
        maxDepth: Int = 4,
        maxNodes: Int = 100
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
