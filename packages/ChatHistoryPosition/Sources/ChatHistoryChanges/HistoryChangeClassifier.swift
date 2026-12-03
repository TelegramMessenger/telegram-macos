import Foundation

public enum HistoryChangeClassifier {
    public static let heightTolerance: Double = 0.5

    public static func classify<ID: Hashable>(previous: [HistoryChangeRow<ID>], next: [HistoryChangeRow<ID>],
                                              viewport: HistoryChangeViewport<ID>) -> HistoryChanges<ID> {
        var builder = Builder(previous: previous, next: next, viewport: viewport)
        return builder.run()
    }

    private struct Builder<ID: Hashable> {
        typealias Row = HistoryChangeRow<ID>

        let previous: [Row]
        let next: [Row]
        let viewport: HistoryChangeViewport<ID>
        var previousIndex: [ID: Int] = [:]
        var matchedPrevious: [Bool]
        var nextPrevious: [Int]
        var replacedPrevious: [Int]
        var consumedPrevious: [Bool]
        var newestVisible = Int.max
        var oldestVisible = Int.min
        var anchorIndex: Int?
        var changes = HistoryChanges<ID>()

        init(previous: [Row], next: [Row], viewport: HistoryChangeViewport<ID>) {
            self.previous = previous
            self.next = next
            self.viewport = viewport
            self.matchedPrevious = [Bool](repeating: false, count: previous.count)
            self.consumedPrevious = [Bool](repeating: false, count: previous.count)
            self.nextPrevious = [Int](repeating: -1, count: next.count)
            self.replacedPrevious = [Int](repeating: -1, count: next.count)
        }

        mutating func run() -> HistoryChanges<ID> {
            previousIndex.reserveCapacity(previous.count)
            for index in previous.indices {
                previousIndex[previous[index].id] = index
            }
            for id in viewport.visible {
                guard let index = previousIndex[id] else { continue }
                newestVisible = min(newestVisible, index)
                oldestVisible = max(oldestVisible, index)
            }
            anchorIndex = viewport.anchor.flatMap { previousIndex[$0] }
            matchDirect()
            matchReplacements()
            if previous.isEmpty || changes.commonCount == 0 {
                if !previous.isEmpty || !next.isEmpty {
                    changes.events.append(.windowReplaced(removed: previous.count, inserted: next.count))
                }
                return changes
            }
            var replaced: [HistoryChangeEvent<ID>] = []
            var completed: [ID] = []
            var failed: [ID] = []
            var updates: [HistoryChangeEvent<ID>] = []
            var moved: [ID] = []
            var highestPrevious = -1
            for index in next.indices {
                let row = next[index]
                if nextPrevious[index] >= 0 {
                    let p = nextPrevious[index]
                    let old = previous[p]
                    if p < highestPrevious {
                        moved.append(row.id)
                    } else {
                        highestPrevious = p
                    }
                    if old.delivery == .sending, row.delivery == .sent {
                        completed.append(row.id)
                    } else if old.delivery == .sending, row.delivery == .failed {
                        failed.append(row.id)
                    }
                    if let update = update(old, row, location: location(previous: p)) {
                        updates.append(update)
                    }
                } else if replacedPrevious[index] >= 0 {
                    let p = replacedPrevious[index]
                    let old = previous[p]
                    if old.delivery == .sending, row.delivery != .sending {
                        if row.delivery == .failed {
                            failed.append(row.id)
                        } else {
                            completed.append(row.id)
                        }
                        if let update = update(old, row, location: location(previous: p)) {
                            updates.append(update)
                        }
                    } else {
                        replaced.append(.replaced(old: old.id, new: row.id, location(previous: p)))
                    }
                }
            }
            let insertions = classifyRuns(into: &replaced)
            let deletions = classifyDeletions()
            var events: [HistoryChangeEvent<ID>] = []
            events.reserveCapacity(insertions.count + deletions.count + updates.count + replaced.count + 4)
            events.append(contentsOf: insertions.live)
            if !completed.isEmpty {
                events.append(.ownSendCompleted(completed))
            }
            if !failed.isEmpty {
                events.append(.ownSendFailed(failed))
            }
            events.append(contentsOf: insertions.pages)
            events.append(contentsOf: insertions.middle)
            events.append(contentsOf: replaced)
            events.append(contentsOf: deletions.events)
            let headersRemoved = deletions.headers
            let headersInserted = insertions.headers
            if !headersRemoved.isEmpty || !headersInserted.isEmpty {
                events.append(.dateHeaderChanged(removed: headersRemoved, inserted: headersInserted))
            }
            events.append(contentsOf: updates)
            if !moved.isEmpty {
                events.append(.moved(moved))
            }
            changes.events = events
            return changes
        }

