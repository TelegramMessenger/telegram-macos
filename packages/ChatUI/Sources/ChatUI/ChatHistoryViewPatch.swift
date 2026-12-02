import Foundation
import Postbox
import ChatHistoryModel
import ChatModeTypes

struct ChatHistoryProjectionStamp {
    let generation: Int
    let historyGeneration: Int
    let timeDifference: TimeInterval
    let emojiKeys: Set<String>

    func precedesHistoryOnlyStep(_ next: ChatHistoryProjectionStamp) -> Bool {
        return next.generation == generation + 1
            && next.historyGeneration == historyGeneration + 1
            && next.timeDifference == timeDifference
            && next.emojiKeys == emojiKeys
    }
}

struct ChatHistoryViewPatch {
    static let neighborhood = 12
    static let candidateLimit = 16

    struct Slice {
        let entries: [MessageHistoryEntry]
        let atStart: Bool
        let atEnd: Bool
    }

    static func candidates(from old: MessageHistoryView, to new: MessageHistoryView, ranksEntryId: ItemCacheEntryId, patchesReads: Bool) -> (indices: [Int], reads: [MessageId: Bool])? {
        guard old !== new,
              old.entries.count == new.entries.count,
              old.earlierId == new.earlierId, old.laterId == new.laterId,
              old.holeEarlier == new.holeEarlier, old.holeLater == new.holeLater,
              old.isLoading == new.isLoading, old.isAnchorOnlyWhileLoading == new.isAnchorOnlyWhileLoading,
              old.peerStoryStats == new.peerStoryStats,
              old.tag == new.tag,
              rankData(old, ranksEntryId) == rankData(new, ranksEntryId) else {
            return nil
        }
        var result: [Int] = []
        var reads: [MessageId: Bool] = [:]
        var lastIncoming: Int?
        func effectiveRead(_ entry: MessageHistoryEntry, at index: Int) -> Bool {
            if entry.message.flags.contains(.Incoming) {
                return entry.isRead
            }
            if lastIncoming == nil {
                lastIncoming = new.entries.lastIndex(where: { $0.message.flags.contains(.Incoming) }) ?? -1
            }
            return entry.isRead || index < (lastIncoming ?? -1)
        }
        for index in new.entries.indices {
            let lhs = old.entries[index]
            let rhs = new.entries[index]
            if lhs.message === rhs.message {
                if lhs.isRead != rhs.isRead {
                    guard patchesReads, lhs.index == rhs.index, lhs.location == rhs.location, lhs.monthLocation == rhs.monthLocation else {
                        return nil
                    }
                    let read = effectiveRead(rhs, at: index)
                    if read != effectiveRead(lhs, at: index) {
                        reads[rhs.message.id] = read
                    }
                }
                continue
            }
            guard lhs.message.id == rhs.message.id, lhs.index == rhs.index, lhs.isRead == rhs.isRead,
                  lhs.location == rhs.location, lhs.monthLocation == rhs.monthLocation,
                  lhs.attributes.authorIsContact == rhs.attributes.authorIsContact,
                  lhs.message.groupingKey == rhs.message.groupingKey,
                  lhs.message.stableId == rhs.message.stableId else {
                return nil
            }
            result.append(index)
            if result.count > candidateLimit {
                return nil
            }
        }
        return (result, reads)
    }

    static func appended(from old: MessageHistoryView, to new: MessageHistoryView, ranksEntryId: ItemCacheEntryId) -> Int? {
        let appended = new.entries.count - old.entries.count
        guard old !== new, appended > 0, appended <= candidateLimit, old.entries.count > neighborhood,
              old.earlierId == new.earlierId, old.laterId == new.laterId,
              old.holeEarlier == new.holeEarlier, old.holeLater == new.holeLater,
              old.isLoading == new.isLoading, old.isAnchorOnlyWhileLoading == new.isAnchorOnlyWhileLoading,
              old.peerStoryStats == new.peerStoryStats,
              old.tag == new.tag,
              rankData(old, ranksEntryId) == rankData(new, ranksEntryId) else {
            return nil
        }
        for index in old.entries.indices {
            let lhs = old.entries[index]
            let rhs = new.entries[index]
            guard lhs.message === rhs.message, lhs.isRead == rhs.isRead, lhs.index == rhs.index,
                  lhs.location == rhs.location, lhs.monthLocation == rhs.monthLocation else {
                return nil
            }
        }
        return appended
    }

