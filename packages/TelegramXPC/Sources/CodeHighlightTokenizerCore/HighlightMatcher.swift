struct HighlightMatch: Equatable {
    var range: Range<Int>
    var lead: Range<Int>?
}

struct HighlightTables {
    private(set) var bytes: [Bool] = []
    private var places: [ByteSet: Int] = [:]

    init() { _ = place(.words) }

    mutating func place(_ set: ByteSet) -> Int {
        if let place = places[set] { return place }
        let place = bytes.count
        for byte in UInt8.min ... .max { bytes.append(set[byte]) }
        places[set] = place
        return place
    }
}

struct HighlightProgram {
    fileprivate enum Kind: UInt8 {
        case accept, byte, set, open, close, reference, lineStart, lineEnd, textStart, textEnd, wordEdge, wordInside
        case choice, jump, run, lazyRun, enter, loop, lazyLoop, look, lookAway, whole
    }

    fileprivate struct Step {
        let kind: Kind
        let firstAtEnd: Bool
        let otherAtEnd: Bool
        private let nextStep, firstTable, setTable, leaveTable, fewest, mostTimes, slotIndex: Int32
        private var otherStep: Int32

        init(_ kind: Kind, next: Int = 0, first: Int = 0, firstAtEnd: Bool = false, other: Int = 0, table: Int = 0, otherTable: Int = 0, otherAtEnd: Bool = false, least: Int = 0, most: Int = 0, slot: Int = 0) {
            (self.kind, self.firstAtEnd, self.otherAtEnd) = (kind, firstAtEnd, otherAtEnd)
            (nextStep, firstTable, setTable, leaveTable) = (Int32(next), Int32(first), Int32(table), Int32(otherTable))
            (fewest, mostTimes, slotIndex, otherStep) = (Int32(least), Int32(clamping: most), Int32(slot), Int32(other))
        }

        var next: Int { Int(nextStep) }
        var first: Int { Int(firstTable) }
        var other: Int { get { Int(otherStep) } set { otherStep = Int32(newValue) } }
        var table: Int { Int(setTable) }
        var otherTable: Int { Int(leaveTable) }
        var least: Int { Int(fewest) }
        var most: Int { Int(mostTimes) }
        var slot: Int { Int(slotIndex) }
    }

    fileprivate struct First {
        var set: ByteSet
        var atEnd: Bool

        static let anything = First(set: .all, atEnd: true)

        static func | (left: First, right: First) -> First { First(set: left.set | right.set, atEnd: left.atEnd || right.atEnd) }
    }

    fileprivate var steps: [Step] = []
    fileprivate var entry = 0
    fileprivate var start = First.anything
    fileprivate var gapTable = 0
    fileprivate var lineTable = -1
    fileprivate var startsText = false
    fileprivate var soonTable = -1
    fileprivate var jumps: [Int32] = []
    fileprivate var slots = 0
    fileprivate var loops = 0
    fileprivate var lead: Int?
    fileprivate var leadingRun = -1
    let ignoresCase: Bool
    private var groups: [Int: Int] = [:]

    init(_ source: [UInt8], ignoresCase: Bool, isMultiline: Bool, keepsLead: Bool, tables: inout HighlightTables) throws {
        self.ignoresCase = ignoresCase
        var parser = HighlightPatternParser(source, ignoresCase: ignoresCase, isMultiline: isMultiline)
        let node = try parser.parse()
        for group in parser.references.union(keepsLead && parser.groups > 0 ? [1] : []).sorted() {
            groups[group] = slots
            slots += 1
        }
        if keepsLead { lead = groups[1] }
        steps = [Step(.accept)]
        (entry, start) = emit(node, 0, .anything, &tables)
        gapTable = tables.place(start.set.inverted)
        if let soon = Self.soon(node), soon.count < start.set.count { soonTable = tables.place(soon.inverted) }
        switch firstCheck() {
        case .lineStart: lineTable = tables.place(ByteSet.separators.inverted)
        case .textStart: startsText = true
        default: break
        }
        if parser.references.isEmpty { leadingRun = findLeadingRun() }
    }

    func canMatch(_ present: ByteSet) -> Bool { start.atEnd || start.set & present != .empty }

    private func firstCheck() -> Kind {
        var index = entry
        while steps[index].kind == .open { index = steps[index].next }
        return steps[index].kind
    }

