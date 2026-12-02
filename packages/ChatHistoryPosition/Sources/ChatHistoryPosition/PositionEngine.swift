import Foundation

struct DecisionBuilder {
    var decision: Decision
    var instantPlacement = false
    var openingFrameZero = false
    var settle = false
    var linesMoveContent = false
    var anchorSet = false
    var navigationSet = false
    var supersededGlide: IntentId?
    var suspended = false
    var freezeAnchor: Anchor?
    var resolution: TargetResolution?
    var governing = "event"
    let now: PositionTime

    init(sequence: UInt64, now: PositionTime) {
        decision = Decision(sequence: sequence, offsetPx: 0)
        self.now = now
    }

    mutating func end(_ end: NavigationEnd) {
        decision.ended.append(end)
    }

    mutating func request(_ request: AdapterRequest) {
        decision.requests.append(request)
    }

    mutating func timer(_ timer: TimerRequest) {
        decision.timers.append(timer)
    }

    mutating func cancelTimer(_ kind: TimerKind) {
        decision.cancelledTimers.append(kind)
    }

    mutating func release(_ reason: HoldRelease) {
        if decision.holdRelease == nil { decision.holdRelease = reason }
    }

    mutating func setAnchor(_ anchor: DecisionAnchor) {
        decision.anchor = anchor
        anchorSet = true
    }

    mutating func setNavigation(_ command: NavigationCommand) {
        decision.navigation = command
        navigationSet = true
    }

    mutating func merge(_ output: HighlightOutput) {
        decision.highlights.append(contentsOf: output.commands)
        decision.timers.append(contentsOf: output.timers)
        decision.cancelledTimers.append(contentsOf: output.cancelledTimers)
    }
}

public final class PositionEngine {
    public internal(set) var configuration: PositionConfiguration
    var geometry: RowGeometry
    var currentLines: Lines
    var offset: Px = 0
    var slack: Px = 0
    var mode: Mode = .empty
    var edges = WindowEdges.whole
    var navigation: NavigationState?
    var tracking: TrackingState?
    var softLock: SoftLock?
    var lockStreaming = false
    var highlight = HighlightMachine()
    var stack = ReturnStack()
    var pages = PageRequests()
    var hiddenArrivals = HiddenArrivals()
    var ledger = IntentLedger()
    var visible = true
    var sequence: UInt64 = 0
    var inputSerial: UInt64 = 0
    var lastPresentedOffset: Px = 0
    var travelDirection = 0
    var requireOlderPage = false
    var requireNewerPage = false
    var arrivals: [RowKey] = []
    var counterState = PositionCounters()
    var decisionLog: DecisionLog
    var copiesSeen = 0
    var growthsSeen = 0

    public init(lines: Lines, configuration: PositionConfiguration = PositionConfiguration(), expectedRows: Int = 512) {
        self.configuration = configuration
        currentLines = lines
        geometry = RowGeometry(reserving: max(16, expectedRows))
        decisionLog = DecisionLog(capacity: configuration.logCapacity, describes: ProcessInfo.processInfo.environment["HISTORY_DEBUG"] != nil)
        highlight.duration = configuration.highlightDuration
        highlight.supersedeFade = configuration.supersedeFade
        arrivals.reserveCapacity(16)
        growthsSeen = geometry.growths
    }

    public func mintIntentId() -> IntentId {
        ledger.mintIntent()
    }

    public func mintLockId() -> LockId {
        ledger.mintLock()
    }

    public var summary: ModeSummary { makeSummary() }
    public var offsetPx: Px { offset }
    public var lines: Lines { currentLines }
    public var window: WindowEdges { edges }
    public var documentPx: Px { geometry.totalPx }
    public var rowCount: Int { geometry.count }
    public var bottomSlackPx: Px { slack }
    public var returnStack: [ReturnEntry] { stack.entries }
    public var counters: PositionCounters { counterState }
    public var log: DecisionLog { decisionLog }
    public var hiddenArrivalCount: Int { hiddenArrivals.count }

    public func resetCounters() {
        counterState = PositionCounters()
        copiesSeen = geometry.copies
        growthsSeen = geometry.growths
    }

    public func topPx(of key: RowKey) -> Px? {
        geometry.topPx(of: key)
    }

    public func heightPx(of key: RowKey) -> Px? {
        geometry.heightPx(of: key)
    }

