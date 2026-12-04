import Foundation

enum Governing: Equatable {
    case first
    case intent
    case windowArrived(IntentId)
    case navigation
    case tracking
    case held
    case pinned
    case reading
}

enum InstantSource: Equatable {
    case none
    case presentedTop
    case modeAnchor
    case edge
    case key(RowKey)
}

struct InstantPoint {
    var offsetPx: Px
    var anchor: DecisionAnchor
}

struct LinesChange {
    var old: Lines
    var new: Lines
    var curve: MotionCurve?
    var scaleChanged: Bool

    var viewportDelta: Px { new.viewportPx - old.viewportPx }
    var topDelta: Px { new.topPx - old.topPx }
    var bottomDelta: Px { new.bottomPx - old.bottomPx - viewportDelta }
    var pinDelta: Px { new.pinLinePx - old.pinLinePx - viewportDelta }
}

extension PositionEngine {
    var epsilon: Px { currentLines.epsilonPx }

    var newestEdgeOffset: Px { geometry.totalPx + slack - currentLines.pinLinePx }

    var oldestEdgeOffset: Px { min(-currentLines.topPx, newestEdgeOffset) }

    func clampToRange(_ w: Px) -> Px {
        min(max(w, oldestEdgeOffset), newestEdgeOffset)
    }

    var currentPin: PinTarget {
        if case .pinned(let pin) = mode { return pin }
        return .tucked
    }

    var isPinned: Bool {
        if case .pinned = mode { return true }
        return false
    }

    var isHeld: Bool {
        if case .held = mode { return true }
        return false
    }

    var isHeldPrompt: Bool {
        if case .held(let hold) = mode, hold.allowsBottomSlack { return true }
        return false
    }

    var modeAnchor: Anchor? {
        switch mode {
        case .held(let hold): return hold.anchor
        case .reading(let anchor): return anchor
        case .empty, .pinned: return nil
        }
    }

    func placementFrame(offset w: Px, pin: PinTarget? = nil) -> PlacementFrame {
        PlacementFrame(lines: currentLines, offsetPx: w, bottomSlackPx: slack, pin: pin ?? currentPin, scanLimit: configuration.anchorScanLimit)
    }

    func pinOffset(_ pin: PinTarget) -> Px {
        geometry.pinOffset(in: placementFrame(offset: offset, pin: pin))
    }

    func solve(_ anchor: Anchor) -> Px? {
        geometry.solve(anchor, lines: currentLines)
    }

    func rebase(_ anchor: Anchor, at w: Px) -> Anchor {
        geometry.rebase(anchor, at: w, lines: currentLines)
    }

    func capture(at w: Px) -> Anchor? {
        let line = w + currentLines.topPx
        if let hit = geometry.firstReadingAnchor(atOrBelow: line, scanLimit: configuration.anchorScanLimit) {
            if hit.topPx <= line && hit.bottomPx > line + epsilon {
                return Anchor(key: hit.key, pointPx: line - hit.topPx, line: .top, distancePx: 0)
            }
            return Anchor(key: hit.key, pointPx: 0, line: .top, distancePx: hit.topPx - line)
        }
        guard let any = (line >= 0 ? geometry.row(at: line) : geometry.first()) ?? geometry.last() else { return nil }
        return Anchor(key: any.key, pointPx: 0, line: .top, distancePx: any.topPx - line)
    }

    func anchor(atKey key: RowKey, base: Px) -> Anchor? {
        guard let top = geometry.topPx(of: key) else { return nil }
        return Anchor(key: key, pointPx: 0, line: .top, distancePx: top - base - currentLines.topPx)
    }

    func presentedTopAnchor(_ s: Snapshot, base: Px) -> Anchor? {
        if let top = s.top, let rowTop = geometry.topPx(of: top.key) {
            return Anchor(key: top.key, pointPx: top.pointPx, line: .top, distancePx: rowTop + top.pointPx - base - currentLines.topPx)
        }
        return capture(at: base)
    }

    func screenAnchor(_ anchor: Anchor, at w: Px) -> DecisionAnchor {
        guard let hit = geometry.hit(anchor.key) else { return .none }
        return .point(ScreenAnchor(key: anchor.key, index: hit.index, pointPx: anchor.pointPx, screenYPx: hit.topPx + anchor.pointPx - w))
    }