    private func findLeadingRun() -> Int {
        var index = entry
        while true {
            switch steps[index].kind {
            case .open, .look, .lookAway, .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: index = steps[index].next
            case .run: return index
            default: return -1
            }
        }
    }

    private static func first(_ node: HighlightNode, _ follow: First) -> First {
        switch node {
        case let .bytes(set): return First(set: set, atEnd: false)
        case let .sequence(items): return items.reversed().reduce(follow) { first($1, $0) }
        case let .choice(items): return items.reduce(First(set: .empty, atEnd: false)) { $0 | first($1, follow) }
        case let .group(_, body), let .whole(body): return first(body, follow)
        case let .loop(body, least, _, _): return least > 0 ? first(body, follow) : first(body, follow) | follow
        case let .look(body, isNegative):
            guard !isNegative else { return follow }
            let inner = first(body, .anything)
            return First(set: inner.set & follow.set, atEnd: inner.atEnd && follow.atEnd)
        case .reference: return .anything
        case .textEnd: return First(set: .empty, atEnd: follow.atEnd)
        case .lineEnd: return First(set: follow.set & .separators, atEnd: follow.atEnd)
        case .textStart, .lineStart, .wordEdge, .wordInside: return follow
        }
    }

    private static func soon(_ node: HighlightNode) -> ByteSet? {
        guard case let .sequence(items) = node, let lead = items.first, isShort(lead) else { return nil }
        let rest = first(.sequence(Array(items.dropFirst())), .anything)
        return rest.atEnd ? nil : rest.set
    }

    private static func isShort(_ node: HighlightNode) -> Bool {
        switch node {
        case let .choice(items): return items.allSatisfy(isShort)
        case let .group(_, body): return isShort(body)
        case let .loop(.bytes, _, most, _): return most <= 1
        case .sequence, .whole, .loop, .reference: return false
        default: return true
        }
    }

    private static func sureBytes(_ body: HighlightNode, _ follow: First) -> ByteSet {
        guard case let .choice(items) = body else { return .empty }
        return items.indices.reduce(.empty) { result, index in
            guard case let .bytes(set) = items[index] else { return result }
            let others = items.indices.filter { $0 != index }.reduce(follow.set) { $0 | first(items[$1], follow).set }
            return result | set & others.inverted
        }
    }

    private mutating func add(_ step: Step) -> Int {
        steps.append(step)
        return steps.count - 1
    }

    private mutating func emit(_ node: HighlightNode, _ next: Int, _ follow: First, _ tables: inout HighlightTables) -> (Int, First) {
        let first = Self.first(node, follow)
        switch node {
        case let .bytes(set):
            if let byte = set.only { return (add(Step(.byte, next: next, slot: Int(byte))), first) }
            return (add(Step(.set, next: next, table: tables.place(set))), first)
        case let .sequence(items):
            return items.reversed().reduce((next, follow)) { emit($1, $0.0, $0.1, &tables) }
        case let .choice(items):
            var (entry, first) = emit(items[items.count - 1], next, follow, &tables)
            var targets = [(entry, first)]
            for item in items.dropLast().reversed() {
                let (other, start) = emit(item, next, follow, &tables)
                entry = add(Step(.choice, next: other, first: tables.place(start.set), firstAtEnd: start.atEnd, other: entry, otherTable: tables.place(first.set), otherAtEnd: first.atEnd))
                first = first | start
                targets.append((entry, start))
            }
            guard items.count >= 4 else { return (entry, first) }
            let table = jumps.count
            for byte in UInt8.min ... .max { jumps.append(Int32((targets.last { $0.1.set[byte] } ?? targets[0]).0)) }
            return (add(Step(.jump, other: entry, table: table)), first)
        case let .group(group, body):
            guard let slot = groups[group] else { return emit(body, next, follow, &tables) }
            let close = add(Step(.close, next: next, slot: slot))
            return (add(Step(.open, next: emit(body, close, follow, &tables).0, slot: slot)), first)
        case let .look(body, isNegative):
            return (add(Step(isNegative ? .lookAway : .look, next: next, other: emit(body, 0, .anything, &tables).0)), first)
        case let .whole(body):
            return (add(Step(.whole, next: next, other: emit(body, 0, .anything, &tables).0)), first)
        case let .loop(body, least, most, isGreedy):
            let leave = tables.place(follow.set)
            if case let .bytes(set) = body {
                let inner = tables.place(isGreedy ? follow.set.inverted : set & follow.set.inverted)
                return (add(Step(isGreedy ? .run : .lazyRun, next: next, first: inner, table: tables.place(set), otherTable: leave, otherAtEnd: follow.atEnd, least: least, most: most)), first)
            }
            let slot = loops, start = Self.first(body, Self.first(body, follow) | follow)
            loops += 1
            let sure = isGreedy && most == .max ? Self.sureBytes(body, follow) : .empty
            let loop = add(Step(isGreedy ? .loop : .lazyLoop, next: next, first: tables.place(start.set), firstAtEnd: start.atEnd, table: sure == .empty ? -1 : tables.place(sure), otherTable: leave, otherAtEnd: follow.atEnd, least: least, most: most, slot: slot))
            steps[loop].other = emit(body, loop, start | follow, &tables).0
            return (add(Step(.enter, next: loop, slot: slot)), first)
        case let .reference(group):
            return (add(Step(.reference, next: next, slot: groups[group] ?? 0)), first)
        case .textStart: return (add(Step(.textStart, next: next)), first)
        case .textEnd: return (add(Step(.textEnd, next: next)), first)
        case .lineStart: return (add(Step(.lineStart, next: next)), first)
        case .lineEnd: return (add(Step(.lineEnd, next: next)), first)
        case .wordEdge: return (add(Step(.wordEdge, next: next)), first)
        case .wordInside: return (add(Step(.wordInside, next: next)), first)
        }
    }
}