        mutating func matchDirect() {
            for index in next.indices {
                guard let p = previousIndex[next[index].id], !matchedPrevious[p] else { continue }
                matchedPrevious[p] = true
                nextPrevious[index] = p
                changes.commonCount += 1
            }
        }

        mutating func matchReplacements() {
            for index in next.indices where nextPrevious[index] < 0 {
                guard let replaces = next[index].replaces, let p = previousIndex[replaces], !matchedPrevious[p] else { continue }
                matchedPrevious[p] = true
                replacedPrevious[index] = p
                changes.commonCount += 1
            }
        }

        func location(previous p: Int) -> HistoryChangeLocation {
            if viewport.visible.contains(previous[p].id) {
                return .visible
            }
            if newestVisible <= oldestVisible {
                if p < newestVisible { return .below }
                if p > oldestVisible { return .above }
                return .visible
            }
            if let anchorIndex {
                return p < anchorIndex ? .below : .above
            }
            return .above
        }

        func update(_ old: Row, _ new: Row, location: HistoryChangeLocation) -> HistoryChangeEvent<ID>? {
            if old.groupKey != new.groupKey {
                return .regrouped(removed: [], inserted: [new.id], location)
            }
            if old.contentRevision != new.contentRevision {
                return .edited(new.id, location)
            }
            if abs(old.height - new.height) > HistoryChangeClassifier.heightTolerance {
                return .resized(new.id, location)
            }
            if old.attributeRevision != new.attributeRevision {
                return .attributesChanged(new.id, location)
            }
            return nil
        }

        struct Insertions {
            var live: [HistoryChangeEvent<ID>] = []
            var pages: [HistoryChangeEvent<ID>] = []
            var middle: [HistoryChangeEvent<ID>] = []
            var headers: [ID] = []

            var count: Int { live.count + pages.count + middle.count + 1 }
        }

        struct Deletions {
            var events: [HistoryChangeEvent<ID>] = []
            var headers: [ID] = []

            var count: Int { events.count + 1 }
        }

        func isMatched(_ index: Int) -> Bool {
            nextPrevious[index] >= 0 || replacedPrevious[index] >= 0
        }

        func matchedPreviousIndex(_ index: Int) -> Int {
            nextPrevious[index] >= 0 ? nextPrevious[index] : replacedPrevious[index]
        }

        mutating func classifyRuns(into replaced: inout [HistoryChangeEvent<ID>]) -> Insertions {
            var result = Insertions()
            var newestContent = Int.max
            var oldestContent = Int.min
            for index in next.indices where isMatched(index) && next[index].isContent {
                newestContent = min(newestContent, index)
                oldestContent = max(oldestContent, index)
            }
            if newestContent > oldestContent {
                for index in next.indices where isMatched(index) {
                    newestContent = min(newestContent, index)
                    oldestContent = max(oldestContent, index)
                }
            }
            var consumedNext = [Bool](repeating: false, count: next.count)
            var incoming: [ID] = []
            var outgoing: [ID] = []
            var sending: [ID] = []
            var below: [ID] = []
            var above: [ID] = []
            var cursor = 0
            while cursor < next.count {
                guard !isMatched(cursor) else {
                    cursor += 1
                    continue
                }
                let start = cursor
                while cursor < next.count, !isMatched(cursor) {
                    cursor += 1
                }
                let end = cursor - 1
                let newer = start > 0 ? matchedPreviousIndex(start - 1) : -1
                let older = cursor < next.count ? matchedPreviousIndex(cursor) : previous.count
                swapPlaceholders(start: start, end: end, newer: newer, older: older, consumedNext: &consumedNext, into: &replaced)
                var ids: [ID] = []
                for index in start ... end where !consumedNext[index] {
                    let row = next[index]
                    if row.kind == .dateHeader {
                        result.headers.append(row.id)
                        continue
                    }
                    ids.append(row.id)
                    guard start < newestContent, viewport.containsNewest else { continue }
                    if row.direction == .outgoing, row.delivery == .sending {
                        sending.append(row.id)
                    } else if row.direction == .outgoing {
                        outgoing.append(row.id)
                    } else {
                        incoming.append(row.id)
                    }
                }
                guard !ids.isEmpty else { continue }
                if start < newestContent {
                    if !viewport.containsNewest {
                        below.append(contentsOf: ids)
                    }
                } else if end > oldestContent {
                    above.append(contentsOf: ids)
                } else {
                    result.middle.append(.inserted(ids, runLocation(newer: newer, older: older)))
                }
            }
            if !sending.isEmpty {
                result.live.append(.ownSendStarted(sending))
            }
            if !outgoing.isEmpty {
                result.live.append(.appendedAtBottom(outgoing, .outgoing))
            }
            if !incoming.isEmpty {
                result.live.append(.appendedAtBottom(incoming, .incoming))
            }
            if !below.isEmpty {
                result.pages.append(.insertedBelow(below))
            }
            if !above.isEmpty {
                result.pages.append(.insertedAbove(above))
            }
            changes.arrivals = sending + outgoing + incoming
            changes.ownSends = sending
            return result
        }