    public func index(of key: RowKey) -> Int? {
        geometry.index(of: key)
    }

    public func key(atScreenY y: Px) -> RowKey? {
        geometry.row(at: y + offset)?.key
    }

    public func firstRow(inScreenRange range: Range<Px>, where accepts: (RowHit) -> Bool) -> RowHit? {
        guard !range.isEmpty, var hit = geometry.row(at: max(range.lowerBound + offset, 0)) else { return nil }
        let end = range.upperBound + offset
        while hit.topPx < end {
            if accepts(hit) { return hit }
            guard let next = geometry.next(after: hit) else { break }
            hit = next
        }
        return nil
    }

    public func savedAnchor() -> SavedAnchor? {
        var at = offset
        let anchor: Anchor?
        if let nav = navigation, nav.isGliding {
            let placed = geometry.place(nav.placement, in: placementFrame(offset: offset))
            anchor = placed?.landing
            at = placed?.offsetPx ?? offset
        } else if tracking != nil {
            anchor = capture(at: offset)
        } else {
            switch mode {
            case .empty, .pinned:
                return nil
            case .held(let hold):
                if case .prompt = hold.reason { return nil }
                anchor = hold.anchor
            case .reading(let reading):
                anchor = reading
            }
        }
        guard let a = anchor, let hit = geometry.hit(a.key) else { return nil }
        return SavedAnchor(key: a.key, order: hit.order, distanceBelowTopPx: hit.topPx - at - currentLines.topPx)
    }

    public func apply(_ transaction: PositionTransaction, snapshot s: Snapshot) -> Decision {
        var out = begin(snapshot: s, countsDrift: true)
        let modeBefore = makeSummary()
        let offsetBefore = offset
        if let reset = transaction.reset, reset != .relocationKeepingRows {
            performReset(reset, into: &out)
        }
        if transaction.cause == .loading, geometry.count > 0, transaction.intents.isEmpty {
            out.governing = "loading"
            return finish(&out, snapshot: s, input: "loading", modeBefore: modeBefore, offsetBefore: offsetBefore, transaction: true)
        }
        applyTransaction(transaction, snapshot: s, into: &out)
        return finish(&out, snapshot: s, input: "apply", modeBefore: modeBefore, offsetBefore: offsetBefore, transaction: true)
    }

    public func handle(_ event: PositionEvent, snapshot s: Snapshot) -> Decision {
        var countsDrift = true
        switch event {
        case .inputBegan, .inputStep, .inputEnded, .frame:
            countsDrift = false
        default:
            break
        }
        var out = begin(snapshot: s, countsDrift: countsDrift)
        let modeBefore = makeSummary()
        let offsetBefore = offset
        handleEvent(event, snapshot: s, into: &out)
        return finish(&out, snapshot: s, input: decisionLog.describes ? String(describing: event) : "event", modeBefore: modeBefore,
                      offsetBefore: offsetBefore, transaction: false)
    }

    private func begin(snapshot s: Snapshot, countsDrift: Bool) -> DecisionBuilder {
        sequence += 1
        geometry.takeVisits()
        let wasVisible = visible
        visible = s.isVisible
        if tracking != nil {
            offset = s.modelOffsetPx
        } else if countsDrift, abs(s.modelOffsetPx - offset) > currentLines.epsilonPx, navigation?.isGliding != true, geometry.count > 0 {
            counterState.offsetDrifts += 1
        }
        var out = DecisionBuilder(sequence: sequence, now: s.time)
        if visible && !wasVisible {
            var output = HighlightOutput()
            highlight.becameVisible(now: s.time, into: &output)
            out.merge(output)
        }
        return out
    }

    private func finish(_ out: inout DecisionBuilder, snapshot s: Snapshot, input: String, modeBefore: ModeSummary, offsetBefore: Px,
                        transaction: Bool) -> Decision {
        tail(&out, snapshot: s, transaction: transaction)
        let decision = build(&out, offsetBefore: offsetBefore)
        let visits = geometry.takeVisits()
        counterState.inputs += 1
        counterState.nodeVisits += visits
        counterState.lastInputNodeVisits = visits
        counterState.maxInputNodeVisits = max(counterState.maxInputNodeVisits, visits)
        counterState.storageCopies = geometry.copies - copiesSeen
        counterState.storageGrowths = geometry.growths - growthsSeen
        if decisionLog.describes {
            decisionLog.append(DecisionLogEntry(sequence: decision.sequence, frame: s.frame, input: input, governing: out.governing,
                                                modeBefore: modeBefore, modeAfter: decision.mode, offsetBeforePx: offsetBefore,
                                                offsetAfterPx: decision.offsetPx, navigation: String(describing: decision.navigation),
                                                notes: "\(decision.ended) \(decision.highlights) \(decision.requests)"))
        } else {
            decisionLog.append(DecisionLogEntry(sequence: decision.sequence, frame: s.frame, input: "", governing: "", modeBefore: modeBefore,
                                                modeAfter: decision.mode, offsetBeforePx: offsetBefore, offsetAfterPx: decision.offsetPx,
                                                navigation: "", notes: ""))
        }
        return decision
    }

