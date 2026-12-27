extension PositionEngine {
    func applyTransaction(_ t: PositionTransaction, snapshot s: inout Snapshot, into out: inout DecisionBuilder) {
        let offsetBefore = offset
        let slackBefore = slack
        var change: LinesChange?
        if let newLines = t.lines, newLines != currentLines {
            let scaleChanged = newLines.scale != currentLines.scale
            if scaleChanged { rescale(to: newLines.scale, snapshot: &s) }
            change = LinesChange(old: currentLines, new: newLines, curve: t.linesCurve, scaleChanged: scaleChanged)
        }
        if case .held(let hold) = mode, !hold.allowsBottomSlack, let change, change.new.pinLinePx < change.old.pinLinePx, case .pinned(let pin) = restingMode(at: offset) {
            out.release(.yieldAtNewestEdge)
            mode = .pinned(pin)
        }
        let fresh = ledger.admit(t.intents)
        if !fresh.isEmpty || isPinned || offset != oldestEdgeOffset { shortOfStart = 0 }
        out.decision.appliedIntents = fresh.map { $0.id }
        let resolution = navigation.flatMap { nav in nav.isAwaiting ? t.resolutions.first { $0.intentId == nav.id } : nil }
        out.resolution = resolution
        let wasGliding = navigation?.isGliding == true
        let (governing, source) = governingPlan(fresh: fresh, resolution: resolution)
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
        applyOps(t.ops, &tracked, base: base, &out)
        writeBack(tracked, &out)
        if let window = t.window {
            if window != edges { pages = PageRequests() }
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
        case .windowArrived:
            w = startAfterWindow(resolution!, tracked, snapshot: s, base: base, &out)
        case .navigation:
            w = reaim(tracked, snapshot: s, &out)
        case .tracking:
            let instant = instantPoint(tracked)
            w = instant.offsetPx
            out.setAnchor(instant.anchor)
        case .held, .pinned, .reading:
            w = resolveByMode(&out)
        }
        if let change = change {
            w = afterLines(change, w, &out)
            if shortOfStart > 0 { w -= shortOfStart; rebaseModeAnchor(at: w) }
            shortOfStart = isPinned ? 0 : max(0, oldestEdgeOffset - w)
        }
        if tracking == nil && navigation?.isGliding != true {
            w = clampAndTransition(w, &out)
        }
        offset = w
        if isPinned && !edges.containsNewest {
            mode = .readingOrEmpty(capture(at: w))
        }
        updateSlack()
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
        navigation?.rescale(from: old, to: scale)
        offset = old.rescale(offset, to: scale)
        (slack, shortOfStart) = (old.rescale(slack, to: scale), old.rescale(shortOfStart, to: scale))
        func rescaled(_ a: Anchor) -> Anchor {
            Anchor(key: a.key, pointPx: old.rescale(a.pointPx, to: scale), line: a.line, distancePx: old.rescale(a.distancePx, to: scale))
        }
        if case .pinned(let pin) = mode {
            mode = .pinned(PinTarget(revealedTrailingPx: old.rescale(pin.revealedTrailingPx, to: scale)))
        } else {
            mode = mode.mappingAnchor(rescaled)
        }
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
    }

    func afterLines(_ change: LinesChange, _ w: Px, _ out: inout DecisionBuilder) -> Px {
        let lines = currentLines
        if change.pinDelta != 0, isPinned, change.viewportDelta == 0 {
            out.linesMoveContent = true
        }
        if case .reading(let anchor) = mode, change.viewportDelta < 0, navigation?.isGliding != true, let hit = geometry.hit(anchor.key), hit.bottomPx - w <= lines.topPx {
            mode = capture(at: w).map { .reading($0) } ?? mode
        }
        guard case .held(var hold) = mode, navigation?.isGliding != true, let hit = geometry.hit(hold.anchor.key) else { return w }
        let screenTop = hit.topPx - w
        let screenBottom = hit.bottomPx - w
        if case .opening(_, .unread) = hold.reason, change.topDelta > 0, screenTop >= change.old.topPx, screenTop < lines.topPx {
            hold.anchor = Anchor(key: hit.key, pointPx: 0, line: .top, distancePx: 0)
            mode = .held(hold)
            out.linesMoveContent = true
            return hit.topPx - lines.topPx
        }
        guard !hold.allowsBottomSlack, hit.heightPx <= lines.readablePx else { return w }
        let result: Px
        if change.bottomDelta < 0, screenBottom > lines.bottomPx, screenBottom <= change.old.bottomPx + change.viewportDelta + epsilon {
            result = hit.bottomPx - lines.bottomPx
            out.linesMoveContent = true
        } else if change.viewportDelta != 0, !lines.isFullyVisible(screenTop: screenTop, screenBottom: screenBottom) {
            result = screenTop < lines.topPx ? hit.topPx - lines.topPx : hit.bottomPx - lines.bottomPx
        } else {
            return w
        }
        hold.anchor = rebase(hold.anchor, at: result)
        mode = .held(hold)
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

    func applyOps(_ ops: [RowOp], _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        for op in ops {
            switch op {
            case .insert(let specs, let point):
                guard !specs.isEmpty else { continue }
                let index = insertionIndex(point)
                let added = geometry.insert(specs, at: index) { row in
                    if row.isArrival { arrivals.append(row.key) }
                }
                guard added > 0 else { continue }
                let appended = index == geometry.count - added
                if index == 0, pages.olderRequested { pages.settle(.older) }
                if appended, !edges.containsNewest, pages.newerRequested { pages.settle(.newer) }
            case .delete(let keys):
                var i = 0
                while i < keys.count {
                    guard let first = geometry.hit(keys[i]) else { i += 1; continue }
                    let removed = deleteRun(from: first, limit: keys.count - i, &tracked, base: base, &out) { offset, key in
                        keys[i + offset] == key
                    }
                    i += removed
                }
                removeDeletedArrivals(singleDeletion: keys.count == 1 ? keys[0] : nil)
            case .update(let key, let heightPx, let location, _):
                guard let (old, new) = geometry.replaceHeight(key, heightPx) else { continue }
                let tookPlace = location == .start && (tracked.modeHandedOver || tracked.instantHandedOver)
                mapPoints(&tracked, key: key) { a in
                    if tookPlace, a.pointPx == 0 { return }
                    if location == .start { a.distancePx += max(0, old - new - a.pointPx) }
                    a.pointPx = location.map(pointPx: a.pointPx, oldHeightPx: old, newHeightPx: new)
                }
            case .rename(let key, let newKey):
                guard geometry.rename(key, to: newKey) else { continue }
                mapPoints(&tracked, key: key) { $0.key = newKey }
                renameRowReferences(key, to: newKey, &tracked, &out)
            case .regroup(let members, let spec, let location):
                regroup(members, into: spec, location: location, &tracked, &out)
            case .replaceWindow(let rows):
                replaceWindow(rows, &tracked, base: base, &out)
            case .setFlags(let key, let flags):
                geometry.setFlags(key, flags)
            case .move(let key, let point, let order):
                guard let hit = geometry.remove(key) else { continue }
                let index = insertionIndex(point)
                geometry.insert([RowSpec(key: hit.key, heightPx: hit.heightPx, flags: hit.flags, order: order ?? hit.order)], at: index)
            }
        }
    }

    private func removeDeletedArrivals(singleDeletion: RowKey? = nil) {
        guard !arrivals.isEmpty else { return }
        arrivals.removeAll { key in singleDeletion.map { $0 == key } ?? !geometry.contains(key) }
    }

    func mapPoints(_ tracked: inout TrackedPoints, key: RowKey, _ body: (inout Anchor) -> Void) {
        tracked.mapAnchors { anchor in
            guard anchor.key == key else { return anchor }
            var mapped = anchor
            body(&mapped)
            return mapped
        }
    }

    func handover(_ anchor: Anchor, from hit: RowHit, to survivor: (key: RowKey, pointPx: Px), base: Px) -> Anchor {
        let top = hit.topPx - base
        let lines = currentLines
        let distance = lines.topPx <= top && top <= lines.bottomPx ? top - lines.y(anchor.line) : anchor.distancePx
        return Anchor(key: survivor.key, pointPx: survivor.pointPx, line: anchor.line, distancePx: distance)
    }

    private func deleteRun(from first: RowHit, limit: Int, _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder,
                           matches: (Int, RowKey) -> Bool) -> Int {
        var count = 0
        geometry.walkKeys(from: first) { key, next in
            count += 1
            trackDeletion(key, at: first, next: next, &tracked, base: base, &out)
            guard count < limit, let next else { return false }
            return matches(count, next)
        }
        if count == 1 {
            geometry.removeSingle(first.key)
        } else {
            geometry.removeRange(first.index..<(first.index + count))
        }
        return count
    }

    private func trackDeletion(_ key: RowKey, at hit: RowHit, next: RowKey?, _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        let survivor: (key: RowKey, pointPx: Px)?
        if let next {
            survivor = (next, 0)
        } else if let previous = geometry.previous(before: hit) {
            survivor = (previous.key, previous.heightPx)
        } else {
            survivor = nil
        }
        if let a = tracked.instant, a.key == key {
            tracked.instant = survivor.map { handover(a, from: hit, to: $0, base: base) }
            tracked.instantHandedOver = true
        }
        if let a = tracked.mode, a.key == key {
            tracked.mode = survivor.map { handover(a, from: hit, to: $0, base: base) }
            tracked.modeHandedOver = true
        }
        if tracked.viewport?.key == key { tracked.viewport = nil }
        if tracked.navigationKey == key {
            tracked.navigationKey = survivor?.key
            tracked.navigationLost = true
        }
        if tracked.pinNewestKey == key { tracked.pinNewestKey = nil }
        if highlight.live?.key == key || !highlight.fading.isEmpty {
            highlight.deleted(key, into: &out.decision)
        }
    }

    private func renameRowReferences(_ key: RowKey, to newKey: RowKey, _ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) {
        if tracked.navigationKey == key { tracked.navigationKey = newKey }
        if tracked.pinNewestKey == key { tracked.pinNewestKey = newKey }
        if var t = tracking, t.pinnedNewestKey == key {
            t.pinnedNewestKey = newKey
            tracking = t
        }
        for i in arrivals.indices where arrivals[i] == key {
            arrivals[i] = newKey
        }
        highlight.renamed(key, to: newKey, into: &out.decision)
    }

    func regroup(_ members: [RowKey], into spec: RowSpec, location: ChangeLocation, _ tracked: inout TrackedPoints, _ out: inout DecisionBuilder) {
        var hits: [RowHit] = []
        hits.reserveCapacity(members.count)
        for key in members {
            if let hit = geometry.hit(key) { hits.append(hit) }
        }
        guard let first = hits.min(by: { $0.index < $1.index }) else { return }
        let runHeight = hits.reduce(Px(0)) { $0 + $1.heightPx }
        tracked.mapAnchors { anchor in
            guard let hit = hits.first(where: { $0.key == anchor.key }) else { return anchor }
            let point = location.mapIntoRegroup(memberOffsetPx: hit.topPx - first.topPx, pointPx: anchor.pointPx,
                                               runHeightPx: runHeight, newHeightPx: spec.heightPx)
            return Anchor(key: spec.key, pointPx: point, line: anchor.line, distancePx: anchor.distancePx)
        }
        for hit in hits {
            geometry.removeSingle(hit.key)
        }
        geometry.insert([spec], at: first.index)
        for hit in hits where hit.key != spec.key {
            renameRowReferences(hit.key, to: spec.key, &tracked, &out)
        }
    }

    func replaceWindow(_ rows: [RowSpec], _ tracked: inout TrackedPoints, base: Px, _ out: inout DecisionBuilder) {
        let instantHit = tracked.instant.flatMap { geometry.hit($0.key) }
        let modeHit = tracked.mode.flatMap { geometry.hit($0.key) }
        let navigationOrder = tracked.navigationKey.flatMap { geometry.order(of: $0) }
        let highlighted = highlight.live.flatMap { geometry.contains($0.key) ? $0.key : nil }
        geometry.replaceAll(rows)
        removeDeletedArrivals()

        func survivor(for order: HistoryOrder) -> (key: RowKey, pointPx: Px)? {
            guard !rows.isEmpty else { return nil }
            if geometry.count != rows.count {
                if let next = geometry.lowerBound(order: order) { return (next.key, 0) }
                return geometry.last().map { ($0.key, $0.heightPx) }
            }
            var low = 0
            var high = rows.count
            while low < high {
                let mid = (low + high) / 2
                if rows[mid].order < order { low = mid + 1 } else { high = mid }
            }
            if low < rows.count { return (rows[low].key, 0) }
            return (rows[rows.count - 1].key, rows[rows.count - 1].heightPx)
        }
        func carry(_ anchor: Anchor?, from hit: RowHit?, handedOver: inout Bool) -> Anchor? {
            guard var a = anchor, let hit else { return anchor }
            if let height = geometry.heightPx(of: a.key) {
                if height != hit.heightPx {
                    a.pointPx = ChangeLocation.whole.map(pointPx: a.pointPx, oldHeightPx: hit.heightPx, newHeightPx: height)
                }
                return a
            }
            handedOver = true
            return survivor(for: hit.order).map { handover(a, from: hit, to: $0, base: base) }
        }
        tracked.instant = carry(tracked.instant, from: instantHit, handedOver: &tracked.instantHandedOver)
        tracked.mode = carry(tracked.mode, from: modeHit, handedOver: &tracked.modeHandedOver)
        tracked.viewport = nil
        if let key = tracked.navigationKey, !geometry.contains(key) {
            tracked.navigationKey = navigationOrder.flatMap { survivor(for: $0)?.key }
            tracked.navigationLost = true
        }
        if let key = tracked.pinNewestKey, !geometry.contains(key) { tracked.pinNewestKey = nil }
        if let highlighted, !geometry.contains(highlighted) {
            highlight.deleted(highlighted, into: &out.decision)
        }
        for record in highlight.fading where !geometry.contains(record.key) && record.key != highlight.live?.key {
            highlight.deleted(record.key, into: &out.decision)
        }
    }

    func writeBack(_ tracked: TrackedPoints, _ out: inout DecisionBuilder) {
        if geometry.count == 0 {
            if case .held = mode { out.release(.heldRowDeleted) }
            mode = .empty
            return
        }
        switch mode {
        case .reading:
            if let a = tracked.mode { mode = .reading(a) }
        case .held(var hold):
            if tracked.modeHandedOver {
                out.release(.heldRowDeleted)
                mode = .readingOrEmpty(tracked.mode ?? capture(at: offset))
            } else if let a = tracked.mode {
                hold.anchor = a
                mode = .held(hold)
            }
        case .pinned, .empty:
            break
        }
        if var t = tracking, t.pinnedNewestKey != tracked.pinNewestKey {
            t.pinnedNewestKey = tracked.pinNewestKey
            tracking = t
        }
    }

    func followsNewestEdge(_ t: PositionTransaction, change: LinesChange?, governing: Governing) -> Bool {
        guard visible, change == nil, t.cause == .history, t.animation != .instant, tracking == nil, navigation == nil,
              configuration.motion != .reduced, geometry.count > 0 else { return false }
        return governing == .pinned ? isPinned : (governing == .held && isHeldPrompt)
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
