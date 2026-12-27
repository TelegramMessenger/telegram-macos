import TelegramRust

public final class PositionEngine {
    private let box: PositionBox
    public internal(set) var configuration: PositionConfiguration
    private var currentLines: Lines
    private var offset: Px = 0
    private var count = 0
    private var currentSummary: ModeSummary = .empty
    private var inputBuffer: [UInt64] = []
    private var outputBuffer = [UInt64](repeating: 0, count: 32)
    private var queryInput = [UInt64](repeating: 0, count: 5)
    private var queryOutput = [UInt64](repeating: 0, count: 25)

    public init(lines: Lines, configuration: PositionConfiguration = PositionConfiguration(), expectedRows: Int = 512) {
        self.configuration = configuration
        self.currentLines = lines
        inputBuffer.reserveCapacity(256)
        var words: [UInt64] = []
        words.reserveCapacity(32)
        PositionCodec.appendLines(lines, to: &words)
        PositionCodec.appendCurve(configuration.navigationCurve, to: &words)
        PositionCodec.appendCurve(configuration.rowCurve, to: &words)
        PositionCodec.appendCurve(configuration.settleCurve, to: &words)
        let flags = (configuration.motion == .reduced ? UInt64(1) : 0) | (configuration.recordsFirstKey ? 2 : 0)
        words.append(flags)
        words.append(configuration.resumeMinimum.bitPattern)
        words.append(configuration.highlightDuration.bitPattern)
        words.append(configuration.supersedeFade.bitPattern)
        words.append(configuration.interruptedVisiblePoints.bitPattern)
        words.append(UInt64(bitPattern: configuration.pageAheadViewports))
        words.append(configuration.progressDelay.bitPattern)
        words.append(UInt64(max(0, configuration.anchorScanLimit)))
        words.append(UInt64(max(0, expectedRows)))
        self.box = PositionBox(telegram_chat_position_open(0, words, words.count * 8))
    }

    var geometry: RowGeometry {
        RowGeometry(box: PositionBox(telegram_chat_position_geometry(box.id, [UInt64(2)], 8)))
    }

    public func mintIntentId() -> IntentId {
        queryInput[0] = 0
        _ = telegram_chat_position_engine_query(box.id, queryInput, 8, &queryOutput, 8)
        return IntentId(raw: queryOutput[0])
    }

    public var summary: ModeSummary { currentSummary }
    public var offsetPx: Px { offset }
    public var lines: Lines { currentLines }
    public var rowCount: Int { count }

    public func topPx(of key: RowKey) -> Px? {
        queryInput[0] = 1
        queryInput[1] = UInt64(bitPattern: key.raw)
        guard telegram_chat_position_engine_query(box.id, queryInput, 16, &queryOutput, 16) == TELEGRAM_RUST_DONE, queryOutput[0] != 0 else { return nil }
        return Int64(bitPattern: queryOutput[1])
    }

    public func key(atScreenY y: Px) -> RowKey? {
        queryInput[0] = 2
        queryInput[1] = UInt64(bitPattern: y)
        guard telegram_chat_position_engine_query(box.id, queryInput, 16, &queryOutput, 16) == TELEGRAM_RUST_DONE, queryOutput[0] != 0 else { return nil }
        return RowKey(Int64(bitPattern: queryOutput[1]))
    }

    public func firstRow(inScreenRange range: Range<Px>, where accepts: (RowHit) -> Bool) -> RowHit? {
        guard !range.isEmpty else { return nil }
        var hasCursor: UInt64 = 0
        var cursorKey: UInt64 = 0
        let batch = 4
        queryInput[0] = 3
        queryInput[1] = UInt64(bitPattern: range.lowerBound)
        queryInput[2] = UInt64(bitPattern: range.upperBound)
        while true {
            queryInput[3] = hasCursor
            queryInput[4] = cursorKey
            guard telegram_chat_position_engine_query(box.id, queryInput, 40, &queryOutput, queryOutput.count * 8) == TELEGRAM_RUST_DONE else { return nil }
            let fetched = Int(queryOutput[0])
            guard fetched > 0 else { return nil }
            for i in 0..<fetched {
                let hit = PositionCodec.decodeHit(queryOutput, at: 1 + i * 6)
                if accepts(hit) { return hit }
                if i == fetched - 1 {
                    cursorKey = UInt64(bitPattern: hit.key.raw)
                }
            }
            if fetched < batch { return nil }
            hasCursor = 1
        }
    }

