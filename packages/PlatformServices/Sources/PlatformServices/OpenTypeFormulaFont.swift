import Foundation

struct FormulaOutline {
    static let move: UInt8 = 0
    static let line: UInt8 = 1
    static let curve: UInt8 = 2
    let ops: [UInt8]
    let coords: [CGFloat]
    let steps: Int
}

final class OpenTypeFormulaFonts: PlatformFormulaFonts {
    private static let maximumBytes = 1 << 20
    private let lock = NSLock()
    private var fonts: [URL: OpenTypeFormulaFont] = [:]

    func font(contentsOf url: URL) -> PlatformFormulaFont? {
        lock.withLock {
            if let font = fonts[url] { return font }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximumBytes,
                  let file = try? Data(contentsOf: url) else { return nil }
            let font = OpenTypeFormulaFont([UInt8](file))
            fonts[url] = font
            return font
        }
    }
}

final class OpenTypeFormulaFont: PlatformFormulaFont {
    private enum CachedOutline {
        case uncached, invalid, valid(FormulaOutline)
    }

    let unitsPerEm: Int
    private let names: [String]
    private let glyphs: [String: UInt16]
    private let asciiCharacters: [UInt16]
    private let characters: [UInt32: UInt16]
    private let advances: [Int]
    private let boxes: [CGRect]
    private let outlines: GlyphOutlines
    private let outlineLock = NSLock()
    private var cachedOutlines: [CachedOutline] = []

    init?(_ bytes: [UInt8]) {
        let file = FontBytes(bytes: bytes)
        guard let tables = Self.tables(file), let head = tables["head"], let hhea = tables["hhea"], let hmtx = tables["hmtx"],
              let maxp = tables["maxp"], let cmap = tables["cmap"], let cff = tables["CFF "],
              let units = file.uint2(head + 18), units > 0, let count = file.uint2(maxp + 4), count > 0,
              let metrics = file.uint2(hhea + 34), metrics > 0, let characters = Self.characters(file, at: cmap, glyphs: count),
              let outlines = GlyphOutlines(file, at: cff, glyphs: count) else { return nil }
        var advances: [Int] = []
        advances.reserveCapacity(count)
        let lastMetric = metrics - 1
        for index in 0..<count {
            guard let value = file.uint2(hmtx + (index < lastMetric ? index : lastMetric) * 4) else { return nil }
            advances.append(value)
        }
        guard let boxes = outlines.computeBoxes() else { return nil }
        unitsPerEm = units
        names = outlines.names
        var glyphMap: [String: UInt16] = [:]
        glyphMap.reserveCapacity(count)
        for index in 0..<count {
            let name = names[index]
            if glyphMap[name] == nil { glyphMap[name] = UInt16(index) }
        }
        var ascii = [UInt16](repeating: 0, count: 128)
        for (scalar, glyph) in characters where scalar < 128 { ascii[Int(scalar)] = glyph }
        glyphs = glyphMap
        asciiCharacters = ascii
        self.characters = characters
        self.advances = advances
        self.boxes = boxes
        self.outlines = outlines
    }

    private static func tables(_ file: FontBytes) -> [String: Int]? {
        guard let count = file.uint2(4) else { return nil }
        var tables: [String: Int] = [:]
        tables.reserveCapacity(count)
        for record in 0..<count {
            let at = 12 + record * 16
            guard let offset = file.uint4(at + 8) else { return nil }
            tables[file.text(at..<at + 4)] = offset
        }
        return tables
    }

    static func characters(_ file: FontBytes, at start: Int, glyphs: Int) -> [UInt32: UInt16]? {
        guard let tables = file.uint2(start + 2) else { return nil }
        var table = -1
        for index in 0..<tables {
            guard let offset = file.uint4(start + 8 + index * 8) else { continue }
            if file.uint2(start + offset) == 12 { table = offset; break }
        }
        guard table >= 0, let groups = file.uint4(start + table + 12) else { return nil }
        var characters: [UInt32: UInt16] = [:]
        characters.reserveCapacity(min(groups * 4, glyphs))
        var next = 0
        for group in 0..<groups {
            let at = start + table + 16 + group * 12
            guard let first = file.uint4(at), let last = file.uint4(at + 4), let glyph = file.uint4(at + 8),
                  next <= first, first <= last, last <= 0x10FFFF, glyph + last - first < glyphs else { return nil }
            for character in first...last { characters[UInt32(character)] = UInt16(glyph + character - first) }
            next = last + 1
        }
        return characters
    }

