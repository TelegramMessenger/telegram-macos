import Foundation
import PathRaster
import Svg

struct PDFCharacterMap {
    private struct Part {
        let size: Int, low: Int, high: Int, start: Int

        func holds(_ code: Int) -> Bool {
            for shift in stride(from: 0, to: size * 8, by: 8) {
                let byte = code >> shift & 255
                if byte < low >> shift & 255 || byte > high >> shift & 255 { return false }
            }
            return true
        }
    }

    private static let mostEntries = 1 << 18

    private var spaces: [Part] = [], parts: [Part] = [], codes: [Int: Int] = [:]
    private(set) var texts: [Int: String] = [:]
    private var textParts: [(low: Int, high: Int, text: [UInt16])] = []
    private(set) var isVertical = false, isIdentity = false, isUnicode = false
    private(set) var isMixed = false
    private var letters: String.Encoding?, kana = 0 ... 0

    init(named name: String) {
        isVertical = name.hasSuffix("V")
        isIdentity = name.hasPrefix("Identity")
        isUnicode = name.contains("UCS2") || name.contains("UTF16")
        isMixed = !isIdentity && !isUnicode
        let choices: [(String, UInt)] = [("RKSJ", String.Encoding.shiftJIS.rawValue), ("GB", 0x8000_0632), ("B5", 0x8000_0A03), ("KSC", 0x8000_0422), ("EUC", String.Encoding.japaneseEUC.rawValue)]
        letters = choices.first { name.contains($0.0) }.map { String.Encoding(rawValue: $0.1) }
        if letters == .shiftJIS { kana = 0xA1 ... 0xDF }
    }

    init?(_ stream: PDFStream, _ file: PDFFile, _ depth: Int = 0) {
        guard depth < 4, let bytes = PDFFilters.data(stream, file) else { return nil }
        self.init()
        if let other = file.stream(stream.dictionary["UseCMap"]).flatMap({ PDFCharacterMap($0, file, depth + 1) }) { self = other } else if let name = file.name(stream.dictionary["UseCMap"]) { self = PDFCharacterMap(named: name) }
        isVertical = file.integer(stream.dictionary["WMode"]) == 1
        var lexer = PDFLexer(bytes), values: [PDFObject] = [], room = 1 << 20
        func number(_ value: PDFObject) -> Int? { value.string.map { $0.prefix(7).reduce(0) { $0 << 8 | Int($1) } } ?? value.integer }
        func units(_ value: PDFObject) -> [UInt16]? {
            if let name = value.name { return PDFNames.scalar(for: name).map { Array(String(Character($0)).utf16) } }
            guard let bytes = value.string else { return nil }
            if bytes.count == 1 { return [UInt16(bytes[0])] }
            return stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        }
        while let object = lexer.next(), room > 0 {
            room -= 1
            guard case let .word(word) = object else {
                values.append(object)
                continue
            }
            file.budget.spend(values.count + 1, 16)
            guard texts.count + codes.count + parts.count + textParts.count < Self.mostEntries else { return }
            switch word {
            case "endcodespacerange", "endcidrange":
                for index in stride(from: 0, to: values.count - (word == "endcidrange" ? 2 : 1), by: word == "endcidrange" ? 3 : 2) {
                    guard let size = values[index].string?.count, (1 ... 4).contains(size), let low = number(values[index]), let high = number(values[index + 1]) else { continue }
                    if word == "endcidrange" { parts.append(Part(size: size, low: low, high: high, start: number(values[index + 2]) ?? 0)) } else if spaces.count < 256 { spaces.append(Part(size: size, low: low, high: high, start: 0)) }
                }
            case "endcidchar":
                for index in stride(from: 0, to: values.count - 1, by: 2) { if let code = number(values[index]), let start = number(values[index + 1]) { codes[code] = start } }
            case "endbfchar":
                for index in stride(from: 0, to: values.count - 1, by: 2) { if let code = number(values[index]), let text = units(values[index + 1]) { texts[code] = String(decoding: text, as: UTF16.self) } }
            case "endbfrange":
                for index in stride(from: 0, to: values.count - 2, by: 3) {
                    guard let low = number(values[index]), let high = number(values[index + 1]), high >= low else { continue }
                    if case let .array(list) = values[index + 2] {
                        room -= list.count
                        for (step, value) in list.prefix(min(high - low + 1, max(0, room))).enumerated() { if let text = units(value) { texts[low + step] = String(decoding: text, as: UTF16.self) } }
                    } else if let text = units(values[index + 2]), !text.isEmpty {
                        textParts.append((low, high, text))
                    }
                }
            case "def":
                if values.count >= 2, values[values.count - 2].name == "WMode" { isVertical = values[values.count - 1].integer == 1 }
            default: break
            }
            values = []
        }
    }

