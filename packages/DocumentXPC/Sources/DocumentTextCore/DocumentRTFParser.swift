import DocumentRecords
import Foundation

public enum DocumentRTFParser {
    static let maximumDepth = 256
    static let maximumFonts = 4_096
    static let maximumColors = 4_096
    static let maximumInstructionUnits = 16_384
    static let maximumLinkBytes = 2_097_152

    public static func importText(data: Data, sanitized: Bool) -> DocumentAttributedText? {
        var work = 0
        return importText(data: data, sanitized: sanitized, work: &work)
    }

    static func importText(data: Data, sanitized: Bool, work: inout Int) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        var reader = DocumentRTFReader(bytes: [UInt8](data), sanitized: sanitized)
        let result = reader.read()
        work = reader.work
        guard let result, result.isValid, !sanitized || result.isSanitized else { return nil }
        return result
    }
}

private struct DocumentRTFFont {
    var name: [UInt16] = []
    var codePage: Int?
    var isFixed = false
    var isBold = false
    var isItalic = false
}

private struct DocumentRTFReader {
    private enum Destination {
        case text, skipped, fonts, colors, exactColors, instruction
    }

    private struct Style: Equatable {
        var font = -1
        var halfPoints = 24
        var bold = false
        var italic = false
        var underline = 0
        var strikethrough = 0
        var foreground = 0
        var background = 0
        var link = -1
    }

    private struct State {
        var style = Style()
        var alignment = -1
        var destination = Destination.text
        var fallback = 1
        var fieldLink = -1
        var ownsDestination = false
        var namesPicture = false
    }

    private struct Run {
        var start: Int
        var style: Style
        var alignment = -1
    }

    private(set) var work = 0
    private let bytes: [UInt8]
    private let sanitized: Bool
    private let textLimit: Int
    private let runLimit: Int
    private var index = 0
    private var state = State()
    private var stack: [State] = []
    private var text: [UInt16] = []
    private var runs: [Run] = []
    private var paragraphRun = 0
    private var startsRun = true
    private var fonts: [Int: DocumentRTFFont] = [:]
    private var font: (number: Int, value: DocumentRTFFont)?
    private var defaultFont = 0
    private var colors: [[Double]?] = []
    private var color: [Double?] = [nil, nil, nil]
    private var exactColors: [[Double]?] = []
    private var exactColor: [Double]?
    private var links: [String] = []
    private var linkBytes = 0
    private var instruction: [UInt16] = []
    private var documentPage = DocumentRTFCodePage(1252)
    private var pages: [Int: DocumentRTFCodePage] = [:]
    private var pending: [UInt8] = []
    private var pairOpen = false
    private var skipping = 0
    private var optional = false
    private var failed = false

    init(bytes: [UInt8], sanitized: Bool) {
        self.bytes = bytes
        self.sanitized = sanitized
        textLimit = sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits
        runLimit = min(DocumentTextPolicy.maximumRuns, DocumentLimits.maximumRuns)
    }

    mutating func read() -> DocumentAttributedText? {
        guard bytes.starts(with: Array("{\\rtf".utf8)) else { return nil }
        while index < bytes.count, !failed {
            work += 1
            let byte = bytes[index]
            index += 1
            switch byte {
            case 0x7b: open()
            case 0x7d:
                if stack.count > 1 { close() } else { index = bytes.count }
            case 0x5c: control()
            case 0x0a, 0x0d, 0x00: break
            default: character(byte)
            }
        }
        flush()
        endParagraph()
        guard !failed else { return nil }
        return output()
    }

    private mutating func open() {
        flush()
        skipping = 0
        optional = false
        guard stack.count < DocumentRTFParser.maximumDepth else {
            failed = true
            return
        }
        stack.append(state)
        state.ownsDestination = false
    }

    private mutating func close() {
        flush()
        skipping = 0
        optional = false
        guard let outer = stack.popLast() else { return }
        let inner = state
        state = outer
        startsRun = true
        if inner.destination == .fonts { finishFont() }
        if inner.destination == .instruction, inner.ownsDestination {
            state.fieldLink = link(DocumentRTFField.address(instruction))
            instruction = []
        }
        if inner.namesPicture, inner.ownsDestination { skipping = 1 }
    }