struct HighlightMatcher {
    private enum Trail {
        case step(Int, at: Int)
        case run(Int, from: Int, to: Int)
        case lazyRun(Int, at: Int, count: Int)
        case lazyLoop(Int, at: Int)
        case loop(Int, count: Int, start: Int)
        case slot(Int, from: Int, to: Int)
    }

    var budget = 0
    private var trail: [Trail] = []
    private var opened: [Int] = []
    private var closed: [Int] = []
    private var counts: [Int] = []
    private var starts: [Int] = []
    private var skipped = 0
    private var known: [Range<Int>] = []

    mutating func forgetText() { known.removeAll(keepingCapacity: true) }

    mutating func match(_ program: HighlightProgram, _ tables: [Bool], _ text: [UInt8], _ range: Range<Int>, through last: Int) throws -> HighlightMatch? {
        if opened.count < program.slots {
            opened = [Int](repeating: -1, count: program.slots)
            closed = opened
        }
        if counts.count < program.loops {
            counts = [Int](repeating: 0, count: program.loops)
            starts = counts
        }
        if known.count < tables.count >> 8 { known += repeatElement(0 ..< 0, count: tables.count >> 8 - known.count) }
        if !trail.isEmpty { trail.removeAll(keepingCapacity: true) }
        var position = range.lowerBound
        while true {
            budget -= 1
            guard budget > 0 else { throw HighlightError.limit }
            if program.startsText, position > range.lowerBound { return nil }
            if program.lineTable >= 0, position > range.lowerBound {
                let line = pass(program.lineTable, tables, text, position - 1, range.upperBound) + 1
                guard line <= range.upperBound else { return nil }
                position = line
                if line < range.upperBound, tables[program.gapTable + Int(text[line])] {
                    position += 1
                    if position > last { return nil }
                    continue
                }
            }
            if program.soonTable >= 0 {
                let soon = pass(program.soonTable, tables, text, position, range.upperBound)
                guard soon < range.upperBound else { return nil }
                position = max(position, soon - 1)
            }
            position = pass(program.gapTable, tables, text, position, range.upperBound)
            if position > last || position == range.upperBound && !program.start.atEnd { return nil }
            for slot in 0 ..< program.slots { (opened[slot], closed[slot]) = (0, -1) }
            skipped = position
            let end = try run(program, tables, text, range, program.entry, position)
            if end >= 0 {
                let lead = program.lead.flatMap { closed[$0] < opened[$0] ? nil : opened[$0] ..< closed[$0] }
                return HighlightMatch(range: position ..< end, lead: lead)
            }
            position = skipped + 1
            if position > last { return nil }
        }
    }

