import Foundation
import PathRaster

struct PDFPen {
    private(set) var contours: [PDFContour] = []
    var at = PDFPoint()
    private var isOpen = false

    mutating func move(_ step: PDFPoint) {
        at += step
        isOpen = false
    }

    mutating func line(_ step: PDFPoint) {
        open()
        at += step
        contours[contours.count - 1].line(to: at)
    }

    mutating func curve(_ first: PDFPoint, _ second: PDFPoint, _ third: PDFPoint) {
        open()
        let one = at + first, two = one + second
        at = two + third
        contours[contours.count - 1].points += [one, two, at]
    }

    mutating func close() { isOpen = false }
    mutating func add(_ more: [PDFContour]) { contours += more }

    private mutating func open() {
        guard !isOpen else { return }
        contours.append(PDFContour(at))
        contours[contours.count - 1].isClosed = true
        isOpen = true
    }
}

final class PDFCompactFont {
    private static let mostSteps = 1 << 16, mostSubroutines = 1 << 18

    private let file: FontBytes, budget: PDFBudget
    private var charstrings: [FontBytes] = [], shared: [FontBytes] = [], own: [[FontBytes]] = [], owners: [Int] = [], matrices: [PDFMatrix] = []
    private var matrix = PDFMatrix(0.001, 0, 0, 0.001)
    private(set) var isKeyed = false
    private var hold: PDFHold?
    private(set) var codes: [Int: Int] = [:]
    private var glyphs: [Int: Int] = [:], names: [String: Int] = [:]
    var count: Int { charstrings.count }

    init?(_ file: FontBytes, _ budget: PDFBudget) {
        (self.file, self.budget) = (file, budget)
        guard let header = file.uint(2, 1), let (_, afterNames) = Self.list(file, header, budget), let (tops, afterTops) = Self.list(file, afterNames, budget), let top = tops.first,
              let (strings, afterStrings) = Self.list(file, afterTops, budget), let (subroutines, _) = Self.list(file, afterStrings, budget) else { return nil }
        let values = Self.dictionary(top, budget)
        guard let place = values[17]?.first, let (charstrings, _) = Self.list(file, Self.whole(place), budget), !charstrings.isEmpty else { return nil }
        (self.charstrings, shared) = (charstrings, subroutines)
        if let numbers = values[1207], numbers.count == 6 { matrix = PDFMatrix(numbers) }
        isKeyed = values[1230] != nil
        func privates(_ values: [Int: [Double]]) -> [FontBytes] {
            guard let place = values[18], place.count == 2, let part = file.part(Self.whole(place[1]), Self.whole(place[0])), let start = Self.dictionary(part, budget)[19]?.first else { return [] }
            return Self.list(file, Self.whole(place[1]) + Self.whole(start), budget)?.0 ?? []
        }
        if isKeyed, let place = values[1236]?.first, let (parts, _) = Self.list(file, Self.whole(place), budget) {
            for part in parts.prefix(256) where own.reduce(0, { $0 + $1.count }) < Self.mostSubroutines {
                let inner = Self.dictionary(part, budget)
                own.append(privates(inner))
                matrices.append(inner[1207].flatMap { $0.count == 6 ? PDFMatrix($0) : nil } ?? PDFMatrix())
            }
            if values[1207] == nil {
                let isScaled = matrices.contains { abs($0.a) < 0.1 }
                matrix = isScaled ? PDFMatrix() : matrix
            }
            readOwners(Self.whole(values[1237]?.first ?? 0))
        } else {
            own = [privates(values)]
        }
        let kinds = readKinds(Self.whole(values[15]?.first ?? 0))
        for (glyph, kind) in kinds.enumerated() where glyph < charstrings.count && glyphs[kind] == nil {
            glyphs[kind] = glyph
            if !isKeyed {
                let name = kind == 0 ? ".notdef" : kind <= PDFNames.standard.count ? PDFNames.standard[kind - 1] : kind >= 391 && kind - 391 < strings.count ? String(decoding: strings[kind - 391].bytes, as: UTF8.self) : ""
                if names[name] == nil { names[name] = glyph }
            }
        }
        if !isKeyed { readCodes(Self.whole(values[16]?.first ?? 0)) }
        guard let hold = budget.hold((charstrings.count + shared.count + own.reduce(0) { $0 + $1.count }) * 48 + (glyphs.count + owners.count) * 48 + names.count * 96) else { return nil }
        self.hold = hold
    }

