import Foundation

struct PDFJPEG {
    private struct Codes {
        var table = [UInt16](repeating: 0, count: 1 << 16)

        init?(_ counts: ArraySlice<UInt8>, _ symbols: ArraySlice<UInt8>) {
            var code = 0, place = symbols.startIndex
            for (index, count) in counts.enumerated() {
                let size = index + 1
                for _ in 0 ..< count {
                    let start = code << (16 - size), end = (code + 1) << (16 - size)
                    guard end <= 1 << 16, place < symbols.endIndex else { return nil }
                    for index in start ..< end { table[index] = UInt16(size) << 8 | UInt16(symbols[place]) }
                    place += 1
                    code += 1
                }
                code <<= 1
            }
        }
    }

    private struct Plane {
        let id: UInt8, across: Int, down: Int, table: Int
        var columns = 0, rows = 0, last = 0, direct = 0, alternating = 0
        var values: [Int16] = []
    }

    private struct Reader {
        let bytes: [UInt8]
        var at: Int, held: UInt64 = 0, count = 0

        mutating func fill() {
            while count <= 48 {
                var byte: UInt8 = 0
                if at < bytes.count {
                    if bytes[at] != 0xFF {
                        byte = bytes[at]
                        at += 1
                    } else if at + 1 < bytes.count, bytes[at + 1] == 0 {
                        byte = 0xFF
                        at += 2
                    }
                }
                held = held << 8 | UInt64(byte)
                count += 8
            }
        }

        mutating func bits(_ size: Int) -> Int {
            guard size > 0 else { return 0 }
            if count < size { fill() }
            count -= size
            return Int(truncatingIfNeeded: held >> UInt64(count)) & (1 << size - 1)
        }

        mutating func signed(_ size: Int) -> Int {
            let value = bits(size)
            return size > 0 && value < 1 << (size - 1) ? value - 1 << size + 1 : value
        }

        mutating func symbol(_ codes: Codes) -> Int {
            if count < 16 { fill() }
            let entry = codes.table[Int(truncatingIfNeeded: held >> UInt64(count - 16)) & 0xFFFF]
            count -= max(1, Int(entry >> 8))
            return Int(entry & 0xFF)
        }

        mutating func restart() -> Bool {
            (held, count) = (0, 0)
            while at + 1 < bytes.count {
                if bytes[at] == 0xFF, bytes[at + 1] != 0, bytes[at + 1] != 0xFF {
                    guard (0xD0 ... 0xD7).contains(bytes[at + 1]) else { return false }
                    at += 2
                    return true
                }
                at += 1
            }
            return false
        }
    }