    func glyph(named name: String) -> UInt16 { glyphs[name] ?? 0 }

    func name(of glyph: UInt16) -> String { Int(glyph) < names.count ? names[Int(glyph)] : "" }

    @inline(__always)
    func glyphIndex(for scalar: Unicode.Scalar) -> UInt16 {
        let value = scalar.value
        return value < 128 ? asciiCharacters[Int(value)] : (characters[value] ?? 0)
    }

    func glyph(for character: Character) -> UInt16 {
        var first: UInt16 = 0, hasFirst = false
        for scalar in character.unicodeScalars {
            let glyph = glyphIndex(for: scalar)
            if glyph == 0 { return 0 }
            if !hasFirst { first = glyph; hasFirst = true }
        }
        return first
    }

    @inline(__always)
    func advance(of glyph: UInt16) -> Int? {
        let index = Int(glyph)
        return index < advances.count ? advances[index] : nil
    }

    func compiledOutline(of glyph: UInt16, steps: inout Int) -> FormulaOutline? {
        let index = Int(glyph)
        guard index < outlines.charstrings.count, steps >= 0 else { return nil }
        let cached: CachedOutline = outlineLock.withLock { index < cachedOutlines.count ? cachedOutlines[index] : .uncached }
        switch cached {
        case let .valid(outline):
            guard steps <= GlyphOutlines.maximumSteps - outline.steps else { return nil }
            steps += outline.steps
            return outline
        case .invalid:
            return nil
        case .uncached:
            let compiled = outlines.compiledOutline(at: index)
            outlineLock.withLock {
                if cachedOutlines.isEmpty { cachedOutlines = [CachedOutline](repeating: .uncached, count: outlines.charstrings.count) }
                cachedOutlines[index] = compiled.map(CachedOutline.valid) ?? .invalid
            }
            guard let outline = compiled, steps <= GlyphOutlines.maximumSteps - outline.steps else { return nil }
            steps += outline.steps
            return outline
        }
    }

    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics {
        let index = Int(glyph)
        guard index < advances.count else { return PlatformGlyphMetrics(advance: 0, bounds: CGRect()) }
        let unit = size / CGFloat(unitsPerEm), box = boxes[index]
        let bounds = box.isMissing ? CGRect() : NSMakeRect(box.origin.x * unit, box.origin.y * unit, box.size.width * unit, box.size.height * unit)
        return PlatformGlyphMetrics(advance: CGFloat(advances[index]) * unit, bounds: bounds)
    }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        let unit = size / CGFloat(unitsPerEm)
        var advance = 0, hasBox = false
        var minX = CGFloat(0), minY = CGFloat(0), maxX = CGFloat(0), maxY = CGFloat(0)
        for scalar in text.unicodeScalars {
            let index = Int(glyphIndex(for: scalar)), box = boxes[index]
            if !box.isMissing {
                let x0 = box.origin.x + CGFloat(advance), y0 = box.origin.y
                let x1 = x0 + box.size.width, y1 = y0 + box.size.height
                if hasBox {
                    if x0 < minX { minX = x0 }
                    if y0 < minY { minY = y0 }
                    if x1 > maxX { maxX = x1 }
                    if y1 > maxY { maxY = y1 }
                } else {
                    minX = x0; minY = y0; maxX = x1; maxY = y1; hasBox = true
                }
            }
            advance += advances[index]
        }
        let bounds = hasBox ? NSMakeRect(minX * unit, minY * unit, (maxX - minX) * unit, (maxY - minY) * unit) : CGRect()
        return PlatformGlyphMetrics(advance: CGFloat(advance) * unit, bounds: bounds)
    }
}

struct FontBytes {
    let bytes: [UInt8]

    @inline(__always)
    func uint1(_ offset: Int) -> Int? {
        guard offset >= 0, offset < bytes.count else { return nil }
        return Int(bytes[offset])
    }