    private static func whole(_ value: Double) -> Int { PDFCheck.nearest(value.isFinite ? value : 0, -1_000_000_000 ... 1_000_000_000) }

    private static func list(_ file: FontBytes, _ start: Int, _ budget: PDFBudget) -> ([FontBytes], Int)? {
        guard let count = file.uint(start, 2) else { return nil }
        guard count > 0 else { return ([], start + 2) }
        guard let size = file.uint(start + 2, 1), (1 ... 4).contains(size), budget.spend(count, 16) else { return nil }
        let base = start + 2 + (count + 1) * size
        var parts: [FontBytes] = [], from = file.uint(start + 3, size) ?? 1
        for index in 1 ... count {
            guard let to = file.uint(start + 3 + index * size, size), to >= from, let part = file.part(base + from, to - from) else { return nil }
            parts.append(part)
            from = to
        }
        return (parts, base + from)
    }

    private static func dictionary(_ file: FontBytes, _ budget: PDFBudget) -> [Int: [Double]] {
        let file = FontBytes(file.bytes.prefix(1 << 16))
        guard budget.spend(file.count, 16) else { return [:] }
        var values: [Int: [Double]] = [:], stack: [Double] = [], at = 0
        while let byte = file.uint(at, 1) {
            at += 1
            switch byte {
            case 0 ... 21:
                var key = byte
                if byte == 12 {
                    key = 1200 + (file.uint(at, 1) ?? 0)
                    at += 1
                }
                values[key] = stack
                stack = []
            case 28:
                stack.append(file.short(at) ?? 0)
                at += 2
            case 29:
                stack.append(Double(Int32(truncatingIfNeeded: file.uint(at, 4) ?? 0)))
                at += 4
            case 30:
                var text = ""
                reading: while let pair = file.uint(at, 1) {
                    at += 1
                    for digit in [pair >> 4, pair & 15] {
                        switch digit {
                        case 0 ... 9: text += String(digit)
                        case 10: text += "."
                        case 11: text += "e"
                        case 12: text += "e-"
                        case 14: text += "-"
                        default: break reading
                        }
                    }
                }
                stack.append(Double(text) ?? 0)
            case 32 ... 246: stack.append(Double(byte - 139))
            case 247 ... 250:
                stack.append(Double((byte - 247) * 256 + (file.uint(at, 1) ?? 0) + 108))
                at += 1
            case 251 ... 254:
                stack.append(Double(-(byte - 251) * 256 - (file.uint(at, 1) ?? 0) - 108))
                at += 1
            default: break
            }
            if stack.count > 512 { return values }
        }
        return values
    }

    private func readOwners(_ start: Int) {
        owners = [Int](repeating: 0, count: charstrings.count)
        guard start > 0, let format = file.uint(start, 1) else { return }
        if format == 0 {
            for index in owners.indices { owners[index] = file.uint(start + 1 + index, 1) ?? 0 }
        } else if format == 3, let count = file.uint(start + 1, 2) {
            for index in 0 ..< count {
                guard let first = file.uint(start + 3 + index * 3, 2), let owner = file.uint(start + 5 + index * 3, 1), let next = file.uint(start + 6 + index * 3, 2), next >= first else { return }
                for glyph in min(first, owners.count) ..< max(min(first, owners.count), min(next, owners.count)) { owners[glyph] = owner }
            }
        }
    }

    private func readKinds(_ start: Int) -> [Int] {
        guard start > 2 else { return Array(0 ..< (start == 0 ? min(229, charstrings.count) : 1)) }
        var kinds = [0], at = start + 1
        guard let format = file.uint(start, 1) else { return kinds }
        while kinds.count < charstrings.count, let first = file.uint(at, 2) {
            at += 2
            guard format > 0 else {
                kinds.append(first)
                continue
            }
            guard let left = file.uint(at, format == 1 ? 1 : 2) else { break }
            at += format == 1 ? 1 : 2
            kinds += first ... first + min(left, charstrings.count - kinds.count)
        }
        return kinds
    }

