import PictureCompression

struct PDFJBIG2 {
    private struct Failure: Error {}

    private final class Bitmap {
        let width: Int, height: Int
        var values: [UInt8]
        private let hold: PDFHold

        init(_ width: Int, _ height: Int, _ budget: PDFBudget, _ value: UInt8 = 0) throws {
            guard (0 ... 1 << 16).contains(width), (0 ... 1 << 16).contains(height), let size = PDFCheck.product(width, height, most: 1 << 27), let hold = budget.hold(size + 128), budget.spend(size / 8 + 64) else { throw Failure() }
            (self.width, self.height, self.hold, values) = (width, height, hold, [UInt8](repeating: value, count: size))
        }

        func at(_ x: Int, _ y: Int) -> Int { x >= 0 && y >= 0 && x < width && y < height ? Int(values[y * width + x]) : 0 }

        func draw(_ image: Bitmap, _ left: Int, _ top: Int, _ rule: Int) {
            guard left < width, top < height, left > -image.width, top > -image.height else { return }
            for row in max(0, -top) ..< min(image.height, height - top) {
                for column in max(0, -left) ..< min(image.width, width - left) {
                    let value = image.values[row * image.width + column], place = (top + row) * width + left + column
                    switch rule {
                    case 0: values[place] |= value
                    case 1: values[place] &= value
                    case 2: values[place] ^= value
                    case 3: values[place] = 1 ^ values[place] ^ value
                    default: values[place] = value
                    }
                }
            }
        }
    }

    private final class Contexts {
        var states: [UInt8]
        private let hold: PDFHold?
        init(_ count: Int, _ hold: PDFHold? = nil) { (states, self.hold) = ([UInt8](repeating: 0, count: count), hold) }
    }

    private struct Coder {
        private static let table: [(size: UInt32, more: UInt8, less: UInt8, turns: Bool)] = [
            (0x5601, 1, 1, true), (0x3401, 2, 6, false), (0x1801, 3, 9, false), (0x0AC1, 4, 12, false), (0x0521, 5, 29, false), (0x0221, 38, 33, false), (0x5601, 7, 6, true), (0x5401, 8, 14, false),
            (0x4801, 9, 14, false), (0x3801, 10, 14, false), (0x3001, 11, 17, false), (0x2401, 12, 18, false), (0x1C01, 13, 20, false), (0x1601, 29, 21, false), (0x5601, 15, 14, true), (0x5401, 16, 14, false),
            (0x5101, 17, 15, false), (0x4801, 18, 16, false), (0x3801, 19, 17, false), (0x3401, 20, 18, false), (0x3001, 21, 19, false), (0x2801, 22, 19, false), (0x2401, 23, 20, false), (0x2201, 24, 21, false),
            (0x1C01, 25, 22, false), (0x1801, 26, 23, false), (0x1601, 27, 24, false), (0x1401, 28, 25, false), (0x1201, 29, 26, false), (0x1101, 30, 27, false), (0x0AC1, 31, 28, false), (0x09C1, 32, 29, false),
            (0x08A1, 33, 30, false), (0x0521, 34, 31, false), (0x0441, 35, 32, false), (0x02A1, 36, 33, false), (0x0221, 37, 34, false), (0x0141, 38, 35, false), (0x0111, 39, 36, false), (0x0085, 40, 37, false),
            (0x0049, 41, 38, false), (0x0025, 42, 39, false), (0x0015, 43, 40, false), (0x0009, 44, 41, false), (0x0005, 45, 42, false), (0x0001, 45, 43, false), (0x5601, 46, 46, false),
        ]

        private let bytes: [UInt8], end: Int, table = Self.table
        private var at: Int, code: UInt32 = 0, range: UInt32 = 0x8000, count = 0

        init(_ bytes: [UInt8], _ part: Range<Int>) {
            (self.bytes, at, end) = (bytes, part.lowerBound, part.upperBound)
            code = UInt32(byte(at)) << 16
            read()
            code <<= 7
            count -= 7
        }

        private func byte(_ place: Int) -> UInt8 { place < end ? bytes[place] : 0xFF }

        private mutating func read() {
            if byte(at) == 0xFF {
                if byte(at + 1) > 0x8F {
                    code &+= 0xFF00
                    count = 8
                } else {
                    at += 1
                    code &+= UInt32(byte(at)) << 9
                    count = 7
                }
            } else {
                at += 1
                code &+= UInt32(byte(at)) << 8
                count = 8
            }
        }

