import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import Postbox
import ChatHistoryPosition

struct ChatHistoryPositionWindow: Equatable {
    var containsOldest: Bool
    var containsNewest: Bool

    static let whole = ChatHistoryPositionWindow(containsOldest: true, containsNewest: true)

    var edges: WindowEdges {
        WindowEdges(containsOldest: containsOldest, containsNewest: containsNewest)
    }
}

enum ChatHistoryPromptRole {
    case liveDraft
    case prompt
    case message
    case other
}

final class ChatHistoryPositionBridge {
    static var isEnabled: Bool = ProcessInfo.processInfo.environment["TG_HISTORY_ENGINE"] != "0"
    static let promptGap: CGFloat = 10
    static let spacerId = AnyHashable(ChatHistoryEntryId.bottom)
    #if DEBUG || LOOM_BENCH
    static var highlightStarts = 0
    #endif
    #if DEBUG || LOOM_BENCH
    static let traces = ChatHistoryTrace.enabled
    #endif

    struct Focus {
        let innerId: AnyHashable?
        let text: String?
        let range: NSRange?
        let action: ((NSView) -> Void)?
    }

    struct Glide {
        let id: IntentId?
        let token: Int
        let startedAt: CFTimeInterval
        let duration: Double
    }

    private unowned let model: ChatLoomHistoryModel
    let engine: PositionEngine
    private var keyOf: [AnyHashable: RowKey] = [:]
    private var stableIdOf: [RowKey: AnyHashable] = [:]
    private var nextKey: Int64 = 0
    private var known: [RowKey] = []
    private var knownHeights: [RowKey: Px] = [:]
    private var knownOrders: [RowKey: HistoryOrder] = [:]
    private struct PendingTimer {
        var request: TimerRequest
        var work: DispatchWorkItem
        var firesAt: Double
        var token: UInt64
    }

    private var timers: [TimerKind: PendingTimer] = [:]
    private var timerToken: UInt64 = 0
    private var completions: [IntentId: (Bool) -> Void] = [:]
    private var focuses: [IntentId: Focus] = [:]
    private var glideToken = 0
    private(set) var glide: Glide?
    private var frameNumber: Int64 = 0
    private(set) var tracking: UserInputKind?
    private(set) var depth = 0
    private(set) var slackChanged = false
    var windowEdges = WindowEdges.whole
    var onLoadWindow: ((WindowTarget) -> Bool)?
    var openingTarget: ((HostedRowItem) -> Bool)?
    var onGoDown: ((GoDownState) -> Void)?
    private var awaitingWindow: (id: IntentId, target: WindowTarget)?
    private(set) var goDown = GoDownState.hidden
    private(set) var lastDecision: Decision?
    private var displayed: (sequence: UInt64, hold: (item: HostedRowItem, rowTop: CGFloat))?

    init(model: ChatLoomHistoryModel) {
        self.model = model
        var configuration = PositionConfiguration()
        configuration.recordsFirstKey = false
        self.engine = PositionEngine(lines: Lines(viewportPx: 0, topPx: 0, bottomPx: 0, scale: .two), configuration: configuration)
    }