        func runLocation(newer: Int, older: Int) -> HistoryChangeLocation {
            let newerLocation = newer >= 0 && newer < previous.count ? location(previous: newer) : nil
            let olderLocation = older >= 0 && older < previous.count ? location(previous: older) : nil
            if newerLocation == .visible || olderLocation == .visible {
                return .visible
            }
            if newerLocation == .above || olderLocation == .above {
                return .above
            }
            if newerLocation == .below || olderLocation == .below {
                return .below
            }
            return .visible
        }

        mutating func swapPlaceholders(start: Int, end: Int, newer: Int, older: Int, consumedNext: inout [Bool], into replaced: inout [HistoryChangeEvent<ID>]) {
            let lower = newer + 1
            let upper = older - 1
            guard lower <= upper, lower >= 0, upper < previous.count else { return }
            var removedGroup: [ID] = []
            var insertedGroup: [ID] = []
            var groupKeys = Set<Int64>()
            var groupLocation: HistoryChangeLocation?
            var candidate = start
            for p in lower ... upper where !matchedPrevious[p] && !consumedPrevious[p] {
                let old = previous[p]
                if old.kind == .placeholder {
                    while candidate <= end, consumedNext[candidate] || next[candidate].kind == .dateHeader {
                        candidate += 1
                    }
                    guard candidate <= end else { continue }
                    consumedPrevious[p] = true
                    consumedNext[candidate] = true
                    replaced.append(.replaced(old: old.id, new: next[candidate].id, location(previous: p)))
                    candidate += 1
                    continue
                }
                guard let key = old.groupKey else { continue }
                if !groupKeys.contains(key) {
                    for index in start ... end where !consumedNext[index] && next[index].groupKey == key {
                        consumedNext[index] = true
                        insertedGroup.append(next[index].id)
                        groupKeys.insert(key)
                    }
                }
                guard groupKeys.contains(key) else { continue }
                consumedPrevious[p] = true
                removedGroup.append(old.id)
                groupLocation = groupLocation ?? location(previous: p)
            }
            if !removedGroup.isEmpty {
                replaced.append(.regrouped(removed: removedGroup, inserted: insertedGroup, groupLocation ?? .visible))
            }
        }

        mutating func classifyDeletions() -> Deletions {
            var result = Deletions()
            var visible: [ID] = []
            var above: [ID] = []
            var below: [ID] = []
            for p in previous.indices where !matchedPrevious[p] && !consumedPrevious[p] {
                let row = previous[p]
                if row.kind == .dateHeader {
                    result.headers.append(row.id)
                    continue
                }
                switch location(previous: p) {
                case .visible:
                    visible.append(row.id)
                case .above:
                    above.append(row.id)
                case .below:
                    below.append(row.id)
                }
            }
            if !visible.isEmpty {
                result.events.append(.deleted(visible, .visible))
            }
            if !below.isEmpty {
                result.events.append(.deleted(below, .below))
            }
            if !above.isEmpty {
                result.events.append(.deleted(above, .above))
            }
            return result
        }
    }
}