    init() {}

    var choices: Int { spaces.count }
    var cost: Int { parts.count + textParts.count + 256 }
    var memory: Int { parts.count * 32 + textParts.reduce(0) { $0 + 64 + $1.text.count * 2 } + codes.count * 48 + texts.values.reduce(0) { $0 + 64 + $1.utf8.count } }

    func next(_ bytes: [UInt8], _ at: inout Int) -> (code: Int, size: Int) {
        if isMixed, spaces.isEmpty {
            let isDouble = bytes[at] >= 0x81 && !kana.contains(Int(bytes[at])) && at + 1 < bytes.count
            defer { at += isDouble ? 2 : 1 }
            return isDouble ? (Int(bytes[at]) << 8 | Int(bytes[at + 1]), 2) : (Int(bytes[at]), 1)
        }
        if !spaces.isEmpty {
            var code = 0
            for size in 1 ... 4 where at + size <= bytes.count {
                code = code << 8 | Int(bytes[at + size - 1])
                for space in spaces where space.size == size && space.holds(code) {
                    at += size
                    return (code, size)
                }
            }
        }
        let size = min(spaces.map(\.size).min() ?? 2, bytes.count - at)
        defer { at += size }
        return (bytes[at ..< at + size].reduce(0) { $0 << 8 | Int($1) }, size)
    }

    func character(_ code: Int, _ size: Int) -> Int {
        if let start = codes[code] { return start }
        if let part = parts.last(where: { $0.size == size && code >= $0.low && code <= $0.high }) { return part.start + code - part.low }
        return isIdentity || isUnicode ? code : 0
    }

    func letter(_ code: Int) -> String? {
        if isUnicode { return UInt32(exactly: code).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
        guard let letters, code >= 0 else { return nil }
        return String(data: Data(code > 255 ? [UInt8(code >> 8 & 255), UInt8(code & 255)] : [UInt8(code)]), encoding: letters)
    }

    func text(_ code: Int) -> String? {
        if let text = texts[code] { return text }
        guard let part = textParts.first(where: { code >= $0.low && code <= $0.high }) else { return nil }
        var units = part.text
        units[units.count - 1] = units[units.count - 1] &+ UInt16(truncatingIfNeeded: code - part.low)
        return String(decoding: units, as: UTF16.self)
    }
}

final class PDFFont {
    struct Letter {
        let code: Int, isSpace: Bool, advance: Double, origin: PDFPoint
        let text: String?
    }

    private enum Program { case trueType(PDFTrueType), compact(PDFCompactFont), type1(PDFType1Font), system }

    let isVertical: Bool, isPainted: Bool
    let matrix: PDFMatrix, resources: [String: PDFObject]?
    private let file: PDFFile
    private let program: Program, names: [Int: String], hasNames: Bool, isSymbolic: Bool, isKeyed: Bool
    private let encoding: PDFCharacterMap, unicode: PDFCharacterMap?
    private var widths: [Int: Double] = [:], usual = 0.0, tall: [Int: (advance: Double, origin: PDFPoint)] = [:], usualTall = (advance: -1.0, top: 0.88)
    private var glyphs: [Int: Int]?, outlines: [Int: [PDFContour]] = [:], points = 0, letters: [Int: Letter] = [:]
    private let special: [Int: Unicode.Scalar]?
    private let system: [SvgFont]
    private let procedures: [String: PDFObject]
    private var hold: PDFHold?