    private func readCodes(_ start: Int) {
        guard start > 1 else {
            for (code, name) in PDFNames.standardCodes { if let glyph = names[name] { codes[code] = glyph } }
            return
        }
        guard let format = file.uint(start, 1), let count = file.uint(start + 1, 1) else { return }
        var at = start + 2, glyph = 1
        for _ in 0 ..< count {
            guard let first = file.uint(at, 1) else { return }
            if format & 127 == 0 {
                codes[first] = glyph
                (at, glyph) = (at + 1, glyph + 1)
            } else {
                for code in first ... first + (file.uint(at + 1, 1) ?? 0) {
                    codes[code] = glyph
                    glyph += 1
                }
                at += 2
            }
        }
        if format & 128 != 0, let extra = file.uint(at, 1) {
            for index in 0 ..< extra { if let code = file.uint(at + 1 + index * 3, 1), let kind = file.uint(at + 2 + index * 3, 2), let glyph = glyphs[kind] { codes[code] = glyph } }
        }
    }

    func glyph(named name: String) -> Int? { names[name] }
    func glyph(keyed key: Int) -> Int? { isKeyed ? glyphs[key] : key < charstrings.count ? key : nil }

    func outline(_ glyph: Int) -> [PDFContour] {
        guard charstrings.indices.contains(glyph), !budget.isSpent else { return [] }
        let owner = owners.indices.contains(glyph) ? owners[glyph] : 0
        var pen = PDFPen(), room = Self.mostSteps
        run(glyph, own.indices.contains(owner) ? own[owner] : [], &pen, &room, 0)
        budget.spend(Self.mostSteps - room, 32)
        let matrix = (matrices.indices.contains(owner) ? matrices[owner] : PDFMatrix()) * matrix
        return pen.contours.map { PDFContour(points: $0.points.map { matrix($0) }, isClosed: true) }
    }