    func declaredModeAnchor() -> DecisionAnchor {
        if tracking != nil || navigation?.isGliding == true { return .none }
        switch mode {
        case .empty:
            return .none
        case .pinned(let pin):
            return .edge(pin)
        case .held(let hold):
            return screenAnchor(hold.anchor, at: offset)
        case .reading(let anchor):
            return screenAnchor(softLock?.anchor ?? anchor, at: offset)
        }
    }

    func governingPlan(fresh: [Intent], resolution: TargetResolution?) -> (Governing, InstantSource) {
        if geometry.count == 0 && fresh.isEmpty { return (.first, .none) }
        let moving = tracking != nil || navigation?.isGliding == true
        if let last = fresh.last {
            if case .keepInPlace = last.kind, navigation?.isGliding == true, fresh.count == 1 { return (.navigation, .presentedTop) }
            return (.intent, instantSource(for: last, moving: moving))
        }
        if let resolution = resolution { return (.windowArrived(resolution.intentId), .presentedTop) }
        if navigation?.isGliding == true { return (.navigation, .presentedTop) }
        if tracking != nil { return (.tracking, .presentedTop) }
        switch mode {
        case .held: return (.held, .modeAnchor)
        case .pinned: return (.pinned, .edge)
        case .reading: return (.reading, .modeAnchor)
        case .empty: return (.first, .none)
        }
    }

    private func instantSource(for intent: Intent, moving: Bool) -> InstantSource {
        let modeSource: InstantSource = moving ? .presentedTop : (isPinned ? .edge : .modeAnchor)
        switch intent.kind {
        case .open:
            return .none
        case .jump(let jump):
            if case .unloaded = jump.target { return modeSource }
            return .presentedTop
        case .goDown, .toNewest, .toOldest, .reveal, .reselect:
            return moving || !isPinned ? .presentedTop : .edge
        case .promptHold:
            return modeSource
        case .keepInPlace(let key):
            if !moving, case .reading = mode, let top = geometry.topPx(of: key), let height = geometry.heightPx(of: key),
               currentLines.isVisible(screenTop: top - offset, screenBottom: top + height - offset) {
                return .key(key)
            }
            return modeSource
        case .ownSend:
            return isPinned && !moving ? .edge : .presentedTop
        }
    }

    func makeTracked(_ source: InstantSource, snapshot s: Snapshot, base: Px) -> TrackedPoints {
        var tracked = TrackedPoints()
        tracked.mode = modeAnchor
        if case .reading = mode { tracked.softLock = softLock?.anchor }
        if let nav = navigation, nav.isGliding { tracked.navigationKey = nav.placement.key }
        tracked.pinNewestKey = tracking?.pinnedNewestKey
        switch source {
        case .presentedTop:
            tracked.instant = presentedTopAnchor(s, base: base)
        case .key(let key):
            tracked.instant = anchor(atKey: key, base: base)
        case .modeAnchor:
            tracked.instantFollowsMode = true
        case .edge:
            tracked.instantIsEdge = true
        case .none:
            break
        }
        return tracked
    }

    func instantPoint(_ tracked: TrackedPoints) -> InstantPoint {
        if let anchor = tracked.instant, let w = solve(anchor) {
            return InstantPoint(offsetPx: w, anchor: screenAnchor(anchor, at: w))
        }
        if tracked.instantFollowsMode {
            if let anchor = tracked.softLock ?? tracked.mode, let w = solve(anchor) {
                return InstantPoint(offsetPx: w, anchor: screenAnchor(anchor, at: w))
            }
            if isPinned {
                let w = pinOffset(currentPin)
                return InstantPoint(offsetPx: w, anchor: .edge(currentPin))
            }
        }
        if tracked.instantIsEdge {
            let w = pinOffset(currentPin)
            return InstantPoint(offsetPx: w, anchor: .edge(currentPin))
        }
        return InstantPoint(offsetPx: clampToRange(offset), anchor: .none)
    }

    func resolveByMode(_ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) -> Px {
        switch mode {
        case .held(let hold):
            if hold.allowsBottomSlack { return solveHeldPrompt(hold, &out) }
            return solve(hold.anchor) ?? offset
        case .pinned(let pin):
            return pinOffset(pin)
        case .reading(let anchor):
            guard let lock = tracked.softLock, let w = solve(lock) else { return solve(anchor) ?? offset }
            mode = .reading(rebase(anchor, at: w))
            return w
        case .empty:
            return resolveFirst(&out)
        }
    }