    private mutating func link(_ address: String?) -> Int {
        let value = sanitized ? DocumentTextPolicy.safeLink(address) : address.flatMap { $0.utf8.count <= 8_192 ? $0 : nil }
        guard let value else { return -1 }
        if links.last != value { links.append(value) }
        return links.count - 1
    }

    private mutating func control() {
        guard index < bytes.count else { return }
        let first = bytes[index]
        guard Self.isLetter(first) else {
            index += 1
            symbol(first)
            return
        }
        flush()
        let start = index
        while index < bytes.count, Self.isLetter(bytes[index]) { index += 1 }
        let length = index - start
        let name = length <= 24 ? String(decoding: bytes[start ..< index], as: UTF8.self) : ""
        var value: Int?
        var cursor = index
        let negative = cursor < bytes.count && bytes[cursor] == 0x2d
        if negative { cursor += 1 }
        while cursor < bytes.count, (0x30 ... 0x39).contains(bytes[cursor]) {
            value = min(Int(Int32.max), (value ?? 0) * 10 + Int(bytes[cursor] - 0x30))
            cursor += 1
        }
        if value != nil {
            index = cursor
            if negative { value = value.map { -$0 } }
        }
        work += index - start
        if index < bytes.count, bytes[index] == 0x20 { index += 1 }
        let marked = optional
        optional = false
        if name == "bin" {
            index += min(max(0, value ?? 0), bytes.count - index)
            skipping = 0
            return
        }
        guard state.destination != .skipped else { return }
        skipping = 0
        guard let word = Self.words[name] else {
            if marked { enter(.skipped) }
            return
        }
        perform(word, value)
    }

    private mutating func symbol(_ byte: UInt8) {
        if byte == 0x27 {
            guard index + 1 < bytes.count, let high = Self.hex(bytes[index]), let low = Self.hex(bytes[index + 1]) else { return }
            index += 2
            character(high << 4 | low)
            return
        }
        if skipping > 0 {
            skipping -= 1
            return
        }
        switch byte {
        case 0x2a: optional = true
        case 0x7e: append(0xa0)
        case 0x5f: append(0x2011)
        case 0x0a, 0x0d: newline()
        case 0x5c, 0x7b, 0x7d: append(UInt16(byte))
        default: break
        }
    }

    private mutating func character(_ byte: UInt8) {
        guard state.destination != .skipped else { return }
        if skipping > 0 {
            skipping -= 1
            return
        }
        if byte >= 0x80 || pairOpen {
            let page = currentPage()
            if page.isWide {
                pairOpen = pairOpen ? false : page.opensPair(byte)
                pending.append(byte)
                return
            }
            append(page.unit(byte))
        } else {
            append(UInt16(byte))
        }
    }

    private mutating func currentPage() -> DocumentRTFCodePage {
        let number = state.destination == .fonts ? font?.value.codePage : fonts[state.style.font]?.codePage
        guard let number else { return documentPage }
        if let page = pages[number] { return page }
        let page = DocumentRTFCodePage(number)
        pages[number] = page
        return page
    }

    private mutating func flush() {
        pairOpen = false
        guard !pending.isEmpty else { return }
        work += pending.count
        let units = currentPage().units(pending)
        pending.removeAll(keepingCapacity: true)
        units.forEach { append($0) }
    }

    private mutating func append(_ unit: UInt16) {
        if !pending.isEmpty { flush() }
        switch state.destination {
        case .skipped: return
        case .instruction:
            if instruction.count < DocumentRTFParser.maximumInstructionUnits { instruction.append(unit) }
        case .colors:
            if unit == 0x3b { finishColor() }
        case .exactColors:
            if unit == 0x3b { finishExactColor() }
        case .fonts:
            if unit == 0x3b { finishFont() } else if (font?.value.name.count ?? 256) < 128 { font?.value.name.append(unit) }
        case .text:
            guard unit != 0, !sanitized || unit != 0xfffc else { return }
            guard text.count < textLimit else {
                failed = true
                return
            }
            if startsRun {
                startsRun = false
                if runs.count == paragraphRun || runs.last?.style != state.style {
                    closeSurrogate()
                    runs.append(Run(start: text.count, style: linked(state.style)))
                    if runs.count > runLimit + 1 { failed = true }
                }
            }
            let isLow = (0xdc00 ... 0xdfff).contains(unit)
            let followsHigh = text.last.map { (0xd800 ... 0xdbff).contains($0) } == true
            if followsHigh, !isLow { closeSurrogate() }
            text.append(isLow && !followsHigh ? 0xfffd : unit)
        }
    }