    @inline(__always)
    func uint2(_ offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 2 else { return nil }
        return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    @inline(__always)
    func uint4(_ offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 4 else { return nil }
        return (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
    }

    @inline(__always)
    func uint(_ offset: Int, _ size: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - size else { return nil }
        switch size {
        case 0: return 0
        case 1: return Int(bytes[offset])
        case 2: return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        case 3: return (Int(bytes[offset]) << 16) | (Int(bytes[offset + 1]) << 8) | Int(bytes[offset + 2])
        case 4: return (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
        default:
            var value = 0
            for at in offset..<offset + size { value = value << 8 | Int(bytes[at]) }
            return value
        }
    }

    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    func index(at start: Int) -> (items: [Range<Int>], end: Int)? {
        guard let count = uint2(start) else { return nil }
        guard count > 0 else { return ([], start + 2) }
        guard let size = uint1(start + 2), (1...4).contains(size) else { return nil }
        let base = start + 2 + (count + 1) * size
        guard let firstOffset = uint(start + 3, size) else { return nil }
        var items: [Range<Int>] = []
        items.reserveCapacity(count)
        var previous = base + firstOffset
        for i in 1...count {
            guard let offset = uint(start + 3 + i * size, size) else { return nil }
            let next = base + offset
            guard previous <= next else { return nil }
            items.append(previous..<next)
            previous = next
        }
        guard previous <= bytes.count else { return nil }
        return (items, previous)
    }

    @inline(__always)
    func operand(_ at: inout Int) -> Int? {
        guard at >= 0, at < bytes.count else { return nil }
        let first = Int(bytes[at])
        if first >= 32 && first <= 246 { at += 1; return first - 139 }
        if first >= 247 && first <= 250 {
            guard at + 1 < bytes.count else { return nil }
            let value = (first - 247) * 256 + Int(bytes[at + 1]) + 108
            at += 2
            return value
        }
        if first >= 251 && first <= 254 {
            guard at + 1 < bytes.count else { return nil }
            let value = (251 - first) * 256 - Int(bytes[at + 1]) - 108
            at += 2
            return value
        }
        if first == 28 {
            guard at + 2 < bytes.count else { return nil }
            let raw = (Int(bytes[at + 1]) << 8) | Int(bytes[at + 2])
            at += 3
            return Int(Int16(truncatingIfNeeded: raw))
        }
        if first == 29 {
            guard at + 4 < bytes.count else { return nil }
            let raw = (Int(bytes[at + 1]) << 24) | (Int(bytes[at + 2]) << 16) | (Int(bytes[at + 3]) << 8) | Int(bytes[at + 4])
            at += 5
            return Int(Int32(truncatingIfNeeded: raw))
        }
        return nil
    }

    func dictionary(_ range: Range<Int>) -> [Int: [Int]]? {
        var entries: [Int: [Int]] = [:], operands: [Int] = [], at = range.lowerBound
        while at < range.upperBound {
            var key = Int(bytes[at])
            guard key < 22 else {
                guard let value = operand(&at) else { return nil }
                operands.append(value)
                continue
            }
            at += 1
            if key == 12 { key = 1200 + (uint1(at) ?? 0); at += 1 }
            entries[key] = operands
            operands.removeAll(keepingCapacity: true)
        }
        return entries
    }
}

private struct GlyphOutlines {
    static let maximumSteps = 1 << 20
    private let file: FontBytes
    private let subroutines: [Range<Int>]
    private let subroutineBias: Int
    let charstrings: [Range<Int>]
    let names: [String]

    init?(_ file: FontBytes, at start: Int, glyphs: Int) {
        guard let header = file.uint1(start + 2), let fontNames = file.index(at: start + header), let tops = file.index(at: fontNames.end),
              let strings = file.index(at: tops.end), let top = tops.items.first.flatMap(file.dictionary),
              let charstrings = top[17]?.last.flatMap({ file.index(at: start + $0) })?.items, charstrings.count == glyphs,
              let names = top[15]?.last.flatMap({ Self.names(file, at: start + $0, strings: strings.items, count: glyphs) }),
              let area = top[18], area.count == 2, area[0] >= 0, area[1] >= 0, start + area[1] + area[0] <= file.bytes.count,
              let local = file.dictionary(start + area[1]..<start + area[1] + area[0]),
              let subroutines = local[19]?.last.flatMap({ file.index(at: start + area[1] + $0) })?.items else { return nil }
        self.file = file
        self.subroutines = subroutines
        self.subroutineBias = subroutines.count < 1240 ? 107 : subroutines.count < 33900 ? 1131 : 32768
        self.charstrings = charstrings
        self.names = names
    }

    private static func names(_ file: FontBytes, at start: Int, strings: [Range<Int>], count: Int) -> [String]? {
        guard file.uint1(start) == 2 else { return nil }
        let standardCount = standardNames.count, limit = standardCount + strings.count
        var result: [String] = []
        result.reserveCapacity(count)
        result.append(standardNames[0])
        var at = start + 1
        while result.count < count {
            guard let first = file.uint2(at), let left = file.uint2(at + 2),
                  result.count + left + 1 <= count, first + left < limit else { return nil }
            for id in first...(first + left) {
                result.append(id < standardCount ? standardNames[id] : file.text(strings[id - standardCount]))
            }
            at += 4
        }
        return result.count == count ? result : nil
    }

    func computeBoxes() -> [CGRect]? {
        var result: [CGRect] = []
        result.reserveCapacity(charstrings.count)
        var pen = OutlinePen(recordOutline: false)
        var stackStorage = [Int](repeating: 0, count: 48)
        var steps = 0
        #if compiler(>=6.2)
        if #available(macOS 10.14.4, *) {
            let bytes = file.bytes.span, subs = subroutines.span
            var stackSpan = stackStorage.mutableSpan
            for charstring in charstrings {
                pen.resetForBox()
                guard Self.runSpan(charstring, bytes: bytes, subroutines: subs, bias: subroutineBias, stack: &stackSpan, pen: &pen, depth: 0, steps: &steps) else { return nil }
                result.append(pen.boundingBox)
            }
            return result
        }
        #endif
        for charstring in charstrings {
            pen.resetForBox()
            guard runArray(charstring, stack: &stackStorage, pen: &pen, depth: 0, steps: &steps) else { return nil }
            result.append(pen.boundingBox)
        }
        return result
    }

    func compiledOutline(at index: Int) -> FormulaOutline? {
        var pen = OutlinePen(recordOutline: true)
        var stackStorage = [Int](repeating: 0, count: 48)
        var steps = 0
        #if compiler(>=6.2)
        if #available(macOS 10.14.4, *) {
            let bytes = file.bytes.span, subs = subroutines.span
            var stackSpan = stackStorage.mutableSpan
            guard Self.runSpan(charstrings[index], bytes: bytes, subroutines: subs, bias: subroutineBias, stack: &stackSpan, pen: &pen, depth: 0, steps: &steps) else { return nil }
            return pen.hasDrawable ? FormulaOutline(ops: pen.ops, coords: pen.coords, steps: steps) : FormulaOutline(ops: [], coords: [], steps: steps)
        }
        #endif
        guard runArray(charstrings[index], stack: &stackStorage, pen: &pen, depth: 0, steps: &steps) else { return nil }
        return pen.hasDrawable ? FormulaOutline(ops: pen.ops, coords: pen.coords, steps: steps) : FormulaOutline(ops: [], coords: [], steps: steps)
    }

    #if compiler(>=6.2)
    @available(macOS 10.14.4, *)
    private static func runSpan(
        _ range: Range<Int>, bytes: Span<UInt8>, subroutines: Span<Range<Int>>, bias: Int,
        stack: inout MutableSpan<Int>, pen: inout OutlinePen, depth: Int, steps: inout Int
    ) -> Bool {
        guard depth <= 10, steps >= 0 else { return false }
        let byteCount = bytes.count, end = range.upperBound
        var at = range.lowerBound
        while at < end {
            guard steps < Self.maximumSteps else { return false }
            steps &+= 1
            let command = bytes[at]
            if command >= 32 && command <= 246 {
                guard pen.stackCount < 48 else { return false }
                stack[pen.stackCount] = Int(command) &- 139
                pen.stackCount &+= 1; at &+= 1; continue
            }
            if command >= 247 && command <= 254 {
                guard pen.stackCount < 48, at &+ 1 < byteCount else { return false }
                let next = Int(bytes[at &+ 1])
                stack[pen.stackCount] = command <= 250 ? (Int(command) &- 247) * 256 &+ next &+ 108 : (251 &- Int(command)) * 256 &- next &- 108
                pen.stackCount &+= 1; at &+= 2; continue
            }
            if command == 28 {
                guard pen.stackCount < 48, at &+ 2 < byteCount else { return false }
                stack[pen.stackCount] = Int(Int16(truncatingIfNeeded: (Int(bytes[at &+ 1]) << 8) | Int(bytes[at &+ 2])))
                pen.stackCount &+= 1; at &+= 3; continue
            }
            if command == 10 {
                guard pen.stackCount > 0 else { return false }
                pen.stackCount &-= 1
                let target = stack[pen.stackCount] &+ bias
                guard target >= 0, target < subroutines.count,
                      runSpan(subroutines[target], bytes: bytes, subroutines: subroutines, bias: bias, stack: &stack, pen: &pen, depth: depth &+ 1, steps: &steps) else { return false }
                at &+= 1; continue
            }
            if command == 11 || command == 14 { return true }
            guard pen.drawSpan(command, stack: stack) else { return false }
            at &+= 1
        }
        return false
    }
    #endif

    private func runArray(_ range: Range<Int>, stack: inout [Int], pen: inout OutlinePen, depth: Int, steps: inout Int) -> Bool {
        guard depth <= 10, steps >= 0 else { return false }
        var at = range.lowerBound
        while at < range.upperBound {
            guard steps < Self.maximumSteps else { return false }
            steps &+= 1
            let command = file.bytes[at]
            switch command {
            case 28, 32...254:
                guard pen.stackCount < 48, let value = file.operand(&at) else { return false }
                stack[pen.stackCount] = value; pen.stackCount &+= 1; continue
            case 10:
                guard pen.stackCount > 0 else { return false }
                pen.stackCount &-= 1
                let target = stack[pen.stackCount] &+ subroutineBias
                guard subroutines.indices.contains(target), runArray(subroutines[target], stack: &stack, pen: &pen, depth: depth &+ 1, steps: &steps) else { return false }
            case 11, 14: return true
            default:
                guard pen.drawArray(command, stack: stack) else { return false }
            }
            at &+= 1
        }
        return false
    }
}

private struct OutlinePen {
    var stackCount = 0
    let recordOutline: Bool
    private(set) var ops: [UInt8] = []
    private(set) var coords: [CGFloat] = []
    private(set) var hasDrawable = false
    private var hasBox = false
    private var minX = 0.0, minY = 0.0, maxX = 0.0, maxY = 0.0
    private var x = 0, y = 0