    init?(_ dictionary: [String: PDFObject], _ file: PDFFile, _ fonts: (SvgFontStyle) -> [SvgFont]) {
        guard file.budget.spend(1 << 16) else { return nil }
        self.file = file
        let kind = file.name(dictionary["Subtype"])
        isKeyed = kind == "Type0"
        isPainted = kind == "Type3"
        let inner = isKeyed ? file.array(dictionary["DescendantFonts"]).flatMap { file.dictionary($0.first) } ?? file.dictionary(dictionary["DescendantFonts"]) ?? [:] : dictionary
        let looks = file.dictionary(inner["FontDescriptor"]) ?? [:], flags = file.integer(looks["Flags"]) ?? 0
        let name = (file.name(inner["BaseFont"]) ?? file.name(dictionary["BaseFont"]) ?? "").split(separator: "+").last.map(String.init) ?? ""
        isSymbolic = flags & 4 != 0
        matrix = isPainted ? file.matrix(dictionary["FontMatrix"]) : PDFMatrix()
        resources = file.dictionary(dictionary["Resources"])
        procedures = file.dictionary(dictionary["CharProcs"]) ?? [:]
        unicode = file.stream(dictionary["ToUnicode"]).flatMap { PDFCharacterMap($0, file) }
        var program = Program.system
        for key in ["FontFile2", "FontFile3", "FontFile"] {
            guard let stream = file.stream(looks[key]), let bytes = PDFFilters.data(stream, file), bytes.count > 4 else { continue }
            if bytes[0] == 0x25 || bytes[0] == 0x80 {
                if let font = PDFType1Font(bytes, file.budget) { program = .type1(font) }
            } else if bytes[0] == 1, bytes[1] == 0 {
                if let font = PDFCompactFont(FontBytes(bytes[...]), file.budget) { program = .compact(font) }
            } else if let font = PDFTrueType(bytes, file.budget) {
                program = font.compact.flatMap({ PDFCompactFont($0, file.budget) }).map { .compact($0) } ?? .trueType(font)
            }
        }
        self.program = program
        var isSystem = false
        if case .system = program { isSystem = !isPainted }
        let lower = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        special = isSystem && !isKeyed ? has("zapfdingbats", "dingbats") ? PDFNames.dingbats : lower.hasPrefix("symbol") ? PDFNames.symbol : nil : nil
        if isSystem {
            let family: SvgFontStyle.Family = flags & 1 != 0 || has("courier", "mono", "consol", "typewriter") ? .mono : has("arial", "helvetica", "sans", "verdana", "calibri", "tahoma") ? .sans : flags & 2 != 0 || has("times", "roman", "serif", "georgia", "garamond", "palatino", "cambria", "bookman", "century", "song", "ming") ? .serif : .sans
            system = fonts(SvgFontStyle(family, isBold: has("bold", "black", "heavy", "demi") || flags & 1 << 18 != 0, isItalic: has("italic", "oblique") || flags & 64 != 0))
        } else {
            system = []
        }
        let coding = file.resolve(dictionary["Encoding"])
        if isKeyed {
            if let stream = file.stream(coding) { encoding = PDFCharacterMap(stream, file) ?? PDFCharacterMap(named: "Identity-H") } else { encoding = PDFCharacterMap(named: coding.name ?? "Identity-H") }
            (names, hasNames, isVertical) = ([:], false, encoding.isVertical)
        } else {
            (encoding, isVertical) = (PDFCharacterMap(), false)
            var names: [Int: String] = [:]
            let details = file.dictionary(coding), base = coding.name ?? file.name(details?["BaseEncoding"])
            switch base {
            case "WinAnsiEncoding": names = PDFNames.windows.compactMapValues(PDFNames.name)
            case "MacRomanEncoding": names = PDFNames.mac.compactMapValues(PDFNames.name)
            case "StandardEncoding": names = PDFNames.standardCodes
            default:
                switch program {
                case let .type1(font): names = font.codes
                case .trueType: if !isSymbolic { names = PDFNames.standardCodes }
                case .system: if special == nil { names = PDFNames.standardCodes }
                case .compact: break
                }
            }
            var code = 0
            for value in file.array(details?["Differences"]) ?? [] {
                let value = file.resolve(value)
                if let number = value.integer { code = number } else if let name = value.name {
                    if (0 ... 255).contains(code) { names[code] = name }
                    code += 1
                }
            }
            (self.names, hasNames) = (names, base != nil || details?["Differences"] != nil)
        }
        if isKeyed { readWidths(inner) } else {
            let first = file.integer(dictionary["FirstChar"]) ?? 0, unit = isPainted ? 1 : 0.001
            for (index, width) in (file.numbers(dictionary["Widths"]) ?? []).prefix(65536).enumerated() where (0 ... 255).contains(first + index) { widths[first + index] = width * unit }
            usual = (file.number(looks["MissingWidth"]) ?? 0) * unit
        }
        if isKeyed, let stream = file.stream(inner["CIDToGIDMap"]), let bytes = PDFFilters.data(stream, file) {
            var glyphs: [Int: Int] = [:]
            file.budget.spend(min(65536, bytes.count), 16)
            for index in 0 ..< min(65536, bytes.count / 2) {
                let glyph = Int(bytes[index * 2]) << 8 | Int(bytes[index * 2 + 1])
                if glyph != 0 { glyphs[index] = glyph }
            }
            self.glyphs = glyphs
        }
        let maps = encoding.memory + (unicode?.memory ?? 0), known = (widths.count + tall.count + (glyphs?.count ?? 0) + names.count) * 64
        guard let hold = file.budget.hold(maps + known + 1 << 12) else { return nil }
        self.hold = hold
    }

