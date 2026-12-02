import Foundation

extension PositionEngine {
    func applyTransaction(_ t: PositionTransaction, snapshot original: Snapshot, into out: inout DecisionBuilder) {
        let offsetBefore = offset
        let slackBefore = slack
        var s = original
        var change: LinesChange?
        if let newLines = t.lines, newLines != currentLines {
            let scaleChanged = newLines.scale != currentLines.scale
            if scaleChanged { rescale(to: newLines.scale, snapshot: &s) }
            change = LinesChange(old: currentLines, new: newLines, curve: t.linesCurve, scaleChanged: scaleChanged)
        }
        let fresh = ledger.admit(t.intents)
        out.decision.appliedIntents = fresh.map { $0.id }
        let resolution = navigation.flatMap { nav in nav.isAwaiting ? t.resolutions.first { $0.intentId == nav.id } : nil }
        out.resolution = resolution
        let wasGliding = navigation?.isGliding == true
        let (governing, source) = governingPlan(fresh: fresh, resolution: resolution)
        out.governing = "\(governing)"
        let suspends = wasGliding && (governing == .navigation || !t.ops.isEmpty)
        let base = suspends ? clampToRange(s.presentedOffsetPx) : offset
        out.suspended = suspends
        let pinRowBefore = isPinned && change == nil ? geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit) : nil
        let countBefore = geometry.count
        var tracked = makeTracked(source, snapshot: s, base: base)
        let followsNewest = followsNewestEdge(t, change: change, governing: governing)
        if followsNewest { tracked.viewport = capture(at: offset) }
        if let change = change {
            reexpress(change, &tracked)
            currentLines = change.new
        }
        for op in t.ops {
            applyOp(op, &tracked, base: base, &out)
        }
        writeBack(&tracked, &out)
        if let window = t.window {
            if window != edges { pages.reset() }
            edges = window
        }
        if t.cause == .pageOlder { pages.settle(.older) }
        if t.cause == .pageNewer { pages.settle(.newer) }
        var w: Px
        switch governing {
        case .first:
            w = resolveFirst(&out)
        case .intent:
            w = applyIntents(fresh, &tracked, snapshot: s, base: base, &out)
        case .windowArrived(let id):
            w = startAfterWindow(id, resolution!, &tracked, snapshot: s, base: base, &out)
        case .navigation:
            w = reaim(&tracked, snapshot: s, base: base, &out)
        case .tracking:
            let instant = instantPoint(tracked)
            w = instant.offsetPx
            out.setAnchor(instant.anchor)
        case .held, .pinned, .reading:
            w = resolveByMode(&tracked, &out)
        }
        if let change = change {
            w = afterLines(change, w, &out)
        }
        if tracking == nil && navigation?.isGliding != true {
            w = clampAndTransition(w, &out)
        }
        offset = w
        if isPinned && !edges.containsNewest {
            mode = capture(at: w).map { .reading($0) } ?? .empty
        }
        updateSlack()
        releaseExpansionLock(tracked, &out)
        if !out.anchorSet {
            if case .pinned(let pin) = mode, let before = pinRowBefore, tracking == nil, navigation?.isGliding != true,
               let after = geometry.lastPinTarget(scanLimit: configuration.anchorScanLimit), after.key == before.key,
               after.heightPx == before.heightPx, geometry.count - after.index == countBefore - before.index, pin == .tucked {
                out.setAnchor(screenAnchor(Anchor(key: after.key, pointPx: after.heightPx, line: .top, distancePx: 0), at: w))
            } else {
                out.setAnchor(declaredModeAnchor())
            }
        }
        selectMotion(t, change, offsetBefore: offsetBefore, &out)
        if followsNewest { selectPinFollow(tracked, &out) }
        out.decision.changesGeometry = !t.ops.isEmpty || change != nil || slack != slackBefore
    }

    func rescale(to scale: PixelScale, snapshot s: inout Snapshot) {
        let old = currentLines.scale
        geometry.rescale(from: old, to: scale)
        offset = old.rescale(offset, to: scale)
        slack = old.rescale(slack, to: scale)
        lastPresentedOffset = old.rescale(lastPresentedOffset, to: scale)
        func rescaled(_ a: Anchor) -> Anchor {
            Anchor(key: a.key, pointPx: old.rescale(a.pointPx, to: scale), line: a.line, distancePx: old.rescale(a.distancePx, to: scale))
        }
        switch mode {
        case .reading(let a):
            mode = .reading(rescaled(a))
        case .held(var hold):
            hold.anchor = rescaled(hold.anchor)
            mode = .held(hold)
        case .pinned(let pin):
            mode = .pinned(PinTarget(revealedTrailingPx: old.rescale(pin.revealedTrailingPx, to: scale)))
        case .empty:
            break
        }
        if let lock = softLock { softLock = SoftLock(id: lock.id, anchor: rescaled(lock.anchor)) }
        s.modelOffsetPx = old.rescale(s.modelOffsetPx, to: scale)
        s.presentedOffsetPx = old.rescale(s.presentedOffsetPx, to: scale)
        if let top = s.top {
            s.top = PresentedPoint(key: top.key, pointPx: old.rescale(top.pointPx, to: scale), screenYPx: old.rescale(top.screenYPx, to: scale))
        }
        var lines = currentLines
        lines.viewportPx = old.rescale(lines.viewportPx, to: scale)
        lines.topPx = old.rescale(lines.topPx, to: scale)
        lines.bottomPx = old.rescale(lines.bottomPx, to: scale)
        lines.restGapPx = old.rescale(lines.restGapPx, to: scale)
        lines.topClearancePx = old.rescale(lines.topClearancePx, to: scale)
        lines.scale = scale
        currentLines = lines
    }

    func reexpress(_ change: LinesChange, _ tracked: inout TrackedPoints) {
        let old = currentLines
        let new = change.new
        let shift = change.viewportDelta
        func moved(_ a: Anchor) -> Anchor {
            var copy = a
            copy.distancePx = old.y(a.line) + a.distancePx + shift - new.y(a.line)
            return copy
        }
        tracked.instant = tracked.instant.map(moved)
        tracked.mode = tracked.mode.map(moved)
        tracked.softLock = tracked.softLock.map(moved)
    }

    func afterLines(_ change: LinesChange, _ w: Px, _ out: inout DecisionBuilder) -> Px {
        var result = w
        let lines = currentLines
        if change.pinDelta != 0, isPinned, change.viewportDelta == 0 {
            out.linesMoveContent = true
        }
        guard case .held(var hold) = mode, navigation?.isGliding != true, let hit = geometry.hit(hold.anchor.key) else { return result }
        let isLock: Bool = {
            if case .lock(_, let kind) = hold.reason { return kind.isHard }
            return false
        }()
        let screenTop = hit.topPx - w
        let screenBottom = hit.bottomPx - w
        if case .opening(_, .unread) = hold.reason, change.topDelta > 0, screenTop >= change.old.topPx, screenTop < lines.topPx {
            result = hit.topPx - lines.topPx
            hold.anchor = Anchor(key: hit.key, pointPx: 0, line: .top, distancePx: 0)
            mode = .held(hold)
            out.linesMoveContent = true
            return result
        }
        if change.bottomDelta < 0, !hold.allowsBottomSlack || isLock, screenBottom > lines.bottomPx,
           screenBottom <= change.old.bottomPx + change.viewportDelta + epsilon, hit.heightPx <= lines.readablePx {
            result = hit.bottomPx - lines.bottomPx
            hold.anchor = rebase(hold.anchor, at: result)
            mode = .held(hold)
            out.linesMoveContent = true
            return result
        }
        if change.viewportDelta != 0, !hold.allowsBottomSlack, hit.heightPx <= lines.readablePx,
           !lines.isFullyVisible(screenTop: screenTop, screenBottom: screenBottom) {
            result = screenTop < lines.topPx ? hit.topPx - lines.topPx : hit.bottomPx - lines.bottomPx
            hold.anchor = rebase(hold.anchor, at: result)
            mode = .held(hold)
        }
        return result
    }

    func insertionIndex(_ point: InsertPoint) -> Int {
        switch point {
        case .start: return 0
        case .end: return geometry.count
        case .index(let i): return min(max(i, 0), geometry.count)
        case .after(let key): return geometry.index(of: key).map { $0 + 1 } ?? geometry.count
        case .before(let key): return geometry.index(of: key) ?? 0
        }
    }

    func applyOp(_ op: RowOp, _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        switch op {
        case .insert(let specs, let point):
            guard !specs.isEmpty else { return }
            let rows = specs.contains(where: { geometry.contains($0.key) }) ? specs.filter { !geometry.contains($0.key) } : specs
            guard !rows.isEmpty else { return }
            let index = insertionIndex(point)
            geometry.insert(rows, at: index)
            for row in rows where row.isArrival {
                arrivals.append(row.key)
            }
            if index == 0, case .requested = pages.older { pages.settle(.older) }
            if index == geometry.count - rows.count, !edges.containsNewest, case .requested = pages.newer { pages.settle(.newer) }
        case .delete(let keys):
            for key in keys {
                deleteRow(key, &tracked, base: base, &out)
            }
        case .deleteRun(let first, let count):
            guard count > 0, let start = geometry.index(of: first) else { return }
            var keys: [RowKey] = []
            keys.reserveCapacity(count)
            geometry.forEach(indices: start..<(start + count)) { keys.append($0.key) }
            for key in keys {
                deleteRow(key, &tracked, base: base, &out)
            }
        case .update(let key, let heightPx, let location, let byUser):
            guard let old = geometry.heightPx(of: key) else { return }
            let new = RowSpec.storableHeight(heightPx)
            geometry.setHeight(key, new)
            mapPoints(&tracked, key: key) { a in
                a.pointPx = location.map(pointPx: a.pointPx, oldHeightPx: old, newHeightPx: new)
            }
            if case .held(let hold) = mode, case .lock(_, .expansion) = hold.reason, tracked.mode?.key == key {
                tracked.lockedRowChanged = true
                if byUser { tracked.lockedRowChangedByUser = true }
            }
        case .rename(let key, let newKey):
            guard geometry.rename(key, to: newKey) else { return }
            renameEverywhere(key, to: newKey, &tracked, &out)
        case .regroup(let members, let spec, let location):
            regroup(members, into: spec, location: location, &tracked, &out)
        case .replaceWindow(let rows):
            replaceWindow(rows, &tracked, base: base, &out)
        case .setFlags(let key, let flags):
            geometry.setFlags(key, flags)
        case .move(let key, let point, let order):
            guard let hit = geometry.remove(key) else { return }
            let index = insertionIndex(point)
            geometry.insert([RowSpec(key: hit.key, heightPx: hit.heightPx, flags: hit.flags, order: order ?? hit.order)], at: index)
        }
    }

    func mapPoints(_ tracked: inout TrackedPoints, key: RowKey, _ body: (inout Anchor) -> Void) {
        if var a = tracked.instant, a.key == key {
            body(&a)
            tracked.instant = a
        }
        if var a = tracked.mode, a.key == key {
            body(&a)
            tracked.mode = a
        }
        if var a = tracked.softLock, a.key == key {
            body(&a)
            tracked.softLock = a
        }
        if var a = tracked.viewport, a.key == key {
            body(&a)
            tracked.viewport = a
        }
    }

    func handover(_ anchor: Anchor, from hit: RowHit, to survivor: (key: RowKey, pointPx: Px), base: Px) -> Anchor {
        let top = hit.topPx - base
        let lines = currentLines
        if lines.topPx <= top && top <= lines.bottomPx {
            return Anchor(key: survivor.key, pointPx: survivor.pointPx, line: anchor.line, distancePx: top - lines.y(anchor.line))
        }
        return Anchor(key: survivor.key, pointPx: survivor.pointPx, line: anchor.line, distancePx: anchor.distancePx)
    }

    func deleteRow(_ key: RowKey, _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        guard let hit = geometry.hit(key) else { return }
        let survivor: (key: RowKey, pointPx: Px)?
        if let next = geometry.next(after: hit) {
            survivor = (next.key, 0)
        } else if let previous = geometry.previous(before: hit) {
            survivor = (previous.key, previous.heightPx)
        } else {
            survivor = nil
        }
        if let a = tracked.instant, a.key == key {
            tracked.instant = survivor.map { handover(a, from: hit, to: $0, base: base) }
            tracked.instantHandedOver = true
            tracked.handedOver = true
        }
        if let a = tracked.mode, a.key == key {
            tracked.mode = survivor.map { handover(a, from: hit, to: $0, base: base) }
            tracked.modeHandedOver = true
            tracked.handedOver = true
        }
        if let a = tracked.softLock, a.key == key {
            tracked.softLock = nil
        }
        if tracked.viewport?.key == key {
            tracked.viewport = nil
        }
        if tracked.navigationKey == key {
            tracked.navigationKey = survivor?.key
            tracked.navigationLost = true
        }
        if tracked.pinNewestKey == key {
            tracked.pinNewestKey = nil
        }
        var output = HighlightOutput()
        highlight.deleted(key, into: &output)
        out.merge(output)
        geometry.remove(key)
    }

    func renameEverywhere(_ key: RowKey, to newKey: RowKey, _ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) {
        mapPoints(&tracked, key: key) { $0.key = newKey }
        if tracked.navigationKey == key { tracked.navigationKey = newKey }
        if tracked.pinNewestKey == key { tracked.pinNewestKey = newKey }
        if var t = tracking, t.pinnedNewestKey == key {
            t.pinnedNewestKey = newKey
            tracking = t
        }
        for i in arrivals.indices where arrivals[i] == key {
            arrivals[i] = newKey
        }
        hiddenArrivals.rename(key, to: newKey)
        stack.rename(key, to: newKey)
        var output = HighlightOutput()
        highlight.renamed(key, to: newKey, into: &output)
        out.merge(output)
    }

    func regroup(_ members: [RowKey], into spec: RowSpec, location: ChangeLocation, _ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) {
        var hits: [RowHit] = []
        hits.reserveCapacity(members.count)
        for key in members {
            if let hit = geometry.hit(key) { hits.append(hit) }
        }
        guard let first = hits.min(by: { $0.index < $1.index }) else { return }
        let runHeight = hits.reduce(Px(0)) { $0 + $1.heightPx }
        for hit in hits {
            mapPoints(&tracked, key: hit.key) { a in
                a.pointPx = location.mapIntoRegroup(memberOffsetPx: hit.topPx - first.topPx, pointPx: a.pointPx, runHeightPx: runHeight,
                                                    newHeightPx: spec.heightPx)
                a.key = spec.key
            }
        }
        for hit in hits.sorted(by: { $0.index > $1.index }) {
            geometry.remove(hit.key)
        }
        geometry.insert([spec], at: first.index)
        for hit in hits where hit.key != spec.key {
            if tracked.navigationKey == hit.key { tracked.navigationKey = spec.key }
            if tracked.pinNewestKey == hit.key { tracked.pinNewestKey = spec.key }
            if var t = tracking, t.pinnedNewestKey == hit.key {
                t.pinnedNewestKey = spec.key
                tracking = t
            }
            for i in arrivals.indices where arrivals[i] == hit.key {
                arrivals[i] = spec.key
            }
            hiddenArrivals.rename(hit.key, to: spec.key)
            stack.rename(hit.key, to: spec.key)
            var output = HighlightOutput()
            highlight.renamed(hit.key, to: spec.key, into: &output)
            out.merge(output)
        }
    }

    func replaceWindow(_ rows: [RowSpec], _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        var heights: [RowKey: Px] = [:]
        heights.reserveCapacity(rows.count)
        for row in rows {
            heights[row.key] = row.heightPx
        }
        func survivor(for order: HistoryOrder) -> (key: RowKey, pointPx: Px)? {
            guard !rows.isEmpty else { return nil }
            var low = 0
            var high = rows.count
            while low < high {
                let mid = (low + high) / 2
                if rows[mid].order < order { low = mid + 1 } else { high = mid }
            }
            if low < rows.count { return (rows[low].key, 0) }
            return (rows[rows.count - 1].key, rows[rows.count - 1].heightPx)
        }
        func carry(_ anchor: Anchor?, handedOver: inout Bool) -> Anchor? {
            guard var a = anchor, let hit = geometry.hit(a.key) else { return anchor }
            if let height = heights[a.key] {
                if height != hit.heightPx {
                    a.pointPx = ChangeLocation.whole.map(pointPx: a.pointPx, oldHeightPx: hit.heightPx, newHeightPx: height)
                }
                return a
            }
            handedOver = true
            return survivor(for: hit.order).map { handover(a, from: hit, to: $0, base: base) }
        }
        var instantGone = false
        var modeGone = false
        var softGone = false
        tracked.instant = carry(tracked.instant, handedOver: &instantGone)
        tracked.mode = carry(tracked.mode, handedOver: &modeGone)
        tracked.softLock = carry(tracked.softLock, handedOver: &softGone)
        if softGone { tracked.softLock = nil }
        tracked.viewport = nil
        if instantGone {
            tracked.instantHandedOver = true
            tracked.handedOver = true
        }
        if modeGone {
            tracked.modeHandedOver = true
            tracked.handedOver = true
        }
        if let key = tracked.navigationKey, heights[key] == nil {
            tracked.navigationKey = geometry.order(of: key).flatMap { survivor(for: $0)?.key }
            tracked.navigationLost = true
        }
        if let key = tracked.pinNewestKey, heights[key] == nil {
            tracked.pinNewestKey = nil
        }
        if let live = highlight.live, heights[live.key] == nil, geometry.contains(live.key) {
            var output = HighlightOutput()
            highlight.deleted(live.key, into: &output)
            out.merge(output)
        }
        geometry.replaceAll(rows)
    }

    func writeBack(_ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) {
        if geometry.count == 0 {
            if case .held(let hold) = mode {
                out.release(.heldRowDeleted)
                if case .lock(let id, _) = hold.reason { cancelLockTimers(id, into: &out) }
            }
            if case .empty = mode {} else { mode = .empty }
            softLock = nil
            return
        }
        switch mode {
        case .reading:
            if let a = tracked.mode { mode = .reading(a) }
        case .held(var hold):
            if tracked.modeHandedOver {
                out.release(.heldRowDeleted)
                if case .lock(let id, _) = hold.reason {
                    cancelLockTimers(id, into: &out)
                    lockStreaming = false
                }
                mode = (tracked.mode ?? capture(at: offset)).map { .reading($0) } ?? .empty
            } else if let a = tracked.mode {
                hold.anchor = a
                mode = .held(hold)
            }
        case .pinned, .empty:
            break
        }
        if let lock = softLock {
            if let a = tracked.softLock { softLock = SoftLock(id: lock.id, anchor: a) } else { softLock = nil }
        }
        if var t = tracking, t.pinnedNewestKey != tracked.pinNewestKey {
            t.pinnedNewestKey = tracked.pinNewestKey
            tracking = t
        }
    }

    func releaseExpansionLock(_ tracked: TrackedPoints, _ out: inout DecisionBuilder) {
        guard case .held(let hold) = mode, case .lock(let id, .expansion) = hold.reason else { return }
        if lockStreaming {
            if tracked.lockedRowChanged {
                out.timer(TimerRequest(kind: .expansionStreamIdle(id), at: out.now.adding(configuration.expansionStreamIdle)))
            }
            return
        }
        guard tracked.lockedRowChangedByUser else { return }
        if !out.anchorSet { out.setAnchor(screenAnchor(hold.anchor, at: offset)) }
        cancelLockTimers(id, into: &out)
        out.release(.expansionApplied)
        setMode(restingMode(at: offset))
    }

    func followsNewestEdge(_ t: PositionTransaction, change: LinesChange?, governing: Governing) -> Bool {
        guard visible, change == nil, t.cause == .history, t.animation != .instant, tracking == nil, navigation == nil,
              configuration.motion != .reduced, geometry.count > 0 else { return false }
        switch governing {
        case .pinned:
            return isPinned
        case .held:
            return isHeldPrompt
        default:
            return false
        }
    }

    func selectPinFollow(_ tracked: TrackedPoints, _ out: inout DecisionBuilder) {
        guard case .animated(let curve) = out.decision.motion, isPinned, tracking == nil, navigation == nil, !arrivals.isEmpty,
              let anchor = tracked.viewport, let solved = solve(anchor), let hit = geometry.hit(anchor.key) else { return }
        let from = max(solved, oldestEdgeOffset)
        guard offset - from > epsilon, offset - from < currentLines.viewportPx else { return }
        let held = ScreenAnchor(key: anchor.key, index: hit.index, pointPx: anchor.pointPx, screenYPx: hit.topPx + anchor.pointPx - from)
        out.decision.pinFollow = PinFollow(fromOffsetPx: from, held: held, curve: curve)
    }
}
