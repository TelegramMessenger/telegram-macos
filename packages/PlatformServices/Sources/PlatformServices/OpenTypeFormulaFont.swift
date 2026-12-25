import Foundation

enum FormulaOutlineElement {
    case move(CGPoint)
    case line(CGPoint)
    case curve(CGPoint, CGPoint, CGPoint)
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
    let unitsPerEm: Int
    private let names: [String]
    private let glyphs: [String: UInt16]
    private let characters: [UInt32: UInt16]
    private let advances: [Int]
    private let boxes: [CGRect]
    private let outlines: GlyphOutlines
    private let lock = NSLock()
    private var drawn: [UInt16: (path: [FormulaOutlineElement], steps: Int)] = [:]

    init?(_ bytes: [UInt8]) {
        let file = FontBytes(bytes: bytes)
        guard let tables = Self.tables(file), let head = tables["head"], let hhea = tables["hhea"], let hmtx = tables["hmtx"],
              let maxp = tables["maxp"], let cmap = tables["cmap"], let cff = tables["CFF "],
              let units = file.uint(head + 18, 2), units > 0, let count = file.uint(maxp + 4, 2), count > 0,
              let metrics = file.uint(hhea + 34, 2), metrics > 0, let characters = Self.characters(file, at: cmap, glyphs: count),
              let outlines = GlyphOutlines(file, at: cff, glyphs: count) else { return nil }
        advances = (0..<count).compactMap { file.uint(hmtx + min($0, metrics - 1) * 4, 2) }
        var steps = 0
        boxes = outlines.charstrings.compactMap { outlines.box($0, steps: &steps) }
        guard advances.count == count, boxes.count == count else { return nil }
        unitsPerEm = units
        names = outlines.names
        glyphs = Dictionary(names.enumerated().map { ($1, UInt16($0)) }, uniquingKeysWith: { first, _ in first })
        self.characters = characters
        self.outlines = outlines
    }

    private static func tables(_ file: FontBytes) -> [String: Int]? {
        guard let count = file.uint(4, 2) else { return nil }
        var tables: [String: Int] = [:]
        for record in 0..<count {
            let at = 12 + record * 16
            guard let offset = file.uint(at + 8, 4) else { return nil }
            tables[file.text(at..<at + 4)] = offset
        }
        return tables
    }

    static func characters(_ file: FontBytes, at start: Int, glyphs: Int) -> [UInt32: UInt16]? {
        guard let tables = file.uint(start + 2, 2),
              let table = (0..<tables).lazy.compactMap({ file.uint(start + 8 + $0 * 8, 4) }).first(where: { file.uint(start + $0, 2) == 12 }),
              let groups = file.uint(start + table + 12, 4) else { return nil }
        var characters: [UInt32: UInt16] = [:], next = 0
        for group in 0..<groups {
            let at = start + table + 16 + group * 12
            guard let first = file.uint(at, 4), let last = file.uint(at + 4, 4), let glyph = file.uint(at + 8, 4),
                  next <= first, first <= last, last <= 0x10FFFF, glyph + last - first < glyphs else { return nil }
            for character in first...last { characters[UInt32(character)] = UInt16(glyph + character - first) }
            next = last + 1
        }
        return characters
    }

    func glyph(named name: String) -> UInt16 { glyphs[name] ?? 0 }

    func name(of glyph: UInt16) -> String { Int(glyph) < names.count ? names[Int(glyph)] : "" }

    func glyphIndex(for scalar: Unicode.Scalar) -> UInt16 { characters[scalar.value] ?? 0 }

    func glyph(for character: Character) -> UInt16 {
        let glyphs = character.unicodeScalars.map(glyphIndex(for:))
        return glyphs.contains(0) ? 0 : glyphs[0]
    }

    func advance(of glyph: UInt16) -> Int? { advances.indices.contains(Int(glyph)) ? advances[Int(glyph)] : nil }

    func outline(of glyph: UInt16, steps: inout Int) -> [FormulaOutlineElement]? {
        let known = lock.withLock { drawn[glyph] }
        var used = known?.steps ?? 0
        guard let path = known?.path ?? outlines.outline(of: glyph, steps: &used), steps + used <= GlyphOutlines.maximumSteps else { return nil }
        if known == nil { lock.withLock { drawn[glyph] = (path, used) } }
        steps += used
        return path
    }

    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics {
        metrics(of: Int(glyph) < advances.count ? [glyph] : [], size: size)
    }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        metrics(of: text.unicodeScalars.map(glyphIndex(for:)), size: size)
    }

    private func metrics(of glyphs: [UInt16], size: CGFloat) -> PlatformGlyphMetrics {
        let unit = size / CGFloat(unitsPerEm)
        var advance = 0, box = CGRect.missing
        for glyph in glyphs.map(Int.init) {
            box = box.combined(with: NSOffsetRect(boxes[glyph], CGFloat(advance), 0))
            advance += advances[glyph]
        }
        let bounds = box.isMissing ? CGRect() : NSMakeRect(box.origin.x * unit, box.origin.y * unit, box.size.width * unit, box.size.height * unit)
        return PlatformGlyphMetrics(advance: CGFloat(advance) * unit, bounds: bounds)
    }
}