    private mutating func pass(_ table: Int, _ tables: [Bool], _ text: [UInt8], _ start: Int, _ end: Int) -> Int {
        let near = min(end, start + 16)
        var position = start
        while position < near, tables[table + Int(text[position])] { position += 1 }
        guard position == near, near < end else { return position }
        let passed = known[table >> 8], isKnown = passed.contains(position)
        if isKnown { position = min(passed.upperBound, end) }
        let from = position
        while position < end, tables[table + Int(text[position])] { position += 1 }
        budget -= (position - from) >> 4
        known[table >> 8] = (isKnown ? min(start, passed.lowerBound) : start) ..< max(position, isKnown ? passed.upperBound : position)
        return position
    }

    private mutating func passBack(_ table: Int, _ tables: [Bool], _ text: [UInt8], _ start: Int, _ end: Int) -> Int {
        let near = max(start, end - 16)
        var position = end
        while position > near, tables[table + Int(text[position - 1])] { position -= 1 }
        guard position == near, near > start else { return position }
        let passed = known[table >> 8], isKnown = passed.contains(position - 1)
        if isKnown { position = max(passed.lowerBound, start) }
        let from = position
        while position > start, tables[table + Int(text[position - 1])] { position -= 1 }
        budget -= (from - position) >> 4
        known[table >> 8] = min(position, isKnown ? passed.lowerBound : position) ..< max(end, isKnown ? passed.upperBound : end)
        return position
    }

    private mutating func run(_ program: HighlightProgram, _ tables: [Bool], _ text: [UInt8], _ range: Range<Int>, _ entry: Int, _ start: Int) throws -> Int {
        let bottom = trail.count, end = range.upperBound, steps = program.steps
        var current = entry, position = start
        func isWord(_ index: Int) -> Bool { index >= range.lowerBound && index < end && tables[Int(text[index])] }
        func isSeparator(_ index: Int) -> Bool { text[index] == 10 || text[index] == 13 || text[index] == 12 }
        func splitsLineEnd(_ index: Int) -> Bool { text[index - 1] == 13 && text[index] == 10 }
        while true {
            budget -= 1
            guard budget > 0 else { throw HighlightError.limit }
            let step = steps[current]
            var isMatched = false
            switch step.kind {
            case .accept:
                return position
            case .byte:
                if position < end, Int(text[position]) == step.slot {
                    position += 1
                    isMatched = true
                }
            case .set:
                if position < end, tables[step.table + Int(text[position])] {
                    position += 1
                    isMatched = true
                }
            case .open, .close:
                trail.append(.slot(step.slot, from: opened[step.slot], to: closed[step.slot]))
                if step.kind == .open { opened[step.slot] = position } else { closed[step.slot] = position }
                isMatched = true
            case .reference:
                let from = opened[step.slot], length = closed[step.slot] - from
                if closed[step.slot] >= 0, length >= 0, length <= end - position {
                    budget -= length >> 4
                    isMatched = (0 ..< length).allSatisfy {
                        let left = text[from + $0], right = text[position + $0]
                        return left == right || program.ignoresCase && ByteSet.lowered(left) == ByteSet.lowered(right)
                    }
                    if isMatched { position += length }
                }
            case .textStart: isMatched = position == range.lowerBound
            case .textEnd: isMatched = position == end
            case .lineStart: isMatched = position == range.lowerBound || isSeparator(position - 1) && (position == end || !splitsLineEnd(position))
            case .lineEnd: isMatched = position == end || isSeparator(position) && (position == range.lowerBound || !splitsLineEnd(position))
            case .wordEdge: isMatched = isWord(position - 1) != isWord(position)
            case .wordInside: isMatched = isWord(position - 1) == isWord(position)
            case .jump:
                current = position < end ? Int(program.jumps[step.table + Int(text[position])]) : step.other
                continue
            case .choice:
                let takesFirst = position < end ? tables[step.first + Int(text[position])] : step.firstAtEnd
                let takesOther = position < end ? tables[step.otherTable + Int(text[position])] : step.otherAtEnd
                if takesFirst {
                    if takesOther { trail.append(.step(step.other, at: position)) }
                    isMatched = true
                } else if takesOther {
                    current = step.other
                    continue
                }
            case .run:
                let from = position
                position = pass(step.table, tables, text, from, step.most < end - from ? from + step.most : end)
                if position - from >= step.least {
                    if current == program.leadingRun, position - from < step.most { skipped = position }
                    if position - from > step.least { trail.append(.run(current, from: from + step.least, to: position)) }
                    isMatched = position < end ? tables[step.otherTable + Int(text[position])] : step.otherAtEnd
                }
            case .lazyRun:
                var count = 0
                while count < step.least, position < end, tables[step.table + Int(text[position])] { (count, position) = (count + 1, position + 1) }
                budget -= count >> 4
                if count == step.least { isMatched = resume(step, current, tables, text, end, &position, count) }
            case .enter:
                trail.append(.loop(step.slot, count: counts[step.slot], start: starts[step.slot]))
                (counts[step.slot], starts[step.slot]) = (0, -1)
                isMatched = true
            case .loop, .lazyLoop:
                budget -= 1
                if step.table >= 0, position < end, tables[step.table + Int(text[position])] {
                    let from = position
                    position = pass(step.table, tables, text, from, end)
                    trail.append(.loop(step.slot, count: counts[step.slot], start: starts[step.slot]))
                    (counts[step.slot], starts[step.slot]) = (counts[step.slot] + position - from, position - 1)
                }
                let count = counts[step.slot], isStuck = count > 0 && starts[step.slot] == position
                let canRepeat = !isStuck && count < step.most && (position < end ? tables[step.first + Int(text[position])] : step.firstAtEnd)
                let canLeave = (isStuck || count >= step.least) && (position < end ? tables[step.otherTable + Int(text[position])] : step.otherAtEnd)
                if canLeave, step.kind == .lazyLoop || !canRepeat {
                    if canRepeat { trail.append(.lazyLoop(current, at: position)) }
                    isMatched = true
                } else if canRepeat {
                    if canLeave { trail.append(.step(step.next, at: position)) }
                    trail.append(.loop(step.slot, count: count, start: starts[step.slot]))
                    (counts[step.slot], starts[step.slot]) = (count + 1, position)
                    current = step.other
                    continue
                }
            case .look, .lookAway, .whole:
                budget -= 3
                for slot in 0 ..< program.slots { trail.append(.slot(slot, from: opened[slot], to: closed[slot])) }
                let mark = trail.count, found = try run(program, tables, text, range, step.other, position)
                trail.removeLast(trail.count - mark)
                isMatched = (found >= 0) == (step.kind != .lookAway)
                if step.kind == .whole, found >= 0 { position = found }
            }
            if isMatched {
                current = step.next
                continue
            }
            guard back(steps, tables, text, end, bottom, &current, &position) else { return -1 }
        }
    }