    public func apply(_ transaction: PositionTransaction, snapshot s: Snapshot) -> Decision {
        inputBuffer.removeAll(keepingCapacity: true)
        PositionCodec.appendSnapshot(s, to: &inputBuffer)
        PositionCodec.appendTransaction(transaction, to: &inputBuffer)
        guard telegram_chat_position_apply(box.id, inputBuffer, inputBuffer.count * 8, &outputBuffer, outputBuffer.count * 8) == TELEGRAM_RUST_DONE else {
            return unanswered()
        }
        return readDecision()
    }

    public func handle(_ event: PositionEvent, snapshot s: Snapshot) -> Decision {
        inputBuffer.removeAll(keepingCapacity: true)
        PositionCodec.appendSnapshot(s, to: &inputBuffer)
        PositionCodec.appendEvent(event, to: &inputBuffer)
        guard telegram_chat_position_handle(box.id, inputBuffer, inputBuffer.count * 8, &outputBuffer, outputBuffer.count * 8) == TELEGRAM_RUST_DONE else {
            return unanswered()
        }
        return readDecision()
    }

    private func unanswered() -> Decision {
        assertionFailure("chat-position gave no answer")
        return Decision(sequence: 0, offsetPx: offset, mode: currentSummary)
    }

    private func readDecision() -> Decision {
        let needed = Int(outputBuffer[0])
        if needed <= outputBuffer.count - 1 {
            return decodeAndCache(outputBuffer, start: 1)
        }
        var full = [UInt64](repeating: 0, count: needed)
        let none: [UInt8] = []
        guard telegram_chat_position_take(box.id, none, 0, &full, full.count * 8) == TELEGRAM_RUST_DONE else {
            return unanswered()
        }
        return decodeAndCache(full, start: 0)
    }

    private func decodeAndCache(_ words: [UInt64], start: Int) -> Decision {
        var cursor = start
        let decoded = PositionCodec.decodeDecision(words, cursor: &cursor)
        count = decoded.rowCount
        offset = decoded.decision.offsetPx
        currentSummary = decoded.decision.mode
        configuration.motion = decoded.motionPolicy
        if let lines = decoded.lines {
            currentLines = lines
        }
        return decoded.decision
    }
}

enum PositionCodec {
    @inline(__always)
    static func appendLines(_ lines: Lines, to w: inout [UInt64]) {
        w.append(UInt64(bitPattern: lines.viewportPx))
        w.append(UInt64(bitPattern: lines.topPx))
        w.append(UInt64(bitPattern: lines.bottomPx))
        w.append(UInt64(bitPattern: lines.restGapPx))
        w.append(UInt64(bitPattern: lines.topClearancePx))
        w.append(UInt64(bitPattern: lines.scale.factor))
    }

    static func appendCurve(_ curve: MotionCurve, to w: inout [UInt64]) {
        switch curve {
        case .easeOut(let d):
            w.append(0)
            w.append(d.bitPattern)
        case .bezier(let x1, let y1, let x2, let y2, let d):
            w.append(1)
            w.append(x1.bitPattern)
            w.append(y1.bitPattern)
            w.append(x2.bitPattern)
            w.append(y2.bitPattern)
            w.append(d.bitPattern)
        case .spring(let m, let s, let damp, let d, let delay):
            w.append(2)
            w.append(m.bitPattern)
            w.append(s.bitPattern)
            w.append(damp.bitPattern)
            w.append(d.bitPattern)
            w.append(delay.bitPattern)
        }
    }

    @inline(__always)
    static func appendRowSpec(_ spec: RowSpec, to w: inout [UInt64]) {
        w.append(UInt64(bitPattern: spec.key.raw))
        w.append(UInt64(bitPattern: spec.heightPx))
        w.append(UInt64(bitPattern: spec.order.major))
        let packed = UInt64(UInt32(bitPattern: spec.order.minor))
            | (UInt64(spec.flags.rawValue) << 32)
            | (spec.isArrival ? (1 << 40) : 0)
        w.append(packed)
    }

    static func appendLocation(_ location: ChangeLocation, to w: inout [UInt64]) {
        switch location {
        case .end: w.append(0)
        case .start: w.append(1)
        case .at(let y): w.append(2); w.append(UInt64(bitPattern: y))
        case .whole: w.append(3)
        case .reflow: w.append(4)
        }
    }

