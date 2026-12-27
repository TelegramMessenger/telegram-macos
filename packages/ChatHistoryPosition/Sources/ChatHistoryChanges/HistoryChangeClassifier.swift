import TelegramRust

public final class HistoryChangeSession<ID: Hashable> {
    @usableFromInline let id: UInt64
    @usableFromInline var input: [UInt64] = []
    @usableFromInline var output = [UInt64](repeating: 0, count: 128)
    @usableFromInline var idToCode: [ID: UInt64] = [:]
    @usableFromInline var extraIds: [ID] = []
    @usableFromInline var prevCodes: [UInt64] = []

    public init() {
        let none: [UInt8] = []
        id = telegram_chat_changes_open(0, none, 0).object ?? 0
    }

    deinit {
        if id != 0 { _ = loom_bridge_free(id) }
    }

    @inlinable
    public func classify(previous: [HistoryChangeRow<ID>], next: [HistoryChangeRow<ID>], viewport: HistoryChangeViewport<ID>) -> HistoryChanges<ID> {
        ChangesCodec.classify(sessionId: id, previous: previous, next: next, viewport: viewport,
                              input: &input, output: &output, idToCode: &idToCode, extraIds: &extraIds, prevCodes: &prevCodes)
    }

    @inlinable
    public func plan(_ changes: HistoryChanges<ID>, viewport: HistoryChangeViewport<ID>, context: HistoryMotionContext<ID>) -> HistoryMotionPlan<ID> {
        ChangesCodec.plan(sessionId: id, changes: changes, viewport: viewport, context: context,
                          input: &input, output: &output, idToCode: &idToCode, codeToId: &extraIds)
    }
}

public enum HistoryChangeClassifier {
    public static let heightTolerance: Double = 0.5

    @inlinable
    public static func classify<ID: Hashable>(previous: [HistoryChangeRow<ID>], next: [HistoryChangeRow<ID>],
                                              viewport: HistoryChangeViewport<ID>) -> HistoryChanges<ID> {
        var input: [UInt64] = []
        var output = [UInt64](repeating: 0, count: 128)
        var idToCode: [ID: UInt64] = [:]
        var extraIds: [ID] = []
        var prevCodes: [UInt64] = []
        return ChangesCodec.classify(sessionId: 0, previous: previous, next: next, viewport: viewport,
                                     input: &input, output: &output, idToCode: &idToCode, extraIds: &extraIds, prevCodes: &prevCodes)
    }
}

@usableFromInline
enum ChangesCodec {
    @inlinable
    static func appendRow<ID: Hashable>(_ row: HistoryChangeRow<ID>, code: UInt64, replaces: UInt64?, to w: inout [UInt64]) {
        w.append(code)
        var packed = UInt64(row.kind.rawValue) | (UInt64(row.direction.rawValue) << 8) | (UInt64(row.delivery.rawValue) << 16)
        if row.groupKey != nil { packed |= 1 << 24 }
        if replaces != nil { packed |= 1 << 25 }
        w.append(packed)
        w.append(UInt64(bitPattern: row.groupKey ?? 0))
        w.append(UInt64(bitPattern: row.contentRevision))
        w.append(UInt64(bitPattern: row.attributeRevision))
        w.append(row.height.bitPattern)
        if let replaces { w.append(replaces) }
    }

    @usableFromInline
    static func runCall(sessionId: UInt64, isPlan: Bool, input: [UInt64], output: inout [UInt64]) -> ([UInt64], Int)? {
        let status = isPlan
            ? telegram_chat_changes_plan(sessionId, input, input.count * 8, &output, output.count * 8)
            : telegram_chat_changes_classify(sessionId, input, input.count * 8, &output, output.count * 8)
        guard status == TELEGRAM_RUST_DONE else { return nil }
        let needed = Int(output[0])
        if needed <= output.count - 1 { return (output, 1) }
        if sessionId != 0 {
            var full = [UInt64](repeating: 0, count: needed)
            let none: [UInt8] = []
            guard telegram_chat_changes_take(sessionId, none, 0, &full, full.count * 8) == TELEGRAM_RUST_DONE else { return nil }
            return (full, 0)
        }
        var grown = [UInt64](repeating: 0, count: needed + 1)
        let retry = isPlan
            ? telegram_chat_changes_plan(0, input, input.count * 8, &grown, grown.count * 8)
            : telegram_chat_changes_classify(0, input, input.count * 8, &grown, grown.count * 8)
        guard retry == TELEGRAM_RUST_DONE else { return nil }
        return (grown, 1)
    }

