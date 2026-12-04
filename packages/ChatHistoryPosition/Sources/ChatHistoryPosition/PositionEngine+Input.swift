import Foundation

extension PositionEngine {
    func handleEvent(_ event: PositionEvent, snapshot s: Snapshot, into out: inout DecisionBuilder) {
        let offsetBefore = offset
        let slackBefore = slack
        switch event {
        case .inputBegan(let kind):
            if tracking == nil {
                inputBegan(kind, snapshot: s, &out)
            } else if var t = tracking {
                t.kind = kind
                tracking = t
            }
            frameDuringInput(snapshot: s)
        case .inputStep(let kind, let settleAfter):
            if tracking == nil { inputBegan(kind, snapshot: s, &out) }
            if let serial = tracking?.serial {
                out.timer(TimerRequest(kind: .inputIdle(serial), at: s.time.adding(settleAfter)))
            }
            frameDuringInput(snapshot: s)
        case .inputEnded:
            if tracking != nil { inputEnded(snapshot: s, &out) }
        case .frame:
            if tracking != nil { frameDuringInput(snapshot: s) }
        case .navigationMotionEnded(let id):
            motionEnded(id, snapshot: s, &out)
        case .timer(let request):
            timerFired(request, snapshot: s, &out)
        case .lock(let request):
            lock(request, snapshot: s, &out)
        case .unlock(let id):
            unlock(id, reason: .unlock, &out)
        case .visibility(let isVisible):
            visible = isVisible
            if isVisible {
                var output = HighlightOutput()
                highlight.becameVisible(now: s.time, into: &output)
                out.merge(output)
            } else if let nav = navigation, nav.isGliding {
                offset = landNow(nav, at: offset, snapshot: s, &out)
                out.instantPlacement = false
            }
        case .pageFailed(let direction):
            pages.settle(direction)
        case .motionPolicy(let policy):
            configuration.motion = policy
        }
        if tracking == nil && navigation?.isGliding != true {
            offset = clampAndTransition(offset, &out)
            if isPinned && !edges.containsNewest {
                mode = capture(at: offset).map { .reading($0) } ?? .empty
            }
        }
        updateSlack()
        if !out.anchorSet { out.setAnchor(declaredModeAnchor()) }
        selectMotion(nil, nil, offsetBefore: offsetBefore, &out)
        out.decision.changesGeometry = offset != offsetBefore || slack != slackBefore
    }