    static func appendInsertPoint(_ point: InsertPoint, to w: inout [UInt64]) {
        switch point {
        case .start: w.append(0)
        case .end: w.append(1)
        case .index(let i): w.append(2); w.append(UInt64(bitPattern: Int64(i)))
        case .after(let k): w.append(3); w.append(UInt64(bitPattern: k.raw))
        case .before(let k): w.append(4); w.append(UInt64(bitPattern: k.raw))
        }
    }

    static func appendAnchor(_ anchor: Anchor, to w: inout [UInt64]) {
        w.append(UInt64(bitPattern: anchor.key.raw))
        w.append(UInt64(bitPattern: anchor.pointPx))
        w.append(UInt64(anchor.line.rawValue))
        w.append(UInt64(bitPattern: anchor.distancePx))
    }

    static func appendPlacement(_ placement: Placement, to w: inout [UInt64]) {
        switch placement {
        case .newestEdge: w.append(0)
        case .oldestEdge: w.append(1)
        case .top(let k, let gap): w.append(2); w.append(UInt64(bitPattern: k.raw)); w.append(UInt64(bitPattern: gap))
        case .bottom(let k, let gap): w.append(3); w.append(UInt64(bitPattern: k.raw)); w.append(UInt64(bitPattern: gap))
        case .center(let k): w.append(4); w.append(UInt64(bitPattern: k.raw))
        case .rect(let k, let r): w.append(5); w.append(UInt64(bitPattern: k.raw)); w.append(UInt64(bitPattern: r.minPx)); w.append(UInt64(bitPattern: r.maxPx))
        case .minimalVisible(let k): w.append(6); w.append(UInt64(bitPattern: k.raw))
        case .keep(let k): w.append(7); w.append(UInt64(bitPattern: k.raw))
        }
    }

    static func appendPlacementFrame(_ frame: PlacementFrame, to w: inout [UInt64]) {
        appendLines(frame.lines, to: &w)
        w.append(UInt64(bitPattern: frame.offsetPx))
        w.append(UInt64(bitPattern: frame.bottomSlackPx))
        w.append(UInt64(bitPattern: frame.pin.revealedTrailingPx))
        w.append(UInt64(max(0, frame.scanLimit)))
    }

    static func appendSnapshot(_ s: Snapshot, to w: inout [UInt64]) {
        w.append(s.time.seconds.bitPattern)
        w.append(UInt64(bitPattern: s.modelOffsetPx))
        w.append(UInt64(bitPattern: s.presentedOffsetPx))
        let flags: UInt64 = (s.isVisible ? 1 : 0) | (s.top != nil ? 2 : 0)
        w.append(flags)
        if let top = s.top {
            w.append(UInt64(bitPattern: top.key.raw))
            w.append(UInt64(bitPattern: top.pointPx))
            w.append(UInt64(bitPattern: top.screenYPx))
        }
    }