struct FontBytes {
    let bytes: [UInt8]

    func uint(_ offset: Int, _ size: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - size else { return nil }
        var value = 0
        for at in offset..<offset + size { value = value << 8 | Int(bytes[at]) }
        return value
    }

    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    func index(at start: Int) -> (items: [Range<Int>], end: Int)? {
        guard let count = uint(start, 2) else { return nil }
        guard count > 0 else { return ([], start + 2) }
        guard let size = uint(start + 2, 1), (1...4).contains(size) else { return nil }
        let base = start + 2 + (count + 1) * size
        let ends = (0...count).compactMap { uint(start + 3 + $0 * size, size) }.map { base + $0 }
        guard ends.count == count + 1, ends[count] <= bytes.count, zip(ends, ends.dropFirst()).allSatisfy({ $0 <= $1 }) else { return nil }
        return (zip(ends, ends.dropFirst()).map { $0..<$1 }, ends[count])
    }

    func operand(_ at: inout Int) -> Int? {
        guard let first = uint(at, 1) else { return nil }
        let size = first == 28 ? 2 : first == 29 ? 4 : first > 246 ? 1 : 0
        guard let rest = uint(at + 1, size) else { return nil }
        at += 1 + size
        switch first {
        case 28: return Int(Int16(truncatingIfNeeded: rest))
        case 29: return Int(Int32(truncatingIfNeeded: rest))
        case 32...246: return first - 139
        case 247...250: return (first - 247) * 256 + rest + 108
        case 251...254: return (251 - first) * 256 - rest - 108
        default: return nil
        }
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
            if key == 12 {
                key = 1200 + (uint(at, 1) ?? 0)
                at += 1
            }
            entries[key] = operands
            operands = []
        }
        return entries
    }
}

private struct GlyphOutlines {
    static let maximumSteps = 1 << 20
    private let file: FontBytes
    private let subroutines: [Range<Int>]
    let charstrings: [Range<Int>]
    let names: [String]

    init?(_ file: FontBytes, at start: Int, glyphs: Int) {
        guard let header = file.uint(start + 2, 1), let fontNames = file.index(at: start + header), let tops = file.index(at: fontNames.end),
              let strings = file.index(at: tops.end), let top = tops.items.first.flatMap(file.dictionary),
              let charstrings = top[17]?.last.flatMap({ file.index(at: start + $0) })?.items, charstrings.count == glyphs,
              let names = top[15]?.last.flatMap({ Self.names(file, at: start + $0, strings: strings.items, count: glyphs) }),
              let area = top[18], area.count == 2, area[0] >= 0, area[1] >= 0, start + area[1] + area[0] <= file.bytes.count,
              let local = file.dictionary(start + area[1]..<start + area[1] + area[0]),
              let subroutines = local[19]?.last.flatMap({ file.index(at: start + area[1] + $0) })?.items else { return nil }
        self.file = file
        self.subroutines = subroutines
        self.charstrings = charstrings
        self.names = names
    }

    private static func names(_ file: FontBytes, at start: Int, strings: [Range<Int>], count: Int) -> [String]? {
        guard file.uint(start, 1) == 2 else { return nil }
        var ids = [0], at = start + 1
        while ids.count < count {
            guard let first = file.uint(at, 2), let left = file.uint(at + 2, 2) else { return nil }
            ids += first...first + left
            at += 4
        }
        guard ids.count == count, ids.allSatisfy({ $0 < standardNames.count + strings.count }) else { return nil }
        return ids.map { $0 < standardNames.count ? standardNames[$0] : file.text(strings[$0 - standardNames.count]) }
    }

    func box(_ charstring: Range<Int>, steps: inout Int) -> CGRect? {
        var pen = OutlinePen()
        return run(charstring, pen: &pen, depth: 0, steps: &steps) ? pen.box : nil
    }

    func outline(of glyph: UInt16, steps: inout Int) -> [FormulaOutlineElement]? {
        let index = Int(glyph)
        guard charstrings.indices.contains(index) else { return nil }
        var pen = OutlinePen(elements: [])
        guard run(charstrings[index], pen: &pen, depth: 0, steps: &steps), let elements = pen.elements else { return nil }
        let isEmpty = elements.allSatisfy {
            if case .move = $0 { return true }
            return false
        }
        return isEmpty ? [] : elements
    }