    private func run(_ glyph: Int, _ own: [FontBytes], _ pen: inout PDFPen, _ room: inout Int, _ depth: Int) {
        var stack: [Double] = [], hints = 0, hasWidth = false, held = [Double](repeating: 0, count: 32), calls: [(FontBytes, Int)] = [], code = charstrings[glyph], at = 0
        func bias(_ count: Int) -> Int { count < 1240 ? 107 : count < 33900 ? 1131 : 32768 }
        func width(_ isExtra: Bool) {
            if !hasWidth, isExtra, !stack.isEmpty { stack.removeFirst() }
            hasWidth = true
        }
        func value(_ index: Int) -> Double { index < stack.count ? stack[index] : 0 }
        while true {
            guard room > 0, stack.count <= 256 else { return }
            room -= 1
            guard let byte = code.uint(at, 1) else {
                guard let last = calls.popLast() else { return }
                (code, at) = last
                continue
            }
            at += 1
            switch byte {
            case 28:
                stack.append(code.short(at) ?? 0)
                at += 2
            case 32 ... 246: stack.append(Double(byte - 139))
            case 247 ... 250:
                stack.append(Double((byte - 247) * 256 + (code.uint(at, 1) ?? 0) + 108))
                at += 1
            case 251 ... 254:
                stack.append(Double(-(byte - 251) * 256 - (code.uint(at, 1) ?? 0) - 108))
                at += 1
            case 255:
                stack.append(Double(Int32(truncatingIfNeeded: code.uint(at, 4) ?? 0)) / 65536)
                at += 4
            case 1, 3, 18, 23:
                width(stack.count % 2 == 1)
                hints += stack.count / 2
                stack = []
            case 19, 20:
                width(stack.count % 2 == 1)
                hints += stack.count / 2
                at += (hints + 7) / 8
                stack = []
            case 21:
                width(stack.count > 2)
                pen.move(PDFPoint(value(0), value(1)))
                stack = []
            case 22:
                width(stack.count > 1)
                pen.move(PDFPoint(value(0), 0))
                stack = []
            case 4:
                width(stack.count > 1)
                pen.move(PDFPoint(0, value(0)))
                stack = []
            case 5:
                for index in stride(from: 0, to: stack.count - 1, by: 2) { pen.line(PDFPoint(stack[index], stack[index + 1])) }
                stack = []
            case 6, 7:
                for (index, step) in stack.enumerated() { pen.line((index % 2 == 0) == (byte == 6) ? PDFPoint(step, 0) : PDFPoint(0, step)) }
                stack = []
            case 8, 24, 25:
                var index = 0
                if byte == 25 {
                    while index + 8 <= stack.count {
                        pen.line(PDFPoint(stack[index], stack[index + 1]))
                        index += 2
                    }
                }
                while index + 6 <= stack.count {
                    pen.curve(PDFPoint(stack[index], stack[index + 1]), PDFPoint(stack[index + 2], stack[index + 3]), PDFPoint(stack[index + 4], stack[index + 5]))
                    index += 6
                }
                if byte == 24, index + 2 <= stack.count { pen.line(PDFPoint(stack[index], stack[index + 1])) }
                stack = []
            case 26, 27:
                var index = stack.count % 4 == 0 ? 0 : 1, side = index == 1 ? stack[0] : 0
                while index + 4 <= stack.count {
                    let middle = PDFPoint(stack[index + 1], stack[index + 2])
                    if byte == 26 { pen.curve(PDFPoint(side, stack[index]), middle, PDFPoint(0, stack[index + 3])) } else { pen.curve(PDFPoint(stack[index], side), middle, PDFPoint(stack[index + 3], 0)) }
                    side = 0
                    index += 4
                }
                stack = []
            case 30, 31:
                var index = 0, isAcross = byte == 31
                while index + 4 <= stack.count {
                    let last = stack.count - index == 5 ? stack[index + 4] : 0, middle = PDFPoint(stack[index + 1], stack[index + 2])
                    if isAcross { pen.curve(PDFPoint(stack[index], 0), middle, PDFPoint(last, stack[index + 3])) } else { pen.curve(PDFPoint(0, stack[index]), middle, PDFPoint(stack[index + 3], last)) }
                    isAcross.toggle()
                    index += 4
                }
                stack = []
            case 10, 29:
                let list = byte == 10 ? own : shared, index = Self.whole(stack.popLast() ?? 0) + bias(list.count)
                guard list.indices.contains(index), calls.count < 16 else { return }
                calls.append((code, at))
                (code, at) = (list[index], 0)
            case 11:
                guard let last = calls.popLast() else { return }
                (code, at) = last
            case 14:
                if stack.count >= 4, depth == 0 {
                    let part = Array(stack.suffix(4))
                    for (code, origin) in [(part[2], PDFPoint()), (part[3], PDFPoint(part[0], part[1]))] {
                        guard let name = PDFNames.standardCodes[Self.whole(code)], let glyph = names[name] else { continue }
                        var inner = PDFPen()
                        inner.at = origin
                        run(glyph, own, &inner, &room, 1)
                        pen.add(inner.contours)
                    }
                }
                return
            case 12:
                let next = code.uint(at, 1) ?? 0
                at += 1
                switch next {
                case 34:
                    pen.curve(PDFPoint(value(0), 0), PDFPoint(value(1), value(2)), PDFPoint(value(3), 0))
                    pen.curve(PDFPoint(value(4), 0), PDFPoint(value(5), -value(2)), PDFPoint(value(6), 0))
                    stack = []
                case 35:
                    pen.curve(PDFPoint(value(0), value(1)), PDFPoint(value(2), value(3)), PDFPoint(value(4), value(5)))
                    pen.curve(PDFPoint(value(6), value(7)), PDFPoint(value(8), value(9)), PDFPoint(value(10), value(11)))
                    stack = []
                case 36:
                    pen.curve(PDFPoint(value(0), value(1)), PDFPoint(value(2), value(3)), PDFPoint(value(4), 0))
                    pen.curve(PDFPoint(value(5), 0), PDFPoint(value(6), value(7)), PDFPoint(value(8), -(value(1) + value(3) + value(7))))
                    stack = []
                case 37:
                    let sum = PDFPoint(value(0) + value(2) + value(4) + value(6) + value(8), value(1) + value(3) + value(5) + value(7) + value(9))
                    pen.curve(PDFPoint(value(0), value(1)), PDFPoint(value(2), value(3)), PDFPoint(value(4), value(5)))
                    pen.curve(PDFPoint(value(6), value(7)), PDFPoint(value(8), value(9)), abs(sum.x) > abs(sum.y) ? PDFPoint(value(10), -sum.y) : PDFPoint(-sum.x, value(10)))
                    stack = []
                default:
                    room -= stack.count / 8
                    Self.count(next, &stack, &held)
                }
            default: stack = []
            }
        }
    }