    static func appendTransaction(_ tx: PositionTransaction, to w: inout [UInt64]) {
        var header = UInt64(tx.cause.rawValue)
        switch tx.animation {
        case .structural: break
        case .instant: header |= 1 << 8
        case .curve: header |= 2 << 8
        }
        if let window = tx.window {
            header |= 1 << 10
            if window.containsOldest { header |= 1 << 11 }
            if window.containsNewest { header |= 1 << 12 }
        }
        if tx.lines != nil { header |= 1 << 13 }
        if tx.linesCurve != nil { header |= 1 << 14 }
        w.append(header)
        w.append(UInt64(tx.ops.count))
        w.append(UInt64(tx.intents.count))
        w.append(UInt64(tx.resolutions.count))
        if case .curve(let curve) = tx.animation { appendCurve(curve, to: &w) }
        if let lines = tx.lines { appendLines(lines, to: &w) }
        if let linesCurve = tx.linesCurve { appendCurve(linesCurve, to: &w) }
        for op in tx.ops {
            switch op {
            case .insert(let rows, let at):
                w.append(0)
                appendInsertPoint(at, to: &w)
                w.append(UInt64(rows.count))
                for row in rows { appendRowSpec(row, to: &w) }
            case .delete(let keys):
                w.append(1)
                w.append(UInt64(keys.count))
                for k in keys { w.append(UInt64(bitPattern: k.raw)) }
            case .update(let key, let height, let location, let byUser):
                w.append(2 | (byUser ? (1 << 8) : 0))
                w.append(UInt64(bitPattern: key.raw))
                w.append(UInt64(bitPattern: height))
                appendLocation(location, to: &w)
            case .rename(let key, let to):
                w.append(3)
                w.append(UInt64(bitPattern: key.raw))
                w.append(UInt64(bitPattern: to.raw))
            case .regroup(let members, let into, let location):
                w.append(4)
                w.append(UInt64(members.count))
                for k in members { w.append(UInt64(bitPattern: k.raw)) }
                appendRowSpec(into, to: &w)
                appendLocation(location, to: &w)
            case .replaceWindow(let rows):
                w.append(5)
                w.append(UInt64(rows.count))
                for row in rows { appendRowSpec(row, to: &w) }
            case .setFlags(let key, let flags):
                w.append(6)
                w.append(UInt64(bitPattern: key.raw))
                w.append(UInt64(flags.rawValue))
            case .move(let key, let point, let order):
                w.append(7 | (order != nil ? (1 << 8) : 0))
                w.append(UInt64(bitPattern: key.raw))
                appendInsertPoint(point, to: &w)
                if let order {
                    w.append(UInt64(bitPattern: order.major))
                    w.append(UInt64(bitPattern: Int64(order.minor)))
                }
            }
        }
        for intent in tx.intents {
            w.append(intent.id.raw)
            switch intent.kind {
            case .open(let opening):
                w.append(0)
                let hlBit: UInt64 = opening.highlight != nil ? (1 << 9) : 0
                switch opening.placement {
                case .newest: w.append(0 | hlBit)
                case .unread(let divider): w.append(1 | hlBit); w.append(UInt64(bitPattern: divider.raw))
                case .saved(let key, let dist, let order):
                    w.append(2 | hlBit)
                    w.append(UInt64(bitPattern: key.raw))
                    w.append(UInt64(bitPattern: dist))
                    w.append(UInt64(bitPattern: order.major))
                    w.append(UInt64(bitPattern: Int64(order.minor)))
                case .focus(let key, let rect):
                    w.append(3 | (rect != nil ? (1 << 8) : 0) | hlBit)
                    w.append(UInt64(bitPattern: key.raw))
                    if let rect { w.append(UInt64(bitPattern: rect.minPx)); w.append(UInt64(bitPattern: rect.maxPx)) }
                case .anchorOnly(let key): w.append(4 | hlBit); w.append(UInt64(bitPattern: key.raw))
                case .oldest: w.append(5 | hlBit)
                }
                if let hl = opening.highlight { w.append(UInt64(hl.kind.rawValue)); w.append(hl.payload) }
            case .jump(let jump):
                w.append(1)
                var flags: UInt64 = 0
                let targetRaw: UInt64
                switch jump.target {
                case .loaded(let k): targetRaw = UInt64(bitPattern: k.raw)
                case .unloaded(let r): flags |= 1; targetRaw = r.raw
                }
                if jump.rect != nil { flags |= 2 }
                if jump.animated { flags |= 4 }
                if jump.highlight != nil { flags |= 8 }
                if jump.skipsWhenFullyVisible { flags |= 16 }
                switch jump.placement {
                case .center: break
                case .top: flags |= 1 << 8
                case .minimalVisible: flags |= 2 << 8
                }
                w.append(flags)
                w.append(targetRaw)
                if case .top(let gap) = jump.placement { w.append(UInt64(bitPattern: gap)) }
                if let rect = jump.rect { w.append(UInt64(bitPattern: rect.minPx)); w.append(UInt64(bitPattern: rect.maxPx)) }
                if let hl = jump.highlight { w.append(UInt64(hl.kind.rawValue)); w.append(hl.payload) }
            case .goDown:
                w.append(2)
            case .toNewest(let tn):
                w.append(3)
                w.append((tn.animated ? 1 : 0) | (UInt64(tn.reason.rawValue) << 8))
            case .toOldest(let animated):
                w.append(4)
                w.append(animated ? 1 : 0)
            case .keepInPlace(let key):
                w.append(5)
                w.append(UInt64(bitPattern: key.raw))
            case .reveal(let key, let animated):
                w.append(6)
                w.append(UInt64(bitPattern: key.raw))
                w.append(animated ? 1 : 0)
            case .promptHold(let key, let gap):
                w.append(7)
                w.append(UInt64(bitPattern: key.raw))
                w.append(UInt64(bitPattern: gap))
            case .ownSend(let key):
                w.append(8)
                w.append(UInt64(bitPattern: key.raw))
            case .reselect:
                w.append(9)
            }
        }
        for res in tx.resolutions {
            switch res {
            case .found(let id, let key, let rect):
                w.append(0 | (rect != nil ? (1 << 8) : 0))
                w.append(id.raw)
                w.append(UInt64(bitPattern: key.raw))
                if let rect { w.append(UInt64(bitPattern: rect.minPx)); w.append(UInt64(bitPattern: rect.maxPx)) }
            case .quoteMissing(let id, let key):
                w.append(1)
                w.append(id.raw)
                w.append(UInt64(bitPattern: key.raw))
            case .missing(let id):
                w.append(2)
                w.append(id.raw)
            }
        }
    }