    @inlinable
    static func classify<ID: Hashable>(sessionId: UInt64, previous: [HistoryChangeRow<ID>], next: [HistoryChangeRow<ID>],
                                       viewport: HistoryChangeViewport<ID>, input: inout [UInt64], output: inout [UInt64],
                                       idToCode: inout [ID: UInt64], extraIds: inout [ID], prevCodes: inout [UInt64]) -> HistoryChanges<ID> {
        if previous.isEmpty || next.isEmpty {
            if previous.isEmpty && next.isEmpty { return HistoryChanges() }
            return HistoryChanges(events: [.windowReplaced(removed: previous.count, inserted: next.count)])
        }
        let prevCount = previous.count
        idToCode.removeAll(keepingCapacity: true)
        extraIds.removeAll(keepingCapacity: true)
        prevCodes.removeAll(keepingCapacity: true)
        idToCode.reserveCapacity(prevCount + 16)
        var allUnique = true
        for i in 0..<prevCount {
            let id = previous[i].id
            let code = UInt64(i)
            if let old = idToCode.updateValue(code, forKey: id) {
                if allUnique {
                    prevCodes.reserveCapacity(prevCount)
                    for j in 0..<i { prevCodes.append(UInt64(j)) }
                    allUnique = false
                }
                idToCode[id] = old
                prevCodes.append(old)
            } else if !allUnique {
                prevCodes.append(code)
            }
        }
        let anchorCode = viewport.anchor.flatMap { idToCode[$0] }
        input.removeAll(keepingCapacity: true)
        input.reserveCapacity(5 + viewport.visible.count + (prevCount + next.count) * 6 + 16)
        let flags: UInt64 = (viewport.following ? 1 : 0) | (viewport.containsNewest ? 2 : 0) | (anchorCode != nil ? 4 : 0)
        input.append(flags)
        input.append(anchorCode ?? 0)
        input.append(UInt64(prevCount))
        input.append(UInt64(next.count))
        let visCountPos = input.count
        input.append(0)
        var visCount: UInt64 = 0
        for id in viewport.visible {
            if let code = idToCode[id] {
                input.append(code)
                visCount += 1
            }
        }
        input[visCountPos] = visCount

        @inline(__always)
        func internExtra(_ id: ID) -> UInt64 {
            let nextCode = UInt64(prevCount + extraIds.count)
            if let old = idToCode.updateValue(nextCode, forKey: id) {
                idToCode[id] = old
                return old
            }
            extraIds.append(id)
            return nextCode
        }

        for i in 0..<prevCount {
            let row = previous[i]
            let code = allUnique ? UInt64(i) : prevCodes[i]
            let rep = row.replaces.map(internExtra)
            appendRow(row, code: code, replaces: rep, to: &input)
        }
        var matchIndex = 0
        for i in 0..<next.count {
            let row = next[i]
            let code: UInt64
            if matchIndex < prevCount, previous[matchIndex].id == row.id {
                code = allUnique ? UInt64(matchIndex) : prevCodes[matchIndex]
                matchIndex += 1
            } else {
                let nextCode = UInt64(prevCount + extraIds.count)
                if let existing = idToCode.updateValue(nextCode, forKey: row.id) {
                    idToCode[row.id] = existing
                    code = existing
                    let idx = Int(existing)
                    if idx < prevCount, previous[idx].id == row.id { matchIndex = idx + 1 }
                } else {
                    code = nextCode
                    extraIds.append(row.id)
                }
            }
            let rep = row.replaces.map(internExtra)
            appendRow(row, code: code, replaces: rep, to: &input)
        }
        guard let (words, start) = runCall(sessionId: sessionId, isPlan: false, input: input, output: &output) else {
            return HistoryChanges()
        }
        @inline(__always)
        func resolve(_ raw: UInt64) -> ID {
            let idx = Int(raw)
            return idx < prevCount ? previous[idx].id : extraIds[idx - prevCount]
        }
        var c = start
        let commonCount = Int(words[c]); let arrivalsCount = Int(words[c + 1]); let eventsCount = Int(words[c + 2]); c += 3
        var arrivals: [ID] = []
        if arrivalsCount > 0 {
            arrivals.reserveCapacity(arrivalsCount)
            for _ in 0..<arrivalsCount { arrivals.append(resolve(words[c])); c += 1 }
        }
        func readIds() -> [ID] {
            let n = Int(words[c]); c += 1
            guard n > 0 else { return [] }
            var out: [ID] = []
            out.reserveCapacity(n)
            for _ in 0..<n { out.append(resolve(words[c])); c += 1 }
            return out
        }
        func loc(_ raw: UInt64) -> HistoryChangeLocation {
            HistoryChangeLocation(rawValue: UInt8(truncatingIfNeeded: raw)) ?? .visible
        }
        var events: [HistoryChangeEvent<ID>] = []
        events.reserveCapacity(eventsCount)
        for _ in 0..<eventsCount {
            let header = words[c]; c += 1
            let sub = (header >> 8) & 0xFF
            switch header & 0xFF {
            case 0: events.append(.appendedAtBottom(readIds(), HistoryRowDirection(rawValue: UInt8(sub)) ?? .none))
            case 1: events.append(.ownSendStarted(readIds()))
            case 2: events.append(.ownSendCompleted(readIds()))
            case 3: events.append(.ownSendFailed(readIds()))
            case 4: events.append(.insertedAbove(readIds()))
            case 5: events.append(.insertedBelow(readIds()))
            case 6: events.append(.inserted(readIds(), loc(sub)))
            case 7: events.append(.deleted(readIds(), loc(sub)))
            case 8: events.append(.edited(resolve(words[c]), loc(sub))); c += 1
            case 9: events.append(.resized(resolve(words[c]), loc(sub))); c += 1
            case 10: events.append(.attributesChanged(resolve(words[c]), loc(sub))); c += 1
            case 11: events.append(.regrouped(removed: readIds(), inserted: readIds(), loc(sub)))
            case 12: events.append(.dateHeaderChanged(removed: readIds(), inserted: readIds()))
            case 13: events.append(.replaced(old: resolve(words[c]), new: resolve(words[c + 1]), loc(sub))); c += 2
            case 14: events.append(.moved(readIds()))
            default: events.append(.windowReplaced(removed: Int(words[c]), inserted: Int(words[c + 1]))); c += 2
            }
        }
        return HistoryChanges(events: events, arrivals: arrivals, commonCount: commonCount)
    }