    func inputBegan(_ kind: UserInputKind, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        inputSerial += 1
        offset = s.modelOffsetPx
        if navigation != nil { interruptForInput(snapshot: s, &out) }
        let pinRow = isPinned ? geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit) : nil
        tracking = TrackingState(kind: kind, serial: inputSerial, startedAt: s.time, pinnedNewestKey: pinRow?.key,
                                 pinnedNewestBottomPx: pinRow?.bottomPx, pinReleased: false)
        travelDirection = 0
        lastPresentedOffset = s.presentedOffsetPx
        if case .held(let hold) = mode {
            out.release(.userInput)
            if case .lock(let id, _) = hold.reason {
                cancelLockTimers(id, into: &out)
                lockStreaming = false
            }
            mode = (presentedTopAnchor(s, base: offset) ?? capture(at: offset)).map { .reading($0) } ?? .empty
        } else if case .reading = mode {
            if let a = capture(at: offset) { mode = .reading(a) }
        }
        softLock = nil
    }

    func frameDuringInput(snapshot s: Snapshot) {
        if s.presentedOffsetPx != lastPresentedOffset {
            travelDirection = s.presentedOffsetPx > lastPresentedOffset ? 1 : -1
        }
        offset = s.modelOffsetPx
        if isPinned, var t = tracking, !t.pinReleased {
            let bottom = t.pinnedNewestKey.flatMap { geometry.hit($0)?.bottomPx } ?? (geometry.totalPx + slack)
            if offset < bottom - currentLines.pinLinePx - epsilon {
                t.pinReleased = true
                tracking = t
                mode = capture(at: offset).map { .reading($0) } ?? .empty
            }
        }
        if !isHeldPrompt {
            slack = min(slack, max(0, offset - (geometry.totalPx - currentLines.pinLinePx)))
        }
    }

    func inputEnded(snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        offset = s.modelOffsetPx
        let stillPinned = isPinned && !(tracking?.pinReleased ?? true)
        tracking = nil
        travelDirection = 0
        if !isHeldPrompt {
            slack = min(slack, max(0, offset - (geometry.totalPx - currentLines.pinLinePx)))
        }
        if stillPinned {
            let target = pinOffset(.tucked)
            if abs(offset - target) > epsilon {
                offset = target
                out.settle = true
            }
            enterPinned(.tucked)
            return
        }
        offset = clampToRange(offset)
        setMode(restingMode(at: offset))
    }

    func lock(_ request: LockRequest, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        guard let hit = geometry.hit(request.key) else { return }
        let point = min(max(0, request.pointPx), hit.heightPx)
        if request.kind.isSoft {
            let anchor = Anchor(key: request.key, pointPx: point, line: .top, distancePx: hit.topPx + point - offset - currentLines.topPx)
            if case .reading = mode, navigation?.isGliding != true, tracking == nil {
                softLock = SoftLock(id: request.id, anchor: anchor)
            }
            return
        }
        if let nav = navigation {
            interruptForInput(snapshot: s, &out)
            if nav.isGliding {
                let frozen = clampToRange(s.presentedOffsetPx)
                offset = frozen
                out.setNavigation(.retarget(NavigationRetarget(id: nav.id, targetOffsetPx: frozen, minimumRemaining: 0, towardNewestEdge: false)))
            }
        }
        if case .held(let hold) = mode {
            out.release(.newerIntent)
            if case .lock(let id, _) = hold.reason { cancelLockTimers(id, into: &out) }
        }
        tracking = nil
        softLock = nil
        let anchor = Anchor(key: request.key, pointPx: point, line: .top, distancePx: hit.topPx + point - offset - currentLines.topPx)
        mode = .held(Hold(anchor: anchor, reason: .lock(request.id, request.kind), yieldsAtNewestEdge: false, allowsBottomSlack: false))
        lockStreaming = request.kind == .expansion && request.streaming
        if request.kind == .expansion {
            if request.streaming {
                out.timer(TimerRequest(kind: .expansionStreamIdle(request.id), at: s.time.adding(configuration.expansionStreamIdle)))
            } else {
                out.timer(TimerRequest(kind: .lockTimeout(request.id), at: s.time.adding(configuration.expansionLockTimeout)))
            }
        }
    }

    func unlock(_ id: LockId, reason: HoldRelease, _ out: inout DecisionBuilder) {
        if softLock?.id == id {
            softLock = nil
        }
        guard case .held(let hold) = mode, case .lock(let held, _) = hold.reason, held == id else { return }
        cancelLockTimers(id, into: &out)
        lockStreaming = false
        out.release(reason)
        setMode(restingMode(at: offset))
    }

    func timerFired(_ request: TimerRequest, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        switch request.kind {
        case .highlightEnd, .highlightFadeEnd:
            var output = HighlightOutput()
            highlight.timerFired(request.kind, into: &output)
            out.merge(output)
        case .showProgress(let id):
            guard var nav = navigation, nav.id == id, nav.isAwaiting, !nav.progressShown else { return }
            nav.progressShown = true
            navigation = nav
            out.request(.progress(id, visible: true))
        case .lockTimeout(let id), .expansionStreamIdle(let id):
            unlock(id, reason: .lockTimeout, &out)
        case .inputIdle(let serial):
            guard let t = tracking, t.serial == serial else { return }
            inputEnded(snapshot: s, &out)
        }
    }
}