    static func appendEvent(_ event: PositionEvent, to w: inout [UInt64]) {
        switch event {
        case .inputBegan(let kind): w.append(0); w.append(UInt64(kind.rawValue))
        case .inputStep(let kind, let settle): w.append(1); w.append(UInt64(kind.rawValue)); w.append(settle.bitPattern)
        case .inputEnded(let kind): w.append(2); w.append(UInt64(kind.rawValue))
        case .frame: w.append(3)
        case .navigationMotionEnded(let id): w.append(4); w.append(id.raw)
        case .timer(let req):
            w.append(5)
            switch req.kind {
            case .highlightEnd(let id): w.append(0); w.append(id.raw)
            case .highlightFadeEnd(let id): w.append(1); w.append(id.raw)
            case .showProgress(let id): w.append(2); w.append(id.raw)
            case .inputIdle(let serial): w.append(3); w.append(serial)
            }
            w.append(req.at.seconds.bitPattern)
        case .visibility(let v): w.append(6); w.append(v ? 1 : 0)
        case .pageFailed(let dir): w.append(7); w.append(UInt64(dir.rawValue))
        case .motionPolicy(let policy): w.append(8); w.append(UInt64(policy.rawValue))
        }
    }

    @inline(__always)
    static func decodeHit(_ w: [UInt64], at i: Int) -> RowHit {
        let packed = w[i + 5]
        return RowHit(
            key: RowKey(Int64(bitPattern: w[i])),
            index: Int(w[i + 1]),
            topPx: Int64(bitPattern: w[i + 2]),
            heightPx: Int64(bitPattern: w[i + 3]),
            flags: RowFlags(rawValue: UInt8(truncatingIfNeeded: packed >> 32)),
            order: HistoryOrder(major: Int64(bitPattern: w[i + 4]), minor: Int32(bitPattern: UInt32(truncatingIfNeeded: packed)))
        )
    }

    @inline(__always)
    static func decodeAnchor(_ w: [UInt64], at i: Int) -> Anchor {
        Anchor(
            key: RowKey(Int64(bitPattern: w[i])),
            pointPx: Int64(bitPattern: w[i + 1]),
            line: Line(rawValue: UInt8(truncatingIfNeeded: w[i + 2])) ?? .top,
            distancePx: Int64(bitPattern: w[i + 3])
        )
    }

    @inline(__always)
    private static func decodeScreenAnchor(_ w: [UInt64], cursor: inout Int) -> ScreenAnchor {
        let a = ScreenAnchor(
            key: RowKey(Int64(bitPattern: w[cursor])),
            index: Int(w[cursor + 1]),
            pointPx: Int64(bitPattern: w[cursor + 2]),
            screenYPx: Int64(bitPattern: w[cursor + 3])
        )
        cursor += 4
        return a
    }

    private static func decodeCurve(_ w: [UInt64], cursor: inout Int) -> MotionCurve {
        let tag = w[cursor]; cursor += 1
        switch tag {
        case 0:
            let d = Double(bitPattern: w[cursor]); cursor += 1
            return .easeOut(duration: d)
        case 1:
            let c = MotionCurve.bezier(x1: Double(bitPattern: w[cursor]), y1: Double(bitPattern: w[cursor + 1]),
                                       x2: Double(bitPattern: w[cursor + 2]), y2: Double(bitPattern: w[cursor + 3]),
                                       duration: Double(bitPattern: w[cursor + 4]))
            cursor += 5
            return c
        default:
            let c = MotionCurve.spring(mass: Double(bitPattern: w[cursor]), stiffness: Double(bitPattern: w[cursor + 1]),
                                       damping: Double(bitPattern: w[cursor + 2]), duration: Double(bitPattern: w[cursor + 3]),
                                       delay: Double(bitPattern: w[cursor + 4]))
            cursor += 5
            return c
        }
    }

