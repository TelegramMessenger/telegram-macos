import Foundation
import HostedRows
import LoomCore
import LoomUI

extension ChatLoomHistoryList {
    final class PublicationState {
        fileprivate var drawnSelection: Bool?
        fileprivate var drawnHostsAll: Bool?
        fileprivate var drawnGradientSize: NSSize?
        fileprivate var drawnCandidateKeys: Set<Int>?
        fileprivate var drawnAvailability = 0
        fileprivate var scheduledCapacityRetry = false
        fileprivate var insertSignalled: Set<Int> = []
        fileprivate var scheduledInsertClear = false
        fileprivate var pendingDrawnPublication: DrawnPublication?
        fileprivate var lastDrawnRevision = 0
        fileprivate var publishingDrawnRows = false
        fileprivate var drawnPalette: Int?
    }

    var drawnCandidateKeys: Set<Int>? { delivery.drawnCandidateKeys }
    var pendingDrawnPublication: DrawnPublication? { delivery.pendingDrawnPublication }
    var lastDrawnRevision: Int { delivery.lastDrawnRevision }
    var publishingDrawnRows: Bool { delivery.publishingDrawnRows }
    var drawnPalette: Int? { delivery.drawnPalette }

    struct DrawnWidth: Equatable {
        let points: CGFloat
        let epoch: Int
        let isSettled: Bool
    }

    struct DrawnPublication {
        let list: [HostedRowItem]
        let animated: Bool
        let width: DrawnWidth
        var measurement: Bool
        var selection: Bool
        var visibleRange: NSRange?
        var forced: Set<Int> = []
        var inserted: Set<AnyHashable> = []
        var morphing: Set<AnyHashable> = []
        var clearsSignalsOnly = false
    }

    private func rowHeight(_ item: HostedRowItem) -> CGFloat {
        return ChatLoomHistoryList.height(item)
    }

    private func unchanged(_ list: [HostedRowItem]) -> Bool {
        guard list.count == lastList.count, list.count == order.count else { return false }
        let count = list.count
        for index in 0 ..< count where list[index] !== lastList[index] { return false }
        for index in 0 ..< count {
            let value = rows[count - 1 - index]
            guard (drawnRows == nil ? LoomTableRow.hostedHeight(value) : LoomTableRow.height(value)) == rowHeight(list[index]) else { return false }
        }
        return true
    }

    private func rowKey(for item: HostedRowItem, at index: Int) -> Int {
        if index < lastList.count, lastList[index] === item { return order[order.count - 1 - index] }
        return key(for: item)
    }

    func set(newestFirst source: [HostedRowItem], animated: Bool, drawnWidth: DrawnWidth? = nil, measurement: Bool = false, selection: Bool = false, visibleRange: NSRange? = nil, inserted: Set<AnyHashable> = [], morphing: Set<AnyHashable> = []) {
        let list = withRefusalFallbacks(source, width: drawnWidth)
        if let drawnRows {
            let width = drawnWidth ?? delivery.pendingDrawnPublication?.width ?? self.drawnWidth
                ?? DrawnWidth(points: root.bounds.width, epoch: 0, isSettled: true)
            delivery.pendingDrawnPublication = DrawnPublication(list: list, animated: animated, width: width,
                                                      measurement: measurement || delivery.pendingDrawnPublication?.measurement == true,
                                                      selection: selection || delivery.pendingDrawnPublication?.selection == true,
                                                      visibleRange: visibleRange,
                                                      forced: delivery.pendingDrawnPublication?.forced ?? [],
                                                      inserted: inserted.union(delivery.pendingDrawnPublication?.inserted ?? []),
                                                      morphing: morphing.union(delivery.pendingDrawnPublication?.morphing ?? []))
            drainDrawnPublications(drawnRows)
            return
        }
        if unchanged(list) { return }
        var changed: [Int] = []
        let batch = LoomReversedTableBatch(count: list.count, order: order, rows: rows) { index in
            let item = list[index]
            let key = rowKey(for: item, at: index)
            let previousIndex = self.positions[key]
            if let previousIndex, lastList[previousIndex] !== item { changed.append(key) }
            let height = rowHeight(item)
            if let previousIndex {
                let cached = rows[rows.count - 1 - previousIndex]
                if LoomTableRow.hostedHeight(cached) == height { return (key, cached) }
            }
            return (key, LoomTableRow.hosted(height: height, key: key))
        }
        batch.install(order: &order, positions: &positions)
        lastList = list
        publish(batch, animated: animated, changed: changed, list: list)
    }

