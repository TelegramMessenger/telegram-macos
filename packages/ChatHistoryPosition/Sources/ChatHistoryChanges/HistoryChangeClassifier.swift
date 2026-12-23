public enum HistoryChangeClassifier {
    public static let heightTolerance: Double = 0.5

    @inlinable
    public static func classify<ID: Hashable>(previous: [HistoryChangeRow<ID>], next: [HistoryChangeRow<ID>],
                                              viewport: HistoryChangeViewport<ID>) -> HistoryChanges<ID> {
        if previous.isEmpty || next.isEmpty {
            if previous.isEmpty && next.isEmpty { return HistoryChanges() }
            return HistoryChanges(events: [.windowReplaced(removed: previous.count, inserted: next.count)])
        }
        var builder = Builder(previous: previous, next: next, viewport: viewport)
        return builder.run()
    }

    @usableFromInline
    struct Builder<ID: Hashable> {
        @usableFromInline typealias Row = HistoryChangeRow<ID>

        @usableFromInline let previous: [Row]
        @usableFromInline let next: [Row]
        @usableFromInline let viewport: HistoryChangeViewport<ID>
        @usableFromInline var previousIndex: [ID: Int] = [:]
        @usableFromInline var previousUnique = true
        @usableFromInline var matchedPrevious: [Bool]
        @usableFromInline var nextPrevious: [Int]
        @usableFromInline var replacements: [Bool] = []
        @usableFromInline var newestVisible = Int.max
        @usableFromInline var oldestVisible = Int.min
        @usableFromInline var anchorIndex: Int?
        @usableFromInline var changes = HistoryChanges<ID>()

        @inlinable
        init(previous: [Row], next: [Row], viewport: HistoryChangeViewport<ID>) {
            self.previous = previous
            self.next = next
            self.viewport = viewport
            self.matchedPrevious = [Bool](repeating: false, count: previous.count)
            self.nextPrevious = [Int](repeating: -1, count: next.count)
        }

        @inlinable
        mutating func run() -> HistoryChanges<ID> {
            previousIndex.reserveCapacity(previous.count)
            for index in previous.indices {
                previousIndex[previous[index].id] = index
            }
            previousUnique = previousIndex.count == previous.count
            for id in viewport.visible {
                guard let index = previousIndex[id] else { continue }
                newestVisible = min(newestVisible, index)
                oldestVisible = max(oldestVisible, index)
            }
            anchorIndex = viewport.anchor.flatMap { previousIndex[$0] }
            matchDirect()
            matchReplacements()
            if changes.commonCount == 0 {
                return HistoryChanges(events: [.windowReplaced(removed: previous.count, inserted: next.count)])
            }
            var replaced: [HistoryChangeEvent<ID>] = []
            var completed: [ID] = []
            var failed: [ID] = []
            var updates: [HistoryChangeEvent<ID>] = []
            var moved: [ID] = []
            var highestPrevious = -1
            let hasReplacements = !replacements.isEmpty
            for index in next.indices {
                let p = nextPrevious[index]
                guard p >= 0 else { continue }
                let oldDelivery = previous[p].delivery
                let newDelivery = next[index].delivery
                let isReplacement = hasReplacements && replacements[index]
                if !isReplacement {
                    if p < highestPrevious {
                        moved.append(next[index].id)
                    } else {
                        highestPrevious = p
                    }
                }
                if oldDelivery == .sending, newDelivery != .sending {
                    if newDelivery == .failed {
                        failed.append(next[index].id)
                    } else if isReplacement || newDelivery == .sent {
                        completed.append(next[index].id)
                    }
                } else if isReplacement {
                    replaced.append(.replaced(old: previous[p].id, new: next[index].id, location(previous: p)))
                    continue
                }
                if let update = update(previousIndex: p, nextIndex: index) {
                    updates.append(update)
                }
            }
            let insertions = classifyRuns(into: &replaced)
            let deletions = classifyDeletions()
            var events: [HistoryChangeEvent<ID>] = []
            events.reserveCapacity(insertions.count + deletions.count + updates.count + replaced.count + 4)
            events.append(contentsOf: insertions.live)
            appendEvent(completed, to: &events, as: HistoryChangeEvent.ownSendCompleted)
            appendEvent(failed, to: &events, as: HistoryChangeEvent.ownSendFailed)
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
            appendEvent(moved, to: &events, as: HistoryChangeEvent.moved)
            changes.events = events
            return changes
        }

        @inlinable
        mutating func matchDirect() {
            let unique = previousUnique
            var expected = unique ? 0 : previous.count
            for index in next.indices {
                let p: Int
                if unique, expected < previous.count, previous[expected].id == next[index].id {
                    p = expected
                } else if let found = previousIndex[next[index].id] {
                    p = found
                } else {
                    expected = previous.count
                    continue
                }
                guard !matchedPrevious[p] else { continue }
                expected = p + 1
                matchedPrevious[p] = true
                nextPrevious[index] = p
                changes.commonCount += 1
            }
        }

        @inlinable
        mutating func matchReplacements() {
            guard changes.commonCount < next.count else { return }
            for index in next.indices where nextPrevious[index] < 0 {
                guard let replaces = next[index].replaces, let p = previousIndex[replaces], !matchedPrevious[p] else { continue }
                matchedPrevious[p] = true
                nextPrevious[index] = p
                if replacements.isEmpty { replacements = [Bool](repeating: false, count: next.count) }
                replacements[index] = true
                changes.commonCount += 1
            }
        }

        @inlinable
        func location(previous p: Int) -> HistoryChangeLocation {
            if !previousUnique && viewport.visible.contains(previous[p].id) {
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

        @inlinable
        func update(previousIndex p: Int, nextIndex n: Int) -> HistoryChangeEvent<ID>? {
            if previous[p].groupKey != next[n].groupKey {
                return .regrouped(removed: [], inserted: [next[n].id], location(previous: p))
            }
            if previous[p].contentRevision != next[n].contentRevision {
                return .edited(next[n].id, location(previous: p))
            }
            if abs(previous[p].height - next[n].height) > HistoryChangeClassifier.heightTolerance {
                return .resized(next[n].id, location(previous: p))
            }
            if previous[p].attributeRevision != next[n].attributeRevision {
                return .attributesChanged(next[n].id, location(previous: p))
            }
            return nil
        }

        @usableFromInline
        struct Insertions {
            @usableFromInline var live: [HistoryChangeEvent<ID>] = []
            @usableFromInline var pages: [HistoryChangeEvent<ID>] = []
            @usableFromInline var middle: [HistoryChangeEvent<ID>] = []
            @usableFromInline var headers: [ID] = []

            @inlinable init() {}

            @inlinable var count: Int { live.count + pages.count + middle.count + 1 }
        }

        @usableFromInline
        struct Deletions {
            @usableFromInline var events: [HistoryChangeEvent<ID>] = []
            @usableFromInline var headers: [ID] = []

            @inlinable init() {}

            @inlinable var count: Int { events.count + 1 }
        }

        @inlinable
        mutating func classifyRuns(into replaced: inout [HistoryChangeEvent<ID>]) -> Insertions {
            var result = Insertions()
            guard changes.commonCount < next.count else { return result }
            func isMatched(_ index: Int) -> Bool { nextPrevious[index] >= 0 }
            let contentStart = next.indices.first { isMatched($0) && next[$0].isContent }
            let newestContent = contentStart ?? next.indices.first(where: isMatched) ?? Int.max
            let oldestContent = next.indices.reversed().first { isMatched($0) && (contentStart == nil || next[$0].isContent) } ?? Int.min
            var consumedNext: [Bool] = []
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
                let newer = start > 0 ? nextPrevious[start - 1] : -1
                let older = cursor < next.count ? nextPrevious[cursor] : previous.count
                swapPlaceholders(start: start, end: end, newer: newer, older: older, consumedNext: &consumedNext, into: &replaced)
                let hasConsumed = !consumedNext.isEmpty
                var ids: [ID] = []
                for index in start ... end where !hasConsumed || !consumedNext[index] {
                    if next[index].kind == .dateHeader {
                        result.headers.append(next[index].id)
                        continue
                    }
                    let id = next[index].id
                    ids.append(id)
                    guard start < newestContent, viewport.containsNewest else { continue }
                    let direction = next[index].direction
                    if direction == .outgoing, next[index].delivery == .sending {
                        sending.append(id)
                    } else if direction == .outgoing {
                        outgoing.append(id)
                    } else {
                        incoming.append(id)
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
            appendEvent(sending, to: &result.live, as: HistoryChangeEvent.ownSendStarted)
            appendEvent(outgoing, to: &result.live) { .appendedAtBottom($0, .outgoing) }
            appendEvent(incoming, to: &result.live) { .appendedAtBottom($0, .incoming) }
            appendEvent(below, to: &result.pages, as: HistoryChangeEvent.insertedBelow)
            appendEvent(above, to: &result.pages, as: HistoryChangeEvent.insertedAbove)
            changes.arrivals = sending + outgoing + incoming
            return result
        }

        @inlinable
        func appendEvent(_ ids: [ID], to events: inout [HistoryChangeEvent<ID>], as makeEvent: ([ID]) -> HistoryChangeEvent<ID>) {
            if !ids.isEmpty { events.append(makeEvent(ids)) }
        }

        @inlinable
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

        @inlinable
        mutating func swapPlaceholders(start: Int, end: Int, newer: Int, older: Int, consumedNext: inout [Bool], into replaced: inout [HistoryChangeEvent<ID>]) {
            guard newer >= -1, older <= previous.count, newer + 1 < older else { return }
            var removedGroup: [ID] = []
            var insertedGroup: [ID] = []
            var matchedGroups: [Int64: Bool] = [:] // A miss stays a miss: rows can only become consumed.
            var groupLocation: HistoryChangeLocation?
            lazy var rowsByGroup = Dictionary(grouping: start...end) { next[$0].groupKey } // Preserve next-window order.
            var candidate = start
            for p in (newer + 1)..<older where !matchedPrevious[p] {
                if previous[p].kind == .placeholder {
                    while candidate <= end, (!consumedNext.isEmpty && consumedNext[candidate]) || next[candidate].kind == .dateHeader {
                        candidate += 1
                    }
                    guard candidate <= end else { continue }
                    matchedPrevious[p] = true
                    if consumedNext.isEmpty { consumedNext = [Bool](repeating: false, count: next.count) }
                    consumedNext[candidate] = true
                    replaced.append(.replaced(old: previous[p].id, new: next[candidate].id, location(previous: p)))
                    candidate += 1
                    continue
                }
                guard let key = previous[p].groupKey else { continue }
                if matchedGroups[key] == nil {
                    let indexed = end - start + 1 >= 64 && matchedGroups.count >= 8, before = insertedGroup.count
                    let positions = indexed ? (rowsByGroup[key] ?? []) : []
                    for offset in indexed ? positions.indices : start..<(end + 1) {
                        let index = indexed ? positions[offset] : offset
                        guard (consumedNext.isEmpty || !consumedNext[index]) && (indexed || next[index].groupKey == key) else { continue }
                        if consumedNext.isEmpty { consumedNext = [Bool](repeating: false, count: next.count) }
                        consumedNext[index] = true
                        insertedGroup.append(next[index].id)
                    }
                    matchedGroups[key] = insertedGroup.count != before
                }
                guard matchedGroups[key] == true else { continue }
                matchedPrevious[p] = true
                removedGroup.append(previous[p].id)
                groupLocation = groupLocation ?? location(previous: p)
            }
            if let groupLocation { replaced.append(.regrouped(removed: removedGroup, inserted: insertedGroup, groupLocation)) }
        }

        @inlinable
        mutating func classifyDeletions() -> Deletions {
            var result = Deletions()
            guard changes.commonCount < previous.count else { return result }
            var visible: [ID] = []
            var above: [ID] = []
            var below: [ID] = []
            for p in previous.indices where !matchedPrevious[p] {
                if previous[p].kind == .dateHeader {
                    result.headers.append(previous[p].id)
                    continue
                }
                switch location(previous: p) {
                case .visible:
                    visible.append(previous[p].id)
                case .above:
                    above.append(previous[p].id)
                case .below:
                    below.append(previous[p].id)
                }
            }
            appendEvent(visible, to: &result.events) { .deleted($0, .visible) }
            appendEvent(below, to: &result.events) { .deleted($0, .below) }
            appendEvent(above, to: &result.events) { .deleted($0, .above) }
            return result
        }
    }
}