    init(recordOutline: Bool) {
        self.recordOutline = recordOutline
        if recordOutline { ops.reserveCapacity(32); coords.reserveCapacity(128) }
    }

    var boundingBox: CGRect { hasBox ? NSMakeRect(minX, minY, maxX - minX, maxY - minY) : .missing }

    mutating func resetForBox() { stackCount = 0; hasBox = false; x = 0; y = 0 }

    #if compiler(>=6.2)
    @available(macOS 10.14.4, *)
    mutating func drawSpan(_ command: UInt8, stack: borrowing MutableSpan<Int>) -> Bool {
        let count = stackCount
        stackCount = 0
        switch command {
        case 4 where count >= 1: move(0, stack[count &- 1])
        case 21 where count >= 2: move(stack[count &- 2], stack[count &- 1])
        case 22 where count >= 1: move(stack[count &- 1], 0)
        case 5 where count & 1 == 0:
            var i = 0; while i < count { line(stack[i], stack[i &+ 1]); i &+= 2 }
        case 6:
            var i = 0; while i < count { if (i & 1) == 0 { line(stack[i], 0) } else { line(0, stack[i]) }; i &+= 1 }
        case 7:
            var i = 0; while i < count { if (i & 1) == 0 { line(0, stack[i]) } else { line(stack[i], 0) }; i &+= 1 }
        case 8 where count % 6 == 0:
            var i = 0; while i < count { curve(stack[i], stack[i &+ 1], stack[i &+ 2], stack[i &+ 3], stack[i &+ 4], stack[i &+ 5]); i &+= 6 }
        case 30 where count & 3 < 2, 31 where count & 3 < 2:
            var i = 0; let limit = count &- 3, startHorizontal = command == 31
            while i < limit {
                let last = count &- i == 5 ? stack[i &+ 4] : 0
                if startHorizontal == ((i & 7) == 0) {
                    curve(stack[i], 0, stack[i &+ 1], stack[i &+ 2], last, stack[i &+ 3])
                } else {
                    curve(0, stack[i], stack[i &+ 1], stack[i &+ 2], stack[i &+ 3], last)
                }
                i &+= 4
            }
        default: return false
        }
        return true
    }
    #endif