    private mutating func linked(_ style: Style) -> Style {
        guard style.link >= 0 else { return style }
        let bytes = links[style.link].utf8.count
        guard bytes <= DocumentRTFParser.maximumLinkBytes - linkBytes else {
            var plain = style
            plain.link = -1
            return plain
        }
        linkBytes += bytes
        work += bytes
        return style
    }

    private mutating func closeSurrogate() {
        if let last = text.last, (0xd800 ... 0xdbff).contains(last) { text[text.count - 1] = 0xfffd }
    }

    private mutating func newline() {
        append(0x0a)
        if state.destination == .text { endParagraph() }
    }

    private mutating func endParagraph() {
        closeSurrogate()
        work += runs.count - paragraphRun
        for position in paragraphRun ..< runs.count { runs[position].alignment = state.alignment }
        if paragraphRun > 0, paragraphRun < runs.count,
           runs[paragraphRun].style == runs[paragraphRun - 1].style, runs[paragraphRun].alignment == runs[paragraphRun - 1].alignment {
            runs.remove(at: paragraphRun)
        }
        if runs.count > runLimit { failed = true }
        paragraphRun = runs.count
        startsRun = true
    }

    private mutating func enter(_ destination: Destination) {
        state.destination = destination
        state.ownsDestination = true
    }

    private mutating func perform(_ word: DocumentRTFWord, _ value: Int?) {
        let isOn = value != 0
        switch word {
        case .unicode:
            if let value {
                append(UInt16(truncatingIfNeeded: value))
                skipping = state.fallback
            }
        case .fallback: state.fallback = min(max(0, value ?? 1), 255)
        case let .character(unit): append(unit)
        case .paragraph: newline()
        case .section: endParagraph()
        case .skipped: enter(.skipped)
        case .pictureName:
            enter(.skipped)
            state.namesPicture = true
        case .ignored: break
        case .codePage: documentPage = DocumentRTFCodePage(value ?? 1252)
        case let .page(number): documentPage = DocumentRTFCodePage(number)
        case .fonts: enter(.fonts)
        case .colors: enter(.colors)
        case .exactColors: enter(.exactColors)
        case .screenColor: exactColor = []
        case .otherColor: exactColor = nil
        case .exactComponent:
            if (exactColor?.count ?? 4) < 4 { exactColor?.append(Double(min(100_000, max(0, value ?? 0))) / 100_000) }
        case .field:
            if state.destination == .instruction { enter(.skipped) } else { state.fieldLink = state.style.link }
        case .instruction:
            instruction = []
            enter(.instruction)
        case .result: state.style.link = state.fieldLink
        case .defaultFont: defaultFont = value ?? 0
        case .font:
            if state.destination == .fonts {
                finishFont()
                font = (value ?? 0, DocumentRTFFont())
            } else {
                state.style.font = value ?? 0
            }
        case .fixed: font?.value.isFixed = true
        case .pitch: if value == 1 { font?.value.isFixed = true }
        case .charset: font?.value.codePage = value.flatMap(DocumentRTFCodePage.forCharset)
        case .fontPage: font?.value.codePage = value
        case let .component(position): color[position] = Double(min(255, max(0, value ?? 0))) / 255
        case .plain:
            let link = state.style.link
            state.style = Style()
            state.style.font = defaultFont
            state.style.link = link
        case .size: state.style.halfPoints = value ?? 24
        case .bold: state.style.bold = isOn
        case .italic: state.style.italic = isOn
        case let .underline(style): state.style.underline = isOn ? style : 0
        case let .strikethrough(style): state.style.strikethrough = isOn ? style : 0
        case .foreground: state.style.foreground = value ?? 0
        case .background: state.style.background = value ?? 0
        case .resetParagraph: state.alignment = 0
        case .paragraphLayout: state.alignment = max(0, state.alignment)
        case let .alignment(alignment): state.alignment = alignment
        }
        startsRun = true
    }