    private func drainDrawnPublications(_ owner: ChatLoomDrawnRows) {
        guard !delivery.publishingDrawnRows else { return }
        delivery.publishingDrawnRows = true
        defer { delivery.publishingDrawnRows = false }
        while let publication = delivery.pendingDrawnPublication {
            delivery.pendingDrawnPublication = nil
            publishDrawn(publication, owner: owner)
        }
    }

    func scheduleDrawnCapacityRetry() {
        guard !delivery.scheduledCapacityRetry else { return }
        delivery.scheduledCapacityRetry = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delivery.scheduledCapacityRetry = false
            guard let owner = self.drawnRows, owner.availability != self.delivery.drawnAvailability,
                  !owner.capacityRejectedKeys.isEmpty else { return }
            self.set(newestFirst: self.lastList, animated: false)
        }
    }

    private func publishDrawn(_ publication: DrawnPublication, owner: ChatLoomDrawnRows) {
        let list = publication.list
        let width = publication.width
        let palette = root.theme.identity
        let hostsAll = interaction?.hostsAllRows ?? false
        let gradientSize = list.lazy.compactMap { $0 as? ChatHistoryMessageRow }.first?.chatInteraction.getGradientOffsetRect().size
        let settlingWidth = drawnWidth?.isSettled == false && width.isSettled
        let widthChanged = drawnWidth?.epoch != width.epoch || drawnWidth?.points != width.points || settlingWidth
        let nonWidthContextChanged = delivery.drawnPalette != palette
            || delivery.drawnHostsAll != hostsAll || (gradientSize != nil && delivery.drawnGradientSize != gradientSize)
        let contextChanged = widthChanged || nonWidthContextChanged
        let selection = ChatHistoryPublicationPolicy.selection(previous: delivery.drawnSelection, isEmpty: list.isEmpty,
                                                              refresh: publication.selection, animated: publication.animated) {
            list.lazy.compactMap { $0 as? ChatHistoryMessageRow }.first.map { $0.chatInteraction.presentation.selectionState != nil }
        }
        let selectionChanged = selection.directive.contains(.changed)
        let liveWidthOnly = widthChanged && !settlingWidth && !nonWidthContextChanged && !width.isSettled && !selectionChanged
        delivery.drawnSelection = selection.value
        delivery.drawnHostsAll = hostsAll
        if let gradientSize { delivery.drawnGradientSize = gradientSize }
        let forced = publication.forced
        let measurement = publication.measurement || (drawnWidth?.isSettled == false && width.isSettled)
        let stale = measurement && width.isSettled ? owner.staleKeys : []
        let retry = delivery.drawnAvailability != owner.availability ? owner.capacityRejectedKeys : []
        delivery.drawnAvailability = owner.availability
        drawnWidth = width
        delivery.drawnPalette = palette
        #if DEBUG
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("loom.publish rows=\(list.count) unchanged=\(unchanged(list)) context=\(contextChanged) forced=\(forced.count) stale=\(stale.count) retry=\(retry.count) inserted=\(publication.inserted.count) morphing=\(publication.morphing.count) measurement=\(publication.measurement)")
        }
        #endif
        let hasNewSignals = !publication.inserted.isEmpty || !publication.morphing.isEmpty
        let route = ChatHistoryPublicationPolicy.route(contextChanged: contextChanged, selectionChanged: selectionChanged,
                                                      hasRefreshKeys: !forced.isEmpty || !stale.isEmpty || !retry.isEmpty,
                                                      hasSignals: !delivery.insertSignalled.isEmpty || hasNewSignals,
                                                      clearOnly: publication.clearsSignalsOnly)
        guard route.contains(.publishesWithoutIdentityCheck) || !unchanged(list) else { return }
        if route.contains(.triesSignalClear), clearInsertSignals(list, owner: owner) {
            return
        }

        let liveKeys: Set<Int>? = liveWidthOnly ? (publication.visibleRange.map { visibleKeys(in: $0, list: list) } ?? realizedKeys(owner: owner)) : nil
        let candidateLimit = ChatLoomDrawnRows.candidateLimit
        let previousCandidates = delivery.drawnCandidateKeys
        var candidates: Set<Int>? = list.count > candidateLimit ? [] : nil
        var changed: [Int] = []
        var updated: [(key: Int, revision: Int?)] = []
        delivery.lastDrawnRevision += 1
        let revision = delivery.lastDrawnRevision
        let previousSignals = delivery.insertSignalled
        var signals = Set<Int>()
        func process(_ index: Int) -> LoomReversedTableBatch.Row {
            let item = list[index]
            let key = rowKey(for: item, at: index)
            let previousIndex = self.positions[key]
            let modelChanged = previousIndex.map { lastList[$0] !== item } ?? true
            let eligible = index < candidateLimit || Self.isCompactMessageRow(item)
            if eligible { candidates?.insert(key) }
            let eligibilityChanged = eligible != (previousCandidates?.contains(key) ?? true)
            if modelChanged, previousIndex != nil { changed.append(key) }

            let height = rowHeight(item)
            let cached = previousIndex.map { self.rows[self.rows.count - 1 - $0] }
            if item is ChatLoomHistorySpacerItem {
                if let cached, case let .record(record) = cached, record.shape === LoomTableRow.spacerShape, LoomTableRow.height(cached) == height {
                    return (key, cached)
                }
                if owner.token(for: key) != nil { updated.append((key, nil)) }
                return (key, LoomTableRow.spacer(height: height, key: key))
            }
            let rowContextChanged = liveKeys.map { $0.contains(key) } ?? contextChanged
            let dirtyPresentation = modelChanged || eligibilityChanged || cached.flatMap(LoomTableRow.height) != height
                || (rowContextChanged && (owner.showsHostedBackdrops && item is ChatHistoryMessageRow || item is ChatCompactMediaHostedRow))
                || ((rowContextChanged || selectionChanged) && (eligible || item is ChatLoomHistoryServiceItem || item is ChatHistoryContentFallbackItem) && (item is ChatCompactTextItem || item is ChatCompactAttachmentItem || item is ChatCompactMediaHostedRow || item is ChatCompactServiceCardItem || item is ChatHistoryContentFallbackItem || ChatLoomDrawnService.handles(item) || ChatLoomVisualBubble.isCandidate(item) || ChatLoomDrawnSticker.candidate(item) || item is ChatCompactCardItem || ChatLoomDrawnCard.handles(item)))
                || (rowContextChanged && Self.isUnsupportedWarning(item) && owner.token(for: key) != nil)
                || (stale.contains(key) && item.oldWidth == width.points) || retry.contains(key) || forced.contains(key)
            let signal = hasNewSignals
                ? ChatHistoryPublicationPolicy.signal(flightReturned: false, inserted: publication.inserted.contains(item.stableId),
                                                      morphing: publication.morphing.contains(item.stableId))
                : []
            let insert = signal.contains(.insert) ? revision : 0
            let morph = signal.contains(.morph)
            if insert != 0 || morph {
                signals.insert(key)
                if signal.contains(.schedulesClear) { scheduleInsertClear() }
            }
            let value: Value
            if !dirtyPresentation, let cached, insert == 0, !morph, !previousSignals.contains(key) {
                value = cached
            } else if !dirtyPresentation, let cached, let row = LoomTableRow.identity(cached) {
                value = LoomTableRow.row(height: height, key: key, revision: row.revision, insert: insert, transition: morph ? .bool(true) : .null)
            } else {
                let compact = !eligible && insert == 0 && !morph && !(owner.showsHostedBackdrops && item is ChatHistoryMessageRow)
                    && !(item is ChatHistoryContentFallbackItem)
                    && !ChatLoomDrawnService.handles(item) && !ChatLoomDrawnCard.handles(item)
                let realized = owner.token(for: key) != nil
                let refreshWarning = compact && realized
                    && (Self.isUnsupportedWarning(item) || previousIndex.map { Self.isUnsupportedWarning(lastList[$0]) } == true)
                if compact && !refreshWarning {
                    value = LoomTableRow.compact(height: height, key: key, revision: revision)
                } else {
                    value = LoomTableRow.row(height: height, key: key, revision: revision, insert: insert, transition: morph ? .bool(true) : .null)
                }
                if realized {
                    let installedRevision = LoomTableRow.identity(value)?.revision
                    updated.append((key, installedRevision))
                }
            }
            return (key, value)
        }
        let fastPlan: LoomListChange? = {
            guard (!contextChanged || liveWidthOnly), !selectionChanged, stale.isEmpty, retry.isEmpty,
                  lastList.count == self.order.count, lastList.count == self.rows.count,
                  (previousCandidates == nil) == (list.count <= candidateLimit) else { return nil }
            var invalidated = Set<Int>()
            for id in publication.inserted.union(publication.morphing) {
                if let key = keys[id], let index = self.positions[key] { invalidated.insert(index) }
            }
            for key in previousSignals.union(forced) {
                guard let index = self.positions[key] else { return nil }
                invalidated.insert(index)
            }
            if let liveKeys {
                for key in liveKeys {
                    if let index = self.positions[key] { invalidated.insert(index) }
                }
            }
            return LoomListChange(from: lastList.count, to: list.count, prefixLimit: candidateLimit, invalidated: invalidated,
                sameKey: { current, previous in
                    list[current] === lastList[previous] || key(for: list[current]) == self.order[lastList.count - 1 - previous]
                }, unchanged: { current, previous in
                    list[current] === lastList[previous] && LoomTableRow.height(self.rows[lastList.count - 1 - previous]) == rowHeight(list[current])
                })
        }()
        if fastPlan != nil { candidates = previousCandidates }
        let batch = LoomReversedTableBatch(count: list.count, order: order, rows: rows, change: fastPlan,
            invalidating: { candidates?.remove($0) }, row: process)
        batch.install(order: &order, positions: &positions) { candidates?.remove($0) }
        delivery.insertSignalled = signals
        updated.reverse()
        if batch.changesOrder {
            for key in owner.realizedKeyView where positions[key] == nil { updated.append((key, nil)) }
        }
        delivery.drawnCandidateKeys = candidates
        lastList = list
        let count = owner.registry.count
        let cost = owner.registry.cost
        owner.stage(updated, palette: palette) { key in
            let item = self.positions[key].map { list[$0] }
            return self.drawnCandidate(for: key, item: item)
        }
        publish(batch, animated: publication.animated, changed: changed, list: list)
        owner.finishPublication(previousCount: count, previousCost: cost)
        interaction?.native?.didPublish(list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.chatInteraction }.first, animated: selection.directive.contains(.animates))
    }

    private func visibleKeys(in range: NSRange, list: [HostedRowItem]) -> Set<Int> {
        let lower = max(0, range.min)
        let upper = min(range.max, list.count)
        guard lower < upper else { return [] }
        var result = Set<Int>()
        result.reserveCapacity(upper - lower)
        for index in lower ..< upper {
            result.insert(rowKey(for: list[index], at: index))
        }
        return result
    }

    private func realizedKeys(owner: ChatLoomDrawnRows) -> Set<Int> {
        var result = Set(owner.realizedKeyView)
        if let lazyForEach = root.runtime.lazyForEaches.first,
           let lazy = lazyForEach.lazyRows,
           let span = lazyForEach.realizedSpan {
            let lower = max(0, span.lowerBound)
            let upper = min(span.upperBound, min(lazy.count, order.count) - 1)
            if lower <= upper {
                for index in lower ... upper where lazy[index] != nil {
                    result.insert(order[index])
                }
            }
        }
        if controls.count != 0 {
            let enumerator = controls.keyEnumerator()
            while let number = enumerator.nextObject() as? NSNumber {
                result.insert(number.intValue)
            }
        }
        return result
    }

    private func preparePublication(_ list: [HostedRowItem]) {
        publishSendFlights(list)
        if keys.count > list.count * 2 + 64 {
            var live = ChatLoomHistoryStableMap<Int>()
            for item in list {
                let id = item.stableId
                live[id] = keys[id]
            }
            keys = live
        }
    }

    private func updatePublishedRows(animated: Bool, _ apply: () -> Void) {
        let structural = root.structuralAnimation
        if !animated { root.structuralAnimation = 0 }
        apply()
        root.updateNow()
        if !animated { root.structuralAnimation = structural }
    }

    private func finishPublication(changed: [Int], list: [HostedRowItem]) {
        if controls.count != 0 {
            for key in changed {
                controls.object(forKey: NSNumber(value: key))?.refresh()
            }
        }
        if !opened && !list.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.opened = true
                DispatchQueue.main.asyncAfter(deadline: .now() + ChatHistoryPublicationPolicy.prewarmDelay) { [weak self] in
                    self?.prewarmAfterOpen()
                }
            }
        }
    }

    private func publish(_ batch: LoomReversedTableBatch, animated: Bool, changed: [Int], list: [HostedRowItem]) {
        preparePublication(list)
        let runtime = root.runtime
        let synchronized = runtime.value(of: "rows")?.asList?.count == batch.previousCount
        let operations = synchronized ? batch.operations : nil
        if operations?.isEmpty != true {
            let replacement = batch.completeRows ?? (operations == nil ? batch.replacement(for: rows) : nil)
            updatePublishedRows(animated: animated) {
                rows = []
                rows = Self.publishRows(to: runtime, updates: operations, expectedCount: list.count) {
                    replacement ?? batch.replacement(for: runtime.value(of: "rows")?.asList ?? []) ?? order.enumerated().map { index, key in
                        let item = list[list.count - 1 - index]
                        return LoomTableRow.row(height: rowHeight(item), key: key, revision: delivery.lastDrawnRevision)
                    }
                }
            }
        }
        finishPublication(changed: changed, list: list)
    }

    static func publishRows(to runtime: LoomRuntime, updates: [LoomListOp]?, expectedCount: Int, fallback: () -> [Value]) -> [Value] {
        let result = runtime.publishList("rows", updates: updates, count: expectedCount, fallback: fallback)
        return result.rows
    }

    private func scheduleInsertClear() {
        guard !delivery.scheduledInsertClear else { return }
        delivery.scheduledInsertClear = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delivery.scheduledInsertClear = false
            guard !self.delivery.insertSignalled.isEmpty else { return }
            let owner = self.drawnRows
            let width = self.drawnWidth
            if ChatHistoryPublicationPolicy.clearsNow(hasPendingPublication: self.delivery.pendingDrawnPublication != nil,
                                                     hasOwner: owner != nil, hasWidth: width != nil),
               let owner, let width {
                self.delivery.pendingDrawnPublication = DrawnPublication(list: self.lastList, animated: false, width: width,
                                                               measurement: false, selection: false, clearsSignalsOnly: true)
                self.drainDrawnPublications(owner)
            } else {
                self.republish(forced: [])
            }
        }
    }

    private func clearInsertSignals(_ list: [HostedRowItem], owner: ChatLoomDrawnRows) -> Bool {
        guard list.count == lastList.count, rows.count == list.count, order.count == list.count else { return false }
        var replacements: [(index: Int, value: Value)] = []
        for key in delivery.insertSignalled {
            guard let position = positions[key], position < list.count, list[position] === lastList[position] else { return false }
            let item = list[position]
            guard !(item is ChatLoomHistorySpacerItem) else { return false }
            let index = rows.count - 1 - position
            let cached = rows[index]
            let height = rowHeight(item)
            guard let row = LoomTableRow.identity(cached), LoomTableRow.height(cached) == height else { return false }
            replacements.append((index, LoomTableRow.row(height: height, key: key, revision: row.revision)))
        }
        delivery.insertSignalled = []
        delivery.lastDrawnRevision += 1
        let sortedReplacements = replacements.sorted(by: { $0.index < $1.index })
        var operations: [LoomListOp] = []
        operations.reserveCapacity(sortedReplacements.count)
        for (index, value) in sortedReplacements where value != rows[index] {
            operations.append(.update(key: .int(order[index]), record: value, at: index))
        }
        let count = owner.registry.count
        let cost = owner.registry.cost
        owner.stage([], palette: root.theme.identity) { key in
            let item = self.positions[key].map { list[$0] }
            return self.drawnCandidate(for: key, item: item)
        }
        lastList = list
        if !operations.isEmpty {
            updatePublishedRows(animated: false) {
                rows = []
                rows = Self.publishRows(to: root.runtime, updates: operations, expectedCount: list.count) {
                    var updated = root.runtime.value(of: "rows")?.asList ?? []
                    for (index, value) in sortedReplacements where index < updated.count {
                        updated[index] = value
                    }
                    return updated
                }
            }
        }
        owner.finishPublication(previousCount: count, previousCost: cost)
        interaction?.native?.didPublish(list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.chatInteraction }.first, animated: false)
        return true
    }

    func republishDrawn(keys: Set<Int>) { republish(forced: keys) }

    func republish(forced: Set<Int>) {
        guard let owner = drawnRows, let width = delivery.pendingDrawnPublication?.width ?? drawnWidth else { return }
        let pending = delivery.pendingDrawnPublication
        delivery.pendingDrawnPublication = DrawnPublication(list: pending?.list ?? lastList, animated: pending?.animated ?? false, width: width,
                                                   measurement: pending?.measurement ?? false, selection: pending?.selection ?? false,
                                                   forced: forced.union(pending?.forced ?? []),
                                                   inserted: pending?.inserted ?? [],
                                                   morphing: pending?.morphing ?? [])
        drainDrawnPublications(owner)
    }
}