    mutating func drawArray(_ command: UInt8, stack: [Int]) -> Bool {
        let count = stackCount
        stackCount = 0
        switch command {
        case 4 where count >= 1: move(0, stack[count &- 1])
        case 21 where count >= 2: move(stack[count &- 2], stack[count &- 1])
        case 22 where count >= 1: move(stack[count &- 1], 0)
        case 5 where count & 1 == 0:
            var i = 0; while i < count { line(stack[i], stack[i &+ 1]); i &+= 2 }
        case 6:
            var i = 0; while i < count { if (i & 1) == 0 { line(stack[i], 0) } else { line(0, stack[i]) }; i &+= 1 }
        case 7:
            var i = 0; while i < count { if (i & 1) == 0 { line(0, stack[i]) } else { line(stack[i], 0) }; i &+= 1 }
        case 8 where count % 6 == 0:
            var i = 0; while i < count { curve(stack[i], stack[i &+ 1], stack[i &+ 2], stack[i &+ 3], stack[i &+ 4], stack[i &+ 5]); i &+= 6 }
        case 30 where count & 3 < 2, 31 where count & 3 < 2:
            var i = 0; let limit = count &- 3, startHorizontal = command == 31
            while i < limit {
                let last = count &- i == 5 ? stack[i &+ 4] : 0
                if startHorizontal == ((i & 7) == 0) {
                    curve(stack[i], 0, stack[i &+ 1], stack[i &+ 2], last, stack[i &+ 3])
                } else {
                    curve(0, stack[i], stack[i &+ 1], stack[i &+ 2], stack[i &+ 3], last)
                }
                i &+= 4
            }
        default: return false
        }
        return true
    }