    private mutating func finishFont() {
        guard let (number, found) = font else { return }
        var value = found
        font = nil
        guard fonts.count < DocumentRTFParser.maximumFonts || fonts[number] != nil else { return }
        let name = String(decoding: value.name, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        value.name = Array(name.utf16)
        let family = name.lowercased()
        if Self.fixedFamilies.contains(where: family.hasPrefix) { value.isFixed = true }
        if let dash = family.lastIndex(of: "-") {
            let suffix = family[dash...]
            value.isBold = suffix.contains("bold")
            value.isItalic = suffix.contains("italic") || suffix.contains("oblique")
        }
        fonts[number] = value
    }

    private mutating func finishColor() {
        let components = color.compactMap { $0 }
        if colors.count < DocumentRTFParser.maximumColors {
            colors.append(components.isEmpty ? nil : color.map { $0 ?? 0 } + [1])
        }
        color = [nil, nil, nil]
    }

    private mutating func finishExactColor() {
        let isComplete = (exactColor?.count ?? 0) >= 3
        if exactColors.count < DocumentRTFParser.maximumColors {
            exactColors.append(isComplete ? exactColor.map { $0.count == 3 ? $0 + [1] : $0 } : nil)
        }
        exactColor = nil
    }

    private func output() -> DocumentAttributedText {
        var names: [Int: String] = [:]
        var result: [DocumentTextRun] = []
        result.reserveCapacity(runs.count)
        for (position, run) in runs.enumerated() {
            let end = position + 1 < runs.count ? runs[position + 1].start : text.count
            let style = run.style
            let font = fonts[style.font]
            if names[style.font] == nil, let font { names[style.font] = String(decoding: font.name, as: UTF16.self) }
            let size = Double(style.halfPoints) / 2
            let name = names[style.font].flatMap { $0.isEmpty || $0.utf8.count > 256 ? nil : $0 }
            let isBold = style.bold || font?.isBold == true
            let isItalic = style.italic || font?.isItalic == true
            let underline = style.underline == 0 ? nil : style.underline
            let strikethrough = style.strikethrough == 0 ? nil : style.strikethrough
            let link = style.link < 0 ? nil : links[style.link]
            let alignment = run.alignment < 0 ? nil : run.alignment
            result.append(DocumentTextRun(
                location: run.start, length: end - run.start, fontName: name, fontSize: (1 ... 512).contains(size) ? size : nil,
                bold: isBold, italic: isItalic, monospaced: font?.isFixed == true, underline: underline, strikethrough: strikethrough,
                foreground: color(style.foreground, unless: 0), background: color(style.background, unless: 1),
                link: link, alignment: alignment
            ))
        }
        return DocumentAttributedText(text: String(decoding: text, as: UTF16.self), runs: result)
    }

    private func color(_ number: Int, unless plain: Double) -> [Double]? {
        guard number > 0, number < colors.count else { return nil }
        if number < exactColors.count, let exact = exactColors[number] { return exact }
        guard let value = colors[number], value != [plain, plain, plain, 1] else { return nil }
        return value
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (0x61 ... 0x7a).contains(byte) || (0x41 ... 0x5a).contains(byte)
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: return byte - 0x30
        case 0x41 ... 0x46: return byte - 0x37
        case 0x61 ... 0x66: return byte - 0x57
        default: return nil
        }
    }

    private static let fixedFamilies = ["andale mono", "cascadia", "consolas", "courier", "dejavu sans mono", "jetbrains mono", "liberation mono", "lucida console", "menlo", "monaco", "sf mono", "sfmono"]

    private static let words = DocumentRTFWord.table
}