    private static func count(_ word: Int, _ stack: inout [Double], _ held: inout [Double]) {
        func pop() -> Double { stack.popLast() ?? 0 }
        switch word {
        case 9: stack.append(abs(pop()))
        case 10, 11, 12, 24, 3, 4, 15:
            let second = pop(), first = pop()
            switch word {
            case 10: stack.append(first + second)
            case 11: stack.append(first - second)
            case 12: stack.append(second == 0 ? 0 : first / second)
            case 24: stack.append(first * second)
            case 3: stack.append(first != 0 && second != 0 ? 1 : 0)
            case 4: stack.append(first != 0 || second != 0 ? 1 : 0)
            default: stack.append(first == second ? 1 : 0)
            }
        case 5: stack.append(pop() == 0 ? 1 : 0)
        case 14: stack.append(-pop())
        case 18: _ = pop()
        case 20:
            let index = whole(pop()), value = pop()
            if held.indices.contains(index) { held[index] = value }
        case 21:
            let index = whole(pop())
            stack.append(held.indices.contains(index) ? held[index] : 0)
        case 22:
            let second = pop(), first = pop(), other = pop(), value = pop()
            stack.append(first <= second ? value : other)
        case 23: stack.append(0.5)
        case 26: stack.append(max(0, pop()).squareRoot())
        case 27: stack.append(stack.last ?? 0)
        case 28: if stack.count > 1 { stack.swapAt(stack.count - 1, stack.count - 2) }
        case 29:
            let index = max(0, whole(pop()))
            stack.append(index < stack.count ? stack[stack.count - 1 - index] : 0)
        case 30:
            let turn = whole(pop()), size = whole(pop())
            guard size > 0, size <= stack.count else { return }
            let values = Array(stack.suffix(size)), start = stack.count - size
            for index in 0 ..< size { stack[start + ((index + turn) % size + size) % size] = values[index] }
        default: stack = []
        }
    }
}

final class PDFType1Font {
    private static let mostSteps = 1 << 16

    private let budget: PDFBudget
    private var charstrings: [String: [UInt8]] = [:], subroutines: [Int: [UInt8]] = [:]
    private var matrix = PDFMatrix(0.001, 0, 0, 0.001)
    private(set) var codes: [Int: String] = [:]
    private(set) var widths: [String: Double] = [:]
    private var hold: PDFHold?

    init?(_ data: [UInt8], _ budget: PDFBudget) {
        self.budget = budget
        guard budget.spend(data.count, 16) else { return nil }
        var data = data
        if data.first == 0x80 { data = Self.unpacked(data) }
        guard let mark = PDFFile.find("eexec", in: data, from: 0, to: data.count) else { return nil }
        readHead(Array(data[0 ..< mark]))
        var start = mark + 5
        while start < data.count, PDFLexer.isSpace(data[start]) { start += 1 }
        var body = data[start...]
        if body.prefix(4).allSatisfy({ PDFLexer.hex($0) != nil }) {
            var bytes: [UInt8] = [], high: UInt8?
            for byte in body {
                guard let digit = PDFLexer.hex(byte) else { continue }
                if let first = high {
                    bytes.append(first << 4 | digit)
                    high = nil
                } else {
                    high = digit
                }
            }
            body = bytes[...]
        }
        readBody(Self.decrypted(body, 55665, 4))
        guard !charstrings.isEmpty, let hold = budget.hold(charstrings.values.reduce(0) { $0 + $1.count + 160 } + subroutines.values.reduce(0) { $0 + $1.count + 96 }) else { return nil }
        self.hold = hold
    }

