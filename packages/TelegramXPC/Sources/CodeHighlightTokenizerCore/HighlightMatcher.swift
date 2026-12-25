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
        let isMostly = set.count > 128
        bytes += repeatElement(isMostly, count: 256)
        (isMostly ? set.inverted : set).forEach { bytes[place + $0] = !isMostly }
        places[set] = place
        return place
    }
}

final class HighlightOutline {
    let pattern: HighlightGrammars.Pattern
    fileprivate let node: HighlightNode
    fileprivate let start: HighlightFirst
    fileprivate let groups: Int
    fileprivate let references: Set<Int>
    private let needs: [ByteSet]

    init(_ pattern: HighlightGrammars.Pattern) throws {
        self.pattern = pattern
        var parser = HighlightPatternParser(pattern.source, ignoresCase: pattern.ignoresCase, isMultiline: pattern.isMultiline)
        node = try parser.parse().simplified
        (groups, references) = (parser.groups, parser.references)
        start = node.first(before: .anything)
        needs = node.needs
    }

    func canMatch(_ present: ByteSet) -> Bool { (start.atEnd || start.set & present != .empty) && needs.allSatisfy { $0 & present != .empty } }
}

final class HighlightProgram {
    fileprivate enum Kind: UInt8 {
        case accept, byte, set, open, close, reference, lineStart, lineEnd, textStart, textEnd, wordEdge, wordInside
        case choice, pick, run, lazyRun, enter, loop, lazyLoop, look, lookAway, whole, peek
    }

