import Foundation

final class PDFFunction {
    private indirect enum Step { case number(Double), word(String), branch([Step], [Step]?) }

    private enum Kind {
        case samples([UInt8], bits: Int, sizes: [Int], encode: [Double], decode: [Double])
        case power([Double], [Double], Double)
        case parts([PDFFunction], bounds: [Double], encode: [Double])
        case program([Step])
        case list([PDFFunction])
        case same
    }

    private let kind: Kind
    private let domain: [Double], range: [Double]
    let outputs: Int

    private init(_ kind: Kind, domain: [Double] = [], range: [Double] = [], outputs: Int) {
        (self.kind, self.domain, self.range, self.outputs) = (kind, domain, range, outputs)
    }

    static func read(_ object: PDFObject?, _ file: PDFFile, _ depth: Int = 0) -> PDFFunction? {
        guard depth < 8 else { return nil }
        if let list = file.array(object) {
            let functions = list.prefix(32).compactMap { read($0, file, depth + 1) }
            return functions.count == list.count && !list.isEmpty ? PDFFunction(.list(functions), outputs: functions.count) : nil
        }
        if file.name(object) == "Identity" { return PDFFunction(.same, outputs: 1) }
        guard let values = file.dictionary(object), let domain = file.numbers(values["Domain"]), domain.count >= 2 else { return nil }
        let range = file.numbers(values["Range"]) ?? []
        switch file.integer(values["FunctionType"]) {
        case 0:
            guard let stream = file.stream(object), let bytes = PDFFilters.data(stream, file), let bits = file.integer(values["BitsPerSample"]), [1, 2, 4, 8, 12, 16, 24, 32].contains(bits),
                  let sizes = file.numbers(values["Size"])?.map({ Int(max(1, min(65536, $0))) }), sizes.count == domain.count / 2, sizes.count <= 6, range.count >= 2 else { return nil }
            let total = sizes.reduce(1) { min(1 << 28, $0 * $1) }
            guard total * (range.count / 2) * bits <= bytes.count * 8 else { return nil }
            let encode = file.numbers(values["Encode"]).flatMap { $0.count >= sizes.count * 2 ? $0 : nil } ?? sizes.flatMap { [0, Double($0 - 1)] }
            let decode = file.numbers(values["Decode"]).flatMap { $0.count >= range.count ? $0 : nil } ?? range
            return PDFFunction(.samples(bytes, bits: bits, sizes: sizes, encode: encode, decode: decode), domain: domain, range: range, outputs: range.count / 2)
        case 2:
            let first = file.numbers(values["C0"]) ?? [0], last = file.numbers(values["C1"]) ?? [1]
            let count = min(first.count, last.count)
            return count > 0 ? PDFFunction(.power(first, last, file.number(values["N"]) ?? 1), domain: domain, range: range, outputs: count) : nil
        case 3:
            guard let parts = file.array(values["Functions"])?.prefix(4096).compactMap({ read($0, file, depth + 1) }), let first = parts.first,
                  let bounds = file.numbers(values["Bounds"]), let encode = file.numbers(values["Encode"]), bounds.count == parts.count - 1, encode.count >= parts.count * 2 else { return nil }
            return PDFFunction(.parts(parts, bounds: bounds, encode: encode), domain: domain, range: range, outputs: first.outputs)
        case 4:
            guard let stream = file.stream(object), let bytes = PDFFilters.data(stream, file), range.count >= 2 else { return nil }
            var lexer = PDFLexer(bytes), room = 1 << 16
            guard lexer.next()?.word == "{", let program = program(&lexer, 0, &room) else { return nil }
            return PDFFunction(.program(program), domain: domain, range: range, outputs: range.count / 2)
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
            case let .bool(value): steps.append(.word(value ? "true" : "false"))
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
            case let .word(word): steps.append(.word(word))
            default: return nil
            }
        }
        return nil
    }

    func callAsFunction(_ inputs: [Double]) -> [Double] {
        if case let .list(functions) = kind { return functions.map { $0(inputs).first ?? 0 } }
        var values = inputs
        for index in values.indices where index * 2 + 1 < domain.count { values[index] = max(domain[index * 2], min(domain[index * 2 + 1], values[index])) }
        var result: [Double]
        switch kind {
        case .same, .list: return inputs
        case let .power(first, last, exponent):
            let power = exponent == 1 ? values.first ?? 0 : pow(values.first ?? 0, exponent)
            result = (0 ..< outputs).map { first[$0] + power * (last[$0] - first[$0]) }
        case let .parts(parts, bounds, encode):
            let value = values.first ?? 0, index = bounds.firstIndex { value < $0 } ?? parts.count - 1
            let low = index == 0 ? domain[0] : bounds[index - 1], high = index == bounds.count ? domain[1] : bounds[index]
            let share = high > low ? (value - low) / (high - low) : 0
            result = parts[index]([encode[index * 2] + share * (encode[index * 2 + 1] - encode[index * 2])])
        case let .samples(bytes, bits, sizes, encode, decode): result = sample(values, bytes, bits, sizes, encode, decode)
        case let .program(steps):
            var stack = values, room = 1 << 14
            Self.run(steps, &stack, &room)
            result = Array(stack.suffix(outputs))
            while result.count < outputs { result.append(0) }
        }
        for index in result.indices {
            if index * 2 + 1 < range.count { result[index] = max(range[index * 2], min(range[index * 2 + 1], result[index])) }
            if !result[index].isFinite { result[index] = 0 }
        }
        return result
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
        func whole(_ value: Double) -> Int { Int(max(-2_147_483_648, min(2_147_483_647, value.isFinite ? value : 0))) }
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
                case "true": stack.append(1)
                case "false": stack.append(0)
                case "pop": _ = stack.popLast()
                case "dup": if let last = stack.last { stack.append(last) }
                case "exch": if stack.count > 1 { stack.swapAt(stack.count - 1, stack.count - 2) }
                case "copy":
                    let count = whole(stack.popLast() ?? 0)
                    if count > 0, count <= stack.count, count <= 128 { stack += stack.suffix(count) }
                case "index":
                    let index = whole(stack.popLast() ?? 0)
                    if index >= 0, index < stack.count { stack.append(stack[stack.count - 1 - index]) }
                case "roll":
                    let turn = whole(stack.popLast() ?? 0), count = whole(stack.popLast() ?? 0)
                    guard count > 0, count <= stack.count else { continue }
                    let values = Array(stack.suffix(count)), start = stack.count - count
                    for index in 0 ..< count { stack[start + ((index + turn) % count + count) % count] = values[index] }
                case "abs", "neg", "ceiling", "floor", "round", "truncate", "sqrt", "sin", "cos", "ln", "log", "cvi", "cvr", "not":
                    guard let value = stack.popLast() else { return }
                    stack.append(single(word, value))
                default:
                    guard let second = stack.popLast(), let first = stack.popLast() else { return }
                    stack.append(pair(word, first, second, whole))
                }
            }
        }
    }

    private static func single(_ word: String, _ value: Double) -> Double {
        switch word {
        case "abs": return abs(value)
        case "neg": return -value
        case "ceiling": return value.rounded(.up)
        case "floor": return value.rounded(.down)
        case "round": return (value + 0.5).rounded(.down)
        case "truncate", "cvi": return value.rounded(.towardZero)
        case "sqrt": return max(0, value).squareRoot()
        case "sin": return sin(value * .pi / 180)
        case "cos": return cos(value * .pi / 180)
        case "ln": return log(value)
        case "log": return log10(value)
        case "not": return value == 0 ? 1 : value == 1 ? 0 : -value - 1
        default: return value
        }
    }

    private static func pair(_ word: String, _ first: Double, _ second: Double, _ whole: (Double) -> Int) -> Double {
        switch word {
        case "add": return first + second
        case "sub": return first - second
        case "mul": return first * second
        case "div": return second == 0 ? 0 : first / second
        case "idiv": return second == 0 ? 0 : (first / second).rounded(.towardZero)
        case "mod": return second == 0 ? 0 : first.truncatingRemainder(dividingBy: second)
        case "exp": return pow(first, second)
        case "atan":
            let angle = atan2(first, second) * 180 / .pi
            return angle < 0 ? angle + 360 : angle
        case "eq": return first == second ? 1 : 0
        case "ne": return first != second ? 1 : 0
        case "gt": return first > second ? 1 : 0
        case "ge": return first >= second ? 1 : 0
        case "lt": return first < second ? 1 : 0
        case "le": return first <= second ? 1 : 0
        case "and": return Double(whole(first) & whole(second))
        case "or": return Double(whole(first) | whole(second))
        case "xor": return Double(whole(first) ^ whole(second))
        case "bitshift":
            let shift = max(-31, min(31, whole(second)))
            return Double(Int32(truncatingIfNeeded: shift >= 0 ? whole(first) << shift : whole(first) >> -shift))
        default: return 0
        }
    }
}
