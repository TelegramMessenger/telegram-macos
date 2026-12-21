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
        guard let last = fresh.last else { return resolveByMode(&out) }
        let instant = instantPoint(tracked)
        return applyFinalIntent(last, instant: instant, &tracked, snapshot: s, base: base, &out)
    }

    private func applyEarlierIntent(_ intent: Intent, _ out: inout DecisionBuilder) {
        switch intent.kind {
        case .keepInPlace, .open:
            return
        case .ownSend(let key):
            out.decision.requests.append(.flight(key, allowed: isPinned))
            if isPinned { return }
        case .reselect:
            if isPinned { return }
        case .goDown, .toNewest, .jump, .toOldest, .reveal, .promptHold:
            break
        }
        supersede(&out, releasesHold: true)
        out.decision.ended.append(NavigationEnd(id: intent.id, landed: false, reason: .superseded))
    }

    func supersede(_ out: inout DecisionBuilder, releasesHold: Bool) {
        if let nav = navigation {
            out.decision.ended.append(NavigationEnd(id: nav.id, landed: false, reason: .superseded))
            highlight.drop(id: nav.id)
            if nav.isAwaiting {
                finishWindow(nav, cancel: true, &out)
            } else {
                out.supersededGlide = nav.id
                if let frozen = out.freezeAnchor { mode = .reading(frozen) }
            }
            navigation = nil
        }
        if releasesHold, case .held = mode { out.release(.newerIntent) }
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
            return startAfterWindow(resolution, tracked, snapshot: s, base: base, &out)
        }
        if tracking != nil {
            let instant = instantPoint(tracked)
            out.setAnchor(instant.anchor)
            return instant.offsetPx
        }
        guard let nav = navigation, nav.isGliding else { return resolveByMode(&out) }
        if out.suspended { return reaim(tracked, snapshot: s, &out) }
        out.setAnchor(.none)
        return offset
    }

    private func reportMissingTarget(_ id: IntentId, _ out: inout DecisionBuilder) {
        out.decision.ended.append(NavigationEnd(id: id, landed: false, reason: .missing))
        out.decision.requests.append(.toast(.messageNotFound))
    }

    private func applyFinalIntent(_ intent: Intent, instant: InstantPoint, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px,
                                  _ out: inout DecisionBuilder) -> Px {
        let id = intent.id
        switch intent.kind {
        case .open(let opening):
            return applyOpen(opening, id: id, snapshot: s, &out)
        case .jump(let jump):
            return applyJump(jump, id: id, instant: instant, &tracked, snapshot: s, base: base, &out)
        case .goDown, .reselect:
            if case .reselect = intent.kind, isPinned && navigation == nil { return pinOffset(currentPin) }
            return applyToNewest(animated: true, id: id, instant: instant, snapshot: s, base: base, &out)
        case .toNewest(let request):
            return applyToNewest(animated: request.animated, id: id, instant: instant, snapshot: s, base: base, &out)
        case .toOldest(let animated):
            supersede(&out, releasesHold: true)
            let landing = LandingMode.heldStrict(.jump(id))
            if !edges.containsOldest {
                return awaitWindow(id: id, target: .oldest, placement: .edge(.oldestEdge, animated: animated), landing: landing, snapshot: s, &out)
            }
            return startNavigation(id: id, placement: .oldestEdge, landing: landing, animated: animated,
                                   instant: instant, snapshot: s, base: base, &out)
        case .keepInPlace(let key):
            if let a = tracked.instant, a.key == key, case .reading = mode, tracking == nil, navigation == nil, let w = solve(a) {
                mode = .reading(a)
                return w
            }
            return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out)
        case .reveal(let key, let animated):
            guard geometry.contains(key) else { return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out) }
            interruptForInput(snapshot: s, &out)
            if tracking != nil {
                tracking = nil
                travelDirection = 0
            }
            if case .held = mode { out.release(.userInput) }
            mode = capture(at: instant.offsetPx).map { .reading($0) } ?? mode
            return startNavigation(id: id, placement: .minimalVisible(key), landing: .reading, animated: animated,
                                   instant: instant, snapshot: s, base: base, &out)
        case .promptHold(let key, let gap):
            guard let hit = geometry.hit(key) else { return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out) }
            supersede(&out, releasesHold: true)
            updatePromptSlack(for: hit, gap: gap)
            let lifted = InstantPoint(offsetPx: min(instant.offsetPx, newestEdgeOffset), anchor: instant.anchor)
            return startNavigation(id: id, placement: .top(key, gapPx: gap), landing: .prompt(id), animated: true,
                                   instant: lifted, snapshot: s, base: base, &out)
        case .ownSend(let key):
            if isPinned && navigation == nil {
                out.decision.requests.append(.flight(key, allowed: true))
                if tracking != nil {
                    tracking = nil
                    travelDirection = 0
                }
                return pinOffset(currentPin)
            }
            supersede(&out, releasesHold: true)
            out.decision.requests.append(.flight(key, allowed: false))
            if !edges.containsNewest {
                return awaitWindow(id: id, target: .newest, placement: .edge(.newestEdge, animated: true), landing: .pinned, snapshot: s, &out)
            }
            return startNavigation(id: id, placement: .newestEdge, landing: .pinned, animated: true,
                                   instant: instant, snapshot: s, base: base, &out)
        }
    }

    private func applyOpen(_ opening: Opening, id: IntentId, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        supersede(&out, releasesHold: true)
        out.openingFrameZero = true
        let lines = currentLines
        func pinned() -> Px {
            enterPinned(.tucked)
            return pinOffset(.tucked)
        }
        func heldOrPinned(_ placement: Placement, kind: OpeningKind, yields: Bool) -> Px {
            guard let placed = geometry.place(placement, in: placementFrame(offset: offset)),
                  !(placed.clamp == .newest && yields && edges.containsNewest) else {
                return pinned()
            }
            if let anchor = placed.landing ?? capture(at: placed.offsetPx) {
                mode = .held(Hold(anchor: anchor, reason: .opening(id, kind), yieldsAtNewestEdge: yields, allowsBottomSlack: false))
            }
            return placed.offsetPx
        }
        var highlightKey: RowKey?
        let w: Px
        switch opening.placement {
        case .newest:
            return pinned()
        case .unread(let divider):
            w = heldOrPinned(.top(divider, gapPx: 0), kind: .unread, yields: true)
        case .saved(let key, let distance, let order):
            let target = geometry.contains(key) ? key : geometry.lowerBound(order: order)?.key
            guard let found = target, let top = geometry.topPx(of: found) else {
                return pinned()
            }
            let anchor = Anchor(key: found, pointPx: 0, line: .top, distancePx: found == key ? distance : 0)
            let raw = top - lines.topPx - anchor.distancePx
            if raw > newestEdgeOffset && edges.containsNewest { return pinned() }
            w = clampToRange(raw)
            mode = .held(Hold(anchor: rebase(anchor, at: w), reason: .opening(id, .saved), yieldsAtNewestEdge: true, allowsBottomSlack: false))
        case .focus(let key, let rect):
            w = heldOrPinned(focusPlacement(key, rect), kind: .focus, yields: false)
            if geometry.contains(key) { highlightKey = key }
        case .anchorOnly(let key):
            let height = geometry.heightPx(of: key) ?? 0
            w = heldOrPinned(height <= lines.readablePx ? .bottom(key, gapPx: 0) : .top(key, gapPx: 0), kind: .anchorOnly, yields: false)
            if geometry.contains(key) { highlightKey = key }
        case .oldest:
            w = heldOrPinned(.oldestEdge, kind: .oldest, yields: false)
        }
        if let key = highlightKey, let request = opening.highlight {
            highlight.request(request, id: id, key: key, now: s.time, into: &out.decision)
            highlight.startNow(id: id, now: s.time, visible: visible, into: &out.decision)
        }
        return w
    }

    private func focusPlacement(_ key: RowKey, _ rect: FocusRect?) -> Placement {
        if let rect, let height = geometry.heightPx(of: key), height > currentLines.readablePx {
            return .rect(key, rect)
        }
        return .center(key)
    }

    private func jumpPlacement(_ jump: Jump, key: RowKey, rect: FocusRect?) -> Placement {
        switch jump.placement {
        case .center: focusPlacement(key, rect ?? jump.rect)
        case .top(let gap): .top(key, gapPx: gap)
        case .minimalVisible: .minimalVisible(key)
        }
    }

    private func applyJump(_ jump: Jump, id: IntentId, instant: InstantPoint, _ tracked: inout TrackedPoints, snapshot s: Snapshot, base: Px,
                           _ out: inout DecisionBuilder) -> Px {
        switch jump.target {
        case .unloaded(let ref):
            supersede(&out, releasesHold: false)
            return awaitWindow(id: id, target: .around(ref), placement: .jump(jump), landing: .heldStrict(.jump(id)), snapshot: s, &out)
        case .loaded(let key):
            guard let hit = geometry.hit(key) else {
                reportMissingTarget(id, &out)
                return continueWithoutPlacement(&tracked, snapshot: s, base: base, &out)
            }
            supersede(&out, releasesHold: true)
            if let request = jump.highlight {
                highlight.request(request, id: id, key: key, now: s.time, into: &out.decision)
            }
            let presented = instant.offsetPx + (s.presentedOffsetPx - base)
            if jump.skipsWhenFullyVisible,
               currentLines.isFullyVisible(screenTop: hit.topPx - presented, screenBottom: hit.bottomPx - presented) {
                let w = instant.offsetPx
                let point = hit.heightPx / 2
                mode = .held(Hold(anchor: Anchor(key: key, pointPx: point, line: .mid, distancePx: hit.topPx + point - w - currentLines.midPx),
                                  reason: .jump(id), yieldsAtNewestEdge: false, allowsBottomSlack: false))
                out.decision.ended.append(NavigationEnd(id: id, landed: true, reason: .noMotion))
                highlight.startNow(id: id, now: s.time, visible: visible, into: &out.decision)
                return w
            }
            return startNavigation(id: id, placement: jumpPlacement(jump, key: key, rect: nil), landing: .heldStrict(.jump(id)),
                                   animated: jump.animated, instant: instant, snapshot: s, base: base, &out)
        }
    }

    private func applyToNewest(animated: Bool, id: IntentId, instant: InstantPoint, snapshot s: Snapshot, base: Px, _ out: inout DecisionBuilder) -> Px {
        supersede(&out, releasesHold: true)
        if !edges.containsNewest {
            return awaitWindow(id: id, target: .newest, placement: .edge(.newestEdge, animated: animated), landing: .pinned, snapshot: s, &out)
        }
        let presented = instant.offsetPx + (s.presentedOffsetPx - base)
        let destination: (Placement, LandingMode)
        if let pinRow = geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit), pinRow.heightPx > currentLines.readablePx,
           pinRow.topPx - presented >= currentLines.bottomPx {
            destination = (.top(pinRow.key, gapPx: 0), .heldStrict(.jump(id)))
        } else {
            destination = (.newestEdge, .pinned)
        }
        return startNavigation(id: id, placement: destination.0, landing: destination.1, animated: animated,
                               instant: instant, snapshot: s, base: base, &out)
    }

    private func awaitWindow(id: IntentId, target: WindowTarget, placement: AwaitedPlacement, landing: LandingMode,
                             snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        if case .jump(let jump) = placement, let request = jump.highlight {
            highlight.request(request, id: id, key: RowKey(Int64.min), now: s.time, into: &out.decision)
        }
        navigation = NavigationState(id: id, placement: .newestEdge, phase: .awaitingWindow(placement), landing: landing)
        out.decision.requests.append(.loadWindow(target, for: id))
        out.decision.timers.append(TimerRequest(kind: .showProgress(id), at: s.time.adding(configuration.progressDelay)))
        return resolveByMode(&out)
    }

    private func landingMode(_ landing: LandingMode, _ anchor: Anchor?, at w: Px) -> Mode {
        func heldLanding(_ reason: HoldReason, allowsSlack: Bool) -> Mode {
            guard let a = anchor ?? capture(at: w) else { return .empty }
            return .held(Hold(anchor: rebase(a, at: w), reason: reason, yieldsAtNewestEdge: false, allowsBottomSlack: allowsSlack))
        }
        switch landing {
        case .heldStrict(let reason):
            return heldLanding(reason, allowsSlack: false)
        case .pinned:
            return .pinned(.tucked)
        case .reading:
            return capture(at: w).map { .reading($0) } ?? .empty
        case .prompt(let id):
            return heldLanding(.prompt(id), allowsSlack: true)
        }
    }

    private func startNavigation(id: IntentId, placement: Placement, landing: LandingMode, animated: Bool, style: NavigationStyle = .auto,
                         instant: InstantPoint, snapshot s: Snapshot, base: Px,
                         _ out: inout DecisionBuilder) -> Px {
        let presented = instant.offsetPx + (s.presentedOffsetPx - base)
        guard let placed = geometry.place(placement, in: placementFrame(offset: presented)) else {
            out.decision.ended.append(NavigationEnd(id: id, landed: false, reason: .missing))
            highlight.drop(id: id)
            return instant.offsetPx
        }
        let target = placed.offsetPx
        let instantly = !animated || !visible || configuration.motion == .reduced
        let glideStillRunning = out.supersededGlide != nil && !out.suspended
        let still = abs(target - presented) <= epsilon && !glideStillRunning
        if instantly || still {
            setMode(landingMode(landing, placed.landing, at: target))
            out.decision.ended.append(NavigationEnd(id: id, landed: true, reason: still ? .noMotion : .landed))
            highlight.startNow(id: id, now: s.time, visible: visible, into: &out.decision)
            if instantly && !still { out.instantPlacement = true }
            return target
        }
        navigation = NavigationState(id: id, placement: placement, phase: .gliding, landing: landing)
        if let a = capture(at: instant.offsetPx) { mode = .reading(a) }
        out.decision.navigation = .start(NavigationStart(id: id, targetOffsetPx: target, style: style, curve: configuration.navigationCurve,
                                                 towardNewestEdge: placement == .newestEdge))
        out.setAnchor(instant.anchor)
        return target
    }

    func startAfterWindow(_ resolution: TargetResolution, _ tracked: TrackedPoints, snapshot s: Snapshot, base: Px,
                          _ out: inout DecisionBuilder) -> Px {
        let id = resolution.intentId
        guard let nav = navigation, nav.id == id, case .awaitingWindow(let awaited) = nav.phase else {
            return resolveByMode(&out)
        }
        finishWindow(nav, cancel: false, &out)
        navigation = nil
        func abandonTarget() -> Px {
            reportMissingTarget(id, &out)
            highlight.drop(id: id)
            return resolveByMode(&out)
        }
        let found: (key: RowKey, rect: FocusRect?, kind: HighlightKind?)
        switch resolution {
        case .missing:
            return abandonTarget()
        case .quoteMissing(_, let key):
            out.decision.requests.append(.toast(.quoteNotFound))
            found = (key, nil, .message)
        case .found(_, let key, let rect):
            found = (key, rect, nil)
        }
        let placement: Placement
        let animated: Bool
        switch awaited {
        case .jump(let jump):
            guard geometry.contains(found.key) else { return abandonTarget() }
            placement = jumpPlacement(jump, key: found.key, rect: found.rect)
            animated = jump.animated
            highlight.retarget(id: id, key: found.key, kind: found.kind)
        case .edge(let edge, let shouldAnimate):
            placement = edge
            animated = shouldAnimate
        }
        if case .held = mode { out.release(.newerIntent) }
        let survived = tracked.instant != nil && !tracked.instantHandedOver
        let instant = survived ? instantPoint(tracked) : InstantPoint(offsetPx: clampToRange(offset), anchor: .none)
        return startNavigation(id: id, placement: placement, landing: nav.landing, animated: animated, style: survived ? .auto : .carousel,
                               instant: instant, snapshot: s, base: survived ? base : s.presentedOffsetPx, &out)
    }

    private func finishWindow(_ nav: NavigationState, cancel: Bool, _ out: inout DecisionBuilder) {
        if cancel { out.decision.requests.append(.cancelWindow(nav.id)) }
        if nav.progressShown { out.decision.requests.append(.progress(nav.id, visible: false)) }
        out.decision.cancelledTimers.append(.showProgress(nav.id))
    }

    private func updatePromptSlack(for hit: RowHit, gap: Px) {
        let clearance = geometry.topClearance(of: hit, lines: currentLines)
        let raw = hit.topPx - (currentLines.topPx + max(gap, clearance))
        slack = max(0, raw - (geometry.totalPx - currentLines.pinLinePx))
    }

    func reaim(_ tracked: TrackedPoints, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        guard var nav = navigation else { return resolveByMode(&out) }
        let instant = instantPoint(tracked)
        if nav.placement.key != nil {
            guard let key = tracked.navigationKey else {
                out.decision.ended.append(NavigationEnd(id: nav.id, landed: false, reason: .targetDeleted))
                out.decision.navigation = .cancel(nav.id)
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
        if case .prompt = nav.landing, case .top(let key, let gap) = nav.placement, let hit = geometry.hit(key) {
            updatePromptSlack(for: hit, gap: gap)
        }
        let target = geometry.place(nav.placement, in: placementFrame(offset: instant.offsetPx))?.offsetPx ?? instant.offsetPx
        navigation = nav
        if !visible || configuration.motion == .reduced {
            return landNow(nav, at: target, snapshot: s, &out)
        }
        if let a = capture(at: instant.offsetPx) { mode = .reading(a) }
        out.decision.navigation = .retarget(NavigationRetarget(id: nav.id, targetOffsetPx: target, minimumRemaining: configuration.resumeMinimum,
                                                       towardNewestEdge: nav.placement == .newestEdge))
        out.setAnchor(instant.anchor)
        return target
    }

    func landNow(_ nav: NavigationState, at target: Px, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        out.decision.navigation = .cancel(nav.id)
        let result = finishGlide(nav, at: target, checksOffset: false, snapshot: s, &out)
        out.instantPlacement = visible
        return result
    }

    func motionEnded(_ id: IntentId, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        guard let nav = navigation, nav.id == id, nav.isGliding else { return }
        offset = finishGlide(nav, at: offset, checksOffset: true, snapshot: s, &out)
    }

    private func finishGlide(_ nav: NavigationState, at target: Px, checksOffset: Bool, snapshot s: Snapshot, _ out: inout DecisionBuilder) -> Px {
        navigation = nil
        let placed = geometry.place(nav.placement, in: placementFrame(offset: target))
        let landed = !nav.targetLost && placed.map { !checksOffset || abs(target - $0.offsetPx) <= epsilon } == true
        let end = NavigationEnd(id: nav.id, landed: landed, reason: landed ? .landed : .targetDeleted)
        out.decision.ended.append(end)
        var result = target
        if landed, let placed {
            if checksOffset, case .pinned = nav.landing { result = placed.offsetPx }
            setMode(landingMode(nav.landing, placed.landing, at: result))
        } else {
            setMode(capture(at: target).map { .reading($0) } ?? .empty)
        }
        highlight.navigationEnded(end, targetVisiblePx: 0, thresholdPx: 0, now: s.time, visible: visible, into: &out.decision)
        return result
    }

    func interruptForInput(snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        guard let nav = navigation else { return }
        let end = NavigationEnd(id: nav.id, landed: false, reason: .userInput)
        out.decision.ended.append(end)
        if nav.isGliding {
            out.supersededGlide = nav.id
            highlight.navigationEnded(end, targetVisiblePx: visiblePx(of: nav.placement.key, presentedOffset: s.presentedOffsetPx),
                                      thresholdPx: currentLines.scale.px(configuration.interruptedVisiblePoints), now: s.time, visible: visible,
                                      into: &out.decision)
        } else {
            finishWindow(nav, cancel: true, &out)
            highlight.drop(id: nav.id)
        }
        navigation = nil
    }
}
