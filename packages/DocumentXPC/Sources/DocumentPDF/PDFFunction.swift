import Foundation

final class PDFFunction {
    private enum Word: String {
        case yes = "true", no = "false", pop, dup, exch, copy, index, roll
        case abs, neg, ceiling, floor, round, truncate, sqrt, sin, cos, ln, log, cvi, cvr, not
        case add, sub, mul, div, idiv, mod, exp, atan, eq, ne, gt, ge, lt, le, and, or, xor, bitshift
    }

    private enum Step { case number(Double), word(Word), branch([Step], [Step]?) }

    private enum Kind {
        case samples([UInt8], bits: Int, sizes: [Int], encode: [Double], decode: [Double])
        case power([Double], [Double], Double)
        case parts([PDFFunction], bounds: [Double], encode: [Double])
        case program([Step])
        case list([PDFFunction])
        case same
    }

    private static let mostOutputs = 32, mostNodes = 1 << 13, mostSteps = 1 << 14

    private let kind: Kind
    private let domain: [Double], range: [Double], budget: PDFBudget, hold: PDFHold
    let outputs: Int

    private init?(_ kind: Kind, _ file: PDFFile, domain: [Double] = [], range: [Double] = [], outputs: Int, memory: Int = 0) {
        guard let hold = file.budget.hold(memory + 512) else { return nil }
        (self.kind, self.domain, self.range, self.outputs, budget, self.hold) = (kind, Array(domain.prefix(64)), range, outputs, file.budget, hold)
    }

    static func read(_ object: PDFObject?, _ file: PDFFile) -> PDFFunction? {
        var nodes = mostNodes
        return read(object, file, 0, &nodes)
    }

    private static func read(_ object: PDFObject?, _ file: PDFFile, _ depth: Int, _ nodes: inout Int) -> PDFFunction? {
        nodes -= 1
        guard depth < 8, nodes > 0, file.budget.spend(256) else { return nil }
        if let list = file.array(object) {
            let functions = list.prefix(mostOutputs).compactMap { read($0, file, depth + 1, &nodes) }
            return functions.count == list.count && !list.isEmpty ? PDFFunction(.list(functions), file, outputs: functions.count) : nil
        }
        if file.name(object) == "Identity" { return PDFFunction(.same, file, outputs: 1) }
        guard let values = file.dictionary(object), let domain = file.numbers(values["Domain"]), domain.count >= 2 else { return nil }
        let range = file.numbers(values["Range"]) ?? []
        guard range.count / 2 <= mostOutputs else { return nil }
        switch file.integer(values["FunctionType"]) {
        case 0:
            guard let stream = file.stream(object), let bytes = PDFFilters.data(stream, file), let bits = file.integer(values["BitsPerSample"]), [1, 2, 4, 8, 12, 16, 24, 32].contains(bits),
                  let sizes = file.numbers(values["Size"])?.compactMap({ PDFCheck.whole($0, 1 ... 65536) }), sizes.count == domain.count / 2, sizes.count <= 6, range.count >= 2 else { return nil }
            var total: Int? = range.count / 2 * bits
            for size in sizes { total = total.flatMap { PDFCheck.product($0, size, most: bytes.count * 8) } }
            guard total != nil else { return nil }
            let encode = file.numbers(values["Encode"]).flatMap { $0.count >= sizes.count * 2 ? Array($0.prefix(sizes.count * 2)) : nil } ?? sizes.flatMap { [0, Double($0 - 1)] }
            let decode = file.numbers(values["Decode"]).flatMap { $0.count >= range.count ? Array($0.prefix(range.count)) : nil } ?? range
            return PDFFunction(.samples(bytes, bits: bits, sizes: sizes, encode: encode, decode: decode), file, domain: domain, range: range, outputs: range.count / 2, memory: bytes.count)
        case 2:
            let first = file.numbers(values["C0"]) ?? [0], last = file.numbers(values["C1"]) ?? [1]
            let count = min(first.count, last.count)
            return (1 ... mostOutputs).contains(count) ? PDFFunction(.power(first, last, file.number(values["N"]) ?? 1), file, domain: domain, range: range, outputs: count) : nil
        case 3:
            guard let parts = file.array(values["Functions"])?.prefix(4096).compactMap({ read($0, file, depth + 1, &nodes) }), let first = parts.first,
                  let bounds = file.numbers(values["Bounds"]), let encode = file.numbers(values["Encode"]), bounds.count == parts.count - 1, encode.count >= parts.count * 2 else { return nil }
            return PDFFunction(.parts(parts, bounds: bounds, encode: Array(encode.prefix(parts.count * 2))), file, domain: domain, range: range, outputs: first.outputs, memory: parts.count * 32)
        case 4:
            guard let stream = file.stream(object), let bytes = PDFFilters.data(stream, file), range.count >= 2 else { return nil }
            var lexer = PDFLexer(bytes), room = 1 << 16
            guard lexer.next()?.word == "{", let program = program(&lexer, 0, &room) else { return nil }
            nodes -= (1 << 16 - room) / 64
            return PDFFunction(.program(program), file, domain: domain, range: range, outputs: range.count / 2, memory: (1 << 16 - room) * 24)
        default: return nil
        }
    }