    private static func decodePlacement(_ w: [UInt64], cursor: inout Int) -> Placement {
        let tag = w[cursor]; cursor += 1
        switch tag {
        case 0: return .newestEdge
        case 1: return .oldestEdge
        case 2:
            let k = RowKey(Int64(bitPattern: w[cursor])); let g = Int64(bitPattern: w[cursor + 1]); cursor += 2
            return .top(k, gapPx: g)
        case 3:
            let k = RowKey(Int64(bitPattern: w[cursor])); let g = Int64(bitPattern: w[cursor + 1]); cursor += 2
            return .bottom(k, gapPx: g)
        case 4:
            let k = RowKey(Int64(bitPattern: w[cursor])); cursor += 1
            return .center(k)
        case 5:
            let k = RowKey(Int64(bitPattern: w[cursor]))
            let r = FocusRect(minPx: Int64(bitPattern: w[cursor + 1]), maxPx: Int64(bitPattern: w[cursor + 2]))
            cursor += 3
            return .rect(k, r)
        case 6:
            let k = RowKey(Int64(bitPattern: w[cursor])); cursor += 1
            return .minimalVisible(k)
        default:
            let k = RowKey(Int64(bitPattern: w[cursor])); cursor += 1
            return .keep(k)
        }
    }

    private static func decodeTimerKind(_ w: [UInt64], cursor: inout Int) -> TimerKind {
        let tag = w[cursor]; let raw = w[cursor + 1]; cursor += 2
        switch tag {
        case 0: return .highlightEnd(IntentId(raw: raw))
        case 1: return .highlightFadeEnd(IntentId(raw: raw))
        case 2: return .showProgress(IntentId(raw: raw))
        default: return .inputIdle(raw)
        }
    }