    func resolveFirst(_ out: inout DecisionBuilder) -> Px {
        out.openingFrameZero = true
        guard let first = geometry.first() else {
            mode = .empty
            return newestEdgeOffset
        }
        if edges.containsNewest {
            enterPinned(.tucked)
            return pinOffset(.tucked)
        }
        let anchor = Anchor(key: first.key, pointPx: 0, line: .top, distancePx: 0)
        mode = .reading(anchor)
        return solve(anchor) ?? 0
    }

    func enterPinned(_ pin: PinTarget) {
        mode = .pinned(pin)
        hiddenArrivals.removeAll()
        softLock = nil
    }

    func clampAndTransition(_ w: Px, _ out: inout DecisionBuilder) -> Px {
        let high = newestEdgeOffset
        let low = oldestEdgeOffset
        if w > high {
            if edges.containsNewest {
                switch mode {
                case .held(var hold) where !hold.yieldsAtNewestEdge:
                    hold.anchor = rebase(hold.anchor, at: high)
                    mode = .held(hold)
                case .held:
                    out.release(.yieldAtNewestEdge)
                    enterPinned(.tucked)
                    return pinOffset(.tucked)
                case .reading:
                    enterPinned(.tucked)
                    return pinOffset(.tucked)
                case .pinned, .empty:
                    break
                }
            } else {
                rebaseModeAnchor(at: high)
                requireNewerPage = true
            }
            return high
        }
        if w < low {
            rebaseModeAnchor(at: low)
            if !edges.containsOldest { requireOlderPage = true }
            return low
        }
        return w
    }

    func rebaseModeAnchor(at w: Px) {
        switch mode {
        case .reading(let anchor):
            mode = .reading(rebase(anchor, at: w))
        case .held(var hold):
            hold.anchor = rebase(hold.anchor, at: w)
            mode = .held(hold)
        case .empty, .pinned:
            break
        }
        if let lock = softLock {
            softLock = SoftLock(id: lock.id, anchor: rebase(lock.anchor, at: w))
        }
    }