    @inline(__always)
    private mutating func includeBounds(_ lx: Double, _ ly: Double, _ hx: Double, _ hy: Double) {
        if hasBox {
            let nx = lx < minX ? lx : minX, ny = ly < minY ? ly : minY
            let mx = hx > maxX ? hx : maxX, my = hy > maxY ? hy : maxY
            minX = nx; minY = ny; maxX = nx + (mx - nx); maxY = ny + (my - ny)
        } else {
            minX = lx; minY = ly; maxX = lx + (hx - lx); maxY = ly + (hy - ly); hasBox = true
        }
    }

    @inline(__always)
    private mutating func move(_ dx: Int, _ dy: Int) {
        x &+= dx; y &+= dy
        if recordOutline { ops.append(FormulaOutline.move); coords.append(CGFloat(x)); coords.append(CGFloat(y)) }
    }

    @inline(__always)
    private mutating func line(_ dx: Int, _ dy: Int) {
        let nx = x &+ dx, ny = y &+ dy
        if recordOutline {
            hasDrawable = true; ops.append(FormulaOutline.line); coords.append(CGFloat(nx)); coords.append(CGFloat(ny))
        } else {
            includeBounds(Double(min(x, nx)), Double(min(y, ny)), Double(max(x, nx)), Double(max(y, ny)))
        }
        x = nx; y = ny
    }

    @inline(__always)
    private mutating func curve(_ dx1: Int, _ dy1: Int, _ dx2: Int, _ dy2: Int, _ dx3: Int, _ dy3: Int) {
        let x1 = x &+ dx1, y1 = y &+ dy1, x2 = x1 &+ dx2, y2 = y1 &+ dy2, x3 = x2 &+ dx3, y3 = y2 &+ dy3
        if recordOutline {
            hasDrawable = true; ops.append(FormulaOutline.curve)
            coords.append(CGFloat(x1)); coords.append(CGFloat(y1))
            coords.append(CGFloat(x2)); coords.append(CGFloat(y2))
            coords.append(CGFloat(x3)); coords.append(CGFloat(y3))
        } else {
            let xs = Self.span(x, dx1, dx2, dx3), ys = Self.span(y, dy1, dy2, dy3)
            includeBounds(xs.low, ys.low, xs.low + (xs.high - xs.low), ys.low + (ys.high - ys.low))
        }
        x = x3; y = y3
    }