        mutating func bit(_ contexts: Contexts, _ index: Int) -> Int {
            let state = contexts.states[index], entry = table[Int(state >> 1)]
            var bit = Int(state & 1)
            range -= entry.size
            func shifted() -> UInt8 { bit == Int(state & 1) ? entry.more << 1 | state & 1 : entry.less << 1 | (entry.turns ? 1 - state & 1 : state & 1) }
            if code >> 16 < entry.size {
                if range >= entry.size { bit = 1 - bit }
                contexts.states[index] = shifted()
                range = entry.size
            } else {
                code -= entry.size << 16
                if range & 0x8000 != 0 { return bit }
                if range < entry.size { bit = 1 - bit }
                contexts.states[index] = shifted()
            }
            repeat {
                if count == 0 { read() }
                range <<= 1
                code <<= 1
                count -= 1
            } while range & 0x8000 == 0
            return bit
        }

        mutating func number(_ contexts: Contexts) throws -> Int? {
            var path = 1
            func next(_ coder: inout Coder) -> Int {
                let bit = coder.bit(contexts, path)
                path = path < 256 ? path << 1 | bit : (path << 1 | bit) & 511 | 256
                return bit
            }
            let isNegative = next(&self) == 1
            var size = 32, base = 4436
            for (bits, start) in [(2, 0), (4, 4), (6, 20), (8, 84), (12, 340)] where next(&self) == 0 {
                (size, base) = (bits, start)
                break
            }
            var value = 0
            for _ in 0 ..< size { value = value << 1 | next(&self) }
            value += base
            guard value < 1 << 31 else { throw Failure() }
            return isNegative ? value == 0 ? nil : -value : value
        }

        mutating func symbol(_ contexts: Contexts, _ size: Int) -> Int {
            var path = 1
            for _ in 0 ..< size { path = path << 1 | bit(contexts, path) }
            return path - 1 << size
        }
    }

    private struct Input {
        let bytes: [UInt8]
        var at: Int, end: Int, bit = 0

        mutating func number(_ count: Int) throws -> Int {
            guard at + count <= end else { throw Failure() }
            defer { at += count }
            return bytes[at ..< at + count].reduce(0) { $0 << 8 | Int($1) }
        }

        mutating func signed(_ count: Int = 1) throws -> Int {
            let value = try number(count)
            return value >> (count * 8 - 1) == 0 ? value : value - 1 << (count * 8)
        }

        mutating func places(_ count: Int) throws -> [(x: Int, y: Int)] { try (0 ..< count).map { _ in (try signed(), try signed()) } }

        mutating func bits(_ count: Int) throws -> Int {
            var value = 0
            for _ in 0 ..< count {
                guard at < end else { throw Failure() }
                value = value << 1 | Int(bytes[at] >> UInt8(7 - bit) & 1)
                bit += 1
                if bit == 8 { (at, bit) = (at + 1, 0) }
            }
            return value
        }

        mutating func align() { if bit > 0 { (at, bit) = (at + 1, 0) } }
    }

    private struct Table {
        struct Line {
            let low: Int, size: Int, range: Int
            var isLower = false, isEnd = false
        }

        static let standard: [Table] = [
            "0,1,4 16,2,8 272,3,16 65808,3,32", "0,1,0 1,2,0 2,3,0 3,4,3 11,5,6 75,6,32 E,6,0", "-256,8,8 0,1,0 1,2,0 2,3,0 3,4,3 11,5,6 L-257,8,32 75,7,32 E,6,0", "1,1,0 2,2,0 3,3,0 4,4,3 12,5,6 76,5,32",
            "-255,7,8 1,1,0 2,2,0 3,3,0 4,4,3 12,5,6 L-256,7,32 76,6,32",
            "-2048,5,10 -1024,4,9 -512,4,8 -256,4,7 -128,5,6 -64,5,5 -32,4,5 0,2,7 128,3,7 256,3,8 512,4,9 1024,4,10 L-2049,6,32 2048,6,32",
            "-1024,4,9 -512,3,8 -256,4,7 -128,5,6 -64,5,5 -32,4,5 0,4,5 32,5,5 64,5,6 128,4,7 256,3,8 512,3,9 1024,3,10 L-1025,5,32 2048,5,32",
            "-15,8,3 -7,9,1 -5,8,1 -3,9,0 -2,7,0 -1,4,0 0,2,1 2,5,0 3,6,0 4,3,4 20,6,1 22,4,4 38,4,5 70,5,6 134,5,7 262,6,7 390,7,8 646,6,10 L-16,9,32 1670,9,32 E,2,0",
            "-31,8,4 -15,9,2 -11,8,2 -7,9,1 -5,7,1 -3,4,1 -1,3,1 1,3,1 3,5,1 5,6,1 7,3,5 39,6,2 43,4,5 75,4,6 139,5,7 267,5,8 523,6,8 779,7,9 1291,6,11 L-32,9,32 3339,9,32 E,2,0",
            "-21,7,4 -5,8,0 -4,7,0 -3,5,0 -2,2,2 2,5,0 3,6,0 4,7,0 5,8,0 6,2,6 70,5,5 102,6,5 134,6,6 198,6,7 326,6,8 582,6,9 1094,6,10 2118,7,11 L-22,8,32 4166,8,32 E,2,0",
            "1,1,0 2,2,1 4,4,0 5,4,1 7,5,1 9,5,2 13,6,2 17,7,2 21,7,3 29,7,4 45,7,5 77,7,6 141,7,32", "1,1,0 2,2,0 3,3,1 5,5,0 6,5,1 8,6,1 10,7,0 11,7,1 13,7,2 17,7,3 25,7,4 41,8,5 73,8,32",
            "1,1,0 2,3,0 3,4,0 4,5,0 5,4,1 7,3,3 15,6,1 17,6,2 21,6,3 29,6,4 45,6,5 77,7,6 141,7,32", "-2,3,0 -1,3,0 0,1,0 1,3,0 2,3,0", "-24,7,4 -8,6,2 -4,5,1 -2,4,0 -1,3,0 0,1,0 1,3,0 2,4,0 3,5,1 5,6,2 9,7,4 L-25,7,32 25,7,32",
        ].map { text in
            Table(text.split(separator: " ").map { word in
                let parts = word.split(separator: ",")
                return Line(low: Int(parts[0].drop { $0 == "L" }) ?? 0, size: Int(parts[1]) ?? 0, range: Int(parts[2]) ?? 0, isLower: parts[0].hasPrefix("L"), isEnd: parts[0] == "E")
            })
        }