    private static func unpacked(_ data: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [], at = 0
        while at + 6 <= data.count, data[at] == 0x80, data[at + 1] != 3 {
            let size = (0 ..< 4).reduce(0) { $0 | Int(data[at + 2 + $1]) << ($1 * 8) }
            output += data[at + 6 ..< min(data.count, at + 6 + size)]
            at += 6 + size
        }
        return output
    }

    private static func decrypted(_ bytes: ArraySlice<UInt8>, _ start: UInt16, _ skip: Int) -> [UInt8] {
        var key = start, output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        for byte in bytes {
            output.append(byte ^ UInt8(key >> 8))
            key = (UInt16(byte) &+ key) &* 52845 &+ 22719
        }
        return Array(output.dropFirst(skip))
    }

    private func readHead(_ head: [UInt8]) {
        if let place = PDFFile.find("/FontMatrix", in: head, from: 0, to: head.count) {
            var lexer = PDFLexer(head, at: place + 11)
            if case let .array(values)? = lexer.next(), values.count == 6 { matrix = PDFMatrix(values.map { $0.number ?? 0 }) }
            if matrix.determinant == 0 { matrix = PDFMatrix(0.001, 0, 0, 0.001) }
        }
        guard let place = PDFFile.find("/Encoding", in: head, from: 0, to: head.count) else { return }
        var lexer = PDFLexer(head, at: place + 9)
        if case .word("StandardEncoding")? = lexer.next() {
            codes = PDFNames.standardCodes
            return
        }
        var last: PDFObject?
        while let object = lexer.next() {
            if case .word("def") = object { break }
            if case .word("readonly") = object { break }
            if let name = object.name, let code = last?.integer, (0 ... 255).contains(code) { codes[code] = name }
            last = object
        }
    }

    private func readBody(_ body: [UInt8]) {
        var lexer = PDFLexer(body), skip = 4, last: [PDFObject] = [], isInside = false
        while let object = lexer.next() {
            if case let .word(word) = object, word == "RD" || word == "-|", let size = last.last?.integer, size >= 0, lexer.at + 1 + size <= body.count {
                let start = lexer.at + 1, bytes = body[start ..< start + size]
                let plain = skip >= 0 ? Self.decrypted(bytes, 4330, skip) : Array(bytes)
                if last.count >= 2 {
                    if let name = last[last.count - 2].name {
                        if charstrings[name] == nil { charstrings[name] = plain }
                    } else if let index = last[last.count - 2].integer, !isInside {
                        subroutines[index] = plain
                    }
                }
                lexer.at = start + size
                last = []
                continue
            }
            if case .name("CharStrings") = object { isInside = true }
            if let value = object.integer, last.last?.name == "lenIV" { skip = value }
            last.append(object)
            if last.count > 4 { last.removeFirst() }
        }
    }

    func has(_ name: String) -> Bool { charstrings[name] != nil }

    func outline(_ name: String) -> [PDFContour] {
        var pen = PDFPen(), room = Self.mostSteps
        guard !budget.isSpent else { return [] }
        run(name, &pen, &room, 0)
        budget.spend(Self.mostSteps - room, 32)
        return pen.contours.map { PDFContour(points: $0.points.map { matrix($0) }, isClosed: true) }
    }

