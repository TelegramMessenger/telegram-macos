import Foundation
import TelegramCore
import Postbox

struct StoryStreamPlan {
    struct Row: Equatable {
        let message: GroupCallMessagesContext.Message
        let position: Int32?

        var id: String {
            StoryStreamPlan.rowId(message)
        }
    }

    static let spacerId = "ssm.-1"
    static let spacerHeight: CGFloat = 40
    static let insertDelayStep: Double = 0.05

    let rows: [Row]
    let fixed: [GroupCallMessagesContext.Message]

    var hasSpacer: Bool {
        !fixed.isEmpty
    }

    var entryCount: Int {
        rows.count + (hasSpacer ? 1 : 0)
    }

    static func rowId(_ message: GroupCallMessagesContext.Message) -> String {
        "ssm.\(message.stableId)"
    }

    static func fixedId(_ message: GroupCallMessagesContext.Message) -> String {
        "ssf.\(message.stableId)"
    }

    static func make(messages: [GroupCallMessagesContext.Message], pinned: [GroupCallMessagesContext.Message], now: Int32, minimumPrice: Int64?, topStarPeers: [PeerId?]) -> StoryStreamPlan {
        var merged: [GroupCallMessagesContext.Message] = []
        for message in pinned {
            guard let stars = message.paidStars, Int(message.date) + Int(message.lifetime) - Int(now) > 0 else {
                continue
            }
            if let index = merged.firstIndex(where: { $0.author?.id == message.author?.id }) {
                if stars > (merged[index].paidStars ?? 0) {
                    merged[index] = message
                }
            } else {
                merged.append(message)
            }
        }
        let fixed = merged.enumerated().sorted { lhs, rhs in
            let left = lhs.element.paidStars ?? 0
            let right = rhs.element.paidStars ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map { $0.element }

        let visible = messages.filter { message in
            guard let minimumPrice else {
                return true
            }
            return (message.paidStars ?? 0) >= minimumPrice
        }
        let rows = visible.map { message -> Row in
            let index = topStarPeers.firstIndex(where: { $0 == message.author?.id })
            return Row(message: message, position: index.map { Int32($0 + 1) })
        }
        return StoryStreamPlan(rows: rows, fixed: fixed)
    }

    static func initialInsertDelays(messageCount: Int, hasSpacer: Bool) -> [Double] {
        let entries = messageCount + (hasSpacer ? 1 : 0)
        return (0 ..< messageCount).map { index in
            Double(entries - 1 - index) * insertDelayStep
        }
    }

    static func reactions(previous: [GroupCallMessagesContext.Message], current: [Row]) -> [GroupCallMessagesContext.Message] {
        var known: [Int: GroupCallMessagesContext.Message] = [:]
        for message in previous {
            known[message.stableId] = message
        }
        var inserted: [GroupCallMessagesContext.Message] = []
        var raised: [GroupCallMessagesContext.Message] = []
        for row in current {
            let message = row.message
            guard let stars = message.paidStars else {
                continue
            }
            guard let before = known[message.stableId] else {
                inserted.append(message)
                continue
            }
            if let previousStars = before.paidStars, previousStars < stars {
                raised.append(message.withPaidStars(stars - previousStars))
            }
        }
        return inserted + raised
    }

    static func insertsOwnMessage(previous: [GroupCallMessagesContext.Message], current: [Row], authorId: PeerId) -> Bool {
        let known = Set(previous.map(\.stableId))
        return current.contains { !known.contains($0.message.stableId) && $0.message.author?.id == authorId }
    }
}

struct StoryStreamInsertLedger {
    struct Entry: Equatable {
        let animates: Bool
        let delay: Double
        let began: Double
    }

    private var entries: [String: Entry] = [:]

    mutating func entry(for id: String, animated: Bool, delay: Double, now: Double) -> Entry {
        if let existing = entries[id] {
            return existing
        }
        let created = Entry(animates: animated, delay: animated ? delay : 0, began: now)
        entries[id] = created
        return created
    }

    mutating func retain(_ ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }
}