    @inline(__always)
    private static func span(_ start: Int, _ first: Int, _ second: Int, _ third: Int) -> (low: Double, high: Double) {
        let endInt = first &+ second &+ third
        if (first >= 0 && second >= 0 && third >= 0) || (first <= 0 && second <= 0 && third <= 0) {
            return (Double(start &+ min(0, endInt)), Double(start &+ max(0, endInt)))
        }
        let a = Double(first &- 2 &* second &+ third), b = Double(first &- second), c = Double(first), end = Double(endInt)
        var low = min(0.0, end), high = max(0.0, end)
        @inline(__always)
        func turn(_ t: Double) {
            guard t > 0, t < 1 else { return }
            let offset = t * (3 * c + t * (a * t - 3 * b))
            if offset < low { low = offset }
            if offset > high { high = offset }
        }
        if a == 0 {
            if b != 0 { turn(c / (2 * b)) }
        } else {
            let disc = b * b - a * c
            if disc >= 0 {
                let root = disc.squareRoot()
                turn((b + root) / a); turn((b - root) / a)
            }
        }
        let base = Double(start)
        return (base + low, base + high)
    }
}

private let standardNames = """
    .notdef space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen \
    period slash zero one two three four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J \
    K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore quoteleft a b c d e f g h i j k l m n o \
    p q r s t u v w x y z braceleft bar braceright asciitilde exclamdown cent sterling fraction yen florin section currency \
    quotesingle quotedblleft guillemotleft guilsinglleft guilsinglright fi fl endash dagger daggerdbl periodcentered paragraph bullet \
    quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand questiondown grave acute circumflex tilde macron \
    breve dotaccent dieresis ring cedilla hungarumlaut ogonek caron emdash AE ordfeminine Lslash Oslash OE ordmasculine ae dotlessi \
    lslash oslash oe germandbls onesuperior logicalnot mu trademark Eth onehalf plusminus Thorn onequarter divide brokenbar degree \
    thorn threequarters twosuperior registered minus eth multiply threesuperior copyright Aacute Acircumflex Adieresis Agrave Aring \
    Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave Iacute Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis Ograve \
    Otilde Scaron Uacute Ucircumflex Udieresis Ugrave Yacute Ydieresis Zcaron aacute acircumflex adieresis agrave aring atilde \
    ccedilla eacute ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde oacute ocircumflex odieresis ograve otilde \
    scaron uacute ucircumflex udieresis ugrave yacute ydieresis zcaron exclamsmall Hungarumlautsmall dollaroldstyle dollarsuperior \
    ampersandsmall Acutesmall parenleftsuperior parenrightsuperior twodotenleader onedotenleader zerooldstyle oneoldstyle twooldstyle \
    threeoldstyle fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle eightoldstyle nineoldstyle commasuperior threequartersemdash \
    periodsuperior questionsmall asuperior bsuperior centsuperior dsuperior esuperior isuperior lsuperior msuperior nsuperior \
    osuperior rsuperior ssuperior tsuperior ff ffi ffl parenleftinferior parenrightinferior Circumflexsmall hyphensuperior Gravesmall \
    Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall Ksmall Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall \
    Ssmall Tsmall Usmall Vsmall Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall exclamdownsmall centoldstyle \
    Lslashsmall Scaronsmall Zcaronsmall Dieresissmall Brevesmall Caronsmall Dotaccentsmall Macronsmall figuredash hypheninferior \
    Ogoneksmall Ringsmall Cedillasmall questiondownsmall oneeighth threeeighths fiveeighths seveneighths onethird twothirds \
    zerosuperior foursuperior fivesuperior sixsuperior sevensuperior eightsuperior ninesuperior zeroinferior oneinferior twoinferior \
    threeinferior fourinferior fiveinferior sixinferior seveninferior eightinferior nineinferior centinferior dollarinferior \
    periodinferior commainferior Agravesmall Aacutesmall Acircumflexsmall Atildesmall Adieresissmall Aringsmall AEsmall Ccedillasmall \
    Egravesmall Eacutesmall Ecircumflexsmall Edieresissmall Igravesmall Iacutesmall Icircumflexsmall Idieresissmall Ethsmall \
    Ntildesmall Ogravesmall Oacutesmall Ocircumflexsmall Otildesmall Odieresissmall OEsmall Oslashsmall Ugravesmall Uacutesmall \
    Ucircumflexsmall Udieresissmall Yacutesmall Thornsmall Ydieresissmall 001.000 001.001 001.002 001.003 Black Bold Book Light Medium \
    Regular Roman Semibold
""".split(separator: " ").map(String.init)