    func restingMode(at w: Px) -> Mode {
        let tucked = pinOffset(.tucked)
        if edges.containsNewest, geometry.count > 0, w >= tucked - epsilon {
            let trailing = geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit).map { geometry.totalPx - $0.bottomPx } ?? 0
            let revealed = max(0, w - tucked)
            if revealed <= trailing + epsilon {
                return .pinned(PinTarget(revealedTrailingPx: min(revealed, trailing)))
            }
        }
        return capture(at: w).map { .reading($0) } ?? .empty
    }

    func setMode(_ newMode: Mode) {
        if case .pinned(let pin) = newMode {
            enterPinned(pin)
        } else {
            mode = newMode
        }
    }

    func solveHeldPrompt(_ hold: Hold, _ out: inout DecisionBuilder) -> Px {
        guard let w = solve(hold.anchor) else { return offset }
        let needed = w - (geometry.totalPx - currentLines.pinLinePx)
        if needed > epsilon {
            slack = needed
            return w
        }
        if slack > 0 || needed >= -epsilon {
            slack = 0
            out.release(.promptSlackExhausted)
            enterPinned(.tucked)
            return pinOffset(.tucked)
        }
        slack = 0
        return w
    }

    func updateSlack() {
        guard slack > 0 else { return }
        if isHeldPrompt { return }
        if let nav = navigation, nav.isGliding, case .prompt = nav.landing { return }
        let floor = geometry.totalPx - currentLines.pinLinePx
        let shrunk = min(slack, max(0, offset - floor))
        slack = shrunk
        if shrunk == 0, tracking == nil, navigation == nil, case .reading = mode, edges.containsNewest,
           abs(offset - pinOffset(.tucked)) <= epsilon {
            enterPinned(.tucked)
        }
    }

    func selectMotion(_ t: PositionTransaction?, _ change: LinesChange?, offsetBefore: Px, _ out: inout DecisionBuilder) {
        func instant(_ reason: InstantReason?) {
            out.decision.motion = .instant
            out.decision.instantReason = reason
        }
        if !visible { return instant(.hidden) }
        if out.openingFrameZero { return instant(.openingFrameZero) }
        if out.instantPlacement { return instant(configuration.motion == .reduced ? .reducedMotion : .instantPlacement) }
        if let t = t {
            if t.cause == .width || t.cause == .theme { return instant(.reflow) }
            if let change = change, change.scaleChanged { return instant(.scale) }
            if let change = change, change.viewportDelta != 0 { return instant(.viewportHeight) }
            if t.animation == .instant { return instant(t.cause == .opening ? .openingFrameZero : .reflow) }
        } else if !out.settle && offsetBefore == offset && !out.linesMoveContent {
            return instant(nil)
        }
        let curve: MotionCurve
        if out.settle {
            curve = configuration.settleCurve
        } else if out.linesMoveContent {
            curve = change?.curve ?? configuration.rowCurve
        } else if let t = t, case .curve(let c) = t.animation {
            curve = c
        } else {
            curve = configuration.rowCurve
        }
        if configuration.motion == .reduced { return instant(.reducedMotion) }
        out.decision.motion = .animated(curve)
    }

    func tail(_ out: inout DecisionBuilder, snapshot s: Snapshot, transaction: Bool) {
        updateHiddenArrivals()
        evaluatePages(s, transaction: transaction, &out)
        if navigation == nil { pruneReturnStack() }
        lastPresentedOffset = tracking != nil ? s.presentedOffsetPx : offset
    }

    func updateHiddenArrivals() {
        defer { arrivals.removeAll(keepingCapacity: true) }
        if isPinned {
            hiddenArrivals.removeAll()
            return
        }
        let bottomLine = currentLines.bottomPx
        let w = offset
        for key in arrivals {
            if let top = geometry.topPx(of: key), top - w >= bottomLine {
                hiddenArrivals.append(key, limit: configuration.hiddenArrivalLimit)
            }
        }
        hiddenArrivals.popSeen { key in
            guard let top = geometry.topPx(of: key) else { return false }
            return top - w >= bottomLine
        }
    }

    func evaluatePages(_ s: Snapshot, transaction: Bool, _ out: inout DecisionBuilder) {
        let w: Px
        var travel = 0
        if tracking != nil {
            w = transaction ? offset : s.presentedOffsetPx
            travel = travelDirection
        } else if let nav = navigation, nav.isGliding, !transaction {
            w = s.presentedOffsetPx
            travel = offset > s.presentedOffsetPx ? 1 : (offset < s.presentedOffsetPx ? -1 : 0)
        } else {
            w = offset
        }
        let ahead = configuration.pageAheadViewports * currentLines.viewportPx
        let above = w
        let below = geometry.totalPx - (w + currentLines.viewportPx)
        pages.evaluate(aboveViewportPx: above, belowViewportPx: below, aheadPx: ahead, travel: travel, edges: edges, now: s.time,
                       requireOlder: requireOlderPage, requireNewer: requireNewerPage, into: &out.decision.requests)
        requireOlderPage = false
        requireNewerPage = false
    }

    func pruneReturnStack() {
        guard stack.depth > 0, var hit = geometry.row(at: offset + currentLines.bottomPx - 1) ?? geometry.last() else { return }
        var examined = 0
        while !hit.isReadingAnchorCandidate, examined < configuration.anchorScanLimit {
            guard let previous = geometry.previous(before: hit) else { return }
            hit = previous
            examined += 1
        }
        guard hit.isReadingAnchorCandidate, hit.bottomPx > offset + currentLines.topPx else { return }
        stack.prune(atOrBefore: hit.order)
    }

    func goDownVisible(last: RowHit?) -> Bool {
        if isPinned { return false }
        if let nav = navigation, nav.isGliding, nav.placement == .newestEdge { return false }
        if !edges.containsNewest { return true }
        guard let pinRow = geometry.lastPinTarget(from: last, scanLimit: configuration.anchorScanLimit) else { return false }
        let threshold = isHeld ? epsilon : currentLines.scale.px(configuration.goDownThresholdPoints)
        return pinRow.bottomPx - offset - currentLines.pinLinePx > threshold
    }

    func visiblePx(of key: RowKey?, presentedOffset w: Px) -> Px {
        guard let key = key, let hit = geometry.hit(key) else { return 0 }
        return currentLines.visiblePx(screenTop: hit.topPx - w, screenBottom: hit.bottomPx - w)
    }
}

extension TargetResolution {
    var intentId: IntentId {
        switch self {
        case .found(let id, _, _), .quoteMissing(let id, _), .missing(let id):
            return id
        }
    }
}