    private static func program(_ lexer: inout PDFLexer, _ depth: Int, _ room: inout Int) -> [Step]? {
        guard depth < 32 else { return nil }
        var steps: [Step] = [], blocks: [[Step]] = []
        while let object = lexer.next(), room > 0 {
            room -= 1
            switch object {
            case let .number(value): steps.append(.number(value))
            case let .bool(value): steps.append(.word(value ? .yes : .no))
            case .word("{"):
                guard let block = program(&lexer, depth + 1, &room) else { return nil }
                blocks.append(block)
            case .word("}"): return steps
            case .word("if"):
                guard let first = blocks.popLast() else { return nil }
                steps.append(.branch(first, nil))
            case .word("ifelse"):
                guard let second = blocks.popLast(), let first = blocks.popLast() else { return nil }
                steps.append(.branch(first, second))
            case let .word(name):
                guard let word = Word(rawValue: name) else { return nil }
                steps.append(.word(word))
            default: return nil
            }
        }
        return nil
    }

    func callAsFunction(_ inputs: [Double]) -> [Double] {
        guard budget.spend(16 + outputs * 8) else { return [Double](repeating: 0, count: outputs) }
        if case .same = kind { return inputs }
        if case let .list(functions) = kind { return functions.map { $0(inputs).first ?? 0 } }
        var values = inputs
        for index in values.indices where index * 2 + 1 < domain.count { values[index] = max(domain[index * 2], min(domain[index * 2 + 1], values[index])) }
        var result = found(values)
        for index in result.indices {
            if index * 2 + 1 < range.count { result[index] = max(range[index * 2], min(range[index * 2 + 1], result[index])) }
            if !result[index].isFinite { result[index] = 0 }
        }
        return result
    }

    private func found(_ values: [Double]) -> [Double] {
        switch kind {
        case .same, .list: return values
        case let .power(first, last, exponent):
            let power = exponent == 1 ? values.first ?? 0 : pow(values.first ?? 0, exponent)
            return (0 ..< outputs).map { first[$0] + power * (last[$0] - first[$0]) }
        case let .parts(parts, bounds, encode):
            budget.spend(bounds.count)
            let value = values.first ?? 0, index = bounds.firstIndex { value < $0 } ?? parts.count - 1
            let low = index == 0 ? domain[0] : bounds[index - 1], high = index == bounds.count ? domain[1] : bounds[index]
            let share = high > low ? (value - low) / (high - low) : 0
            return parts[index]([encode[index * 2] + share * (encode[index * 2 + 1] - encode[index * 2])])
        case let .samples(bytes, bits, sizes, encode, decode):
            budget.spend((outputs + sizes.count) * 16, 1 << sizes.count)
            return sample(values, bytes, bits, sizes, encode, decode)
        case let .program(steps):
            var stack = values, room = Self.mostSteps
            Self.run(steps, &stack, &room)
            budget.spend(Self.mostSteps - room, 32)
            return Array(stack.suffix(outputs)) + [Double](repeating: 0, count: max(0, outputs - stack.count))
        }
    }

    private func sample(_ values: [Double], _ bytes: [UInt8], _ bits: Int, _ sizes: [Int], _ encode: [Double], _ decode: [Double]) -> [Double] {
        var floors: [Int] = [], shares: [Double] = []
        for index in sizes.indices {
            let value = index < values.count ? values[index] : 0, low = domain[index * 2], high = domain[index * 2 + 1]
            let place = encode[index * 2] + (high > low ? (value - low) / (high - low) : 0) * (encode[index * 2 + 1] - encode[index * 2])
            let inside = max(0, min(Double(sizes[index] - 1), place.isFinite ? place : 0)), floor = min(Int(inside), max(0, sizes[index] - 2))
            floors.append(floor)
            shares.append(inside - Double(floor))
        }
        var sums = [Double](repeating: 0, count: outputs)
        let highest = bits == 32 ? 4_294_967_295.0 : Double(1 << bits - 1)
        for corner in 0 ..< 1 << sizes.count {
            var weight = 1.0, place = 0, step = 1
            for index in sizes.indices {
                let isUpper = corner >> index & 1 != 0
                weight *= isUpper ? shares[index] : 1 - shares[index]
                place += min(sizes[index] - 1, floors[index] + (isUpper ? 1 : 0)) * step
                step *= sizes[index]
            }
            guard weight > 0 else { continue }
            for output in 0 ..< outputs { sums[output] += weight * Double(Self.bits(bytes, (place * outputs + output) * bits, bits)) }
        }
        return (0 ..< outputs).map { output -> Double in
            let low = decode[output * 2]
            return low + sums[output] / highest * (decode[output * 2 + 1] - low)
        }
    }