    func openingTargetIntent(in items: [HostedRowItem]) -> Intent? {
        guard let openingTarget else { return nil }
        self.openingTarget = nil
        guard let item = items.first(where: openingTarget) else { return nil }
        return intent(for: .center(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: true), inset: 0), opening: true)
    }

    deinit {
        for timer in timers.values {
            timer.work.cancel()
        }
    }

    var isApplying: Bool { depth > 0 }

    var summary: ModeSummary { engine.summary }

    var isPinned: Bool { engine.summary.kind == .pinned }

    var isNavigating: Bool { glide?.id != nil }

    var scale: PixelScale {
        let factor = model.container.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        return PixelScale(backingScale: Double(factor))
    }

    var bottomSpacer: ChatLoomHistorySpacerItem? {
        guard let spacer = model.item(stableId: ChatHistoryPositionBridge.spacerId) as? ChatLoomHistorySpacerItem, spacer.composerInset != nil else { return nil }
        return spacer
    }

    func currentLines() -> Lines {
        let scale = self.scale
        let height = Double(model.frame.height)
        let top = Double(model.contentInsets.top)
        let composer = Double(bottomSpacer?.composerInset ?? 0)
        let bottom = height - Double(model.contentInsets.bottom) - composer
        return Lines(viewportPx: scale.px(height), topPx: scale.px(top), bottomPx: scale.px(max(top, bottom)), restGapPx: 0, topClearancePx: 0, scale: scale)
    }

    @discardableResult
    func applySlack(_ decision: Decision) -> Bool {
        guard let spacer = bottomSpacer else { return false }
        let changed = spacer.setReadingSpace(CGFloat(engine.lines.scale.points(decision.bottomSlackPx)))
        if changed {
            model.invalidateGeometry()
        }
        return changed
    }

    func key(_ item: HostedRowItem) -> RowKey {
        let id = item.stableId
        if let key = keyOf[id] {
            return key
        }
        nextKey += 1
        let key = RowKey(nextKey)
        keyOf[id] = key
        stableIdOf[key] = id
        return key
    }

    func existingKey(_ stableId: AnyHashable) -> RowKey? {
        if let key = keyOf[stableId] {
            return key
        }
        guard let resolved = model.resolvedStableId(stableId), let item = model.item(stableId: resolved) else { return nil }
        return key(item)
    }

    #if DEBUG || LOOM_BENCH
    static func describe(_ op: RowOp) -> String {
        switch op {
        case let .insert(rows, at):
            return "ins\(rows.count)@\(at)"
        case let .delete(keys):
            return "del\(keys.map { $0.raw })"
        case let .update(key, height, location, _):
            return "upd\(key.raw)=\(height)\(location)"
        case .replaceWindow(let rows):
            return "replace\(rows.count)"
        default:
            return "\(op)"
        }
    }
    #endif

    static func location(_ anchor: HostedRowResizeAnchor, oldHeight: CGFloat, scale: PixelScale) -> ChangeLocation {
        if anchor.from <= 0, anchor.to <= 0 {
            return .end
        }
        if anchor.from >= oldHeight - 0.5 {
            return .start
        }
        return .at(scale.px(Double(anchor.from)))
    }

    func item(_ key: RowKey) -> HostedRowItem? {
        stableIdOf[key].flatMap { model.item(stableId: $0) }
    }

    private func isAnchorable(_ key: RowKey) -> Bool {
        guard let item = item(key) else { return false }
        return ChatHistoryPositionBridge.flags(of: item, entry: ChatHistoryPositionBridge.entry(of: item)).isDisjoint(with: .readingExcluded)
    }

    private func heightPx(_ item: HostedRowItem, scale: PixelScale) -> Px {
        scale.heightPx(Double(ChatLoomHistoryList.height(item)))
    }

    private static func entry(of item: HostedRowItem) -> ChatHistoryEntry? {
        if let row = item as? ChatHistoryMessageRow { return row.entry }
        if let row = item as? ChatLoomHistorySeparatorItem { return row.entry }
        if let row = item as? ChatLoomHistoryServiceItem { return row.entry }
        return nil
    }

    private static func flags(of item: HostedRowItem, entry: ChatHistoryEntry?) -> RowFlags {
        var flags: RowFlags = []
        if !item.canBeAnchor {
            flags.insert(.notAnchorable)
        }
        if item is ChatLoomHistorySpacerItem {
            flags.insert(.notAnchorable)
        }
        switch entry {
        case .DateEntry?:
            flags.insert(.dateHeader)
        case .UnreadEntry?:
            flags.insert(.unreadDivider)
        default:
            break
        }
        return flags
    }

    private static func order(of entry: ChatHistoryEntry?, previous: HistoryOrder) -> HistoryOrder {
        guard let entry else {
            return HistoryOrder(major: previous.major, minor: previous.minor &+ 1)
        }
        let index = entry.index
        let major = (Int64(index.timestamp) << 32) | Int64(UInt32(bitPattern: index.id.id))
        let minor: Int32
        switch entry {
        case .DateEntry:
            minor = -2
        case .UnreadEntry:
            minor = -1
        default:
            minor = Int32(index.id.namespace)
        }
        return HistoryOrder(major: major, minor: minor)
    }

    private func specs(oldestFirst items: [HostedRowItem], scale: PixelScale) -> [RowSpec] {
        var result: [RowSpec] = []
        result.reserveCapacity(items.count)
        var order = HistoryOrder(major: Int64.min / 2)
        for item in items {
            if item.stableId == ChatHistoryPositionBridge.spacerId, item is ChatLoomHistorySpacerItem {
                continue
            }
            let entry = ChatHistoryPositionBridge.entry(of: item)
            order = ChatHistoryPositionBridge.order(of: entry, previous: order)
            result.append(RowSpec(key: key(item), heightPx: heightPx(item, scale: scale), flags: ChatHistoryPositionBridge.flags(of: item, entry: entry), order: order))
        }
        return result
    }

    struct RowChanges {
        var removed: [AnyHashable]
        var inserted: [HostedRowItem]
        var updated: [HostedRowItem]
    }

    private static let verifiesIncrementalOps: Bool = {
        #if DEBUG
        return NSClassFromString("XCTestCase") != nil
        #else
        return false
        #endif
    }()

    private func isSpacer(_ item: HostedRowItem) -> Bool {
        item.stableId == ChatHistoryPositionBridge.spacerId && item is ChatLoomHistorySpacerItem
    }

    private func incrementalOps(_ changes: RowChanges, locations: [AnyHashable: ChangeLocation], allowArrivals: Bool) -> [RowOp]? {
        guard !known.isEmpty else { return nil }
        let list = model.list
        let count = list.count
        let scale = self.scale
        var removedKeys: [RowKey] = []
        var removedSet = Set<RowKey>()
        var removedIds = Set<AnyHashable>()
        for id in changes.removed {
            removedIds.insert(id)
            guard let key = keyOf[id] else { continue }
            removedKeys.append(key)
            removedSet.insert(key)
        }
        var insertedIds = Set<AnyHashable>()
        var positions: [(position: Int, item: HostedRowItem)] = []
        positions.reserveCapacity(changes.inserted.count)
        for item in changes.inserted where !isSpacer(item) {
            let id = item.stableId
            guard !removedIds.contains(id), keyOf[id] == nil, insertedIds.insert(id).inserted, let index = model.index(of: item), list[index] === item else { return nil }
            positions.append((count - 1 - index, item))
        }
        if removedSet.count >= known.count, !positions.isEmpty {
            return nil
        }
        for item in changes.updated where !isSpacer(item) {
            guard keyOf[item.stableId].map({ !removedSet.contains($0) }) == true else { return nil }
        }
        positions.sort { $0.position < $1.position }
        var newestKnownPosition = -1
        var index = 0
        while index < count {
            let item = list[index]
            if !isSpacer(item), !insertedIds.contains(item.stableId) {
                newestKnownPosition = count - 1 - index
                break
            }
            index += 1
        }
        struct Run {
            var anchor: RowKey?
            var specs: [RowSpec]
        }
        var runs: [Run] = []
        var cursor = 0
        while cursor < positions.count {
            let start = positions[cursor].position
            var anchor: RowKey?
            var order = HistoryOrder(major: Int64.min / 2)
            if start > 0 {
                let older = list[count - start]
                guard let key = keyOf[older.stableId], !removedSet.contains(key), let previous = knownOrders[key] else { return nil }
                anchor = key
                order = previous
            }
            var run = Run(anchor: anchor, specs: [])
            var expected = start
            while cursor < positions.count, positions[cursor].position == expected {
                let item = positions[cursor].item
                let entry = ChatHistoryPositionBridge.entry(of: item)
                order = ChatHistoryPositionBridge.order(of: entry, previous: order)
                var spec = RowSpec(key: key(item), heightPx: heightPx(item, scale: scale), flags: ChatHistoryPositionBridge.flags(of: item, entry: entry), order: order)
                spec.isArrival = allowArrivals && start > newestKnownPosition && windowEdges.containsNewest
                run.specs.append(spec)
                cursor += 1
                expected += 1
            }
            runs.append(run)
        }
        var insertions: [(index: Int, run: Run)] = []
        var shift = 0
        for run in runs {
            if let anchor = run.anchor {
                guard let position = known.firstIndex(of: anchor) else { return nil }
                insertions.append((position + 1, run))
            } else {
                insertions.append((0, run))
            }
        }
        var ops: [RowOp] = []
        if !removedKeys.isEmpty {
            ops.append(.delete(removedKeys))
        }
        for (index, run) in insertions {
            ops.append(.insert(run.specs, at: run.anchor.map { .after($0) } ?? .start))
            known.insert(contentsOf: run.specs.map { $0.key }, at: index + shift)
            shift += run.specs.count
            for spec in run.specs {
                knownHeights[spec.key] = spec.heightPx
                knownOrders[spec.key] = spec.order
            }
        }
        if !removedKeys.isEmpty {
            known.removeAll { removedSet.contains($0) }
            for key in removedKeys {
                knownHeights.removeValue(forKey: key)
                knownOrders.removeValue(forKey: key)
                if let stableId = stableIdOf.removeValue(forKey: key), keyOf[stableId] == key {
                    keyOf.removeValue(forKey: stableId)
                }
            }
        }
        for item in changes.updated where !isSpacer(item) && !insertedIds.contains(item.stableId) {
            guard let key = keyOf[item.stableId], let previous = knownHeights[key] else { continue }
            let height = RowSpec(key: key, heightPx: heightPx(item, scale: scale), order: knownOrders[key] ?? HistoryOrder(major: 0)).heightPx
            guard height != previous else { continue }
            knownHeights[key] = height
            ops.append(.update(key, heightPx: height, location: locations[item.stableId] ?? .end, byUser: false))
        }
        if ChatHistoryPositionBridge.verifiesIncrementalOps {
            let specs = self.specs(oldestFirst: Array(list.reversed()), scale: scale)
            let matches = specs.map { $0.key } == known && specs.allSatisfy { knownHeights[$0.key] == $0.heightPx }
            assert(matches, "incremental row ops diverged from the model list")
        }
        return ops
    }

    private func diffOps(locations: [AnyHashable: ChangeLocation], allowArrivals: Bool) -> [RowOp] {
        let scale = self.scale
        let items = Array(model.list.reversed())
        let specs = self.specs(oldestFirst: items, scale: scale)
        var previousIndex: [RowKey: Int] = [:]
        previousIndex.reserveCapacity(known.count)
        for (index, key) in known.enumerated() {
            previousIndex[key] = index
        }
        var currentKeys = Set<RowKey>()
        currentKeys.reserveCapacity(specs.count)
        for spec in specs {
            currentKeys.insert(spec.key)
        }
        var lastIndex = -1
        var ordered = true
        var common = 0
        for spec in specs {
            guard let index = previousIndex[spec.key] else { continue }
            common += 1
            if index < lastIndex {
                ordered = false
                break
            }
            lastIndex = index
        }
        defer {
            known = specs.map { $0.key }
            knownHeights.removeAll(keepingCapacity: true)
            knownOrders.removeAll(keepingCapacity: true)
            for spec in specs {
                knownHeights[spec.key] = spec.heightPx
                knownOrders[spec.key] = spec.order
            }
        }
        let removed = known.filter { !currentKeys.contains($0) }
        for key in removed {
            if let stableId = stableIdOf.removeValue(forKey: key), keyOf[stableId] == key {
                keyOf.removeValue(forKey: stableId)
            }
        }
        if !known.isEmpty, !specs.isEmpty, common == 0 || !ordered {
            return [.replaceWindow(specs)]
        }
        if known.isEmpty {
            return specs.isEmpty ? [] : [.replaceWindow(specs)]
        }
        var ops: [RowOp] = []
        if !removed.isEmpty {
            ops.append(.delete(removed))
        }
        let newestKnown = known.last.flatMap { previousIndex[$0] }
        var lastCommonPosition = -1
        for (position, spec) in specs.enumerated() where previousIndex[spec.key] != nil {
            lastCommonPosition = position
        }
        var run: [RowSpec] = []
        var runPoint: InsertPoint = .start
        var previous: RowKey?
        var updates: [RowOp] = []
        for (position, spec) in specs.enumerated() {
            if previousIndex[spec.key] == nil {
                if run.isEmpty {
                    runPoint = previous.map { .after($0) } ?? .start
                }
                var inserted = spec
                inserted.isArrival = allowArrivals && newestKnown != nil && position > lastCommonPosition && windowEdges.containsNewest
                run.append(inserted)
            } else {
                if !run.isEmpty {
                    ops.append(.insert(run, at: runPoint))
                    run.removeAll()
                }
                if let height = knownHeights[spec.key], height != spec.heightPx {
                    let stableId = stableIdOf[spec.key]
                    let location = stableId.flatMap { locations[$0] } ?? .end
                    updates.append(.update(spec.key, heightPx: spec.heightPx, location: location, byUser: false))
                }
            }
            previous = spec.key
        }
        if !run.isEmpty {
            ops.append(.insert(run, at: runPoint))
        }
        ops.append(contentsOf: updates)
        return ops
    }

    private func loomOffsets() -> (model: Px, presented: Px)? {
        let scale = engine.lines.scale
        guard let host = model.surface as? ChatLoomHistoryListHost else {
            guard engine.rowCount > 0 else { return nil }
            let offset = scale.px(Double(model.listHeight - model.frame.height - model.clipBounds.minY))
            return (offset, offset)
        }
        guard let loom = host.list.loomView, let scroll = host.list.scrollElement, engine.rowCount > 0 else { return nil }
        let modelOffset = scale.px(Double(scroll.scrollOffset.y - scroll.contentInsetTop - scroll.contentLead))
        let residual = loom.visualScrollOffset(of: scroll).y - scroll.scrollOffset.y
        return (modelOffset, modelOffset + scale.px(Double(residual)))
    }

    func snapshot() -> Snapshot {
        frameNumber += 1
        let offsets = loomOffsets()
        let engineOffset = engine.offsetPx
        let modelOffset = offsets?.model ?? engineOffset
        let presented = offsets?.presented ?? modelOffset
        let lines = engine.lines
        var top: PresentedPoint?
        if engine.rowCount > 0 {
            let shift = presented - engineOffset
            if let hit = engine.firstRow(inScreenRange: (lines.topPx + shift) ..< (lines.bottomPx + shift), where: { $0.heightPx > 0 && isAnchorable($0.key) }) {
                let y = hit.topPx
                let documentTop = presented + lines.topPx
                if y <= documentTop {
                    top = PresentedPoint(key: hit.key, pointPx: documentTop - y, screenYPx: lines.topPx)
                } else {
                    top = PresentedPoint(key: hit.key, pointPx: 0, screenYPx: y - presented)
                }
            }
        }
        let input: InputPhase = tracking.map { .tracking($0) } ?? .idle
        return Snapshot(time: PositionTime(seconds: CACurrentMediaTime()), frame: frameNumber, modelOffsetPx: modelOffset,
                        presentedOffsetPx: presented, top: top, input: input, overscrollPx: 0, isVisible: model.container.window != nil)
    }

    func makeIntent(_ kind: IntentKind, focus: Focus? = nil, completion: ((Bool) -> Void)? = nil) -> Intent {
        let intent = Intent(id: engine.mintIntentId(), kind: kind)
        if let focus {
            focuses[intent.id] = focus
        }
        if let completion {
            completions[intent.id] = completion
        }
        return intent
    }

    func intent(for state: TableScrollState, opening: Bool, skipsWhenVisible: Bool = false, completion: ((Bool) -> Void)? = nil) -> Intent? {
        func focus(_ value: TableScrollFocus, innerId: AnyHashable?) -> Focus? {
            value.focus ? Focus(innerId: innerId ?? value.innerId, text: value.string, range: value.range, action: value.action) : nil
        }
        func highlight(_ value: TableScrollFocus, innerId: AnyHashable?) -> HighlightRequest? {
            guard value.focus else { return nil }
            if value.string != nil {
                return HighlightRequest(kind: .quote)
            }
            if innerId ?? value.innerId != nil {
                return HighlightRequest(kind: .inner)
            }
            return HighlightRequest(kind: .message)
        }
        switch state {
        case let .center(id, innerId, animated, value, _):
            guard let key = existingKey(id) else { return nil }
            if opening {
                return makeIntent(.open(Opening(placement: .focus(key, nil), highlight: highlight(value, innerId: innerId))), focus: focus(value, innerId: innerId), completion: completion)
            }
            return makeIntent(.jump(Jump(target: .loaded(key), placement: .center, animated: animated, highlight: highlight(value, innerId: innerId), source: .other, skipsWhenFullyVisible: skipsWhenVisible)), focus: focus(value, innerId: innerId), completion: completion)
        case let .top(id, innerId, animated, value, inset):
            guard let key = existingKey(id) else { return nil }
            let gap = engine.lines.scale.px(Double(max(0, inset - model.contentInsets.top)))
            if opening {
                return makeIntent(.open(Opening(placement: .saved(key, distancePx: gap, order: HistoryOrder(major: 0)), highlight: highlight(value, innerId: innerId))), focus: focus(value, innerId: innerId), completion: completion)
            }
            return makeIntent(.jump(Jump(target: .loaded(key), placement: .top(gapPx: gap), animated: animated, highlight: highlight(value, innerId: innerId), source: .other, skipsWhenFullyVisible: skipsWhenVisible)), focus: focus(value, innerId: innerId), completion: completion)
        case let .bottom(id, innerId, animated, value, _):
            guard let key = existingKey(id) else { return nil }
            if opening {
                if windowEdges.containsNewest, !value.focus {
                    return makeIntent(.open(Opening(placement: .newest)), completion: completion)
                }
                return makeIntent(.open(Opening(placement: .anchorOnly(key), highlight: highlight(value, innerId: innerId))), focus: focus(value, innerId: innerId), completion: completion)
            }
            return makeIntent(.jump(Jump(target: .loaded(key), placement: .minimalVisible, animated: animated, highlight: highlight(value, innerId: innerId), source: .other, skipsWhenFullyVisible: skipsWhenVisible)), focus: focus(value, innerId: innerId), completion: completion)
        case let .down(animated):
            if opening {
                return makeIntent(.open(Opening(placement: .newest)), completion: completion)
            }
            return makeIntent(.toNewest(ToNewest(animated: animated, reason: .other)), completion: completion)
        case let .up(animated), let .upOffset(animated, _):
            if opening {
                return makeIntent(.open(Opening(placement: .oldest)), completion: completion)
            }
            return makeIntent(.toOldest(animated: animated), completion: completion)
        case let .saveVisible(side, _):
            if case let .aroundIndex(id) = side, let key = existingKey(id), !opening {
                return makeIntent(.keepInPlace(key), completion: completion)
            }
            return nil
        case .none, .animate:
            return nil
        }
    }

    func openingIntent(id: AnyHashable, offsetBelowTop: CGFloat) -> Intent? {
        guard let key = existingKey(id) else { return nil }
        let distance = engine.lines.scale.px(Double(offsetBelowTop))
        return makeIntent(.open(Opening(placement: .saved(key, distancePx: distance, order: HistoryOrder(major: 0)))))
    }

    func defaultOpening() -> Intent {
        makeIntent(.open(Opening(placement: windowEdges.containsNewest ? .newest : .oldest)))
    }

    var hasRows: Bool { engine.rowCount > 0 }

    func transact(intents: [Intent] = [], resolutions extra: [TargetResolution] = [], cause: TransactionCause, animated: Bool, locations: [AnyHashable: ChangeLocation] = [:], allowArrivals: Bool = true, linesCurve: MotionCurve? = nil, snapshot preparedSnapshot: Snapshot? = nil, changes: RowChanges? = nil) -> Decision {
        depth += 1
        defer { depth -= 1 }
        let snapshot = preparedSnapshot ?? self.snapshot()
        let lines = currentLines()
        let ops = changes.flatMap { incrementalOps($0, locations: locations, allowArrivals: allowArrivals) } ?? diffOps(locations: locations, allowArrivals: allowArrivals)
        var resolutions = extra
        if let awaiting = awaitingWindow {
            switch awaiting.target {
            case .newest where windowEdges.containsNewest:
                if let last = known.last {
                    resolutions.append(.found(awaiting.id, last, nil))
                }
                awaitingWindow = nil
            case .oldest where windowEdges.containsOldest:
                if let first = known.first {
                    resolutions.append(.found(awaiting.id, first, nil))
                }
                awaitingWindow = nil
            default:
                break
            }
        }
        let transaction = PositionTransaction(ops: ops, window: windowEdges, lines: lines != engine.lines ? lines : nil, linesCurve: linesCurve,
                                              intents: intents, resolutions: resolutions, animation: animated ? .structural : .instant, cause: cause, reset: nil)
        let decision = engine.apply(transaction, snapshot: snapshot)
        lastDecision = decision
        displayed = displayedHold(snapshot, decision).map { (decision.sequence, $0) }
        #if DEBUG || LOOM_BENCH
        if ChatHistoryPositionBridge.traces {
            ChatHistoryTrace.log("engine.apply ops=\(ops.map { ChatHistoryPositionBridge.describe($0) }.joined(separator: ";")) intents=\(intents.map { $0.kind }) snap=\(snapshot.modelOffsetPx) after=\(decision.offsetPx) anchor=\(decision.anchor) mode=\(decision.mode.kind) nav=\(decision.navigation) rows=\(engine.rowCount)")
        }
        #endif
        slackChanged = applySlack(decision)
        return decision
    }

    func answersWindowRequest(_ state: TableScrollState) -> Bool {
        guard let awaiting = awaitingWindow else { return false }
        switch (awaiting.target, state) {
        case (.newest, .down):
            return windowEdges.containsNewest
        case (.oldest, .up), (.oldest, .upOffset):
            return windowEdges.containsOldest
        default:
            return false
        }
    }

    func reconcile(_ decision: Decision) {
        guard glide == nil, tracking == nil, decision.mode.tracking == nil, decision.mode.navigating == nil, engine.rowCount > 0 else { return }
        guard case .none = decision.navigation else { return }
        guard let offsets = loomOffsets(), abs(offsets.model - decision.offsetPx) > 1 else { return }
        model.moveEngineOffset(decision, animated: false)
    }

    var keepsSentPromptPlace: Bool {
        let summary = engine.summary
        if summary.kind == .pinned || summary.hold == .prompt { return true }
        if case .top? = summary.navigationPlacement { return true }
        return false
    }

    func promptIntent(inserted: [HostedRowItem], role: (HostedRowItem) -> ChatHistoryPromptRole, liftsSentPrompts: Bool) -> Intent? {
        let summary = engine.summary
        guard summary.kind == .pinned || summary.kind == .empty || summary.hold == .prompt else { return nil }
        var candidate: HostedRowItem?
        for item in inserted {
            switch role(item) {
            case .liveDraft:
                guard let index = model.index(of: item) else { continue }
                var cursor = index + 1
                search: while cursor < model.list.count {
                    let row = model.list[cursor]
                    switch role(row) {
                    case .prompt:
                        candidate = row
                        break search
                    case .message, .liveDraft:
                        break search
                    case .other:
                        cursor += 1
                    }
                }
            case .prompt:
                if liftsSentPrompts, let index = model.index(of: item), index <= inserted.count {
                    candidate = item
                }
            case .message, .other:
                break
            }
        }
        guard let candidate else { return nil }
        let gap = engine.lines.scale.px(Double(ChatHistoryPositionBridge.promptGap))
        return makeIntent(.promptHold(key(candidate), gapPx: gap))
    }

    private func displayedHold(_ snapshot: Snapshot, _ decision: Decision) -> (item: HostedRowItem, rowTop: CGFloat)? {
        guard tracking == nil, decision.mode.kind == .pinned, decision.mode.navigating == nil, decision.mode.tracking == nil,
              abs(snapshot.presentedOffsetPx - snapshot.modelOffsetPx) > engine.lines.epsilonPx,
              let top = snapshot.top, let item = item(top.key) else { return nil }
        return (item, CGFloat(engine.lines.scale.points(top.screenYPx - top.pointPx)))
    }

    func holdsDisplayed(_ decision: Decision) -> Bool {
        displayed?.sequence == decision.sequence
    }

    func hold(for decision: Decision) -> (item: HostedRowItem, rowTop: CGFloat)? {
        if let displayed, displayed.sequence == decision.sequence {
            return displayed.hold
        }
        let lines = engine.lines
        let scale = lines.scale
        if case let .point(anchor) = decision.anchor, let item = item(anchor.key) {
            return (item, CGFloat(scale.points(anchor.screenYPx - anchor.pointPx)))
        }
        let offset = decision.offsetPx
        let candidates = [engine.key(atScreenY: lines.topPx), engine.key(atScreenY: lines.bottomPx - 1), known.last, known.first]
        for case let key? in candidates {
            if let top = engine.topPx(of: key), let item = item(key) {
                return (item, CGFloat(scale.points(top - offset)))
            }
        }
        return nil
    }

    func followHold(for decision: Decision) -> (item: HostedRowItem, rowTop: CGFloat)? {
        guard let follow = decision.pinFollow, tracking == nil else { return nil }
        if let displayed, displayed.sequence == decision.sequence {
            return displayed.hold
        }
        guard let item = item(follow.held.key) else { return nil }
        return (item, CGFloat(engine.lines.scale.points(follow.held.rowTopScreenYPx)))
    }

    func startFollow(_ decision: Decision) {
        guard let follow = decision.pinFollow, tracking == nil else { return }
        guard model.surface != nil, loomDistance(for: decision.offsetPx) != nil else {
            model.moveEngineOffset(decision, animated: false)
            return
        }
        startGlide(id: nil, target: decision.offsetPx, duration: follow.curve.duration, timing: .easeOut)
    }

    func perform(_ decision: Decision) {
        lastDecision = decision
        switch decision.navigation {
        case .none:
            break
        case let .start(start):
            startGlide(id: start.id, target: start.targetOffsetPx, duration: start.curve.duration, timing: .spring)
        case let .retarget(retarget):
            let remaining = glide.map { max(0, $0.duration - (CACurrentMediaTime() - $0.startedAt)) } ?? 0
            startGlide(id: retarget.id, target: retarget.targetOffsetPx, duration: max(retarget.minimumRemaining, remaining), timing: .easeOut)
        case let .cancel(id):
            if glide?.id == id {
                glideToken += 1
                glide = nil
                model.engineGlideStopped()
                model.freezeEngineScroll()
            }
        }
        var finished: [((Bool) -> Void, Bool)] = []
        for end in decision.ended {
            if !end.landed {
                focuses.removeValue(forKey: end.id)
            }
            if let completion = completions.removeValue(forKey: end.id) {
                finished.append((completion, end.landed))
            }
            if glide?.id == end.id {
                glideToken += 1
                glide = nil
                model.engineGlideStopped()
                if !end.landed {
                    model.freezeEngineScroll()
                }
            }
        }
        var navigating: IntentId?
        if case let .start(start) = decision.navigation {
            navigating = start.id
        } else if let id = decision.mode.navigating {
            navigating = id
        }
        for id in decision.appliedIntents where id != navigating {
            if let completion = completions.removeValue(forKey: id) {
                finished.append((completion, true))
            }
        }
        defer {
            for (completion, landed) in finished {
                completion(landed)
            }
        }
        for command in decision.highlights {
            switch command {
            case let .start(start):
                guard let item = item(start.key) else { continue }
                #if DEBUG || LOOM_BENCH
                ChatHistoryPositionBridge.highlightStarts += 1
                #endif
                let focus = focuses[start.id]
                #if DEBUG || LOOM_BENCH
                if ChatHistoryPositionBridge.traces {
                    ChatHistoryTrace.log("engine.highlight start key=\(start.key.raw) id=\(start.id)")
                    (model.surface as? ChatLoomHistoryListHost)?.traceRow(item, seconds: 2.0)
                }
                #endif
                model.playEngineFocus(item, innerId: focus?.innerId, text: focus?.text, range: focus?.range, action: focus?.action)
            case let .clear(_, id):
                focuses.removeValue(forKey: id)
            case .moved, .fadeOut:
                break
            }
        }
        for kind in decision.cancelledTimers {
            timers.removeValue(forKey: kind)?.work.cancel()
        }
        for request in decision.timers {
            schedule(request)
        }
        for request in decision.requests {
            switch request {
            case let .loadWindow(target, id):
                awaitingWindow = (id, target)
                if onLoadWindow?(target) != true {
                    DispatchQueue.main.async { [weak self] in
                        self?.resolveMissing(id)
                    }
                }
            case let .cancelWindow(id):
                if awaitingWindow?.id == id {
                    awaitingWindow = nil
                }
            case .loadPage, .progress, .toast, .flight:
                break
            }
        }
        if decision.goDown != goDown {
            goDown = decision.goDown
            onGoDown?(goDown)
        }
    }

    private func resolveMissing(_ id: IntentId) {
        guard awaitingWindow?.id == id else { return }
        awaitingWindow = nil
        model.resolveEngineWindow(.missing(id))
    }

    private func startGlide(id: IntentId?, target: Px, duration: Double, timing: CAMediaTimingFunctionName) {
        glideToken += 1
        let token = glideToken
        glide = Glide(id: id, token: token, startedAt: CACurrentMediaTime(), duration: duration)
        var starting = true
        model.startEngineGlide(to: loomDistance(for: target), duration: duration, timing: timing) { [weak self] landed in
            let finish = { [weak self] in
                guard let self, self.glideToken == token else { return }
                self.glide = nil
                self.model.engineGlideStopped()
                if !landed {
                    self.handle(.inputStep(.wheel, settleAfter: 0.12))
                } else if let id {
                    self.handle(.navigationMotionEnded(id))
                }
            }
            if starting {
                DispatchQueue.main.async(execute: finish)
            } else {
                finish()
            }
        }
        starting = false
    }

    func distance(forEngineOffset offset: Px) -> CGFloat {
        let distance = model.listHeight + model.contentInsets.bottom - model.frame.height - CGFloat(engine.lines.scale.points(offset))
        return max(0, distance)
    }

    func loomDistance(for target: Px) -> CGFloat? {
        guard let host = model.surface as? ChatLoomHistoryListHost else {
            return distance(forEngineOffset: target)
        }
        let scale = engine.lines.scale
        guard let scroll = host.list.scrollElement else { return nil }
        let loomTarget = CGFloat(scale.points(target)) + scroll.contentInsetTop + scroll.contentLead
        return max(0, scroll.maxScrollOffset - loomTarget)
    }

    private func schedule(_ request: TimerRequest) {
        if var pending = timers[request.kind], pending.firesAt <= request.at.seconds {
            pending.request = request
            timers[request.kind] = pending
            return
        }
        timers[request.kind]?.work.cancel()
        arm(request)
    }

    private func arm(_ request: TimerRequest) {
        timerToken &+= 1
        let token = timerToken
        let kind = request.kind
        let work = DispatchWorkItem { [weak self] in
            self?.timerDue(kind, token: token)
        }
        timers[kind] = PendingTimer(request: request, work: work, firesAt: request.at.seconds, token: token)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, request.at.seconds - CACurrentMediaTime()), execute: work)
    }

    private func timerDue(_ kind: TimerKind, token: UInt64) {
        guard let pending = timers[kind], pending.token == token else { return }
        if pending.request.at.seconds > CACurrentMediaTime() {
            arm(pending.request)
            return
        }
        timers[kind] = nil
        handle(.timer(pending.request))
    }

    func handle(_ event: PositionEvent) {
        depth += 1
        let before = engine.offsetPx
        let snap = snapshot()
        let decision = engine.handle(event, snapshot: snap)
        depth -= 1
        #if DEBUG || LOOM_BENCH
        if ChatHistoryPositionBridge.traces {
            ChatHistoryTrace.log("engine.handle \(event) snap=\(snap.modelOffsetPx) before=\(before) after=\(decision.offsetPx) mode=\(decision.mode.kind) rows=\(engine.rowCount)")
        }
        #endif
        if applySlack(decision) {
            model.republishForEngine(decision)
        } else if tracking == nil, glide == nil, decision.mode.tracking == nil, decision.offsetPx != snap.modelOffsetPx {
            model.moveEngineOffset(decision, animated: decision.motion != .instant)
        }
        perform(decision)
    }

    func inputBegan(_ kind: UserInputKind) {
        tracking = kind
        if glide != nil {
            glideToken += 1
            glide = nil
            model.engineGlideStopped()
        }
        handle(.inputBegan(kind))
    }

    func inputEnded(_ kind: UserInputKind) {
        guard tracking != nil else { return }
        tracking = nil
        handle(.inputEnded(kind))
    }

    func inputStep(_ kind: UserInputKind, settleAfter: Double) {
        if glide != nil {
            glideToken += 1
            glide = nil
            model.engineGlideStopped()
        }
        handle(.inputStep(kind, settleAfter: settleAfter))
    }

    func didScroll(leavingGlide: Bool) {
        guard !isApplying else { return }
        if tracking != nil {
            handle(.frame)
        } else if glide == nil || leavingGlide {
            inputStep(.wheel, settleAfter: 0.12)
        }
    }

    func visibility(_ visible: Bool) {
        handle(.visibility(visible))
    }
}