private enum DocumentRTFWord {
    case unicode, fallback, character(UInt16), paragraph, section, skipped, pictureName, ignored
    case codePage, page(Int), fonts, colors, exactColors, field, instruction, result
    case defaultFont, font, fixed, pitch, charset, fontPage, component(Int)
    case screenColor, otherColor, exactComponent
    case plain, size, bold, italic, underline(Int), strikethrough(Int), foreground, background
    case resetParagraph, paragraphLayout, alignment(Int)

    static let table: [String: DocumentRTFWord] = {
        var table: [String: DocumentRTFWord] = [
            "u": .unicode, "uc": .fallback, "par": .paragraph, "cell": .paragraph, "nestcell": .paragraph, "sect": .section,
            "line": .character(0x2028), "tab": .character(0x09), "page": .character(0x0c),
            "emdash": .character(0x2014), "endash": .character(0x2013), "bullet": .character(0x2022),
            "lquote": .character(0x2018), "rquote": .character(0x2019), "ldblquote": .character(0x201c), "rdblquote": .character(0x201d),
            "emspace": .character(0x2003), "enspace": .character(0x2002),
            "zwj": .character(0x200d), "zwnj": .character(0x200c),
            "ansicpg": .codePage, "ansi": .page(1252), "mac": .page(10_000), "pc": .page(437), "pca": .page(850),
            "fonttbl": .fonts, "colortbl": .colors, "field": .field, "cs": .ignored, "NeXTGraphic": .pictureName, "fldinst": .instruction, "fldrslt": .result,
            "deff": .defaultFont, "f": .font, "fmodern": .fixed, "fprq": .pitch, "fcharset": .charset, "cpg": .fontPage,
            "red": .component(0), "green": .component(1), "blue": .component(2),
            "expandedcolortbl": .exactColors, "cssrgb": .screenColor, "csgenericrgb": .screenColor, "cspthree": .otherColor, "csgray": .otherColor, "c": .exactComponent,
            "plain": .plain, "fs": .size, "b": .bold, "i": .italic,
            "ul": .underline(1), "ulw": .underline(0x8001), "uld": .underline(0x101), "uldash": .underline(0x201),
            "uldashd": .underline(0x301), "uldashdd": .underline(0x401), "uldb": .underline(9), "ulth": .underline(2), "ulhwave": .underline(2), "ulthd": .underline(0x102), "ululdbwave": .underline(9), "ulwave": .underline(1),
            "ulnone": .underline(0), "strike": .strikethrough(1), "striked": .strikethrough(9),
            "cf": .foreground, "cb": .background, "highlight": .background, "chcbpat": .background,
            "pard": .resetParagraph, "ql": .alignment(0), "qc": .alignment(1), "qr": .alignment(2), "qj": .alignment(3), "qnatural": .alignment(4),
        ]
        let skipped = [
            "stylesheet", "info", "pict", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr", "footerf", "footnote",
            "listtext", "pntext", "object", "comment", "nonshppict", "sp", "falt", "panose", "xe", "tc", "ftnsep", "ftnsepc", "aftnsep", "aftnsepc",
        ]
        for name in skipped { table[name] = .skipped }
        for name in ["fi", "li", "ri", "sa", "sb", "sl", "tx", "ls", "ilvl", "intbl"] { table[name] = .paragraphLayout }
        return table
    }()
}

private enum DocumentRTFField {
    static func address(_ instruction: [UInt16]) -> String? {
        var parts: [(text: String, isSwitch: Bool)] = []
        var cursor = 0
        while cursor < instruction.count, parts.count < 16 {
            let unit = instruction[cursor]
            if unit <= 0x20 {
                cursor += 1
                continue
            }
            let isQuoted = unit == 0x22
            var value: [UInt16] = []
            if isQuoted { cursor += 1 }
            while cursor < instruction.count {
                let next = instruction[cursor]
                if isQuoted ? next == 0x22 : next <= 0x20 { break }
                value.append(next)
                cursor += 1
            }
            if isQuoted { cursor += 1 }
            parts.append((String(decoding: value, as: UTF16.self), !isQuoted && unit == 0x5c))
        }
        guard parts.count > 1, parts[0].text.uppercased() == "HYPERLINK", !parts[1].isSwitch, !parts[1].text.isEmpty else { return nil }
        return parts[1].text
    }
}