        private var codes: [Int: Line] = [:], longest = 0

        init(_ lines: [Line]) {
            longest = lines.map(\.size).max() ?? 0
            var code = 0
            for size in 1 ..< max(2, longest + 1) {
                code <<= 1
                for line in lines where line.size == size {
                    codes[1 << size | code] = line
                    code += 1
                }
            }
        }

        init(_ input: inout Input, _ budget: PDFBudget) throws {
            let flags = try input.number(1), low = try input.signed(4), high = try input.signed(4), sizes = flags >> 1 & 7 + 1, ranges = flags >> 4 & 7 + 1
            var lines: [Line] = [], place = low
            while place < high {
                guard lines.count < 1 << 16 else { throw Failure() }
                let size = try input.bits(sizes), range = try input.bits(ranges)
                guard range <= 32 else { throw Failure() }
                lines.append(Line(low: place, size: size, range: range))
                place += 1 << range
            }
            lines.append(Line(low: low - 1, size: try input.bits(sizes), range: 32, isLower: true))
            lines.append(Line(low: place, size: try input.bits(sizes), range: 32))
            if flags & 1 != 0 { lines.append(Line(low: 0, size: try input.bits(sizes), range: 0, isEnd: true)) }
            guard lines.allSatisfy({ $0.size <= 32 }), budget.spend(lines.count, 64) else { throw Failure() }
            self.init(lines)
        }

        func number(_ input: inout Input) throws -> Int? {
            var code = 1
            for _ in 0 ..< longest {
                code = code << 1 | (try input.bits(1))
                guard let line = codes[code] else { continue }
                if line.isEnd { return nil }
                let step = try input.bits(line.range)
                return line.isLower ? line.low - step : line.low + step
            }
            throw Failure()
        }
    }

    private enum Field: Int { case time, first, step, x, y, width, height, size, inner, refines }

    private struct Source {
        var coder: Coder?, input: Input
        let size: Int
        var symbols: Table?, tables: [Table] = []
        private let contexts = (0 ..< 10).map { _ in Contexts(512) }, symbol: Contexts

        init(_ coder: Coder?, _ input: Input, count: Int) {
            var size = coder == nil ? 1 : 0
            while 1 << size < count { size += 1 }
            (self.coder, self.input, self.size, symbol) = (coder, input, size, Contexts(coder == nil ? 0 : 2 << size))
        }

        mutating func number(_ field: Field, bits: Int = 1) throws -> Int? {
            if coder != nil { return try coder?.number(contexts[field.rawValue]) }
            return field.rawValue < tables.count ? try tables[field.rawValue].number(&input) : try input.bits(bits)
        }

        mutating func index() throws -> Int {
            if coder != nil { return coder?.symbol(symbol, size) ?? 0 }
            return try symbols.map { try $0.number(&input) ?? 0 } ?? input.bits(size)
        }
    }

    private final class Segment {
        var symbols: [Bitmap] = [], patterns: [Bitmap] = [], image: Bitmap?, table: Table?, contexts: (Contexts, Contexts)?
    }

    private var page: Bitmap
    private var segments: [Int: Segment] = [:]
    private let budget: PDFBudget