    private func readWidths(_ values: [String: PDFObject]) {
        usual = (file.number(values["DW"]) ?? 1000) / 1000
        func read(_ list: [PDFObject], _ size: Int, _ store: (Int, [Double]) -> Void) {
            var index = 0
            while index + 1 < list.count {
                guard let first = file.integer(list[index]) else { return }
                if let inner = file.numbers(list[index + 1]) {
                    for step in 0 ..< inner.count / size { store(first + step, Array(inner[step * size ..< (step + 1) * size])) }
                    index += 2
                } else {
                    guard index + 1 + size < list.count, let last = file.integer(list[index + 1]), last >= first, last - first < 65536, file.budget.spend(last - first + 1, 16) else { return }
                    let values = (0 ..< size).map { file.number(list[index + 2 + $0]) ?? 0 }
                    for code in first ... last { store(code, values) }
                    index += 2 + size
                }
            }
        }
        read(file.array(values["W"]) ?? [], 1) { if (0 ... 65535).contains($0) { widths[$0] = $1[0] / 1000 } }
        guard isVertical else { return }
        if let pair = file.numbers(values["DW2"]), pair.count >= 2 { usualTall = (pair[1] / 1000, pair[0] / 1000) }
        read(file.array(values["W2"]) ?? [], 3) { if (0 ... 65535).contains($0) { tall[$0] = ($1[0] / 1000, PDFPoint($1[1], $1[2]) / 1000) } }
    }

    func letter(_ bytes: [UInt8], _ at: inout Int) -> Letter {
        var code = Int(bytes[at]), size = 1
        file.budget.spend(32 + encoding.choices)
        if isKeyed { (code, size) = encoding.next(bytes, &at) } else { at += 1 }
        let key = code << 3 | size
        if let letter = letters[key] { return letter }
        file.budget.spend(encoding.cost + (unicode?.cost ?? 0))
        let letter = isKeyed ? keyed(code, size) : Letter(code: code, isSpace: code == 32, advance: widths[code] ?? advance(code), origin: PDFPoint(), text: unicode?.text(code) ?? scalar(code).map { String(Character($0)) })
        if letters.count > 1 << 14 { letters = [:] }
        letters[key] = letter
        return letter
    }

    private func keyed(_ code: Int, _ size: Int) -> Letter {
        let character = encoding.character(code, size), width = encoding.isMixed && character == 0 ? size == 1 ? 0.5 : 1 : widths[character] ?? usual
        let text = unicode?.text(code) ?? encoding.letter(code)
        let key = character | (encoding.isUnicode || encoding.isMixed || unicode != nil ? code << 24 : 0)
        let look = isVertical ? tall[character] ?? (usualTall.advance, PDFPoint(width / 2, usualTall.top)) : (width, PDFPoint())
        return Letter(code: key, isSpace: size == 1 && code == 32, advance: look.0, origin: look.1, text: text)
    }

    private func scalar(_ code: Int) -> Unicode.Scalar? {
        if let name = names[code] { return PDFNames.scalar(for: name) }
        return special?[code] ?? (isPainted ? nil : PDFNames.windows[code])
    }

