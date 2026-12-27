struct DecisionBuilder {
    var decision: Decision
    var instantPlacement = false
    var openingFrameZero = false
    var settle = false
    var linesMoveContent = false
    var anchorSet = false
    var supersededGlide: IntentId?
    var suspended = false
    var freezeAnchor: Anchor?
    var resolution: TargetResolution?

    init(sequence: UInt64) {
        decision = Decision(sequence: sequence, offsetPx: 0)
    }

    mutating func setAnchor(_ anchor: DecisionAnchor) {
        decision.anchor = anchor
        anchorSet = true
    }

    mutating func release(_ reason: HoldRelease) {
        if decision.holdRelease == nil { decision.holdRelease = reason }
    }
}

public final class PositionEngine {
    public internal(set) var configuration: PositionConfiguration
    var geometry: RowGeometry
    var currentLines: Lines
    var offset: Px = 0
    var shortOfStart: Px = 0
    var slack: Px = 0
    var mode: Mode = .empty
    var edges = WindowEdges.whole
    var navigation: NavigationState?
    var tracking: TrackingState?
    var highlight = HighlightMachine()
    var pages = PageRequests()
    var ledger = IntentLedger()
    var visible = true
    var sequence: UInt64 = 0
    var inputSerial: UInt64 = 0
    var lastPresentedOffset: Px = 0
    var travelDirection = 0
    var requireOlderPage = false
    var requireNewerPage = false
    var arrivals: [RowKey] = []

    public init(lines: Lines, configuration: PositionConfiguration = PositionConfiguration(), expectedRows: Int = 512) {
        self.configuration = configuration
        currentLines = lines
        geometry = RowGeometry(reserving: max(16, expectedRows))
        highlight.duration = configuration.highlightDuration
        highlight.supersedeFade = configuration.supersedeFade
        arrivals.reserveCapacity(16)
    }

    public func mintIntentId() -> IntentId {
        ledger.mintIntent()
    }

    public var summary: ModeSummary { makeSummary() }
    public var offsetPx: Px { offset }
    public var lines: Lines { currentLines }
    public var rowCount: Int { geometry.count }

    public func topPx(of key: RowKey) -> Px? {
        geometry.topPx(of: key)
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

    public func apply(_ transaction: PositionTransaction, snapshot s: Snapshot) -> Decision {
        var out = begin(snapshot: s)
        let offsetBefore = offset
        if transaction.cause == .loading, geometry.count > 0, transaction.intents.isEmpty {
            return finish(&out, snapshot: s, offsetBefore: offsetBefore, transaction: true)
        }
        var snapshot = s
        applyTransaction(transaction, snapshot: &snapshot, into: &out)
        return finish(&out, snapshot: snapshot, offsetBefore: offsetBefore, transaction: true)
    }

    public func handle(_ event: PositionEvent, snapshot s: Snapshot) -> Decision {
        var out = begin(snapshot: s)
        let offsetBefore = offset
        handleEvent(event, snapshot: s, into: &out)
        return finish(&out, snapshot: s, offsetBefore: offsetBefore, transaction: false)
    }

    private func begin(snapshot s: Snapshot) -> DecisionBuilder {
        sequence += 1
        let wasVisible = visible
        visible = s.isVisible
        if tracking != nil {
            (offset, shortOfStart) = (s.modelOffsetPx, s.modelOffsetPx == offset ? shortOfStart : 0)
        }
        var out = DecisionBuilder(sequence: sequence)
        if visible && !wasVisible {
            highlight.becameVisible(now: s.time, into: &out.decision)
        }
        return out
    }

    private func finish(_ out: inout DecisionBuilder, snapshot s: Snapshot, offsetBefore: Px, transaction: Bool) -> Decision {
        tail(&out, snapshot: s, transaction: transaction)
        return build(&out, offsetBefore: offsetBefore)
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
        case .prompt: return .prompt
        }
    }

    private func build(_ out: inout DecisionBuilder, offsetBefore: Px) -> Decision {
        var decision = out.decision
        decision.offsetPx = offset
        decision.mode = makeSummary()
        decision.bottomSlackPx = slack
        decision.changesGeometry = decision.changesGeometry || offset != offsetBefore
        if case .none = decision.navigation, let superseded = out.supersededGlide {
            decision.navigation = .cancel(superseded)
        }
        return decision
    }
}