    private func run(_ name: String, _ pen: inout PDFPen, _ room: inout Int, _ depth: Int) {
        guard var code = charstrings[name] else { return }
        var stack: [Double] = [], posted: [Double] = [], calls: [([UInt8], Int)] = [], at = 0, isBending = false, bends: [PDFPoint] = [], bearing = PDFPoint(), before = PDFPoint()
        func value(_ index: Int) -> Double { index < stack.count ? stack[index] : 0 }
        func move(_ step: PDFPoint) {
            if isBending {
                pen.at += step
                bends.append(pen.at)
            } else {
                pen.move(step)
            }
            stack = []
        }
        while room > 0, stack.count < 256 {
            room -= 1
            guard at < code.count else {
                guard let last = calls.popLast() else { return }
                (code, at) = last
                continue
            }
            let byte = Int(code[at])
            at += 1
            func next(_ offset: Int) -> Int { at + offset < code.count ? Int(code[at + offset]) : 0 }
            switch byte {
            case 32 ... 246: stack.append(Double(byte - 139))
            case 247 ... 250:
                stack.append(Double((byte - 247) * 256 + next(0) + 108))
                at += 1
            case 251 ... 254:
                stack.append(Double(-(byte - 251) * 256 - next(0) - 108))
                at += 1
            case 255:
                stack.append(Double(Int32(truncatingIfNeeded: next(0) << 24 | next(1) << 16 | next(2) << 8 | next(3))))
                at += 4
            case 13:
                bearing = PDFPoint(value(0), 0)
                if depth == 0 { widths[name] = value(1) * matrix.a }
                pen.at += bearing
                stack = []
            case 4: move(PDFPoint(0, stack.last ?? 0))
            case 21: move(stack.count > 1 ? PDFPoint(stack[stack.count - 2], stack[stack.count - 1]) : PDFPoint())
            case 22: move(PDFPoint(stack.last ?? 0, 0))
            case 5:
                pen.line(PDFPoint(value(0), value(1)))
                stack = []
            case 6:
                pen.line(PDFPoint(value(0), 0))
                stack = []
            case 7:
                pen.line(PDFPoint(0, value(0)))
                stack = []
            case 8:
                pen.curve(PDFPoint(value(0), value(1)), PDFPoint(value(2), value(3)), PDFPoint(value(4), value(5)))
                stack = []
            case 30:
                pen.curve(PDFPoint(0, value(0)), PDFPoint(value(1), value(2)), PDFPoint(value(3), 0))
                stack = []
            case 31:
                pen.curve(PDFPoint(value(0), 0), PDFPoint(value(1), value(2)), PDFPoint(0, value(3)))
                stack = []
            case 9:
                pen.close()
                stack = []
            case 10:
                guard let index = stack.popLast(), let part = subroutines[PDFCheck.nearest(index, -1 ... 1_000_000)], calls.count < 16 else { return }
                calls.append((code, at))
                (code, at) = (part, 0)
            case 11:
                guard let last = calls.popLast() else { return }
                (code, at) = last
            case 14: return
            case 12:
                let word = next(0)
                at += 1
                switch word {
                case 6:
                    guard depth == 0 else { return }
                    let accent = PDFPoint(value(1) - value(0) + bearing.x, value(2)), origin = pen.at - bearing
                    for (code, start) in [(value(3), origin), (value(4), origin + accent)] {
                        guard let name = PDFNames.standardCodes[PDFCheck.nearest(code, 0 ... 255)] else { continue }
                        var inner = PDFPen()
                        inner.at = start
                        run(name, &inner, &room, 1)
                        pen.add(inner.contours)
                    }
                    return
                case 7:
                    bearing = PDFPoint(value(0), value(1))
                    if depth == 0 { widths[name] = value(2) * matrix.a }
                    pen.at += bearing
                    stack = []
                case 12:
                    let second = stack.popLast() ?? 1, first = stack.popLast() ?? 0
                    stack.append(second == 0 ? 0 : first / second)
                case 16:
                    let index = PDFCheck.nearest(stack.popLast() ?? 0, -1 ... 1_000_000), wanted = PDFCheck.nearest(stack.popLast() ?? 0, 0 ... 256), count = min(stack.count, wanted)
                    let values = Array(stack.suffix(count))
                    stack.removeLast(count)
                    switch index {
                    case 1: (isBending, bends, before) = (true, [], pen.at)
                    case 2: break
                    case 0:
                        isBending = false
                        if bends.count >= 7 {
                            pen.at = before
                            pen.curve(bends[1] - before, bends[2] - bends[1], bends[3] - bends[2])
                            pen.curve(bends[4] - bends[3], bends[5] - bends[4], bends[6] - bends[5])
                        }
                        posted = [pen.at.y, pen.at.x]
                    case 3: posted = [3]
                    default: posted = values.reversed()
                    }
                case 17: stack.append(posted.popLast() ?? 0)
                default: stack = []
                }
            default: stack = []
            }
        }
    }
}