    static func applyAppend(_ appended: Int, view: MessageHistoryView, previous: [ChatWrappedEntry], project: (Slice) -> [ChatWrappedEntry]) -> (entries: [ChatWrappedEntry], cut: Int)? {
        let count = view.entries.count
        let pivot = count - appended - 1 - neighborhood / 2
        guard pivot >= 1, view.entries[pivot].message.groupingKey == nil else {
            return nil
        }
        let lower = max(0, pivot - neighborhood)
        let projected = project(Slice(entries: Array(view.entries[lower...]), atStart: lower == 0, atEnd: true))
        let pivotId = view.entries[pivot].message.id
        func contains(_ wrapped: ChatWrappedEntry) -> Bool {
            if case let .MessageEntry(message, _, _, _, _, _, _) = wrapped.entry {
                return message.id == pivotId
            }
            return false
        }
        guard let newPosition = projected.firstIndex(where: contains),
              let oldPosition = previous.lastIndex(where: contains),
              projected[newPosition] == previous[oldPosition] else {
            return nil
        }
        let cut = oldPosition + 1
        return (Array(previous[..<cut]) + projected[(newPosition + 1)...], cut)
    }

    static func slice(_ view: MessageHistoryView, around index: Int) -> Slice {
        let lower = max(0, index - neighborhood)
        let upper = min(view.entries.count - 1, index + neighborhood)
        return Slice(entries: Array(view.entries[lower ... upper]), atStart: lower == 0, atEnd: upper == view.entries.count - 1)
    }

    static func apply(candidates: [Int], reads: [MessageId: Bool] = [:], view: MessageHistoryView, previous: [ChatWrappedEntry], project: (Slice) -> [ChatWrappedEntry]) -> (entries: [ChatWrappedEntry], positions: [Int])? {
        guard !candidates.isEmpty || !reads.isEmpty else {
            return (previous, [])
        }
        var replacements: [ChatHistoryEntryId: ChatWrappedEntry] = [:]
        var pending: [MessageId: [ChatHistoryEntryId]] = [:]
        for index in candidates {
            let id = view.entries[index].message.id
            let projected = project(slice(view, around: index)).filter { $0.entry.messages.contains { $0.id == id } }
            guard !projected.isEmpty else {
                return nil
            }
            for wrapped in projected {
                replacements[wrapped.stableId] = wrapped
            }
            pending[id] = projected.map { $0.stableId }
        }
        var result = previous
        var matched: [MessageId: [ChatHistoryEntryId]] = [:]
        var positions: [Int] = []
        for (position, wrapped) in previous.enumerated() {
            let touched: Bool
            switch wrapped.entry {
            case let .MessageEntry(message, index, read, render, type, forward, data):
                guard pending[message.id] != nil else {
                    if let updated = reads[message.id], updated != read {
                        result[position] = wrapped.withUpdatedEntry(.MessageEntry(message, index, updated, render, type, forward, data))
                        positions.append(position)
                    }
                    continue
                }
                matched[message.id, default: []].append(wrapped.stableId)
                touched = true
            case let .groupedPhotos(entries, groupInfo):
                var any = false
                for message in entries.compactMap({ $0.message }) where pending[message.id] != nil {
                    matched[message.id, default: []].append(wrapped.stableId)
                    any = true
                }
                touched = any
                if !any, !reads.isEmpty {
                    var flipped = false
                    let inner = entries.map { entry -> ChatHistoryEntry in
                        if case let .MessageEntry(message, index, read, render, type, forward, data) = entry, let updated = reads[message.id], updated != read {
                            flipped = true
                            return .MessageEntry(message, index, updated, render, type, forward, data)
                        }
                        return entry
                    }
                    if flipped {
                        result[position] = wrapped.withUpdatedEntry(.groupedPhotos(inner, groupInfo: groupInfo))
                        positions.append(position)
                    }
                }
            default:
                continue
            }
            if touched {
                guard let replacement = replacements[wrapped.stableId] else {
                    return nil
                }
                result[position] = replacement
                positions.append(position)
            }
        }
        for (id, ids) in pending where matched[id] != ids {
            return nil
        }
        return (result, positions)
    }

    private static func rankData(_ view: MessageHistoryView, _ key: ItemCacheEntryId) -> Data? {
        for entry in view.additionalData {
            if case let .cacheEntry(id, data) = entry, id == key {
                return data?.data
            }
        }
        return nil
    }
}
