import Foundation
import HostedRows
import PlatformServices; import FoundationUtils
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import ChatHistoryPosition
import SwiftSignalKit

public struct ChatHistoryPositionWindow: Equatable {
    public var containsOldest: Bool
    public var containsNewest: Bool

    public init(containsOldest: Bool, containsNewest: Bool) {
        self.containsOldest = containsOldest
        self.containsNewest = containsNewest
    }

    public static let whole = ChatHistoryPositionWindow(containsOldest: true, containsNewest: true)

    public var edges: WindowEdges {
        WindowEdges(containsOldest: containsOldest, containsNewest: containsNewest)
    }
}

public enum ChatHistoryPromptRole {
    case liveDraft
    case prompt
    case message
    case other
}

public final class ChatHistoryPositionBridge {
    static let promptGap: CGFloat = 10
    public static let spacerId = AnyHashable(ChatHistoryEntryId.bottom)
    #if DEBUG
    public static var highlightStarts = 0
    public static let traces = ChatHistoryTrace.enabled
    #endif

    public struct Focus {
        public let innerId: AnyHashable?
        public let text: String?
        public let range: NSRange?
        public let action: (() -> Void)?

        public init(innerId: AnyHashable?, text: String?, range: NSRange?, action: (() -> Void)?) {
            self.innerId = innerId
            self.text = text
            self.range = range
            self.action = action
        }
    }

    public struct Glide {
        let id: IntentId?
        let startedAt: CFTimeInterval
        let duration: Double
    }

    private unowned let model: ChatLoomHistoryModel
    public let engine: PositionEngine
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
    public private(set) var glide: Glide?
    public private(set) var tracking: UserInputKind?
    public private(set) var depth = 0
    private(set) var slackChanged = false
    var windowEdges = WindowEdges.whole
    public var onLoadWindow: ((WindowTarget) -> Bool)?
    public var composerInset: Atomic<CGFloat>?
    public var openingTarget: ((HostedRowItem) -> Bool)?
    private var awaitingWindow: (id: IntentId, target: WindowTarget)?
    private var displayed: (sequence: UInt64, hold: (item: HostedRowItem, rowTop: CGFloat))?

    public init(model: ChatLoomHistoryModel) {
        self.model = model
        var configuration = PositionConfiguration()
        configuration.recordsFirstKey = false
        configuration.navigationCurve = .navigation(duration: 0.25)
        self.engine = PositionEngine(lines: Lines(viewportPx: 0, topPx: 0, bottomPx: 0, scale: .two), configuration: configuration)
    }

