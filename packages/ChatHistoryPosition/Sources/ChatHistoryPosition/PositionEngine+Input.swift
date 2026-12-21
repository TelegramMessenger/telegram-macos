extension PositionEngine {
    func handleEvent(_ event: PositionEvent, snapshot s: Snapshot, into out: inout DecisionBuilder) {
        let offsetBefore = offset
        let slackBefore = slack
        switch event {
        case .inputBegan(let kind):
            if tracking == nil {
                inputBegan(kind, snapshot: s, &out)
            } else if var t = tracking {
                out.decision.cancelledTimers.append(.inputIdle(t.serial))
                inputSerial += 1
                t.serial = inputSerial
                t.kind = kind
                tracking = t
            }
            frameDuringInput(snapshot: s)
        case .inputStep(let kind, let settleAfter):
            if tracking == nil { inputBegan(kind, snapshot: s, &out) }
            if let serial = tracking?.serial {
                out.decision.timers.append(TimerRequest(kind: .inputIdle(serial), at: s.time.adding(settleAfter)))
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
        case .visibility(let isVisible):
            visible = isVisible
            if isVisible {
                highlight.becameVisible(now: s.time, into: &out.decision)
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
        tracking = TrackingState(kind: kind, serial: inputSerial, pinnedNewestKey: pinRow?.key, pinReleased: false)
        travelDirection = 0
        lastPresentedOffset = s.presentedOffsetPx
        if case .held = mode {
            out.release(.userInput)
            mode = (presentedTopAnchor(s, base: offset) ?? capture(at: offset)).map { .reading($0) } ?? .empty
        } else if case .reading = mode {
            if let a = capture(at: offset) { mode = .reading(a) }
        }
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
        if slack > 0, !isHeldPrompt { shrinkSlack() }
    }

    func inputEnded(snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        offset = s.modelOffsetPx
        let stillPinned = isPinned && !(tracking?.pinReleased ?? true)
        tracking = nil
        travelDirection = 0
        if !isHeldPrompt { shrinkSlack() }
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

    func timerFired(_ request: TimerRequest, snapshot s: Snapshot, _ out: inout DecisionBuilder) {
        switch request.kind {
        case .highlightEnd, .highlightFadeEnd:
            highlight.timerFired(request.kind, into: &out.decision)
        case .showProgress(let id):
            guard var nav = navigation, nav.id == id, nav.isAwaiting, !nav.progressShown else { return }
            nav.progressShown = true
            navigation = nav
            out.decision.requests.append(.progress(id, visible: true))
        case .inputIdle(let serial):
            guard let t = tracking, t.serial == serial else { return }
            inputEnded(snapshot: s, &out)
        }
    }
}