    @inlinable
    static func plan<ID: Hashable>(sessionId: UInt64, changes: HistoryChanges<ID>, viewport: HistoryChangeViewport<ID>,
                                   context: HistoryMotionContext<ID>, input: inout [UInt64], output: inout [UInt64],
                                   idToCode: inout [ID: UInt64], codeToId: inout [ID]) -> HistoryMotionPlan<ID> {
        guard !changes.events.isEmpty else { return HistoryMotionPlan() }
        idToCode.removeAll(keepingCapacity: true)
        codeToId.removeAll(keepingCapacity: true)
        @inline(__always)
        func intern(_ id: ID) -> UInt64 {
            let nextCode = UInt64(codeToId.count)
            if let old = idToCode.updateValue(nextCode, forKey: id) {
                idToCode[id] = old
                return old
            }
            codeToId.append(id)
            return nextCode
        }
        var encodedEvents: [UInt64] = []
        encodedEvents.reserveCapacity(changes.events.count * 4)
        func appendIds(_ ids: [ID]) {
            encodedEvents.append(UInt64(ids.count))
            for id in ids { encodedEvents.append(intern(id)) }
        }
        for event in changes.events {
            switch event {
            case let .appendedAtBottom(ids, dir): encodedEvents.append(UInt64(dir.rawValue) << 8); appendIds(ids)
            case let .ownSendStarted(ids): encodedEvents.append(1); appendIds(ids)
            case let .ownSendCompleted(ids): encodedEvents.append(2); appendIds(ids)
            case let .ownSendFailed(ids): encodedEvents.append(3); appendIds(ids)
            case let .insertedAbove(ids): encodedEvents.append(4); appendIds(ids)
            case let .insertedBelow(ids): encodedEvents.append(5); appendIds(ids)
            case let .inserted(ids, loc): encodedEvents.append(6 | (UInt64(loc.rawValue) << 8)); appendIds(ids)
            case let .deleted(ids, loc): encodedEvents.append(7 | (UInt64(loc.rawValue) << 8)); appendIds(ids)
            case let .edited(id, loc): encodedEvents.append(8 | (UInt64(loc.rawValue) << 8)); encodedEvents.append(intern(id))
            case let .resized(id, loc): encodedEvents.append(9 | (UInt64(loc.rawValue) << 8)); encodedEvents.append(intern(id))
            case let .attributesChanged(id, loc): encodedEvents.append(10 | (UInt64(loc.rawValue) << 8)); encodedEvents.append(intern(id))
            case let .regrouped(removed, inserted, loc): encodedEvents.append(11 | (UInt64(loc.rawValue) << 8)); appendIds(removed); appendIds(inserted)
            case let .dateHeaderChanged(removed, inserted): encodedEvents.append(12); appendIds(removed); appendIds(inserted)
            case let .replaced(old, new, loc):
                encodedEvents.append(13 | (UInt64(loc.rawValue) << 8))
                encodedEvents.append(intern(old))
                encodedEvents.append(intern(new))
            case let .moved(ids): encodedEvents.append(14); appendIds(ids)
            case let .windowReplaced(removed, inserted): encodedEvents.append(15); encodedEvents.append(UInt64(removed)); encodedEvents.append(UInt64(inserted))
            }
        }
        input.removeAll(keepingCapacity: true)
        input.reserveCapacity(4 + codeToId.count * 2 + encodedEvents.count)
        let flags = UInt64(context.suppression.rawValue)
            | (context.engineFollows ? (1 << 8) : 0)
            | (context.animatesChanges ? (1 << 9) : 0)
            | (viewport.following ? (1 << 10) : 0)
            | (viewport.containsNewest ? (1 << 11) : 0)
        input.append(flags)
        input.append(context.composerGap.bitPattern)
        input.append(UInt64(codeToId.count))
        input.append(UInt64(changes.events.count))
        for id in codeToId {
            input.append((context.visibleAfter(id) ? 1 : 0) | (viewport.visible.contains(id) ? 2 : 0))
            input.append(context.height(id).bitPattern)
        }
        input.append(contentsOf: encodedEvents)
        guard let (words, start) = runCall(sessionId: sessionId, isPlan: true, input: input, output: &output) else {
            return HistoryMotionPlan()
        }
        var c = start
        let pf = words[c]
        let stylesCount = Int(words[c + 1]); let enterCount = Int(words[c + 2])
        let exitCount = Int(words[c + 3]); let reshapedCount = Int(words[c + 4]); let hiddenCount = Int(words[c + 5])
        c += 6
        var plan = HistoryMotionPlan<ID>()
        plan.slides = (pf & 1) != 0
        plan.resizes = (pf & 2) != 0
        plan.follows = (pf & 4) != 0
        plan.policies.reserveCapacity(stylesCount)
        for i in 0..<stylesCount {
            let style = HistoryMotionStyle(rawValue: UInt8(truncatingIfNeeded: words[c])) ?? .none
            c += 1
            plan.policies.append(HistoryMotionPolicy(event: changes.events[i], style: style))
        }
        if enterCount > 0 {
            plan.enter.reserveCapacity(enterCount)
            for _ in 0..<enterCount {
                let id = codeToId[Int(words[c])]
                let kind = words[c + 1]
                let value = Double(bitPattern: words[c + 2])
                c += 3
                plan.enter[id] = kind == 0 ? .slide(value) : (kind == 1 ? .rise(value) : .fade)
            }
        }
        if exitCount > 0 {
            plan.exit.reserveCapacity(exitCount)
            for _ in 0..<exitCount { plan.exit.insert(codeToId[Int(words[c])]); c += 1 }
        }
        if reshapedCount > 0 {
            plan.reshaped.reserveCapacity(reshapedCount)
            for _ in 0..<reshapedCount { plan.reshaped.insert(codeToId[Int(words[c])]); c += 1 }
        }
        if hiddenCount > 0 {
            plan.hiddenArrivals.reserveCapacity(hiddenCount)
            for _ in 0..<hiddenCount { plan.hiddenArrivals.append(codeToId[Int(words[c])]); c += 1 }
        }
        return plan
    }
}