    static func decode(_ bytes: [UInt8], shared: [UInt8], width: Int, height: Int, _ budget: PDFBudget) -> [UInt8]? {
        guard budget.spend(width, height * 2), let page = try? Bitmap(width, height, budget) else { return nil }
        var reader = PDFJBIG2(page, budget)
        do {
            try reader.read(shared)
            try reader.read(bytes)
        } catch {
            if !reader.page.values.contains(1) { return nil }
        }
        let line = (width + 7) / 8, image = reader.page
        guard budget.take(line * height) else { return nil }
        var output = [UInt8](repeating: 255, count: line * height)
        for row in 0 ..< min(height, image.height) { for column in 0 ..< min(width, image.width) where image.values[row * image.width + column] != 0 { output[row * line + column >> 3] ^= 0x80 >> UInt8(column & 7) } }
        return output
    }

    private init(_ page: Bitmap, _ budget: PDFBudget) { (self.page, self.budget) = (page, budget) }

    private mutating func read(_ bytes: [UInt8]) throws {
        var input = Input(bytes: bytes, at: 0, end: bytes.count)
        while input.at + 11 <= bytes.count {
            let number = try input.number(4), flags = try input.number(1), kind = flags & 63
            var count = try input.number(1)
            if count >> 5 == 7 {
                input.at -= 1
                count = try input.number(4) & 0x1FFF_FFFF
                guard count < 1 << 16 else { throw Failure() }
                input.at += (count + 8) / 8
            } else {
                count >>= 5
            }
            let size = number <= 256 ? 1 : number <= 65536 ? 2 : 4
            try spend(count + 16)
            let others = try (0 ..< count).compactMap { _ in segments[try input.number(size)] }
            input.at += flags & 0x40 != 0 ? 4 : 1
            var length = try input.number(4)
            if length == 0xFFFF_FFFF {
                length = bytes.count - input.at
                let mark: [UInt8] = input.at + 17 < bytes.count && bytes[input.at + 17] & 1 != 0 ? [0, 0] : [0xFF, 0xAC]
                if input.at + 18 < bytes.count - 5, let place = (input.at + 18 ..< bytes.count - 5).first(where: { bytes[$0] == mark[0] && bytes[$0 + 1] == mark[1] }) { length = place + 6 - input.at }
            }
            let end = min(bytes.count, input.at + length), result = Segment()
            var body = Input(bytes: bytes, at: input.at, end: end)
            switch kind {
            case 0: try readSymbols(&body, others, result)
            case 16: result.patterns = try readPatterns(&body)
            case 53: result.table = try Table(&body, budget)
            case 4, 6, 7, 20, 22, 23, 36, 38, 39, 40, 42, 43:
                let width = try body.number(4), height = try body.number(4), left = try body.signed(4), top = try body.signed(4), rule = try body.number(1) & 7, image: Bitmap
                switch kind {
                case 4 ... 7: image = try readText(&body, width, height, others)
                case 20 ... 23: image = try readHalftone(&body, width, height, others.first { !$0.patterns.isEmpty }?.patterns ?? [])
                case 36 ... 39: image = try readGeneric(&body, width, height)
                default: image = try readRefinement(&body, width, height, others.lazy.compactMap(\.image).first, left, top)
                }
                if [4, 20, 36, 40].contains(kind) { result.image = image } else { page.draw(image, left, top, rule) }
            case 48:
                let width = try body.number(4), height = try body.number(4)
                body.at += 8
                let look = try body.number(1)
                page = try Bitmap(width, height == 0xFFFF_FFFF ? page.height : height, budget, look & 4 != 0 ? 1 : 0)
            default: break
            }
            segments[number] = result
            input.at = end
        }
    }

    private func spend(_ width: Int, _ height: Int = 1, _ share: Int = 1) throws {
        guard width >= 0, height >= 0, let cost = PDFCheck.product(width, height, share, 8, most: PDFBudget.page), budget.spend(cost) else { throw Failure() }
    }

    private func contexts(_ count: Int) throws -> Contexts {
        try spend(count / 32)
        guard let hold = budget.hold(count) else { throw Failure() }
        return Contexts(count, hold)
    }

    private mutating func readGeneric(_ input: inout Input, _ width: Int, _ height: Int) throws -> Bitmap {
        let flags = try input.number(1), template = flags >> 1 & 3
        if flags & 1 != 0 { return try fax(&input, width, height) }
        let places = try input.places(template == 0 ? 4 : 1)
        var coder = Coder(input.bytes, input.at ..< input.end)
        return try generic(&coder, try contexts(1 << 16), width, height, template, places, isPredicted: flags & 8 != 0)
    }

    private mutating func fax(_ input: inout Input, _ width: Int, _ height: Int) throws -> Bitmap {
        try spend(width, height)
        guard (1 ... 1 << 16).contains(width), (1 ... 1 << 16).contains(height), input.at <= input.end else { throw Failure() }
        var reader = FaxReader(input.bytes, in: input.at ..< input.end, width: width)
        let lines = reader.rows(height, .compared) { [budget] in !budget.spend(width) }
        reader.skipEnd()
        input.at = reader.usedBytes
        return try packed(lines, width, height)
    }