    fileprivate struct Step {
        let kind: Kind
        let cost: UInt8
        let firstAtEnd: Bool
        let firstAtStart: Bool
        let otherAtEnd: Bool
        private let nextStep, firstTable, setTable, leaveTable, fewest, mostTimes, slotIndex: Int32
        private var otherStep: Int32

        init(_ kind: Kind, cost: UInt8 = 1, next: Int = 0, first: Int = 0, firstAtEnd: Bool = false, firstAtStart: Bool = false, other: Int = 0, table: Int = 0, otherTable: Int = 0, otherAtEnd: Bool = false, least: Int = 0, most: Int = 0, slot: Int = 0) {
            (self.kind, self.cost, self.firstAtEnd, self.firstAtStart, self.otherAtEnd) = (kind, cost, firstAtEnd, firstAtStart, otherAtEnd)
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

    fileprivate let steps: [Step]
    fileprivate let picks: [Int32]
    fileprivate let entry: Int
    fileprivate let start: HighlightFirst
    fileprivate let openings: HighlightOpenings
    fileprivate let gapTable: Int
    fileprivate let lineTable: Int
    fileprivate let startsText: Bool
    fileprivate let startsWord: Bool
    fileprivate let slots: Int
    fileprivate let loops: Int
    fileprivate let lead: Int?
    fileprivate let leadingRun: Int
    let pattern: HighlightGrammars.Pattern

    init(_ outline: HighlightOutline, tables: inout HighlightTables) {
        let node = outline.node, keepsLead = outline.pattern.keepsLead, kept = outline.references.union(keepsLead && outline.groups > 0 ? [1] : []).sorted()
        var writer = HighlightProgramWriter(groups: Dictionary(uniqueKeysWithValues: kept.enumerated().map { ($1, $0) }))
        entry = writer.emit(node, 0, .anything, &tables).0
        start = outline.start
        (steps, picks, loops, slots) = (writer.steps, writer.picks, writer.loops, kept.count)
        lead = keepsLead ? writer.groups[1] : nil
        openings = HighlightOpenings(node, canStartText: writer.steps.contains { $0.kind == .textStart })
        gapTable = tables.place(start.set.inverted)
        let first = writer.firstCheck(entry)
        lineTable = first == .lineStart ? tables.place(ByteSet.separators.inverted) : -1
        startsText = first == .textStart
        startsWord = first == .wordEdge && !start.atEnd && start.set & .words == start.set
        leadingRun = outline.references.isEmpty ? writer.findLeadingRun(entry) : -1
        pattern = outline.pattern
    }
}

private struct HighlightProgramWriter {
    typealias First = HighlightFirst
    typealias Step = HighlightProgram.Step

    private static let fewestPicked = 5

    let groups: [Int: Int]
    private(set) var steps = [Step(.accept)]
    private(set) var picks: [Int32] = []
    private(set) var loops = 0

    init(groups: [Int: Int]) { self.groups = groups }

    func firstCheck(_ entry: Int) -> HighlightProgram.Kind {
        var index = entry
        while steps[index].kind == .open { index = steps[index].next }
        return steps[index].kind
    }

    func findLeadingRun(_ entry: Int) -> Int {
        var index = entry
        while true {
            switch steps[index].kind {
            case .open, .look, .lookAway, .peek, .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: index = steps[index].next
            case .run: return index
            default: return -1
            }
        }
    }

    private static func sureBytes(_ body: HighlightNode, _ follow: First) -> ByteSet {
        guard case let .choice(items, _) = body else { return .empty }
        return items.indices.reduce(.empty) { result, index in
            guard case let .bytes(set) = items[index] else { return result }
            let others = items.indices.filter { $0 != index }.reduce(follow.set) { $0 | items[$1].first(before: follow).set }
            return result | set & others.inverted
        }
    }

    private func opensGroup(since start: Int) -> Bool { steps[start...].contains { $0.kind == .open } }

    private func fill(_ table: inout [Int32], _ first: First, _ entry: Int) {
        first.set.forEach { table[$0] = Int32(entry) }
        if first.atEnd { table[256] = Int32(entry) }
    }

    private mutating func add(_ step: Step) -> Int {
        steps.append(step)
        return steps.count - 1
    }

    mutating func emit(_ node: HighlightNode, _ next: Int, _ follow: First, _ tables: inout HighlightTables) -> (Int, First) {
        switch node {
        case let .bytes(set):
            let first = First(set: set, atEnd: false)
            if let byte = set.only { return (add(Step(.byte, next: next, slot: Int(byte))), first) }
            return (add(Step(.set, next: next, table: tables.place(set))), first)
        case let .sequence(items):
            return items.reversed().reduce((next, follow)) { emit($1, $0.0, $0.1, &tables) }
        case let .choice(items, isShared):
            var (entry, first) = emit(items[items.count - 1], next, follow, &tables)
            var pick = items.count < Self.fewestPicked ? [] : [Int32](repeating: -1, count: 257)
            if !pick.isEmpty { fill(&pick, first, entry) }
            for (index, item) in items.enumerated().dropLast().reversed() {
                let (other, start) = emit(item, next, follow, &tables)
                entry = add(Step(.choice, cost: isShared && index == 0 ? 0 : 1, next: other, first: tables.place(start.set), firstAtEnd: start.atEnd, firstAtStart: steps[other].kind == .textStart, other: entry, otherTable: tables.place(first.set), otherAtEnd: first.atEnd))
                first = first | start
                if !pick.isEmpty { fill(&pick, start, entry) }
            }
            if !pick.isEmpty {
                picks += pick
                entry = add(Step(.pick, cost: 0, slot: picks.count - pick.count))
            }
            return (entry, first)
        case let .group(group, body):
            guard let slot = groups[group] else { return emit(body, next, follow, &tables) }
            let close = add(Step(.close, next: next, slot: slot))
            let (entry, first) = emit(body, close, follow, &tables)
            return (add(Step(.open, next: entry, slot: slot)), first)
        case let .look(.bytes(set), isNegative):
            return (add(Step(.peek, next: next, table: tables.place(isNegative ? set.inverted : set), otherAtEnd: isNegative)), node.first(before: follow))
        case let .look(body, isNegative):
            let start = steps.count, (other, _) = emit(body, 0, .anything, &tables)
            return (add(Step(isNegative ? .lookAway : .look, next: next, other: other, slot: opensGroup(since: start) ? 1 : 0)), node.first(before: follow))
        case let .whole(body):
            let start = steps.count, (other, _) = emit(body, 0, .anything, &tables)
            return (add(Step(.whole, next: next, other: other, slot: opensGroup(since: start) ? 1 : 0)), body.first(before: follow))
        case let .loop(body, least, most, isGreedy):
            let first = node.first(before: follow), leave = tables.place(follow.set)
            if case let .bytes(set) = body {
                let inner = tables.place(isGreedy ? follow.set.inverted : set & follow.set.inverted)
                return (add(Step(isGreedy ? .run : .lazyRun, next: next, first: inner, table: tables.place(set), otherTable: leave, otherAtEnd: follow.atEnd, least: least, most: most)), first)
            }
            let slot = loops, start = body.first(before: body.first(before: follow) | follow)
            loops += 1
            let sure = isGreedy && most == .max ? Self.sureBytes(body, follow) : .empty
            let loop = add(Step(isGreedy ? .loop : .lazyLoop, next: next, first: tables.place(start.set), firstAtEnd: start.atEnd, table: sure == .empty ? -1 : tables.place(sure), otherTable: leave, otherAtEnd: follow.atEnd, least: least, most: most, slot: slot))
            steps[loop].other = emit(body, loop, start | follow, &tables).0
            return (add(Step(.enter, next: loop, slot: slot)), first)
        case let .reference(group):
            return (add(Step(.reference, next: next, slot: groups[group] ?? 0)), .anything)
        case .textStart: return (add(Step(.textStart, next: next)), follow)
        case .textEnd: return (add(Step(.textEnd, next: next)), node.first(before: follow))
        case .lineStart: return (add(Step(.lineStart, next: next)), follow)
        case .lineEnd: return (add(Step(.lineEnd, next: next)), node.first(before: follow))
        case .wordEdge: return (add(Step(.wordEdge, next: next)), follow)
        case .wordInside: return (add(Step(.wordInside, next: next)), follow)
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
        let openings = program.openings, start = range.lowerBound, end = range.upperBound, isAnchored = program.startsText || program.lineTable >= 0
        var position = start
        while true {
            budget -= 1
            guard budget > 0 else { throw HighlightError.limit }
            if isAnchored {
                if position > start {
                    if program.startsText { return nil }
                    position = pass(program.lineTable, tables, text, position - 1, end) + 1
                    if position > end { return nil }
                }
            } else {
                if position > start || !openings.changesAtStart { position = openings.skip(text, position, min(end - 2, last + 1, position + 32)) }
                if position < end, tables[program.gapTable + Int(text[position])] { position = pass(program.gapTable, tables, text, position, end) }
            }
            if position > last || position == end && !program.start.atEnd { return nil }
            if program.startsWord, position > start, tables[Int(text[position - 1])] {
                position = pass(0, tables, text, position, end)
                if position > last { return nil }
                continue
            }
            guard openings.canStart(text, position, end, isAtStart: position == start) else {
                position += 1
                if position > last { return nil }
                continue
            }
            for slot in 0 ..< program.slots { (opened[slot], closed[slot]) = (0, -1) }
            skipped = position
            let stop = try run(program, tables, text, range, program.entry, position)
            if stop >= 0 {
                let lead = program.lead.flatMap { closed[$0] < opened[$0] ? nil : opened[$0] ..< closed[$0] }
                return HighlightMatch(range: position ..< stop, lead: lead)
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
            budget -= Int(steps[current].cost)
            guard budget > 0 else { throw HighlightError.limit }
            var isMatched = false
            switch steps[current].kind {
            case .accept:
                return position
            case .byte:
                if position < end, Int(text[position]) == steps[current].slot {
                    position += 1
                    isMatched = true
                }
            case .set:
                if position < end, tables[steps[current].table + Int(text[position])] {
                    position += 1
                    isMatched = true
                }
            case .open, .close:
                if !trail.isEmpty { trail.append(.slot(steps[current].slot, from: opened[steps[current].slot], to: closed[steps[current].slot])) }
                if steps[current].kind == .open { opened[steps[current].slot] = position } else { closed[steps[current].slot] = position }
                isMatched = true
            case .reference:
                let from = opened[steps[current].slot], length = closed[steps[current].slot] - from
                if closed[steps[current].slot] >= 0, length >= 0, length <= end - position {
                    budget -= length >> 4
                    isMatched = (0 ..< length).allSatisfy {
                        let left = text[from + $0], right = text[position + $0]
                        return left == right || program.pattern.ignoresCase && ByteSet.lowered(left) == ByteSet.lowered(right)
                    }
                    if isMatched { position += length }
                }
            case .textStart: isMatched = position == range.lowerBound
            case .textEnd: isMatched = position == end
            case .lineStart: isMatched = position == range.lowerBound || isSeparator(position - 1) && (position == end || !splitsLineEnd(position))
            case .lineEnd: isMatched = position == end || isSeparator(position) && (position == range.lowerBound || !splitsLineEnd(position))
            case .wordEdge: isMatched = isWord(position - 1) != isWord(position)
            case .wordInside: isMatched = isWord(position - 1) == isWord(position)
            case .choice:
                let takesFirst = (position < end ? tables[steps[current].first + Int(text[position])] : steps[current].firstAtEnd) && (!steps[current].firstAtStart || position == range.lowerBound)
                let takesOther = position < end ? tables[steps[current].otherTable + Int(text[position])] : steps[current].otherAtEnd
                if takesFirst {
                    if takesOther { trail.append(.step(steps[current].other, at: position)) }
                    isMatched = true
                } else if takesOther {
                    current = steps[current].other
                    continue
                }
            case .pick:
                let entry = Int(program.picks[steps[current].slot + (position < end ? Int(text[position]) : 256)])
                if entry >= 0 {
                    current = entry
                    continue
                }
            case .run:
                let from = position
                position = pass(steps[current].table, tables, text, from, steps[current].most < end - from ? from + steps[current].most : end)
                if position - from >= steps[current].least {
                    if current == program.leadingRun, position - from < steps[current].most { skipped = position }
                    if position - from > steps[current].least { trail.append(.run(current, from: from + steps[current].least, to: position)) }
                    isMatched = position < end ? tables[steps[current].otherTable + Int(text[position])] : steps[current].otherAtEnd
                }
            case .lazyRun:
                var count = 0
                while count < steps[current].least, position < end, tables[steps[current].table + Int(text[position])] { (count, position) = (count + 1, position + 1) }
                budget -= count >> 4
                if count == steps[current].least { isMatched = resume(steps[current], current, tables, text, end, &position, count) }
            case .enter:
                if !trail.isEmpty { trail.append(.loop(steps[current].slot, count: counts[steps[current].slot], start: starts[steps[current].slot])) }
                (counts[steps[current].slot], starts[steps[current].slot]) = (0, -1)
                isMatched = true
            case .loop, .lazyLoop:
                budget -= 1
                if steps[current].table >= 0, position < end, tables[steps[current].table + Int(text[position])] {
                    let from = position
                    position = pass(steps[current].table, tables, text, from, end)
                    trail.append(.loop(steps[current].slot, count: counts[steps[current].slot], start: starts[steps[current].slot]))
                    (counts[steps[current].slot], starts[steps[current].slot]) = (counts[steps[current].slot] + position - from, position - 1)
                }
                let count = counts[steps[current].slot], isStuck = count > 0 && starts[steps[current].slot] == position
                let canRepeat = !isStuck && count < steps[current].most && (position < end ? tables[steps[current].first + Int(text[position])] : steps[current].firstAtEnd)
                let canLeave = (isStuck || count >= steps[current].least) && (position < end ? tables[steps[current].otherTable + Int(text[position])] : steps[current].otherAtEnd)
                if canLeave, steps[current].kind == .lazyLoop || !canRepeat {
                    if canRepeat { trail.append(.lazyLoop(current, at: position)) }
                    isMatched = true
                } else if canRepeat {
                    if canLeave { trail.append(.step(steps[current].next, at: position)) }
                    trail.append(.loop(steps[current].slot, count: count, start: starts[steps[current].slot]))
                    (counts[steps[current].slot], starts[steps[current].slot]) = (count + 1, position)
                    current = steps[current].other
                    continue
                }
            case .peek: isMatched = position < end ? tables[steps[current].table + Int(text[position])] : steps[current].otherAtEnd
            case .look, .lookAway, .whole:
                budget -= 3
                for slot in 0 ..< (steps[current].slot > 0 ? program.slots : 0) { trail.append(.slot(slot, from: opened[slot], to: closed[slot])) }
                let mark = trail.count, found = try run(program, tables, text, range, steps[current].other, position)
                if trail.count > mark { trail.removeLast(trail.count - mark) }
                isMatched = (found >= 0) == (steps[current].kind != .lookAway)
                if steps[current].kind == .whole, found >= 0 { position = found }
            }
            if isMatched {
                current = steps[current].next
                continue
            }
            guard trail.count > bottom, back(steps, tables, text, end, bottom, &current, &position) else { return -1 }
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