    private func run(_ range: Range<Int>, pen: inout OutlinePen, depth: Int, steps: inout Int) -> Bool {
        guard depth <= 10, steps >= 0 else { return false }
        var at = range.lowerBound
        while at < range.upperBound {
            guard steps < Self.maximumSteps else { return false }
            steps += 1
            let command = file.bytes[at]
            switch command {
            case 28, 247...254:
                guard pen.stack.count < 48, let value = file.operand(&at) else { return false }
                pen.stack.append(value)
                continue
            case 32...246 where pen.stack.count < 48: pen.stack.append(Int(command) - 139)
            case 10:
                let bias = subroutines.count < 1240 ? 107 : subroutines.count < 33900 ? 1131 : 32768
                guard let number = pen.stack.popLast(), subroutines.indices.contains(number + bias),
                      run(subroutines[number + bias], pen: &pen, depth: depth + 1, steps: &steps) else { return false }
            case 11, 14: return true
            default:
                guard pen.draw(command) else { return false }
            }
            at += 1
        }
        return false
    }
}

private struct OutlinePen {
    var stack: [Int]
    private(set) var box = CGRect.missing
    private(set) var elements: [FormulaOutlineElement]?
    private var x = 0
    private var y = 0

    init(elements: [FormulaOutlineElement]? = nil) {
        self.elements = elements
        stack = []
        stack.reserveCapacity(48)
    }

    mutating func draw(_ command: UInt8) -> Bool {
        defer { stack.removeAll(keepingCapacity: true) }
        let count = stack.count
        switch command {
        case 4 where count >= 1: move(0, stack[count - 1])
        case 21 where count >= 2: move(stack[count - 2], stack[count - 1])
        case 22 where count >= 1: move(stack[count - 1], 0)
        case 5 where count % 2 == 0:
            for i in stride(from: 0, to: count, by: 2) { line(stack[i], stack[i + 1]) }
        case 6, 7:
            for i in 0..<count { (command == 6) == (i % 2 == 0) ? line(stack[i], 0) : line(0, stack[i]) }
        case 8 where count % 6 == 0:
            for i in stride(from: 0, to: count, by: 6) { curve(stack[i], stack[i + 1], stack[i + 2], stack[i + 3], stack[i + 4], stack[i + 5]) }
        case 30 where count % 4 < 2, 31 where count % 4 < 2:
            for i in stride(from: 0, to: count - 3, by: 4) {
                let last = count - i == 5 ? stack[i + 4] : 0
                if (command == 31) == (i % 8 == 0) {
                    curve(stack[i], 0, stack[i + 1], stack[i + 2], last, stack[i + 3])
                } else {
                    curve(0, stack[i], stack[i + 1], stack[i + 2], stack[i + 3], last)
                }
            }
        default: return false
        }
        return true
    }

    private static func point(_ x: Int, _ y: Int) -> CGPoint { NSMakePoint(CGFloat(x), CGFloat(y)) }

    private mutating func move(_ dx: Int, _ dy: Int) {
        (x, y) = (x + dx, y + dy)
        elements?.append(.move(Self.point(x, y)))
    }

    private mutating func line(_ dx: Int, _ dy: Int) {
        if elements == nil {
            box = box.combined(with: NSMakeRect(Double(x) + Double(min(0, dx)), Double(y) + Double(min(0, dy)), Double(abs(dx)), Double(abs(dy))))
        } else {
            elements?.append(.line(Self.point(x + dx, y + dy)))
        }
        (x, y) = (x + dx, y + dy)
    }

    private mutating func curve(_ dx1: Int, _ dy1: Int, _ dx2: Int, _ dy2: Int, _ dx3: Int, _ dy3: Int) {
        let x1 = x + dx1, y1 = y + dy1, x2 = x1 + dx2, y2 = y1 + dy2
        let x3 = x2 + dx3, y3 = y2 + dy3
        if elements == nil {
            let xs = Self.span(x, dx1, dx2, dx3), ys = Self.span(y, dy1, dy2, dy3)
            box = box.combined(with: NSMakeRect(xs.low, ys.low, xs.high - xs.low, ys.high - ys.low))
        } else {
            elements?.append(.curve(Self.point(x1, y1), Self.point(x2, y2), Self.point(x3, y3)))
        }
        (x, y) = (x3, y3)
    }

    private static func span(_ start: Int, _ first: Int, _ second: Int, _ third: Int) -> (low: Double, high: Double) {
        let a = Double(first - 2 * second + third), b = Double(first - second), c = Double(first), root = (b * b - a * c).squareRoot()
        let end = Double(first + second + third)
        var low = min(0, end), high = max(0, end)
        func turn(_ t: Double) {
            guard t > 0, t < 1 else { return }
            let offset = t * (3 * c + t * (a * t - 3 * b))
            low = min(low, offset)
            high = max(high, offset)
        }
        if a == 0 {
            turn(c / (2 * b))
        } else {
            turn((b + root) / a)
            turn((b - root) / a)
        }
        return (Double(start) + low, Double(start) + high)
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