    static func bits(_ bytes: [UInt8], _ start: Int, _ count: Int) -> Int {
        var value = 0, at = start, left = count
        while left > 0 {
            guard at >> 3 < bytes.count else { return value << left }
            let take = min(left, 8 - at & 7)
            value = value << take | Int(bytes[at >> 3]) >> (8 - at & 7 - take) & (1 << take - 1)
            at += take
            left -= take
        }
        return value
    }

    private static func run(_ steps: [Step], _ stack: inout [Double], _ room: inout Int) {
        func whole(_ value: Double) -> Int { PDFCheck.nearest(value.isFinite ? value : 0, -2_147_483_648 ... 2_147_483_647) }
        for step in steps {
            room -= 1
            guard room > 0, stack.count < 256 else { return }
            switch step {
            case let .number(value): stack.append(value)
            case let .branch(first, second):
                guard let test = stack.popLast() else { return }
                if test != 0 { run(first, &stack, &room) } else if let second { run(second, &stack, &room) }
            case let .word(word):
                switch word {
                case .yes: stack.append(1)
                case .no: stack.append(0)
                case .pop: _ = stack.popLast()
                case .dup: if let last = stack.last { stack.append(last) }
                case .exch: if stack.count > 1 { stack.swapAt(stack.count - 1, stack.count - 2) }
                case .copy:
                    let count = whole(stack.popLast() ?? 0)
                    room -= max(0, min(128, count)) / 8
                    if count > 0, count <= stack.count, count <= 128 { stack += stack.suffix(count) }
                case .index:
                    let index = whole(stack.popLast() ?? 0)
                    if index >= 0, index < stack.count { stack.append(stack[stack.count - 1 - index]) }
                case .roll:
                    let turn = whole(stack.popLast() ?? 0), count = whole(stack.popLast() ?? 0)
                    guard count > 0, count <= stack.count else { continue }
                    room -= count / 8
                    let values = Array(stack.suffix(count)), start = stack.count - count
                    for index in 0 ..< count { stack[start + ((index + turn) % count + count) % count] = values[index] }
                case .abs, .neg, .ceiling, .floor, .round, .truncate, .sqrt, .sin, .cos, .ln, .log, .cvi, .cvr, .not:
                    guard let value = stack.popLast() else { return }
                    stack.append(single(word, value))
                default:
                    guard let second = stack.popLast(), let first = stack.popLast() else { return }
                    stack.append(pair(word, first, second, whole))
                }
            }
        }
    }

    private static func single(_ word: Word, _ value: Double) -> Double {
        switch word {
        case .abs: return abs(value)
        case .neg: return -value
        case .ceiling: return value.rounded(.up)
        case .floor: return value.rounded(.down)
        case .round: return (value + 0.5).rounded(.down)
        case .truncate, .cvi: return value.rounded(.towardZero)
        case .sqrt: return max(0, value).squareRoot()
        case .sin: return sin(value * .pi / 180)
        case .cos: return cos(value * .pi / 180)
        case .ln: return log(value)
        case .log: return log10(value)
        case .not: return value == 0 ? 1 : value == 1 ? 0 : -value - 1
        default: return value
        }
    }

    private static func pair(_ word: Word, _ first: Double, _ second: Double, _ whole: (Double) -> Int) -> Double {
        switch word {
        case .add: return first + second
        case .sub: return first - second
        case .mul: return first * second
        case .div: return second == 0 ? 0 : first / second
        case .idiv: return second == 0 ? 0 : (first / second).rounded(.towardZero)
        case .mod: return second == 0 ? 0 : first.truncatingRemainder(dividingBy: second)
        case .exp: return pow(first, second)
        case .atan:
            let angle = atan2(first, second) * 180 / .pi
            return angle < 0 ? angle + 360 : angle
        case .eq: return first == second ? 1 : 0
        case .ne: return first != second ? 1 : 0
        case .gt: return first > second ? 1 : 0
        case .ge: return first >= second ? 1 : 0
        case .lt: return first < second ? 1 : 0
        case .le: return first <= second ? 1 : 0
        case .and: return Double(whole(first) & whole(second))
        case .or: return Double(whole(first) | whole(second))
        case .xor: return Double(whole(first) ^ whole(second))
        case .bitshift:
            let shift = max(-31, min(31, whole(second)))
            return Double(Int32(truncatingIfNeeded: shift >= 0 ? whole(first) << shift : whole(first) >> -shift))
        default: return 0
        }
    }
}