    func openingTargetIntent(in items: [HostedRowItem]) -> Intent? {
        guard let openingTarget else { return nil }
        self.openingTarget = nil
        guard let item = items.first(where: openingTarget) else { return nil }
        return intent(for: .center(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: true), inset: 0), opening: true)
    }

    deinit { timers.values.forEach { $0.work.cancel() } }

    var isApplying: Bool { depth > 0 }

    public var summary: ModeSummary { engine.summary }

    public var isPinned: Bool { engine.summary.kind == .pinned }

    public var scale: PixelScale {
        let factor = model.container.window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        return PixelScale(backingScale: Double(factor))
    }

    var bottomSpacer: ChatLoomHistorySpacerItem? {
        guard let spacer = model.item(stableId: ChatHistoryPositionBridge.spacerId) as? ChatLoomHistorySpacerItem, spacer.composerInset != nil else { return nil }
        return spacer
    }

    func currentLines() -> Lines {
        let scale = self.scale, height = Double(model.frame.height), top = Double(model.contentInsets.top)
        let composer = Double(composerInset?.with { $0 } ?? bottomSpacer?.composerInset ?? 0)
        let bottom = height - Double(model.contentInsets.bottom) - composer
        return Lines(viewportPx: scale.px(height), topPx: scale.px(top), bottomPx: scale.px(max(top, bottom)), restGapPx: 0, topClearancePx: 0, scale: scale)
    }

    private func centered(_ key: RowKey) -> JumpPlacement {
        guard composerInset == nil, bottomSpacer == nil, let row = item(key) as? ChatHistoryMessageRow else { return .center }
        let covered = model.contentInsets.top + model.contentInsets.bottom + row.chatInteraction.bottomInset.with { $0 }
        return .top(gapPx: scale.px(Double(max(0, model.frame.height - covered - ChatLoomHistoryModel.rowHeight(row)) / 2)))
    }

    @discardableResult
    func applySlack(_ decision: Decision) -> Bool {
        guard let spacer = bottomSpacer else { return false }
        let changed = spacer.setReadingSpace(CGFloat(engine.lines.scale.points(decision.bottomSlackPx)))
        if changed { model.invalidateGeometry() }
        return changed
    }

    public func key(_ item: HostedRowItem) -> RowKey {
        let id = item.stableId
        if let key = keyOf[id] { return key }
        nextKey += 1
        let key = RowKey(nextKey)
        keyOf[id] = key
        stableIdOf[key] = id
        return key
    }

    public func existingKey(_ stableId: AnyHashable) -> RowKey? {
        if let key = keyOf[stableId] { return key }
        guard let resolved = model.resolvedStableId(stableId), let item = model.item(stableId: resolved) else { return nil }
        return key(item)
    }

    #if DEBUG
    public static func describe(_ op: RowOp) -> String {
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

    public static func location(_ anchor: HostedRowResizeAnchor, oldHeight: CGFloat, scale: PixelScale) -> ChangeLocation {
        if anchor.from <= 0, anchor.to <= 0 { return .end }
        if anchor.from >= oldHeight - 0.5 { return .start }
        return .at(scale.px(Double(anchor.from)))
    }

    public func item(_ key: RowKey) -> HostedRowItem? {
        stableIdOf[key].flatMap { model.item(stableId: $0) }
    }

    private func isAnchorable(_ key: RowKey) -> Bool {
        guard let item = item(key) else { return false }
        return ChatHistoryPositionBridge.flags(of: item, entry: ChatHistoryPositionBridge.entry(of: item)).isDisjoint(with: .readingExcluded)
    }

    private func heightPx(_ item: HostedRowItem, scale: PixelScale) -> Px {
        scale.heightPx(Double(ChatLoomHistoryModel.rowHeight(item)))
    }

    private static func entry(of item: HostedRowItem) -> ChatHistoryEntry? {
        return (item as? ChatHistoryEntryRow)?.entry
    }

    private static func flags(of item: HostedRowItem, entry: ChatHistoryEntry?) -> RowFlags {
        var flags: RowFlags = !item.canBeAnchor || item is ChatLoomHistorySpacerItem ? .notAnchorable : []
        if case .DateEntry? = entry { flags.insert(.dateHeader) }
        if item.stableId == AnyHashable(ChatHistoryEntryId.unread) { flags.insert(.unreadDivider) }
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
            if isSpacer(item) {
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

    private func incrementalOps(_ changes: RowChanges, scale: PixelScale, locations: [AnyHashable: ChangeLocation], defaultLocation: ChangeLocation, allowArrivals: Bool) -> [RowOp]? {
        guard !known.isEmpty, engine.lines.scale == scale else { return nil }
        let list = model.list
        let count = list.count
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
        let newestKnownIndex = list.firstIndex { !isSpacer($0) && !insertedIds.contains($0.stableId) }
        let newestKnownPosition = newestKnownIndex.map { count - 1 - $0 } ?? -1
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
                forget(key)
            }
        }
        for item in changes.updated where !isSpacer(item) && !insertedIds.contains(item.stableId) {
            guard let key = keyOf[item.stableId], let previous = knownHeights[key] else { continue }
            let height = RowSpec(key: key, heightPx: heightPx(item, scale: scale), order: knownOrders[key] ?? HistoryOrder(major: 0)).heightPx
            guard height != previous else { continue }
            knownHeights[key] = height
            ops.append(.update(key, heightPx: height, location: locations[item.stableId] ?? defaultLocation, byUser: false))
        }
        if ChatHistoryPositionBridge.verifiesIncrementalOps {
            let specs = self.specs(oldestFirst: Array(list.reversed()), scale: scale)
            let matches = specs.map { $0.key } == known && specs.allSatisfy { knownHeights[$0.key] == $0.heightPx }
            assert(matches, "incremental row ops diverged from the model list")
        }
        return ops
    }

    private func forget(_ key: RowKey) {
        if let stableId = stableIdOf.removeValue(forKey: key), keyOf[stableId] == key {
            keyOf.removeValue(forKey: stableId)
        }
    }

    private func diffOps(scale: PixelScale, locations: [AnyHashable: ChangeLocation], defaultLocation: ChangeLocation, allowArrivals: Bool) -> [RowOp] {
        let previousScale = engine.lines.scale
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
            forget(key)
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
                if let height = knownHeights[spec.key], (previousScale == scale ? height : previousScale.rescale(height, to: scale)) != spec.heightPx {
                    let stableId = stableIdOf[spec.key]
                    let location = stableId.flatMap { locations[$0] } ?? defaultLocation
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
        guard let surface = model.surface, surface.surfaceHasLoomScroll else {
            guard engine.rowCount > 0 else { return nil }
            let offset = scale.px(Double(model.listHeight - model.frame.height - model.clipBounds.minY))
            return (offset, offset)
        }
        return surface.surfaceLoomOffsets(scale: scale, rowCount: engine.rowCount)
    }

    public func snapshot() -> Snapshot {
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
        return Snapshot(time: PositionTime(seconds: PlatformClock.now), modelOffsetPx: modelOffset,
                        presentedOffsetPx: presented, top: top, isVisible: model.container.window != nil)
    }

    func makeIntent(_ kind: IntentKind, focus: Focus? = nil, completion: ((Bool) -> Void)? = nil) -> Intent {
        let intent = Intent(id: engine.mintIntentId(), kind: kind)
        focuses[intent.id] = focus
        completions[intent.id] = completion
        return intent
    }

    public func intent(for state: TableScrollState, opening: Bool, skipsWhenVisible: Bool = false, completion: ((Bool) -> Void)? = nil) -> Intent? {
        func open(_ placement: OpeningPlacement, _ value: TableScrollFocus, innerId: AnyHashable?) -> Intent {
            let opening = Opening(placement: placement, highlight: highlight(value, innerId: innerId))
            return makeIntent(.open(opening), focus: focus(value, innerId: innerId), completion: completion)
        }
        func jump(to key: RowKey, _ placement: JumpPlacement, animated: Bool, _ value: TableScrollFocus, innerId: AnyHashable?) -> Intent {
            let jump = Jump(target: .loaded(key), placement: placement, animated: animated, highlight: highlight(value, innerId: innerId),
                            skipsWhenFullyVisible: skipsWhenVisible)
            return makeIntent(.jump(jump), focus: focus(value, innerId: innerId), completion: completion)
        }
        func focus(_ value: TableScrollFocus, innerId: AnyHashable?) -> Focus? {
            value.focus ? Focus(innerId: innerId ?? value.innerId, text: value.string, range: value.range, action: value.action) : nil
        }
        func highlight(_ value: TableScrollFocus, innerId: AnyHashable?) -> HighlightRequest? {
            guard value.focus else { return nil }
            if value.string != nil {
                return HighlightRequest(kind: .quote)
            }
            return HighlightRequest(kind: innerId ?? value.innerId != nil ? .inner : .message)
        }
        switch state {
        case let .center(id, innerId, animated, value, _):
            guard let key = existingKey(id) else { return nil }
            return opening ? open(.focus(key, nil), value, innerId: innerId) : jump(to: key, centered(key), animated: animated, value, innerId: innerId)
        case let .top(id, innerId, animated, value, inset):
            guard let key = existingKey(id) else { return nil }
            let gap = engine.lines.scale.px(Double(max(0, inset - model.contentInsets.top)))
            if opening {
                return open(.saved(key, distancePx: gap, order: HistoryOrder(major: 0)), value, innerId: innerId)
            }
            return jump(to: key, .top(gapPx: gap), animated: animated, value, innerId: innerId)
        case let .bottom(id, innerId, animated, value, _):
            guard let key = existingKey(id) else { return nil }
            if opening {
                if windowEdges.containsNewest, !value.focus {
                    return makeIntent(.open(Opening(placement: .newest)), completion: completion)
                }
                return open(.anchorOnly(key), value, innerId: innerId)
            }
            return jump(to: key, .minimalVisible, animated: animated, value, innerId: innerId)
        case let .down(animated):
            if opening {
                return makeIntent(.open(Opening(placement: .newest)), completion: completion)
            }
            return makeIntent(.toNewest(ToNewest(animated: animated, reason: .other)), completion: completion)
        case let .up(animated):
            if opening {
                return makeIntent(.open(Opening(placement: .oldest)), completion: completion)
            }
            return makeIntent(.toOldest(animated: animated), completion: completion)
        case let .saveVisible(side, _):
            if case let .aroundIndex(id) = side, let key = existingKey(id), !opening {
                return makeIntent(.keepInPlace(key), completion: completion)
            }
            return nil
        case .none:
            return nil
        }
    }

    func openingIntent(id: AnyHashable, offsetBelowTop: CGFloat) -> Intent? {
        guard let key = existingKey(id) else { return nil }
        if id == AnyHashable(ChatHistoryEntryId.unread) { return makeIntent(.open(Opening(placement: .unread(divider: key)))) }
        let distance = engine.lines.scale.px(Double(offsetBelowTop))
        return makeIntent(.open(Opening(placement: .saved(key, distancePx: distance, order: HistoryOrder(major: 0)))))
    }

    func defaultOpening() -> Intent {
        makeIntent(.open(Opening(placement: windowEdges.containsNewest ? .newest : .oldest)))
    }

    var hasRows: Bool { engine.rowCount > 0 }

    func transact(intents: [Intent] = [], resolutions extra: [TargetResolution] = [], cause: TransactionCause, animated: Bool, locations: [AnyHashable: ChangeLocation] = [:], defaultLocation: ChangeLocation = .end, allowArrivals: Bool = true, snapshot preparedSnapshot: Snapshot? = nil, changes: RowChanges? = nil) -> Decision {
        depth += 1
        defer { depth -= 1 }
        let snapshot = preparedSnapshot ?? self.snapshot()
        let lines = currentLines()
        let ops = changes.flatMap { incrementalOps($0, scale: lines.scale, locations: locations, defaultLocation: defaultLocation, allowArrivals: allowArrivals) } ?? diffOps(scale: lines.scale, locations: locations, defaultLocation: defaultLocation, allowArrivals: allowArrivals)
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
        let transaction = PositionTransaction(ops: ops, window: windowEdges, lines: lines != engine.lines ? lines : nil,
                                              intents: intents, resolutions: resolutions, animation: animated ? .structural : .instant, cause: cause)
        let decision = engine.apply(transaction, snapshot: snapshot)
        displayed = displayedHold(snapshot, decision).map { (decision.sequence, $0) }
        #if DEBUG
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
        case (.oldest, .up):
            return windowEdges.containsOldest
        default:
            return false
        }
    }

    public func reconcile(_ decision: Decision) {
        guard glide == nil, tracking == nil, decision.mode.tracking == nil, decision.mode.navigating == nil, engine.rowCount > 0 else { return }
        guard case .none = decision.navigation else { return }
        guard let offsets = loomOffsets(), abs(offsets.model - decision.offsetPx) > 1 else { return }
        model.moveEngineOffset(decision, animated: false)
    }

    public var keepsSentPromptPlace: Bool {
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

    private func displayedHold(_ snapshot: Snapshot, _ decision: Decision) -> ChatHistoryRowPosition? {
        guard tracking == nil, decision.mode.kind == .pinned, decision.mode.navigating == nil, decision.mode.tracking == nil,
              glide == nil || decision.pinFollow != nil,
              abs(snapshot.presentedOffsetPx - snapshot.modelOffsetPx) > engine.lines.epsilonPx,
              let top = snapshot.top, let item = item(top.key) else { return nil }
        return (item, CGFloat(engine.lines.scale.points(top.screenYPx - top.pointPx)))
    }

    func holdsDisplayed(_ decision: Decision) -> Bool { displayed?.sequence == decision.sequence }

    public func hold(for decision: Decision) -> ChatHistoryRowPosition? {
        if decision.mode.tracking == .trackpad,
           let view = model.surface?.surfaceView,
           let scroll = view.firstScroll(),
           view.overscroll(of: scroll) > 0 {
            return nil
        }
        if let displayed, displayed.sequence == decision.sequence {
            return displayed.hold
        }
        let lines = engine.lines
        let scale = lines.scale, lag = model.surface?.surfaceScrollLag ?? 0
        if case let .point(anchor) = decision.anchor, let item = item(anchor.key) {
            return (item, CGFloat(scale.points(anchor.screenYPx - anchor.pointPx)) + lag)
        }
        let offset = decision.offsetPx
        let candidates = [engine.key(atScreenY: lines.topPx), engine.key(atScreenY: lines.bottomPx - 1), known.last, known.first]
        for case let key? in candidates {
            if let top = engine.topPx(of: key), let item = item(key) {
                return (item, CGFloat(scale.points(top - offset)) + lag)
            }
        }
        return nil
    }

    func followHold(for decision: Decision) -> ChatHistoryRowPosition? {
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

    public func perform(_ decision: Decision) {
        switch decision.navigation {
        case .none:
            break
        case let .start(start):
            startGlide(id: start.id, target: start.targetOffsetPx, duration: start.curve.duration, timing: .spring)
        case let .retarget(retarget):
            let remaining = glide.map { max(0, $0.duration - (PlatformClock.now - $0.startedAt)) } ?? 0
            startGlide(id: retarget.id, target: retarget.targetOffsetPx, duration: max(retarget.minimumRemaining, remaining), timing: .easeOut)
        case let .cancel(id):
            if glide?.id == id {
                stopGlide()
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
                stopGlide()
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
                #if DEBUG
                ChatHistoryPositionBridge.highlightStarts += 1
                #endif
                ChatHistoryTrace.log("engine.highlight start key=\(start.key.raw) id=\(start.id)")
                let focus = focuses[start.id]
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
    }

    private func resolveMissing(_ id: IntentId) {
        guard awaitingWindow?.id == id else { return }
        awaitingWindow = nil
        model.resolveEngineWindow(.missing(id))
    }

    private func stopGlide() {
        glideToken += 1
        glide = nil
        model.engineGlideStopped()
    }

    private func startGlide(id: IntentId?, target: Px, duration: Double, timing: PlatformCurve) {
        glideToken += 1
        let token = glideToken
        glide = Glide(id: id, startedAt: PlatformClock.now, duration: duration)
        var starting = true
        model.moveEngineOffset(to: target, duration: duration, timing: timing) { [weak self] landed in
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

    public func distance(forEngineOffset offset: Px) -> CGFloat {
        let distance = model.listHeight + model.contentInsets.bottom - model.frame.height - CGFloat(engine.lines.scale.points(offset))
        return max(0, distance)
    }

    func jumpPosition(for target: Px) -> ChatHistoryRowPosition? {
        let mode = engine.summary
        guard let key = mode.navigationPlacement?.key ?? (mode.hold == .jump ? mode.anchor?.key : nil),
              let item = item(key), let top = engine.topPx(of: key) else { return nil }
        return (item, CGFloat(engine.lines.scale.points(top - target)))
    }

    func loomDistance(for target: Px) -> CGFloat? {
        guard let surface = model.surface, surface.surfaceHasLoomScroll else {
            return distance(forEngineOffset: target)
        }
        return surface.surfaceLoomDistance(for: target, scale: engine.lines.scale)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, request.at.seconds - PlatformClock.now), execute: work)
    }

    private func timerDue(_ kind: TimerKind, token: UInt64) {
        guard let pending = timers[kind], pending.token == token else { return }
        if pending.request.at.seconds > PlatformClock.now {
            arm(pending.request)
            return
        }
        timers[kind] = nil
        handle(.timer(pending.request))
    }

    public func handle(_ event: PositionEvent) {
        depth += 1
        let before = engine.offsetPx
        let snap = snapshot()
        let decision = engine.handle(event, snapshot: snap)
        depth -= 1
        #if DEBUG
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
        if glide != nil { stopGlide() }
        handle(.inputBegan(kind))
    }

    func inputEnded(_ kind: UserInputKind) {
        guard tracking != nil else { return }
        tracking = nil
        handle(.inputEnded(kind))
    }

    public func inputStep(_ kind: UserInputKind, settleAfter: Double) {
        if glide != nil { stopGlide() }
        handle(.inputStep(kind, settleAfter: settleAfter))
    }

    public func didScroll(leavingGlide: Bool) {
        guard !isApplying else { return }
        if tracking != nil {
            handle(.frame)
        } else if glide == nil || leavingGlide {
            inputStep(.wheel, settleAfter: 0.12)
        }
    }

    public func visibility(_ visible: Bool) {
        handle(.visibility(visible))
    }
}
