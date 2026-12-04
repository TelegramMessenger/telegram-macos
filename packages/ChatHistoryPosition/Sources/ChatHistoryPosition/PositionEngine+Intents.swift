import Foundation

extension PositionEngine {
    func applyIntents(_ fresh: [Intent], _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px, _ out: inout DecisionBuilder) -> Px {
        if let nav = navigation, nav.isGliding {
            out.freezeAnchor = out.suspended ? (tracked.instant ?? capture(at: base)) : capture(at: offset)
        } else if tracking != nil {
            out.freezeAnchor = tracked.instant ?? capture(at: base)
        }
        for intent in fresh.dropLast() {
            applyEarlierIntent(intent, &out)
        }
        guard let last = fresh.last else { return resolveByMode(&tracked, &out) }
        let instant = instantPoint(tracked)
        return applyFinalIntent(last, instant: instant, &tracked, snapshot: s, base: base, &out)
    }

    private func applyEarlierIntent(_ intent: Intent, _ out: inout DecisionBuilder) {
        switch intent.kind {
        case .keepInPlace, .open:
            return
        case .ownSend(let key):
            out.request(.flight(key, allowed: isPinned))
            if isPinned { return }
        case .reselect:
            if isPinned { return }
            stack.removeAll()
        case .jump(let jump):
            if let entry = jump.source.returnEntry { stack.push(entry, limit: configuration.returnStackLimit) }
        case .goDown, .toNewest, .toOldest, .reveal, .promptHold:
            break
        }
        supersede(&out, releasesHold: true)
        out.end(NavigationEnd(id: intent.id, landed: false, reason: .superseded))
    }

    func supersede(_ out: inout DecisionBuilder, releasesHold: Bool) {
        if let nav = navigation {
            out.end(NavigationEnd(id: nav.id, landed: false, reason: .superseded))
            highlight.drop(id: nav.id)
            if nav.isAwaiting {
                out.request(.cancelWindow(nav.id))
                if nav.progressShown { out.request(.progress(nav.id, visible: false)) }
                out.cancelTimer(.showProgress(nav.id))
            } else {
                out.supersededGlide = nav.id
                if let frozen = out.freezeAnchor { mode = .reading(frozen) }
            }
            navigation = nil
        }
        if releasesHold, case .held(let hold) = mode {
            out.release(.newerIntent)
            if case .lock(let id, _) = hold.reason {
                cancelLockTimers(id, into: &out)
                lockStreaming = false
            }
        }
        if let t = tracking {
            tracking = nil
            travelDirection = 0
            if !(isPinned && !t.pinReleased), let frozen = out.freezeAnchor {
                if case .held = mode {} else { mode = .reading(frozen) }
            }
        }
    }

    private func continueWithoutPlacement(_ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px, _ out: inout DecisionBuilder) -> Px {
        if let resolution = out.resolution, let nav = navigation, nav.isAwaiting, nav.id == resolution.intentId {
            return startAfterWindow(nav.id, resolution, &tracked, snapshot: s, base: base, &out)
        }
        if tracking != nil {
            let instant = instantPoint(tracked)
            out.setAnchor(instant.anchor)
            return instant.offsetPx
        }
        guard let nav = navigation, nav.isGliding else { return resolveByMode(&tracked, &out) }
        if out.suspended { return reaim(&tracked, snapshot: s, base: base, &out) }
        out.setAnchor(.none)
        return offset
    }