    private mutating func resume(_ step: HighlightProgram.Step, _ index: Int, _ tables: [Bool], _ text: [UInt8], _ end: Int, _ position: inout Int, _ taken: Int) -> Bool {
        let from = position
        position = pass(step.first, tables, text, from, step.most - taken < end - from ? from + step.most - taken : end)
        guard position < end ? tables[step.otherTable + Int(text[position])] : step.otherAtEnd else { return false }
        let count = taken + position - from
        if count < step.most, position < end, tables[step.table + Int(text[position])] { trail.append(.lazyRun(index, at: position + 1, count: count + 1)) }
        return true
    }

    private mutating func back(_ steps: [HighlightProgram.Step], _ tables: [Bool], _ text: [UInt8], _ end: Int, _ bottom: Int, _ current: inout Int, _ position: inout Int) -> Bool {
        while trail.count > bottom {
            switch trail.removeLast() {
            case let .step(step, at):
                (current, position) = (step, at)
                return true
            case let .run(index, from, to):
                budget -= 1
                let step = steps[index]
                let place = passBack(step.first, tables, text, from, to) - 1
                guard place >= from else { continue }
                if place > from { trail.append(.run(index, from: from, to: place)) }
                (current, position) = (step.next, place)
                return true
            case let .lazyRun(index, at, count):
                budget -= 1
                let step = steps[index]
                position = at
                if resume(step, index, tables, text, end, &position, count) {
                    current = step.next
                    return true
                }
            case let .lazyLoop(index, at):
                let step = steps[index]
                trail.append(.loop(step.slot, count: counts[step.slot], start: starts[step.slot]))
                (counts[step.slot], starts[step.slot]) = (counts[step.slot] + 1, at)
                (current, position) = (step.other, at)
                return true
            case let .loop(slot, count, start): (counts[slot], starts[slot]) = (count, start)
            case let .slot(slot, from, to): (opened[slot], closed[slot]) = (from, to)
            }
        }
        return false
    }
}