    private static let order = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63]

    private static let waves: [SIMD8<Float>] = (0 ..< 8).map { wave in
        var line = SIMD8<Float>()
        for place in 0 ..< 8 { line[place] = Float((wave == 0 ? 0.125.squareRoot() : 0.5) * cos(Double((2 * place + 1) * wave) * .pi / 16)) }
        return line
    }

    private(set) var width = 0, height = 0
    private(set) var samples: [UInt8] = []
    var components: Int { planes.count }
    private var planes: [Plane] = [], tables = [[Int]](repeating: [Int](repeating: 1, count: 64), count: 4)
    private var direct = [Codes?](repeating: nil, count: 4), alternating = [Codes?](repeating: nil, count: 4)
    private var isProgressive = false, interval = 0, transform: Int?, across = 1, down = 1, hasScan = false
    private let budget: PDFBudget
    private var hold: PDFHold?

    init?(_ bytes: [UInt8], transform chosen: Int?, _ budget: PDFBudget) {
        self.budget = budget
        var at = 0
        func number(_ place: Int) -> Int { Int(bytes[place]) << 8 | Int(bytes[place + 1]) }
        scanning: while at + 3 < bytes.count {
            guard bytes[at] == 0xFF, bytes[at + 1] != 0xFF, bytes[at + 1] != 0 else {
                at += 1
                continue
            }
            let marker = bytes[at + 1]
            at += 2
            if marker == 0xD9 { break }
            if marker == 0xD8 || marker == 1 || (0xD0 ... 0xD7).contains(marker) { continue }
            let size = number(at)
            guard size >= 2 else { return nil }
            let end = min(bytes.count, at + size)
            var body = bytes[at + 2 ..< end]
            switch marker {
            case 0xC0, 0xC1, 0xC2:
                guard planes.isEmpty, readFrame(body) else { return nil }
                isProgressive = marker == 0xC2
            case 0xC3, 0xC5 ... 0xC7, 0xC9 ... 0xCB, 0xCD ... 0xCF: return nil
            case 0xC4:
                while body.count >= 17, let kind = body.popFirst() {
                    let counts = body.prefix(16), total = counts.reduce(0) { $0 + Int($1) }
                    body = body.dropFirst(16)
                    guard kind & 15 < 4, total <= 256, body.count >= total, budget.spend(1 << 14), let codes = Codes(counts, body.prefix(total)) else { return nil }
                    if kind >> 4 == 0 { direct[Int(kind & 15)] = codes } else { alternating[Int(kind & 15)] = codes }
                    body = body.dropFirst(total)
                }
            case 0xDB:
                while let kind = body.popFirst() {
                    let isWide = kind >> 4 != 0
                    guard kind & 15 < 4, body.count >= (isWide ? 128 : 64) else { return nil }
                    for index in 0 ..< 64 { tables[Int(kind & 15)][Self.order[index]] = isWide ? number(body.startIndex + index * 2) : Int(body[body.startIndex + index]) }
                    body = body.dropFirst(isWide ? 128 : 64)
                }
            case 0xDD: if body.count >= 2 { interval = number(body.startIndex) }
            case 0xEE: if body.count >= 12, body.prefix(5).elementsEqual("Adobe".utf8) { transform = Int(body[body.startIndex + 11]) }
            case 0xDA:
                guard !planes.isEmpty, let next = readScan(bytes, body, end) else { break scanning }
                at = next
                continue
            default: break
            }
            at = end
        }
        guard hasScan, budget.take(width * height * planes.count), budget.spend(planes.reduce(0) { $0 + $1.values.count }, 4) else { return nil }
        draw(chosen)
        hold = nil
    }

    private mutating func readFrame(_ body: ArraySlice<UInt8>) -> Bool {
        let body = Array(body), mostPixels = min(PDFPlate.mostPixels, budget.data / 4)
        guard body.count >= 6, body[0] == 8 else { return false }
        (height, width) = (Int(body[1]) << 8 | Int(body[2]), Int(body[3]) << 8 | Int(body[4]))
        let count = Int(body[5])
        guard width > 0, height > 0, width * height <= mostPixels, [1, 3, 4].contains(count), body.count >= 6 + count * 3 else { return false }
        for index in 0 ..< count {
            let place = 6 + index * 3, first = Int(body[place + 1] >> 4), second = Int(body[place + 1] & 15)
            guard (1 ... 4).contains(first), (1 ... 4).contains(second), body[place + 2] < 4 else { return false }
            planes.append(Plane(id: body[place], across: first, down: second, table: Int(body[place + 2])))
        }
        if count == 1 { planes[0] = Plane(id: planes[0].id, across: 1, down: 1, table: planes[0].table) }
        across = planes.map(\.across).max() ?? 1
        down = planes.map(\.down).max() ?? 1
        let columns = (width + 8 * across - 1) / (8 * across), rows = (height + 8 * down - 1) / (8 * down)
        guard let hold = budget.hold(columns * rows * planes.reduce(0, { $0 + $1.across * $1.down }) * 128), budget.spend(width, height) else { return false }
        self.hold = hold
        for index in planes.indices {
            planes[index].columns = columns * planes[index].across
            planes[index].rows = rows * planes[index].down
            planes[index].values = [Int16](repeating: 0, count: planes[index].columns * planes[index].rows * 64)
        }
        return true
    }

    private mutating func readScan(_ bytes: [UInt8], _ header: ArraySlice<UInt8>, _ start: Int) -> Int? {
        let header = Array(header)
        guard let count = header.first.map(Int.init), (1 ... 4).contains(count), header.count >= 4 + count * 2 else { return nil }
        var chosen: [Int] = []
        for index in 0 ..< count {
            guard let plane = planes.firstIndex(where: { $0.id == header[1 + index * 2] }), !chosen.contains(plane) else { return nil }
            planes[plane].direct = Int(header[2 + index * 2] >> 4) & 3
            planes[plane].alternating = Int(header[2 + index * 2] & 3)
            planes[plane].last = 0
            chosen.append(plane)
        }
        let first = isProgressive ? Int(header[1 + count * 2]) : 0, last = isProgressive ? min(63, Int(header[2 + count * 2])) : 63
        let high = isProgressive ? Int(header[3 + count * 2] >> 4) : 0, low = isProgressive ? min(13, Int(header[3 + count * 2] & 15)) : 0
        guard first <= last, first == 0 || count == 1 else { return nil }
        hasScan = true
        var reader = Reader(bytes: bytes, at: start), run = 0, left = interval
        let isSingle = count == 1
        let columns: Int, rows: Int
        if isSingle {
            let plane = planes[chosen[0]]
            columns = ((width * plane.across + across - 1) / across + 7) / 8
            rows = ((height * plane.down + down - 1) / down + 7) / 8
        } else {
            columns = (width + 8 * across - 1) / (8 * across)
            rows = (height + 8 * down - 1) / (8 * down)
        }
        let blocks = isSingle ? columns : columns * chosen.reduce(0) { $0 + planes[$1].across * planes[$1].down }
        for row in 0 ..< rows {
            guard budget.spend(blocks, 32) else { return nil }
            for column in 0 ..< columns {
                if interval > 0, left == 0 {
                    guard reader.restart() else { return reader.at }
                    for index in planes.indices { planes[index].last = 0 }
                    (run, left) = (0, interval)
                }
                left -= 1
                for index in chosen {
                    for y in 0 ..< (isSingle ? 1 : planes[index].down) {
                        for x in 0 ..< (isSingle ? 1 : planes[index].across) {
                            let block = isSingle ? row * planes[index].columns + column : (row * planes[index].down + y) * planes[index].columns + column * planes[index].across + x
                            guard read(&reader, index, block * 64, first, last, high, low, &run) else { return nil }
                        }
                    }
                }
            }
            if reader.at >= bytes.count, reader.held == 0 { break }
        }
        return reader.at
    }

    private mutating func read(_ reader: inout Reader, _ index: Int, _ start: Int, _ first: Int, _ last: Int, _ high: Int, _ low: Int, _ run: inout Int) -> Bool {
        if first == 0 {
            if high == 0 {
                guard let codes = direct[planes[index].direct] else { return false }
                planes[index].last += reader.signed(min(15, reader.symbol(codes)))
                planes[index].values[start] = Int16(truncatingIfNeeded: planes[index].last << low)
            } else if reader.bits(1) != 0 {
                planes[index].values[start] |= 1 << Int16(low)
            }
        }
        guard last > 0 else { return true }
        guard let codes = alternating[planes[index].alternating] else { return false }
        var place = max(1, first)
        if high == 0 {
            if run > 0 {
                run -= 1
                return true
            }
            while place <= last {
                let symbol = reader.symbol(codes), size = symbol & 15, skip = symbol >> 4
                if size == 0 {
                    if skip == 15 {
                        place += 16
                        continue
                    }
                    if isProgressive, skip > 0 { run = 1 << skip - 1 + reader.bits(skip) }
                    break
                }
                place += skip
                guard place <= last else { break }
                planes[index].values[start + Self.order[place]] = Int16(truncatingIfNeeded: reader.signed(size) << low)
                place += 1
            }
            return true
        }
        let step = Int16(1) << Int16(low)
        func refine(_ values: inout [Int16], _ at: Int, _ reader: inout Reader) {
            if reader.bits(1) != 0, values[at] & step == 0 { values[at] = values[at] &+ (values[at] > 0 ? step : -step) }
        }
        if run == 0 {
            while place <= last {
                let symbol = reader.symbol(codes)
                var skip = symbol >> 4, value: Int16 = 0
                if symbol & 15 == 0 {
                    if skip < 15 {
                        run = 1 << skip + (skip > 0 ? reader.bits(skip) : 0)
                        break
                    }
                } else {
                    value = reader.bits(1) != 0 ? step : -step
                }
                while place <= last {
                    let at = start + Self.order[place]
                    if planes[index].values[at] != 0 {
                        refine(&planes[index].values, at, &reader)
                    } else {
                        if skip == 0 {
                            if value != 0 { planes[index].values[at] = value }
                            place += 1
                            break
                        }
                        skip -= 1
                    }
                    place += 1
                }
            }
        }
        if run > 0 {
            while place <= last {
                let at = start + Self.order[place]
                if planes[index].values[at] != 0 { refine(&planes[index].values, at, &reader) }
                place += 1
            }
            run -= 1
        }
        return true
    }

    private mutating func draw(_ chosen: Int?) {
        let count = planes.count
        samples = [UInt8](repeating: 0, count: width * height * count)
        for index in planes.indices {
            let plane = planes[index], pixels = Self.pixels(plane, tables[plane.table])
            planes[index].values = []
            let stride = plane.columns * 8
            for y in 0 ..< height {
                let row = y * plane.down / down * stride
                var place = y * width * count + index
                if plane.across == across {
                    for x in 0 ..< width {
                        samples[place] = pixels[row + x]
                        place += count
                    }
                } else {
                    for x in 0 ..< width {
                        samples[place] = pixels[row + x * plane.across / across]
                        place += count
                    }
                }
            }
        }
        let isMixed: Bool
        if let transform { isMixed = transform != 0 } else if count == 3, planes.map(\.id) == [0x52, 0x47, 0x42] { isMixed = false } else { isMixed = chosen.map { $0 != 0 } ?? (count == 3) }
        if count >= 3, isMixed {
            for place in Swift.stride(from: 0, to: samples.count, by: count) {
                let light = Int(samples[place]) << 16 + 32768, blue = Int(samples[place + 1]) - 128, red = Int(samples[place + 2]) - 128
                samples[place] = Self.byte((light + 91881 * red) >> 16)
                samples[place + 1] = Self.byte((light - 22554 * blue - 46802 * red) >> 16)
                samples[place + 2] = Self.byte((light + 116_130 * blue) >> 16)
            }
        }
        if count == 4, isMixed { for place in samples.indices where place % 4 < 3 { samples[place] = 255 - samples[place] } }
    }

    private static func byte(_ value: Int) -> UInt8 { UInt8(max(0, min(255, value))) }

    private static func pixels(_ plane: Plane, _ table: [Int]) -> [UInt8] {
        let stride = plane.columns * 8, waves = waves, values = plane.values
        var pixels = [UInt8](repeating: 0, count: stride * plane.rows * 8)
        var scales = [SIMD8<Float>](repeating: .zero, count: 8)
        for index in 0 ..< 64 { scales[index / 8][index % 8] = Float(table[index]) }
        for row in 0 ..< plane.rows {
            for column in 0 ..< plane.columns {
                let start = (row * plane.columns + column) * 64, corner = row * 8 * stride + column * 8
                var isFlat = true
                for index in 1 ..< 64 where values[start + index] != 0 {
                    isFlat = false
                    break
                }
                if isFlat {
                    let level = UInt8(max(0, min(255, (Float(values[start]) * scales[0][0] / 8 + 128).rounded())))
                    for y in 0 ..< 8 { for x in 0 ..< 8 { pixels[corner + y * stride + x] = level } }
                    continue
                }
                var lines = (SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero, SIMD8<Float>.zero)
                for wave in 0 ..< 8 {
                    let at = start + wave * 8
                    let source = SIMD8<Int16>(values[at], values[at + 1], values[at + 2], values[at + 3], values[at + 4], values[at + 5], values[at + 6], values[at + 7])
                    if source == .zero { continue }
                    let line = SIMD8<Float>(source) * scales[wave]
                    var sum = waves[0] * line[0]
                    for index in 1 ..< 8 where line[index] != 0 { sum += waves[index] * line[index] }
                    let down = waves[wave]
                    lines.0 += sum * down[0]
                    lines.1 += sum * down[1]
                    lines.2 += sum * down[2]
                    lines.3 += sum * down[3]
                    lines.4 += sum * down[4]
                    lines.5 += sum * down[5]
                    lines.6 += sum * down[6]
                    lines.7 += sum * down[7]
                }
                func store(_ line: SIMD8<Float>, _ y: Int) {
                    let bytes = SIMD8<UInt8>(truncatingIfNeeded: SIMD8<Int32>((line + 128).clamped(lowerBound: .zero, upperBound: SIMD8(repeating: 255)), rounding: .toNearestOrAwayFromZero))
                    for x in 0 ..< 8 { pixels[corner + y * stride + x] = bytes[x] }
                }
                store(lines.0, 0)
                store(lines.1, 1)
                store(lines.2, 2)
                store(lines.3, 3)
                store(lines.4, 4)
                store(lines.5, 5)
                store(lines.6, 6)
                store(lines.7, 7)
            }
        }
        return pixels
    }
}