    private func missingTarget(_ id: IntentId, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px, _ out: inout DecisionBuilder) -> Px {
        out.end(NavigationEnd(id: id, landed: false, reason: .missing))
        out.request(.toast(.messageNotFound))
        return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out)
    }

    private func applyFinalIntent(_ intent: Intent, instant: InstantPoint, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px,
                                  _ out: inout DecisionBuilder) -> Px {
        let id = intent.id
        switch intent.kind {
        case .jump(let jump):
            if case .loaded(let key) = jump.target, !geometry.contains(key) {
                return missingTarget(id, &tracked, snapshot: s, base: base, &out)
            }
        case .promptHold(let key, _), .reveal(let key, _):
            if !geometry.contains(key) {
                return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out)
            }
        default:
            break
        }
        switch intent.kind {
        case .open(let opening):
            return applyOpen(opening, id: id, snapshot: s, &out)
        case .jump(let jump):
            return applyJump(jump, id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
        case .goDown:
            if let entry = stack.pop() {
                let target: JumpTarget = geometry.contains(entry.key) ? .loaded(entry.key) : .unloaded(entry.ref)
                let jump = Jump(target: target, placement: .center, highlight: HighlightRequest(kind: .message), source: .returnStack)
                return applyJump(jump, id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
            }
            return applyToNewest(ToNewest(animated: true, reason: .goDown), id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
        case .toNewest(let request):
            return applyToNewest(request, id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
        case .toOldest(let animated):
            supersede(&out, releasesHold: true)
            if !edges.containsOldest {
                return awaitWindow(id: id, target: .oldest, placement: .oldestEdge, landing: .heldStrict(.jump(id)), highlight: nil, &tracked, snapshot: s, &out)
            }
            return startNavigation(id: id, placement: .oldestEdge, landing: .heldStrict(.jump(id)), animated: animated, style: .auto, highlight: nil,
                                   instant: instant, snapshot: s, base: base, &out)
        case .keepInPlace(let key):
            if let a = tracked.instant, a.key == key, case .reading = mode, tracking == nil, navigation == nil, let w = solve(a) {
                mode = .reading(a)
                return w
            }
            return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out)
        case .reveal(let key, let animated):
            interruptForInput(snapshot: s, &out)
            guard geometry.contains(key) else { return instant.offsetPx }
            if case .held = mode {
                out.release(.userInput)
            }
            mode = capture(at: instant.offsetPx).map { .reading($0) } ?? mode
            return startNavigation(id: id, placement: .minimalVisible(key), landing: .reading, animated: animated, style: .auto, highlight: nil,
                                   instant: instant, snapshot: s, base: base, &out)
        case .promptHold(let key, let gap):
            supersede(&out, releasesHold: true)
            guard let hit = geometry.hit(key) else { return resolveByMode(&tracked, &out) }
            let clearance = geometry.topClearance(of: hit, lines: currentLines)
            let raw = hit.topPx - (currentLines.topPx + max(gap, clearance))
            slack = max(0, raw - (geometry.totalPx - currentLines.pinLinePx))
            let lifted = InstantPoint(offsetPx: min(instant.offsetPx, newestEdgeOffset), anchor: instant.anchor)
            return startNavigation(id: id, placement: .top(key, gapPx: gap), landing: .prompt(id), animated: true, style: .auto, highlight: nil,
                                   instant: lifted, snapshot: s, base: base, &out)
        case .ownSend(let key):
            if isPinned && navigation == nil {
                out.request(.flight(key, allowed: true))
                if tracking != nil {
                    tracking = nil
                    travelDirection = 0
                }
                return pinOffset(currentPin)
            }
            supersede(&out, releasesHold: true)
            out.request(.flight(key, allowed: false))
            if !edges.containsNewest {
                return awaitWindow(id: id, target: .newest, placement: .newestEdge(.pinned), landing: .pinned, highlight: nil, &tracked, snapshot: s, &out)
            }
            return startNavigation(id: id, placement: .newestEdge, landing: .pinned, animated: true, style: .auto, highlight: nil,
                                   instant: instant, snapshot: s, base: base, &out)
        case .reselect:
            if isPinned && navigation == nil { return pinOffset(currentPin) }
            stack.removeAll()
            return applyToNewest(ToNewest(animated: true, reason: .reselect), id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
        }
    }

    private func applyOpen(_ opening: Opening, id: IntentId, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        supersede(&out, releasesHold: true)
        out.openingFrameZero = true
        softLock = nil
        let lines = currentLines
        func heldOrPinned(_ placement: Placement, kind: OpeningKind, yields: Bool) -> Px {
            guard let placed = geometry.place(placement, in: placementFrame(offset: offset)) else {
                enterPinned(.tucked)
                return pinOffset(.tucked)
            }
            if placed.clamp == .newest && yields && edges.containsNewest {
                enterPinned(.tucked)
                return pinOffset(.tucked)
            }
            let anchor = placed.landing ?? capture(at: placed.offsetPx)
            if let anchor = anchor {
                mode = .held(Hold(anchor: anchor, reason: .opening(id, kind), yieldsAtNewestEdge: yields, allowsBottomSlack: false))
            }
            return placed.offsetPx
        }
        var highlightKey: RowKey?
        let w: Px
        switch opening.placement {
        case .newest:
            enterPinned(.tucked)
            w = pinOffset(.tucked)
        case .unread(let divider):
            w = heldOrPinned(.top(divider, gapPx: 0), kind: .unread, yields: true)
        case .saved(let key, let distance, let order):
            let target = geometry.contains(key) ? key : geometry.lowerBound(order: order)?.key
            guard let found = target, let top = geometry.topPx(of: found) else {
                enterPinned(.tucked)
                w = pinOffset(.tucked)
                break
            }
            let anchor = Anchor(key: found, pointPx: 0, line: .top, distancePx: found == key ? distance : 0)
            let raw = top - lines.topPx - anchor.distancePx
            if raw > newestEdgeOffset && edges.containsNewest {
                enterPinned(.tucked)
                w = pinOffset(.tucked)
            } else {
                let clamped = clampToRange(raw)
                mode = .held(Hold(anchor: rebase(anchor, at: clamped), reason: .opening(id, .saved), yieldsAtNewestEdge: true, allowsBottomSlack: false))
                w = clamped
            }
        case .focus(let key, let rect):
            let placement: Placement
            if let rect = rect, let height = geometry.heightPx(of: key), height > lines.readablePx {
                placement = .rect(key, rect)
            } else {
                placement = .center(key)
            }
            w = heldOrPinned(placement, kind: .focus, yields: false)
            if geometry.contains(key) { highlightKey = key }
        case .anchorOnly(let key):
            let height = geometry.heightPx(of: key) ?? 0
            w = heldOrPinned(height <= lines.readablePx ? .bottom(key, gapPx: 0) : .top(key, gapPx: 0), kind: .anchorOnly, yields: false)
            if geometry.contains(key) { highlightKey = key }
        case .oldest:
            w = heldOrPinned(.oldestEdge, kind: .oldest, yields: false)
        }
        if let key = highlightKey, let request = opening.highlight {
            var output = HighlightOutput()
            highlight.request(request, id: id, key: key, now: s.time, into: &output)
            highlight.startNow(id: id, now: s.time, visible: visible, into: &output)
            out.merge(output)
        }
        return w
    }

    func jumpPlacement(_ jump: Jump, key: RowKey, rect: FocusRect?) -> Placement {
        switch jump.placement {
        case .center:
            if let rect = rect ?? jump.rect, let height = geometry.heightPx(of: key), height > currentLines.readablePx {
                return .rect(key, rect)
            }
            return .center(key)
        case .top(let gap):
            return .top(key, gapPx: gap)
        case .minimalVisible:
            return .minimalVisible(key)
        }
    }

    private func applyJump(_ jump: Jump, id: IntentId, instant: InstantPoint, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px,
                           _ out: inout DecisionBuilder) -> Px {
        if let entry = jump.source.returnEntry { stack.push(entry, limit: configuration.returnStackLimit) }
        switch jump.target {
        case .unloaded(let ref):
            supersede(&out, releasesHold: false)
            return awaitWindow(id: id, target: .around(ref), placement: .jump(jump), landing: .heldStrict(.jump(id)), highlight: jump.highlight, &tracked,
                         snapshot: s, &out)
        case .loaded(let key):
            supersede(&out, releasesHold: true)
            guard let hit = geometry.hit(key) else {
                out.end(NavigationEnd(id: id, landed: false, reason: .missing))
                out.request(.toast(.messageNotFound))
                return resolveByMode(&tracked, &out)
            }
            if let request = jump.highlight {
                var output = HighlightOutput()
                highlight.request(request, id: id, key: key, now: s.time, into: &output)
                out.merge(output)
            }
            let presented = instant.offsetPx + (s.presentedOffsetPx - base)
            if jump.skipsWhenFullyVisible,
               currentLines.isFullyVisible(screenTop: hit.topPx - presented, screenBottom: hit.bottomPx - presented) {
                let w = instant.offsetPx
                let point = hit.heightPx / 2
                mode = .held(Hold(anchor: Anchor(key: key, pointPx: point, line: .mid, distancePx: hit.topPx + point - w - currentLines.midPx),
                                  reason: .jump(id), yieldsAtNewestEdge: false, allowsBottomSlack: false))
                out.end(NavigationEnd(id: id, landed: true, reason: .noMotion))
                var output = HighlightOutput()
                highlight.startNow(id: id, now: s.time, visible: visible, into: &output)
                out.merge(output)
                return w
            }
            return startNavigation(id: id, placement: jumpPlacement(jump, key: key, rect: nil), landing: .heldStrict(.jump(id)),
                                   animated: jump.animated, style: .auto, highlight: jump.highlight, instant: instant, snapshot: s, base: base, &out)
        }
    }

    private func applyToNewest(_ request: ToNewest, id: IntentId, instant: InstantPoint, _ tracked: inout TrackedPoints, snapshot s: Snapshot,
                               base: Px, _ out: inout DecisionBuilder) -> Px {
        supersede(&out, releasesHold: true)
        if !edges.containsNewest {
            return awaitWindow(id: id, target: .newest, placement: .newestEdge(.pinned), landing: .pinned, highlight: nil, &tracked, snapshot: s, &out)
        }
        let presented = instant.offsetPx + (s.presentedOffsetPx - base)
        if let pinRow = geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit), pinRow.heightPx > currentLines.readablePx,
           pinRow.topPx - presented >= currentLines.bottomPx {
            return startNavigation(id: id, placement: .top(pinRow.key, gapPx: 0), landing: .heldStrict(.jump(id)), animated: request.animated,
                                   style: .auto, highlight: nil, instant: instant, snapshot: s, base: base, &out)
        }
        return startNavigation(id: id, placement: .newestEdge, landing: .pinned, animated: request.animated, style: .auto, highlight: nil,
                               instant: instant, snapshot: s, base: base, &out)
    }

    private func awaitWindow(id: IntentId, target: WindowTarget, placement: AwaitedPlacement, landing: LandingMode, highlight request: HighlightRequest?,
                       _ tracked: inout TrackedPoints, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        if let request = request {
            var output = HighlightOutput()
            highlight.request(request, id: id, key: RowKey(Int64.min), now: s.time, into: &output)
            out.merge(output)
        }
        navigation = NavigationState(id: id, placement: .newestEdge, phase: .awaitingWindow(since: s.time, target: target, placement: placement),
                                     landing: landing, highlight: request, targetLost: false, progressShown: false)
        out.request(.loadWindow(target, for: id))
        out.timer(TimerRequest(kind: .showProgress(id), at: s.time.adding(configuration.progressDelay)))
        return resolveByMode(&tracked, &out)
    }

    func landingMode(_ landing: LandingMode, _ anchor: Anchor?, at w: Px) -> Mode {
        switch landing {
        case .heldStrict(let reason):
            guard let a = anchor ?? capture(at: w) else { return .empty }
            return .held(Hold(anchor: rebase(a, at: w), reason: reason, yieldsAtNewestEdge: false, allowsBottomSlack: false))
        case .pinned:
            return .pinned(.tucked)
        case .reading:
            return capture(at: w).map { .reading($0) } ?? .empty
        case .prompt(let id):
            guard let a = anchor ?? capture(at: w) else { return .empty }
            return .held(Hold(anchor: rebase(a, at: w), reason: .prompt(id), yieldsAtNewestEdge: false, allowsBottomSlack: true))
        }
    }

    func startNavigation(id: IntentId, placement: Placement, landing: LandingMode, animated: Bool, style: NavigationStyle,
                         highlight request: HighlightRequest?, instant: InstantPoint, snapshot s: Snapshot, base: Px,
                         _ out: inout DecisionBuilder) -> Px {
        let presented = instant.offsetPx + (s.presentedOffsetPx - base)
        softLock = nil
        guard let placed = geometry.place(placement, in: placementFrame(offset: presented)) else {
            out.end(NavigationEnd(id: id, landed: false, reason: .missing))
            highlight.drop(id: id)
            return instant.offsetPx
        }
        let target = placed.offsetPx
        let instantly = !animated || !visible || configuration.motion == .reduced
        let glideStillRunning = out.supersededGlide != nil && !out.suspended
        let still = abs(target - presented) <= epsilon && !glideStillRunning
        if instantly || still {
            setMode(landingMode(landing, placed.landing, at: target))
            out.end(NavigationEnd(id: id, landed: true, reason: still ? .noMotion : .landed))
            var output = HighlightOutput()
            highlight.startNow(id: id, now: s.time, visible: visible, into: &output)
            out.merge(output)
            if instantly && !still { out.instantPlacement = true }
            return target
        }
        navigation = NavigationState(id: id, placement: placement, phase: .gliding(startedAt: s.time, lastAimAt: s.time), landing: landing,
                                     highlight: request, targetLost: false, progressShown: false)
        if let a = capture(at: instant.offsetPx) { mode = .reading(a) }
        out.setNavigation(.start(NavigationStart(id: id, targetOffsetPx: target, style: style, curve: configuration.navigationCurve,
                                                 towardNewestEdge: placement == .newestEdge)))
        out.setAnchor(instant.anchor)
        return target
    }

    func startAfterWindow(_ id: IntentId, _ resolution: TargetResolution, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px,
                          _ out: inout DecisionBuilder) -> Px {
        guard let nav = navigation, nav.id == id, case .awaitingWindow(_, _, let awaited) = nav.phase else {
            return resolveByMode(&tracked, &out)
        }
        out.cancelTimer(.showProgress(id))
        if nav.progressShown { out.request(.progress(id, visible: false)) }
        navigation = nil
        let found: (key: RowKey, rect: FocusRect?, kind: HighlightKind?)
        switch resolution {
        case .missing:
            out.end(NavigationEnd(id: id, landed: false, reason: .missing))
            out.request(.toast(.messageNotFound))
            highlight.drop(id: id)
            return resolveByMode(&tracked, &out)
        case .quoteMissing(_, let key):
            out.request(.toast(.quoteNotFound))
            found = (key, nil, .message)
        case .found(_, let key, let rect):
            found = (key, rect, nil)
        }
        let placement: Placement
        var animated = true
        switch awaited {
        case .jump(let jump):
            guard geometry.contains(found.key) else {
                out.end(NavigationEnd(id: id, landed: false, reason: .missing))
                out.request(.toast(.messageNotFound))
                highlight.drop(id: id)
                return resolveByMode(&tracked, &out)
            }
            placement = jumpPlacement(jump, key: found.key, rect: found.rect)
            animated = jump.animated
            highlight.retarget(id: id, key: found.key, kind: found.kind)
        case .newestEdge:
            placement = .newestEdge
        case .oldestEdge:
            placement = .oldestEdge
        }
        if case .held = mode { out.release(.newerIntent) }
        let survived = tracked.instant != nil && !tracked.instantHandedOver
        let instant: InstantPoint
        if survived {
            instant = instantPoint(tracked)
        } else {
            let fallback = clampToRange(offset)
            instant = InstantPoint(offsetPx: fallback, anchor: .none)
        }
        let effectiveBase = survived ? base : instant.offsetPx - (s.presentedOffsetPx - base)
        return startNavigation(id: id, placement: placement, landing: nav.landing, animated: animated, style: survived ? .auto : .carousel,
                               highlight: nav.highlight, instant: instant, snapshot: s, base: effectiveBase, &out)
    }

    func reaim(_ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px, _ out: inout DecisionBuilder) -> Px {
        guard var nav = navigation else { return resolveByMode(&tracked, &out) }
        let instant = instantPoint(tracked)
        if nav.placement.key != nil {
            guard let key = tracked.navigationKey else {
                out.end(NavigationEnd(id: nav.id, landed: false, reason: .targetDeleted))
                out.setNavigation(.cancel(nav.id))
                highlight.drop(id: nav.id)
                navigation = nil
                setMode(capture(at: instant.offsetPx).map { .reading($0) } ?? .empty)
                out.setAnchor(instant.anchor)
                return instant.offsetPx
            }
            if tracked.navigationLost {
                nav.targetLost = true
                highlight.drop(id: nav.id)
            }
            if key != nav.placement.key { nav.placement = nav.placement.replacingKey(key) }
        }
        if case .prompt = nav.landing, let key = nav.placement.key, let hit = geometry.hit(key), case .top(_, let gap) = nav.placement {
            let clearance = geometry.topClearance(of: hit, lines: currentLines)
            let raw = hit.topPx - (currentLines.topPx + max(gap, clearance))
            slack = max(0, raw - (geometry.totalPx - currentLines.pinLinePx))
        }
        let target = geometry.place(nav.placement, in: placementFrame(offset: instant.offsetPx))?.offsetPx ?? instant.offsetPx
        if case .gliding(let started, _) = nav.phase { nav.phase = .gliding(startedAt: started, lastAimAt: s.time) }
        navigation = nav
        if !visible || configuration.motion == .reduced {
            return landNow(nav, at: target, snapshot: s, &out)
        }
        if let a = capture(at: instant.offsetPx) { mode = .reading(a) }
        out.setNavigation(.retarget(NavigationRetarget(id: nav.id, targetOffsetPx: target, minimumRemaining: configuration.resumeMinimum,
                                                       towardNewestEdge: nav.placement == .newestEdge)))
        out.setAnchor(instant.anchor)
        return target
    }

    func landNow(_ nav: NavigationState, at target: Px, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        navigation = nil
        out.setNavigation(.cancel(nav.id))
        let placed = geometry.place(nav.placement, in: placementFrame(offset: target))
        let landed = !nav.targetLost && placed != nil
        if landed {
            setMode(landingMode(nav.landing, placed?.landing, at: target))
        } else {
            setMode(capture(at: target).map { .reading($0) } ?? .empty)
        }
        let end = NavigationEnd(id: nav.id, landed: landed, reason: landed ? .landed : .targetDeleted)
        out.end(end)
        var output = HighlightOutput()
        highlight.navigationEnded(end, targetVisiblePx: 0, thresholdPx: 0, now: s.time, visible: visible, into: &output)
        out.merge(output)
        out.instantPlacement = visible
        return target
    }

    func motionEnded(_ id: IntentId, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        guard let nav = navigation, nav.id == id, nav.isGliding else { return }
        navigation = nil
        let placed = geometry.place(nav.placement, in: placementFrame(offset: offset))
        let landed = !nav.targetLost && placed.map { abs(offset - $0.offsetPx) <= epsilon } == true
        let end = NavigationEnd(id: id, landed: landed, reason: landed ? .landed : .targetDeleted)
        out.end(end)
        if landed, let placed = placed {
            if placed.offsetPx != offset, case .pinned = nav.landing {
                offset = placed.offsetPx
            }
            setMode(landingMode(nav.landing, placed.landing, at: offset))
        } else {
            setMode(capture(at: offset).map { .reading($0) } ?? .empty)
        }
        var output = HighlightOutput()
        highlight.navigationEnded(end, targetVisiblePx: 0, thresholdPx: 0, now: s.time, visible: visible, into: &output)
        out.merge(output)
    }

    func interruptForInput(snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        guard let nav = navigation else { return }
        let end = NavigationEnd(id: nav.id, landed: false, reason: .userInput)
        out.end(end)
        if nav.isGliding {
            out.supersededGlide = nav.id
            var output = HighlightOutput()
            highlight.navigationEnded(end, targetVisiblePx: visiblePx(of: nav.placement.key, presentedOffset: s.presentedOffsetPx),
                                      thresholdPx: currentLines.scale.px(configuration.interruptedVisiblePoints), now: s.time, visible: visible,
                                      into: &output)
            out.merge(output)
        } else {
            out.request(.cancelWindow(nav.id))
            if nav.progressShown { out.request(.progress(nav.id, visible: false)) }
            out.cancelTimer(.showProgress(nav.id))
            highlight.drop(id: nav.id)
        }
        navigation = nil
    }
}