    private func advance(_ code: Int) -> Double {
        if !widths.isEmpty { return usual }
        switch program {
        case let .trueType(font): return glyph(code, font).flatMap(font.advance) ?? usual
        case let .type1(font):
            guard let name = names[code] else { return usual }
            if font.widths[name] == nil { _ = font.outline(name) }
            return font.widths[name] ?? usual
        case .compact: return usual
        case .system: return scalar(code).flatMap { scalar in system.lazy.compactMap { font in font.glyph(for: scalar).map { Double(font.advance(of: $0)) } }.first } ?? usual
        }
    }

    func procedure(_ code: Int) -> PDFStream? { names[code].flatMap { file.stream(procedures[$0]) } }

    func outline(_ code: Int) -> [PDFContour] {
        if let outline = outlines[code] { return outline }
        file.budget.spend(encoding.cost + (unicode?.cost ?? 0))
        let outline = isKeyed ? keyed(code) : simple(code)
        points += outline.reduce(0) { $0 + $1.points.count }
        if outlines.count > 1 << 14 || points > 1 << 18 { (outlines, points) = ([:], 0) }
        outlines[code] = outline
        return outline
    }

    private func keyed(_ key: Int) -> [PDFContour] {
        let character = key & 0xFFFFFF
        switch program {
        case let .trueType(font):
            if encoding.isUnicode, glyphs == nil { return font.glyph(key >> 24, font.unicode).map(font.outline) ?? [] }
            return font.outline(glyphs?[character] ?? (glyphs == nil ? character : 0))
        case let .compact(font): return (glyphs?[character] ?? font.glyph(keyed: character)).map(font.outline) ?? []
        case .type1: return []
        case .system:
            let code = key >> 24, text = unicode?.text(code) ?? encoding.letter(code) ?? (encoding.isIdentity ? PDFNames.placed(character).map { String(Character($0)) } : nil)
            return text?.unicodeScalars.first.map { drawn($0, encoding.isMixed ? 1 : widths[character] ?? usual) } ?? []
        }
    }

    private func simple(_ code: Int) -> [PDFContour] {
        switch program {
        case let .trueType(font): return glyph(code, font).map(font.outline) ?? []
        case let .compact(font):
            if let name = names[code] { if let glyph = font.glyph(named: name) { return font.outline(glyph) } }
            return (font.codes[code] ?? (font.isKeyed ? code : nil)).map(font.outline) ?? []
        case let .type1(font): return names[code].map(font.outline) ?? []
        case .system: return scalar(code).map { drawn($0, widths[code] ?? 0) } ?? []
        }
    }

    private func drawn(_ scalar: Unicode.Scalar, _ width: Double) -> [PDFContour] {
        for font in system {
            guard let glyph = font.glyph(for: scalar) else { continue }
            let advance = Double(font.advance(of: glyph)), share = width > 0 && advance > width ? width / advance : 1
            return font.outline(of: glyph).filter { !$0.isEmpty }.map { PDFContour(points: $0.map { PDFPoint(Double($0.x) * share, Double($0.y)) }, isClosed: true) }
        }
        return []
    }

    private func glyph(_ code: Int, _ font: PDFTrueType) -> Int? {
        if let name = names[code], hasNames || !isSymbolic, !(isSymbolic && font.hasSymbols) {
            if let scalar = PDFNames.scalar(for: name), let glyph = font.glyph(Int(scalar.value), font.unicode) { return glyph }
            if let map = font.map(1, 0), let scalar = PDFNames.scalar(for: name), let place = PDFNames.mac.first(where: { $0.value == scalar })?.key, let glyph = font.glyph(place, map) { return glyph }
            if let glyph = font.glyph(named: name) ?? Int(name.drop { !$0.isNumber }) ?? (font.anyMap == nil ? PDFNames.macOrder.firstIndex(of: name) : nil) { return glyph }
        }
        if let map = font.map(3, 0) {
            for start in [0, 0xF000, 0xF100, 0xF200] { if let glyph = font.glyph(start + code, map) { return glyph } }
        }
        if let glyph = font.glyph(code, font.map(1, 0)) { return glyph }
        if let scalar = PDFNames.windows[code], let glyph = font.glyph(Int(scalar.value), font.unicode) { return glyph }
        if let glyph = font.glyph(code, font.anyMap) { return glyph }
        return font.anyMap == nil ? code : nil
    }
}