    private func packed(_ lines: [UInt8], _ width: Int, _ height: Int) throws -> Bitmap {
        let image = try Bitmap(width, height, budget), line = (width + 7) / 8
        try spend(width, height)
        for row in 0 ..< min(height, line > 0 ? lines.count / line : 0) { for column in 0 ..< width { image.values[row * width + column] = lines[row * line + column >> 3] >> UInt8(7 - column & 7) & 1 } }
        return image
    }

    private func part(_ image: Bitmap, _ left: Int, _ width: Int) throws -> Bitmap {
        let result = try Bitmap(width, image.height, budget)
        try spend(width, image.height)
        result.draw(image, -left, 0, 4)
        return result
    }

    private mutating func readPatterns(_ input: inout Input) throws -> [Bitmap] {
        let flags = try input.number(1), width = try input.number(1), height = try input.number(1), count = try input.number(4) + 1, template = flags >> 1 & 3
        guard width > 0, height > 0, count * width <= 1 << 16 else { throw Failure() }
        let image: Bitmap
        if flags & 1 != 0 { image = try fax(&input, count * width, height) } else {
            var coder = Coder(input.bytes, input.at ..< input.end)
            image = try generic(&coder, try contexts(1 << 16), count * width, height, template, Array([(-width, 0), (-3, -1), (2, -2), (-2, -2)].prefix(template == 0 ? 4 : 1)), isPredicted: false)
        }
        return try (0 ..< count).map { try part(image, $0 * width, width) }
    }