    static func decodeDecision(_ w: [UInt64], cursor: inout Int) -> (rowCount: Int, motionPolicy: MotionPolicy, lines: Lines?, decision: Decision) {
        let rowCount = Int(w[cursor])
        let sequence = w[cursor + 1]
        let offsetPx = Int64(bitPattern: w[cursor + 2])
        let bottomSlackPx = Int64(bitPattern: w[cursor + 3])
        let flags = w[cursor + 4]
        cursor += 5

        let changesGeometry = (flags & 1) != 0
        let holdRelease: HoldRelease? = switch (flags >> 1) & 7 {
        case 1: .userInput
        case 2: .newerIntent
        case 3: .heldRowDeleted
        case 4: .promptSlackExhausted
        case 5: .yieldAtNewestEdge
        default: nil
        }
        let instantReason: InstantReason? = switch (flags >> 4) & 15 {
        case 1: .openingFrameZero
        case 2: .instantPlacement
        case 3: .reflow
        case 4: .viewportHeight
        case 5: .scale
        case 6: .hidden
        case 7: .reducedMotion
        default: nil
        }
        let anchorTag = (flags >> 8) & 3
        let motionAnimated = ((flags >> 10) & 1) != 0
        let navTag = (flags >> 11) & 3
        let hasPinFollow = ((flags >> 13) & 1) != 0
        let modeKind = ModeKind(rawValue: UInt8((flags >> 14) & 3)) ?? .empty
        let modeHasAnchor = ((flags >> 16) & 1) != 0
        let modeHold: HoldKind? = switch (flags >> 17) & 15 {
        case 1: .openingUnread
        case 2: .openingSaved
        case 3: .openingFocus
        case 4: .openingAnchorOnly
        case 5: .openingOldest
        case 6: .jump
        case 7: .prompt
        default: nil
        }
        let modeHasPin = ((flags >> 21) & 1) != 0
        let modeHasNavigating = ((flags >> 22) & 1) != 0
        let modeHasNavPlacement = ((flags >> 23) & 1) != 0
        let modeAwaitingWindow = ((flags >> 24) & 1) != 0
        let trackingCode = (flags >> 25) & 15
        let modeTracking = trackingCode > 0 ? UserInputKind(rawValue: UInt8(trackingCode - 1)) : nil
        let hasLists = ((flags >> 29) & 1) != 0
        let motionPolicy: MotionPolicy = ((flags >> 30) & 1) != 0 ? .reduced : .standard
        let includeLines = ((flags >> 31) & 1) != 0

        var lines: Lines?
        if includeLines {
            lines = Lines(
                viewportPx: Int64(bitPattern: w[cursor]),
                topPx: Int64(bitPattern: w[cursor + 1]),
                bottomPx: Int64(bitPattern: w[cursor + 2]),
                restGapPx: Int64(bitPattern: w[cursor + 3]),
                topClearancePx: Int64(bitPattern: w[cursor + 4]),
                scale: PixelScale(factor: Int64(bitPattern: w[cursor + 5]))
            )
            cursor += 6
        }

        let anchor: DecisionAnchor
        switch anchorTag {
        case 1:
            anchor = .edge(PinTarget(revealedTrailingPx: Int64(bitPattern: w[cursor])))
            cursor += 1
        case 2:
            anchor = .point(decodeScreenAnchor(w, cursor: &cursor))
        default:
            anchor = .none
        }

        let motion: Motion = motionAnimated ? .animated(decodeCurve(w, cursor: &cursor)) : .instant

        let navigation: NavigationCommand
        switch navTag {
        case 1:
            let id = IntentId(raw: w[cursor])
            let target = Int64(bitPattern: w[cursor + 1])
            let packed = w[cursor + 2]
            cursor += 3
            let style: NavigationStyle = (packed & 0xFF) == 1 ? .carousel : .auto
            let towardNewest = ((packed >> 8) & 1) != 0
            let curve = decodeCurve(w, cursor: &cursor)
            navigation = .start(NavigationStart(id: id, targetOffsetPx: target, style: style, curve: curve, towardNewestEdge: towardNewest))
        case 2:
            let r = NavigationRetarget(
                id: IntentId(raw: w[cursor]),
                targetOffsetPx: Int64(bitPattern: w[cursor + 1]),
                minimumRemaining: Double(bitPattern: w[cursor + 2]),
                towardNewestEdge: w[cursor + 3] != 0
            )
            cursor += 4
            navigation = .retarget(r)
        case 3:
            navigation = .cancel(IntentId(raw: w[cursor]))
            cursor += 1
        default:
            navigation = .none
        }

        let pinFollow: PinFollow?
        if hasPinFollow {
            let from = Int64(bitPattern: w[cursor]); cursor += 1
            let held = decodeScreenAnchor(w, cursor: &cursor)
            let curve = decodeCurve(w, cursor: &cursor)
            pinFollow = PinFollow(fromOffsetPx: from, held: held, curve: curve)
        } else {
            pinFollow = nil
        }

        var modeAnchor: Anchor?
        if modeHasAnchor { modeAnchor = decodeAnchor(w, at: cursor); cursor += 4 }
        var modePin: PinTarget?
        if modeHasPin { modePin = PinTarget(revealedTrailingPx: Int64(bitPattern: w[cursor])); cursor += 1 }
        var modeNavigating: IntentId?
        if modeHasNavigating { modeNavigating = IntentId(raw: w[cursor]); cursor += 1 }
        var modeNavPlacement: Placement?
        if modeHasNavPlacement { modeNavPlacement = decodePlacement(w, cursor: &cursor) }

        let mode = ModeSummary(
            kind: modeKind,
            anchor: modeAnchor,
            hold: modeHold,
            pin: modePin,
            navigating: modeNavigating,
            navigationPlacement: modeNavPlacement,
            awaitingWindow: modeAwaitingWindow,
            tracking: modeTracking,
            bottomSlackPx: bottomSlackPx
        )

        var ended: [NavigationEnd] = []
        var highlights: [HighlightCommand] = []
        var timers: [TimerRequest] = []
        var cancelledTimers: [TimerKind] = []
        var requests: [AdapterRequest] = []
        var appliedIntents: [IntentId] = []

        if hasLists {
            let endedCount = Int(w[cursor])
            let highlightsCount = Int(w[cursor + 1])
            let timersCount = Int(w[cursor + 2])
            let cancelledCount = Int(w[cursor + 3])
            let requestsCount = Int(w[cursor + 4])
            let appliedCount = Int(w[cursor + 5])
            cursor += 6

            if endedCount > 0 {
                ended.reserveCapacity(endedCount)
                for _ in 0..<endedCount {
                    let id = IntentId(raw: w[cursor])
                    let packed = w[cursor + 1]
                    cursor += 2
                    let landed = (packed & 1) != 0
                    let reason: NavigationEndReason = switch (packed >> 8) & 0xFF {
                    case 0: .landed
                    case 1: .noMotion
                    case 2: .userInput
                    case 3: .superseded
                    case 4: .targetDeleted
                    case 5: .missing
                    case 6: .cancelled
                    default: .dropped
                    }
                    ended.append(NavigationEnd(id: id, landed: landed, reason: reason))
                }
            }

            if highlightsCount > 0 {
                highlights.reserveCapacity(highlightsCount)
                for _ in 0..<highlightsCount {
                    let tag = w[cursor]; cursor += 1
                    switch tag {
                    case 0:
                        let key = RowKey(Int64(bitPattern: w[cursor]))
                        let id = IntentId(raw: w[cursor + 1])
                        let startedAt = PositionTime(seconds: Double(bitPattern: w[cursor + 2]))
                        let kind = HighlightKind(rawValue: UInt8(truncatingIfNeeded: w[cursor + 3])) ?? .message
                        let payload = w[cursor + 4]
                        let duration = Double(bitPattern: w[cursor + 5])
                        cursor += 6
                        highlights.append(.start(HighlightStart(key: key, id: id, startedAt: startedAt, request: HighlightRequest(kind: kind, payload: payload), duration: duration)))
                    case 1:
                        let from = RowKey(Int64(bitPattern: w[cursor]))
                        let to = RowKey(Int64(bitPattern: w[cursor + 1]))
                        let id = IntentId(raw: w[cursor + 2])
                        cursor += 3
                        highlights.append(.moved(from: from, to: to, id: id))
                    case 2:
                        let key = RowKey(Int64(bitPattern: w[cursor]))
                        let id = IntentId(raw: w[cursor + 1])
                        let from = PositionTime(seconds: Double(bitPattern: w[cursor + 2]))
                        let duration = Double(bitPattern: w[cursor + 3])
                        cursor += 4
                        highlights.append(.fadeOut(key: key, id: id, from: from, duration: duration))
                    default:
                        let key = RowKey(Int64(bitPattern: w[cursor]))
                        let id = IntentId(raw: w[cursor + 1])
                        cursor += 2
                        highlights.append(.clear(key: key, id: id))
                    }
                }
            }

            if timersCount > 0 {
                timers.reserveCapacity(timersCount)
                for _ in 0..<timersCount {
                    let kind = decodeTimerKind(w, cursor: &cursor)
                    let at = PositionTime(seconds: Double(bitPattern: w[cursor])); cursor += 1
                    timers.append(TimerRequest(kind: kind, at: at))
                }
            }

            if cancelledCount > 0 {
                cancelledTimers.reserveCapacity(cancelledCount)
                for _ in 0..<cancelledCount {
                    cancelledTimers.append(decodeTimerKind(w, cursor: &cursor))
                }
            }

            if requestsCount > 0 {
                requests.reserveCapacity(requestsCount)
                for _ in 0..<requestsCount {
                    let tag = w[cursor]; cursor += 1
                    switch tag {
                    case 0:
                        let dir: PageDirection = w[cursor] == 1 ? .newer : .older; cursor += 1
                        requests.append(.loadPage(dir))
                    case 1:
                        let targetTag = w[cursor]; cursor += 1
                        let target: WindowTarget
                        switch targetTag {
                        case 0:
                            target = .around(HistoryRef(raw: w[cursor])); cursor += 1
                        case 1:
                            target = .newest
                        default:
                            target = .oldest
                        }
                        let id = IntentId(raw: w[cursor]); cursor += 1
                        requests.append(.loadWindow(target, for: id))
                    case 2:
                        let id = IntentId(raw: w[cursor]); cursor += 1
                        requests.append(.cancelWindow(id))
                    case 3:
                        let id = IntentId(raw: w[cursor])
                        let visible = w[cursor + 1] != 0
                        cursor += 2
                        requests.append(.progress(id, visible: visible))
                    case 4:
                        let kind: ToastKind = w[cursor] == 1 ? .quoteNotFound : .messageNotFound; cursor += 1
                        requests.append(.toast(kind))
                    default:
                        let key = RowKey(Int64(bitPattern: w[cursor]))
                        let allowed = w[cursor + 1] != 0
                        cursor += 2
                        requests.append(.flight(key, allowed: allowed))
                    }
                }
            }

            if appliedCount > 0 {
                appliedIntents.reserveCapacity(appliedCount)
                for _ in 0..<appliedCount {
                    appliedIntents.append(IntentId(raw: w[cursor])); cursor += 1
                }
            }
        }

        let decision = Decision(
            sequence: sequence,
            offsetPx: offsetPx,
            anchor: anchor,
            motion: motion,
            navigation: navigation,
            ended: ended,
            highlights: highlights,
            timers: timers,
            cancelledTimers: cancelledTimers,
            requests: requests,
            mode: mode,
            bottomSlackPx: bottomSlackPx,
            changesGeometry: changesGeometry,
            appliedIntents: appliedIntents,
            holdRelease: holdRelease,
            instantReason: instantReason,
            pinFollow: pinFollow
        )
        return (rowCount, motionPolicy, lines, decision)
    }
}