    func performReset(_ reset: ResetKind, into out: inout DecisionBuilder) {
        if let nav = navigation {
            out.end(NavigationEnd(id: nav.id, landed: false, reason: .reset))
            if nav.isAwaiting {
                out.request(.cancelWindow(nav.id))
                if nav.progressShown { out.request(.progress(nav.id, visible: false)) }
                out.cancelTimer(.showProgress(nav.id))
            } else {
                out.setNavigation(.cancel(nav.id))
            }
            navigation = nil
        }
        var output = HighlightOutput()
        highlight.reset(into: &output)
        out.merge(output)
        if case .held(let hold) = mode {
            out.release(.reset)
            if case .lock(let id, _) = hold.reason { cancelLockTimers(id, into: &out) }
        }
        softLock = nil
        lockStreaming = false
        slack = 0
        mode = .empty
        tracking = nil
        geometry.removeAll()
        offset = 0
        pages.reset()
        hiddenArrivals.removeAll()
        stack.removeAll()
        edges = .whole
    }

    func cancelLockTimers(_ id: LockId, into out: inout DecisionBuilder) {
        out.cancelTimer(.lockTimeout(id))
        out.cancelTimer(.expansionStreamIdle(id))
    }

    func makeSummary() -> ModeSummary {
        var summary = ModeSummary()
        switch mode {
        case .empty:
            summary.kind = .empty
        case .pinned(let pin):
            summary.kind = .pinned
            summary.pin = pin
        case .held(let hold):
            summary.kind = .held
            summary.anchor = hold.anchor
            summary.hold = holdKind(hold.reason)
        case .reading(let anchor):
            summary.kind = .reading
            summary.anchor = anchor
        }
        if let nav = navigation {
            summary.navigating = nav.id
            summary.navigationPlacement = nav.isGliding ? nav.placement : nil
            summary.awaitingWindow = nav.isAwaiting
        }
        summary.tracking = tracking?.kind
        summary.softLock = softLock?.id
        summary.bottomSlackPx = slack
        return summary
    }

    func holdKind(_ reason: HoldReason) -> HoldKind {
        switch reason {
        case .opening(_, let kind):
            switch kind {
            case .unread: return .openingUnread
            case .saved: return .openingSaved
            case .focus: return .openingFocus
            case .anchorOnly: return .openingAnchorOnly
            case .oldest: return .openingOldest
            }
        case .jump: return .jump
        case .lock: return .lockHard
        case .prompt: return .prompt
        }
    }

    private func build(_ out: inout DecisionBuilder, offsetBefore: Px) -> Decision {
        var decision = out.decision
        decision.offsetPx = offset
        decision.mode = makeSummary()
        decision.bottomSlackPx = slack
        let last = geometry.last()
        decision.goDown = GoDownState(visible: goDownVisible(last: last), hiddenArrivals: hiddenArrivals.count, returnStackDepth: stack.depth)
        decision.expected = ExpectedGeometry(offsetPx: offset, documentPx: geometry.totalPx, bottomSlackPx: slack, rowCount: geometry.count,
                                             firstKey: configuration.recordsFirstKey ? geometry.first()?.key : nil, lastKey: last?.key,
                                             anchorRowTopScreenPx: anchorRowTop(decision.anchor))
        decision.changesGeometry = decision.changesGeometry || offset != offsetBefore
        if !out.navigationSet, let superseded = out.supersededGlide {
            decision.navigation = .cancel(superseded)
        }
        return decision
    }

    private func anchorRowTop(_ anchor: DecisionAnchor) -> Px? {
        if case .point(let a) = anchor { return a.rowTopScreenYPx }
        return nil
    }
}