    private mutating func readHalftone(_ input: inout Input, _ width: Int, _ height: Int, _ patterns: [Bitmap]) throws -> Bitmap {
        let flags = try input.number(1), columns = try input.number(4), rows = try input.number(4), left = try input.signed(4), top = try input.signed(4), across = try input.number(2), down = try input.number(2), template = flags >> 1 & 3
        guard let first = patterns.first, columns <= 1 << 16, rows <= 1 << 16, let total = PDFCheck.product(columns, rows, most: 1 << 24) else { throw Failure() }
        try spend(total, 2)
        func place(_ row: Int, _ column: Int) -> (x: Int, y: Int) { ((left + row * down + column * across) >> 8, (top + row * across - column * down) >> 8) }
        var skipped: Bitmap?
        if flags & 8 != 0 {
            let mask = try Bitmap(columns, rows, budget)
            for row in 0 ..< rows {
                for column in 0 ..< columns {
                    let (x, y) = place(row, column)
                    if x + first.width <= 0 || x >= width || y + first.height <= 0 || y >= height { mask.values[row * columns + column] = 1 }
                }
            }
            skipped = mask
        }
        var size = 0, levels = [Int](repeating: 0, count: total), coder = Coder(input.bytes, input.at ..< input.end), last: Bitmap?
        while 1 << size < patterns.count { size += 1 }
        let contexts = try contexts(1 << 16), places = Array([(template < 2 ? 3 : 2, -1), (-3, -1), (2, -2), (-2, -2)].prefix(template == 0 ? 4 : 1))
        for _ in 0 ..< size {
            let plane = flags & 1 != 0 ? try fax(&input, columns, rows) : try generic(&coder, contexts, columns, rows, template, places, isPredicted: false, skipped)
            if let last { plane.draw(last, 0, 0, 2) }
            for index in levels.indices { levels[index] = levels[index] << 1 | Int(plane.values[index]) }
            last = plane
        }
        let image = try Bitmap(width, height, budget, UInt8(flags >> 7))
        try spend(columns, rows, first.width * first.height + 8)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                let (x, y) = place(row, column)
                image.draw(patterns[min(patterns.count - 1, levels[row * columns + column])], x, y, flags >> 4 & 7)
            }
        }
        return image
    }

    private mutating func generic(_ coder: inout Coder, _ contexts: Contexts, _ width: Int, _ height: Int, _ template: Int, _ places: [(x: Int, y: Int)], isPredicted: Bool, _ skipped: Bitmap? = nil) throws -> Bitmap {
        try spend(width, height)
        let image = try Bitmap(width, height, budget)
        guard width > 0 else { return image }
        let usual = [[(3, -1), (-3, -1), (2, -2), (-2, -2)], [(3, -1)], [(2, -1)], [(2, -1)]][template]
        let isUsual = zip(places, usual).allSatisfy { $0.x == $1.0 && $0.y == $1.1 }
        let mark = [0x9B25, 0x0795, 0x00E5, 0x0195][template]
        let near = [4, 3, 2, 4][template], above = [(-2, 2), (-2, 2), (-2, 1), (-3, 1)][template], far = [(-1, 1), (-1, 2), (-1, 1), (0, -1)][template]
        let aboveCount = above.1 - above.0 + 1, farCount = far.1 - far.0 + 1
        var isSame = false
        for y in 0 ..< height {
            if isPredicted, coder.bit(contexts, mark) == 1 { isSame.toggle() }
            if isSame {
                if y > 0 { for x in 0 ..< width { image.values[y * width + x] = image.values[(y - 1) * width + x] } }
                continue
            }
            var left = 0, middle = 0, top = 0
            for x in 0 ..< above.1 { middle = middle << 1 | image.at(x, y - 1) }
            if farCount > 0 { for x in 0 ..< far.1 { top = top << 1 | image.at(x, y - 2) } }
            for x in 0 ..< width {
                middle = (middle << 1 | image.at(x + above.1, y - 1)) & (1 << aboveCount - 1)
                if farCount > 0 { top = (top << 1 | image.at(x + far.1, y - 2)) & (1 << farCount - 1) }
                let extra = isUsual && template != 0 ? image.at(x + usual[0].0, y - 1) : image.at(x + places[0].x, y + places[0].y)
                var context = left | extra << near | middle << (near + 1)
                if template == 0 {
                    context |= image.at(x + places[1].x, y + places[1].y) << 10 | image.at(x + places[2].x, y + places[2].y) << 11 | top << 12 | image.at(x + places[3].x, y + places[3].y) << 15
                } else if farCount > 0 {
                    context |= top << (near + 1 + aboveCount)
                }
                let bit = skipped?.values[y * width + x] == 1 ? 0 : coder.bit(contexts, context)
                image.values[y * width + x] = UInt8(bit)
                left = (left << 1 | bit) & (1 << near - 1)
            }
        }
        return image
    }

    private mutating func readRefinement(_ input: inout Input, _ width: Int, _ height: Int, _ old: Bitmap?, _ left: Int, _ top: Int) throws -> Bitmap {
        let flags = try input.number(1), places = flags & 1 == 0 ? try input.places(2) : []
        var coder = Coder(input.bytes, input.at ..< input.end)
        return try refined(&coder, try contexts(1 << 13), width, height, old ?? page, old == nil ? -left : 0, old == nil ? -top : 0, template: flags & 1, places, isPredicted: flags & 2 != 0)
    }

    private mutating func refined(_ coder: inout Coder, _ contexts: Contexts, _ width: Int, _ height: Int, _ old: Bitmap, _ left: Int, _ top: Int, template: Int, _ places: [(x: Int, y: Int)], isPredicted: Bool) throws -> Bitmap {
        try spend(width, height, 2)
        let image = try Bitmap(width, height, budget)
        var isSame = false
        for y in 0 ..< height {
            if isPredicted, coder.bit(contexts, template == 0 ? 0x100 : 0x80) == 1 { isSame.toggle() }
            for x in 0 ..< width {
                let u = x - left, v = y - top
                if isSame {
                    let value = old.at(u, v)
                    if (-1 ... 1).allSatisfy({ row in (-1 ... 1).allSatisfy { old.at(u + $0, v + row) == value } }) {
                        image.values[y * width + x] = UInt8(value)
                        continue
                    }
                }
                var context = image.at(x - 1, y) | image.at(x + 1, y - 1) << 1 | image.at(x, y - 1) << 2
                if template == 0 {
                    context |= image.at(x + places[0].x, y + places[0].y) << 3 | old.at(u + 1, v + 1) << 4 | old.at(u, v + 1) << 5 | old.at(u - 1, v + 1) << 6 | old.at(u + 1, v) << 7
                    context |= old.at(u, v) << 8 | old.at(u - 1, v) << 9 | old.at(u + 1, v - 1) << 10 | old.at(u, v - 1) << 11 | old.at(u + places[1].x, v + places[1].y) << 12
                } else {
                    context |= image.at(x - 1, y - 1) << 3 | old.at(u + 1, v + 1) << 4 | old.at(u, v + 1) << 5 | old.at(u + 1, v) << 6 | old.at(u, v) << 7 | old.at(u - 1, v) << 8 | old.at(u, v - 1) << 9
                }
                image.values[y * width + x] = UInt8(coder.bit(contexts, context))
            }
        }
        return image
    }

    private mutating func refined(_ source: inout Source, _ contexts: Contexts, _ width: Int, _ height: Int, _ old: Bitmap, _ left: Int, _ top: Int, template: Int, _ places: [(x: Int, y: Int)]) throws -> Bitmap {
        if var coder = source.coder {
            defer { source.coder = coder }
            return try refined(&coder, contexts, width, height, old, left, top, template: template, places, isPredicted: false)
        }
        let size = try source.number(.size) ?? 0
        source.input.align()
        guard size >= 0, source.input.at + size <= source.input.end else { throw Failure() }
        var coder = Coder(source.input.bytes, source.input.at ..< source.input.at + size)
        source.input.at += size
        return try refined(&coder, contexts, width, height, old, left, top, template: template, places, isPredicted: false)
    }

    private struct TextLook {
        var hasRefinement = false, strip = 0, corner = 1, isTurned = false, rule = 0, isBlack = false, offset = 0, template = 0, places: [(x: Int, y: Int)] = []
    }

    private func tables(_ flags: Int, _ choices: [(shift: Int, mask: Int, standard: [Int])], _ others: [Segment]) throws -> [Table] {
        var own = others.compactMap(\.table)[...]
        return try choices.map { choice in
            let index = flags >> choice.shift & choice.mask
            if index < choice.standard.count { return Table.standard[choice.standard[index] - 1] }
            guard let table = own.popFirst() else { throw Failure() }
            return table
        }
    }

    private func symbols(of others: [Segment]) throws -> [Bitmap] {
        let count = others.reduce(0) { $0 + $1.symbols.count }
        try spend(count, 8)
        guard count <= 1 << 20 else { throw Failure() }
        return others.flatMap(\.symbols)
    }

    private mutating func readText(_ input: inout Input, _ width: Int, _ height: Int, _ others: [Segment]) throws -> Bitmap {
        let flags = try input.number(2), symbols = try symbols(of: others), isHuffman = flags & 1 != 0, choices = isHuffman ? try input.number(2) : 0
        var look = TextLook(hasRefinement: flags & 2 != 0, strip: flags >> 2 & 3, corner: flags >> 4 & 3, isTurned: flags & 64 != 0, rule: flags >> 7 & 3, isBlack: flags & 512 != 0, offset: flags >> 10 & 31, template: flags >> 15 & 1)
        if look.offset > 15 { look.offset -= 32 }
        if look.hasRefinement, look.template == 0 { look.places = try input.places(2) }
        let count = try input.number(4)
        try spend(symbols.count, 4)
        guard isHuffman else {
            var source = Source(Coder(input.bytes, input.at ..< input.end), input, count: symbols.count)
            return try text(&source, try contexts(1 << 13), width, height, count, symbols, look)
        }
        let known = try tables(choices, [(0, 3, [6, 7]), (2, 3, [8, 9, 10]), (4, 3, [11, 12, 13]), (6, 3, [14, 15]), (8, 3, [14, 15]), (10, 3, [14, 15]), (12, 3, [14, 15]), (14, 1, [1])], others)
        let runs = Table(try (0 ..< 35).map { Table.Line(low: $0, size: try input.bits(4), range: 0) })
        var sizes: [Int] = []
        while sizes.count < symbols.count {
            let code = try runs.number(&input) ?? 0
            switch code {
            case 32: sizes += [Int](repeating: sizes.last ?? 0, count: try input.bits(2) + 3)
            case 33: sizes += [Int](repeating: 0, count: try input.bits(3) + 3)
            case 34: sizes += [Int](repeating: 0, count: try input.bits(7) + 11)
            default: sizes.append(code)
            }
        }
        input.align()
        var source = Source(nil, input, count: symbols.count)
        source.symbols = Table(sizes.prefix(symbols.count).enumerated().map { Table.Line(low: $0, size: $1, range: 0) })
        source.tables = [known[2], known[0], known[1], known[5], known[6], known[3], known[4], known[7]]
        return try text(&source, try contexts(1 << 13), width, height, count, symbols, look)
    }

    private mutating func text(_ source: inout Source, _ refining: Contexts, _ width: Int, _ height: Int, _ count: Int, _ symbols: [Bitmap], _ look: TextLook) throws -> Bitmap {
        let image = try Bitmap(width, height, budget, look.isBlack ? 1 : 0), strip = 1 << look.strip
        var time = -(try source.number(.time) ?? 0) * strip, start = 0, drawn = 0
        while drawn < count {
            try spend(16)
            time += (try source.number(.time) ?? 0) * strip
            start += try source.number(.first) ?? 0
            guard abs(time) < 1 << 40, abs(start) < 1 << 40 else { throw Failure() }
            var place = start, isFirst = true
            while true {
                if !isFirst {
                    guard let step = try source.number(.step) else { break }
                    place += step + look.offset
                }
                isFirst = false
                guard drawn < count, abs(place) < 1 << 24, abs(time) < 1 << 24 else { throw Failure() }
                let row = time + (strip == 1 ? 0 : try source.number(.inner, bits: look.strip) ?? 0), index = try source.index()
                guard index < symbols.count else { throw Failure() }
                var symbol = symbols[index]
                if look.hasRefinement, try source.number(.refines) ?? 0 != 0 {
                    let wide = try source.number(.width) ?? 0, tall = try source.number(.height) ?? 0, x = try source.number(.x) ?? 0, y = try source.number(.y) ?? 0
                    symbol = try refined(&source, refining, symbol.width + wide, symbol.height + tall, symbol, wide >> 1 + x, tall >> 1 + y, template: look.template, look.places)
                }
                try spend(symbol.width * symbol.height + 64)
                let isRight = look.corner > 1, isTop = look.corner & 1 == 1, along = look.isTurned ? symbol.height : symbol.width
                if look.isTurned ? !isTop : isRight { place += along - 1 }
                let (x, y) = look.isTurned ? (row, place) : (place, row)
                image.draw(symbol, isRight ? x - symbol.width + 1 : x, isTop ? y : y - symbol.height + 1, look.rule)
                if look.isTurned ? isTop : !isRight { place += along - 1 }
                drawn += 1
            }
        }
        return image
    }

    private mutating func readSymbols(_ input: inout Input, _ others: [Segment], _ result: Segment) throws {
        let flags = try input.number(2), old = try symbols(of: others), isHuffman = flags & 1 != 0, refines = flags & 2 != 0, template = flags >> 10 & 3, second = flags >> 12 & 1
        let places = isHuffman ? [] : try input.places(template == 0 ? 4 : 1), more = refines && second == 0 ? try input.places(2) : []
        let shown = try input.number(4), count = try input.number(4)
        guard count <= 1 << 18, shown <= old.count + count else { throw Failure() }
        try spend(old.count + count, 4)
        let known = isHuffman ? try tables(flags, [(2, 3, [4, 5]), (4, 3, [2, 3]), (6, 1, [1]), (7, 1, [1])], others) : []
        let kept = flags & 256 != 0 ? others.last { $0.contexts != nil }?.contexts : nil
        let contexts = try contexts(1 << 16), refining = try self.contexts(1 << 13), heights = Contexts(512), widths = Contexts(512), groups = Contexts(512), flips = Contexts(512)
        if let kept { (contexts.states, refining.states) = (kept.0.states, kept.1.states) }
        var source = Source(isHuffman ? nil : Coder(input.bytes, input.at ..< input.end), input, count: old.count + count), all = old, height = 0
        source.tables = [11, 6, 8, 15, 15, 15, 15, 1].map { Table.standard[$0 - 1] }
        func number(_ source: inout Source, _ contexts: Contexts, _ table: Int) throws -> Int? { isHuffman ? try known[table].number(&source.input) : try source.coder?.number(contexts) }
        while all.count < old.count + count {
            try spend(16)
            height += try number(&source, heights, 0) ?? 0
            guard (0 ... 1 << 16).contains(height) else { throw Failure() }
            var width = 0, total = 0, parts: [Int] = []
            while let step = try number(&source, widths, 1) {
                width += step
                guard all.count + parts.count < old.count + count, (0 ... 1 << 16).contains(width) else { throw Failure() }
                if refines {
                    let amount = try number(&source, groups, 3) ?? 0
                    if amount == 1 {
                        let index = try source.index(), x = try source.number(.x) ?? 0, y = try source.number(.y) ?? 0
                        guard index < all.count else { throw Failure() }
                        all.append(try refined(&source, refining, width, height, all[index], x, y, template: second, more))
                    } else {
                        all.append(try text(&source, refining, width, height, amount, all, TextLook(hasRefinement: true, template: second, places: more)))
                    }
                } else if isHuffman {
                    parts.append(width)
                    total += width
                } else if var coder = source.coder {
                    all.append(try generic(&coder, contexts, width, height, template, places, isPredicted: false))
                    source.coder = coder
                }
            }
            guard isHuffman, !refines else { continue }
            let size = try known[2].number(&source.input) ?? 0
            source.input.align()
            let image: Bitmap
            if size == 0 {
                let line = (total + 7) / 8
                guard source.input.at + line * height <= source.input.end else { throw Failure() }
                image = try packed(Array(source.input.bytes[source.input.at ..< source.input.at + line * height]), total, height)
                source.input.at += line * height
            } else {
                guard size > 0, source.input.at + size <= source.input.end else { throw Failure() }
                var body = Input(bytes: source.input.bytes, at: source.input.at, end: source.input.at + size)
                image = try fax(&body, total, height)
                source.input.at += size
            }
            var left = 0
            for width in parts {
                all.append(try part(image, left, width))
                left += width
            }
        }
        var index = 0, isShown = false
        while index < all.count {
            guard let run = isHuffman ? try Table.standard[0].number(&source.input) : try source.coder?.number(flips), run >= 0, run <= all.count - index else { throw Failure() }
            try spend(16)
            if isShown {
                guard budget.take(run * 8) else { throw Failure() }
                result.symbols += all[index ..< index + run]
            }
            index += run
            isShown.toggle()
        }
        if flags & 512 != 0 { result.contexts = (contexts, refining) }
    }
}
