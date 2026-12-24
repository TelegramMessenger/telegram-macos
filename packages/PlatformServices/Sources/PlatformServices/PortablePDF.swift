import Foundation

enum PortablePDF {
    static let maximumTextUnits = 4_000_000

    private static let shapedScripts: [ClosedRange<UInt32>] = [
        0x0590...0x08FF, 0x0900...0x0DFF, 0x0E00...0x0FFF, 0x1000...0x109F, 0x1700...0x18AF, 0x1900...0x1C7F, 0x202B...0x202B,
        0x202E...0x202E, 0x2067...0x2067, 0xA800...0xAAFF, 0xFB1D...0xFDFF, 0xFE70...0xFEFE, 0x10800...0x11FFF, 0x1E800...0x1EFFF,
    ]

    static func document(of text: NSAttributedString, layout: PlatformPDFLayout, fonts: PlatformFonts, files: PlatformRegularFiles, stores: Bool = false) -> Data? {
        guard layout.isValid, text.length <= maximumTextUnits, !needsShaping(text.string) else { return nil }
        var composer = PortablePDFComposer(layout: layout, fonts: fonts, files: files, stores: stores)
        guard composer.add(text) else { return nil }
        return composer.data()
    }

    static func needsShaping(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.value >= 0x590 && shapedScripts.contains { $0.contains(scalar.value) }
        }
    }
}

private struct PortablePDFStyle {
    var font = PlatformPDFFont(size: 12)
    var color: [CGFloat] = [0, 0, 0]
    var background: [CGFloat]?
    var isUnderlined = false
    var isStruck = false
    var rise: CGFloat = 0
    var kern: CGFloat = 0
    var alignment = PlatformPDFAlignment.leading

    init() {}

    init(_ attributes: [NSAttributedString.Key: Any]) {
        func value(_ key: String) -> Any? { attributes[NSAttributedString.Key(key)] }
        func number(_ key: String) -> CGFloat? {
            let found = value(key)
            let number = (found as? CGFloat) ?? (found as? Double).map { CGFloat($0) } ?? (found as? Int).map { CGFloat($0) }
            guard let number = number ?? (found as? NSNumber).map({ CGFloat($0.doubleValue) }), number.isFinite else { return nil }
            return min(max(number, -1000), 1000)
        }
        if let named = (value("NSFont") as? PlatformPDFFontValue)?.pdfFont {
            let size = named.size.isFinite && named.size > 0 ? min(named.size, 1000) : 12
            font = PlatformPDFFont(name: named.name, size: size, isBold: named.isBold, isItalic: named.isItalic, isMonospaced: named.isMonospaced)
        }
        color = Self.components((value("NSColor") as? PlatformPDFColorValue)?.pdfColor) ?? [0, 0, 0]
        background = Self.components((value("NSBackgroundColor") as? PlatformPDFColorValue)?.pdfColor)
        isUnderlined = (number("NSUnderline") ?? 0) != 0
        isStruck = (number("NSStrikethrough") ?? 0) != 0
        rise = number("NSBaselineOffset") ?? 0
        kern = number("NSKern") ?? 0
        alignment = attributes.values.lazy.compactMap { $0 as? PlatformPDFAlignment }.first ?? .leading
    }

    private static func components(_ color: PlatformColor?) -> [CGFloat]? {
        guard let color, color.alpha > 0 else { return nil }
        let parts = color.components.map { $0.isFinite ? min(max($0, 0), 1) : 0 }
        if parts.count >= 3 { return Array(parts.prefix(3)) }
        return parts.first.map { [$0, $0, $0] }
    }
}

private struct PortablePDFFallback: Hashable {
    let scalar: Unicode.Scalar
    let font: PlatformPDFFont
}

private struct PortablePDFAtom {
    var face: Int
    var style: Int
    var codes: [UInt16] = []
    var width: CGFloat = 0
    var isSpace = false
    var isTab = false
    var breaksBefore = false
    var breaksAfter = false
}

private struct PortablePDFComposer {
    private static let tabStop: CGFloat = 28
    private static let ideographs: [ClosedRange<UInt32>] = [0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFF60, 0x20000...0x3FFFF]

    private let layout: PlatformPDFLayout
    private let fonts: PlatformFonts
    private let files: PlatformRegularFiles
    private let stores: Bool
    private var typefaces: [PortablePDFTypeface] = []
    private var loaded: [PlatformFontFile: Int?] = [:]
    private var primaries: [PlatformPDFFont: Int] = [:]
    private var fallbacks: [PortablePDFFallback: Int?] = [:]
    private var styles: [PortablePDFStyle] = []
    private var pages: [[UInt8]] = []
    private var commands: [UInt8] = []
    private var height: CGFloat = 0
    private var total = 0

    init(layout: PlatformPDFLayout, fonts: PlatformFonts, files: PlatformRegularFiles, stores: Bool) {
        (self.layout, self.fonts, self.files, self.stores) = (layout, fonts, files, stores)
    }

    mutating func add(_ text: NSAttributedString) -> Bool {
        var paragraph: [PortablePDFAtom] = []
        var index = 0, end = 0, style = 0
        for character in text.string {
            if index >= end {
                var range = NSRange(location: 0, length: 0)
                styles.append(PortablePDFStyle(text.attributes(at: index, effectiveRange: &range)))
                (style, end) = (styles.count - 1, NSMaxRange(range))
            }
            index += character.utf16.count
            if character.isNewline {
                guard place(paragraph, style: style) else { return false }
                paragraph.removeAll(keepingCapacity: true)
            } else {
                guard let atom = atom(character, style: style) else { return false }
                paragraph.append(atom)
            }
        }
        if !paragraph.isEmpty { guard place(paragraph, style: style) else { return false } }
        return finishPage()
    }

    private mutating func load(_ file: PlatformFontFile) -> Int? {
        if let known = loaded[file] { return known }
        let faces = PlatformInstalledFonts.faces(file.path, files: files)
        var index: Int?
        if faces.indices.contains(file.face), let typeface = PortablePDFTypeface(faces[file.face]) {
            index = typefaces.count
            typefaces.append(typeface)
        }
        loaded[file] = .some(index)
        return index
    }

    private mutating func fallback(for scalar: Unicode.Scalar, _ font: PlatformPDFFont) -> Int? {
        let key = PortablePDFFallback(scalar: scalar, font: unsized(font))
        if let known = fallbacks[key] { return known }
        let found = fonts.fontFile(containing: scalar, for: key.font).flatMap { load($0) }
        fallbacks[key] = .some(found)
        return found
    }

    private func unsized(_ font: PlatformPDFFont) -> PlatformPDFFont {
        PlatformPDFFont(name: font.name, size: 1, isBold: font.isBold, isItalic: font.isItalic, isMonospaced: font.isMonospaced)
    }

    private mutating func primary(_ font: PlatformPDFFont) -> Int? {
        let key = unsized(font)
        if let known = primaries[key] { return known }
        var plain = key
        var face = fonts.fontFile(for: plain).flatMap { load($0) }
        if face == nil {
            plain = PlatformPDFFont(size: 1, isMonospaced: font.isMonospaced)
            face = fonts.fontFile(for: plain).flatMap { load($0) }
        }
        primaries[key] = face
        return face
    }

    private mutating func atom(_ character: Character, style: Int) -> PortablePDFAtom? {
        guard let first = character.unicodeScalars.first, style < styles.count, let primary = primary(styles[style].font) else { return nil }
        let font = styles[style].font
        var atom = PortablePDFAtom(face: primary, style: style)
        if character == "\t" {
            (atom.isTab, atom.breaksAfter) = (true, true)
            return atom
        }
        if first.properties.generalCategory == .control || first.value == 0xFFFC { return atom }
        var shape = typefaces[primary].shape(character)
        if shape == nil {
            let missing = character.unicodeScalars.first { !$0.properties.isDefaultIgnorableCodePoint && (typefaces[primary].font.glyph(of: $0) ?? 0) == 0 }
            if let other = fallback(for: missing ?? first, font), let found = typefaces[other].shape(character) {
                (atom.face, shape) = (other, found)
            }
        }
        let typeface = typefaces[atom.face]
        for part in shape ?? [(glyph: 0, text: String(character))] {
            guard let code = typeface.code(glyph: part.glyph, text: part.text) else { return nil }
            atom.codes.append(code)
            atom.width += typeface.font.advance(of: part.glyph) * font.size + styles[style].kern
        }
        let value = first.value
        let isIdeograph = value >= 0x2E80 && Self.ideographs.contains { $0.contains(value) }
        atom.isSpace = character.isWhitespace && value != 0xA0 && value != 0x202F && value != 0x2007
        atom.breaksBefore = isIdeograph
        atom.breaksAfter = isIdeograph || atom.isSpace || character == "-"
        return atom
    }

    private func advance(_ atom: PortablePDFAtom, at position: CGFloat) -> CGFloat {
        guard atom.isTab else { return atom.width }
        return Self.tabStop - position.truncatingRemainder(dividingBy: Self.tabStop)
    }

    private mutating func place(_ atoms: [PortablePDFAtom], style: Int) -> Bool {
        if atoms.isEmpty {
            guard style < styles.count, let face = primary(styles[style].font) else { return false }
            return line([PortablePDFAtom(face: face, style: style)][...])
        }
        let width = layout.page.width - 2 * layout.margin
        var start = 0
        while start < atoms.count {
            var end = start, position: CGFloat = 0, breakAt = start
            while end < atoms.count {
                let atom = atoms[end], next = advance(atom, at: position)
                if end > start, !atom.isSpace, position + next > width + 0.001 { break }
                if atom.breaksBefore { breakAt = end }
                position += next
                end += 1
                if atom.breaksAfter { breakAt = end }
            }
            if end < atoms.count, !atoms[end].breaksBefore, breakAt > start { end = breakAt }
            guard line(atoms[start ..< end]) else { return false }
            start = end
        }
        return true
    }

    private mutating func line(_ atoms: ArraySlice<PortablePDFAtom>) -> Bool {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        for atom in atoms {
            let typeface = typefaces[atom.face], size = styles[atom.style].font.size, rise = styles[atom.style].rise
            ascent = max(ascent, typeface.ascent * size + max(rise, 0))
            descent = max(descent, typeface.descent * size - min(rise, 0))
            leading = max(leading, typeface.leading * size)
        }
        let room = layout.page.height - 2 * layout.margin
        if height + ascent + descent > room + 0.001 {
            guard height > 0, ascent + descent <= room + 0.001, finishPage() else { return false }
        }
        draw(atoms, baseline: layout.page.height - layout.margin - height - ascent)
        height += ascent + descent + leading
        return commands.count / 8 <= layout.maximumBytes
    }

    private mutating func draw(_ atoms: ArraySlice<PortablePDFAtom>, baseline: CGFloat) {
        var ink: CGFloat = 0, position: CGFloat = 0
        for atom in atoms {
            position += advance(atom, at: position)
            if !atom.isSpace && !atom.isTab { ink = position }
        }
        let width = layout.page.width - 2 * layout.margin
        let flush: CGFloat
        switch atoms.first.map({ styles[$0.style].alignment }) ?? .leading {
        case .leading: flush = 0
        case .center: flush = 0.5
        case .trailing: flush = 1
        }
        let origin = layout.margin + flush * max(width - ink, 0)
        position = 0
        var segment: [UInt16] = [], start: CGFloat = 0, face = 0, style = 0
        for atom in atoms {
            if !segment.isEmpty, atom.isTab || atom.codes.isEmpty || atom.face != face || atom.style != style {
                show(segment, face: face, style: style, from: origin + start, to: origin + position, baseline: baseline)
                segment.removeAll(keepingCapacity: true)
            }
            if segment.isEmpty { (start, face, style) = (position, atom.face, atom.style) }
            segment += atom.codes
            position += advance(atom, at: position)
        }
        if !segment.isEmpty { show(segment, face: face, style: style, from: origin + start, to: origin + position, baseline: baseline) }
    }

    private mutating func show(_ codes: [UInt16], face: Int, style: Int, from start: CGFloat, to end: CGFloat, baseline: CGFloat) {
        let style = styles[style], typeface = typefaces[face], size = style.font.size, line = baseline + style.rise
        let number = PortablePDFFile.number
        let ink = style.color.map(number).joined(separator: " ")
        func fill(_ color: String, _ bottom: CGFloat, _ height: CGFloat) -> String {
            "\(color) rg \(number(start)) \(number(bottom)) \(number(end - start)) \(number(height)) re f\n"
        }
        var drawing = ""
        if let background = style.background {
            drawing += fill(background.map(number).joined(separator: " "), line - typeface.descent * size, (typeface.ascent + typeface.descent) * size)
        }
        let slant = style.font.isItalic && !typeface.isSlanted ? "0.2" : "0"
        drawing += "BT /F\(face + 1) \(number(size)) Tf \(ink) rg \(number(style.kern)) Tc 1 0 \(slant) 1 \(number(start)) \(number(line)) Tm <"
        drawing += codes.map(PortablePDFFile.hex).joined()
        drawing += "> Tj ET\n"
        let thickness = max(typeface.underlineThickness * size, 0.5)
        if style.isUnderlined { drawing += fill(ink, line + typeface.underlinePosition * size - thickness / 2, thickness) }
        if style.isStruck { drawing += fill(ink, line + typeface.xHeight * size / 2, thickness) }
        commands += Array(drawing.utf8)
    }

    private mutating func finishPage() -> Bool {
        guard pages.count < layout.maximumPages else { return false }
        let page = PortablePDFFile.deflated(commands, stores: stores)
        total += page.count
        pages.append(page)
        commands.removeAll(keepingCapacity: true)
        height = 0
        return total <= layout.maximumBytes
    }

    func data() -> Data? {
        var file = PortablePDFFile()
        let number = PortablePDFFile.number
        let used = typefaces.indices.filter { typefaces[$0].codes.count > 1 }
        let fontStart = 3 + pages.count * 2
        let references = used.enumerated().map { "/F\($0.element + 1) \(fontStart + $0.offset * 6) 0 R" }.joined(separator: " ")
        let kids = pages.indices.map { "\(3 + $0 * 2) 0 R" }.joined(separator: " ")
        let box = "[0 0 \(number(layout.page.width)) \(number(layout.page.height))]"
        file.object(1, "<< /Type /Catalog /Pages 2 0 R >>")
        file.object(2, "<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) /MediaBox \(box) /Resources << /Font << \(references) >> >> >>")
        for (index, page) in pages.enumerated() {
            file.object(3 + index * 2, "<< /Type /Page /Parent 2 0 R /Contents \(4 + index * 2) 0 R >>")
            file.stream(4 + index * 2, "", compressed: page)
        }
        for (offset, index) in used.enumerated() {
            guard Self.add(typefaces[index], to: &file, at: fontStart + offset * 6, stores: stores) else { return nil }
        }
        let data = file.finish(root: 1)
        return data.count <= layout.maximumBytes ? data : nil
    }

    private static func add(_ typeface: PortablePDFTypeface, to file: inout PortablePDFFile, at first: Int, stores: Bool) -> Bool {
        guard let program = typeface.program() else { return false }
        let number = PortablePDFFile.number
        var hash: UInt32 = 2_166_136_261
        for code in typeface.codes { hash = (hash ^ UInt32(code.glyph)) &* 16_777_619 }
        let tag = (0 ..< 6).map { place -> String in
            let letter = Int(hash >> UInt32(place * 5)) % 26
            return String(UnicodeScalar(UInt8(65 + letter)))
        }.joined()
        let name = "/\(tag)+\(typeface.name)"
        let widths = typeface.codes.map { number(typeface.font.advance(of: $0.glyph) * 1000) }.joined(separator: " ")
        let flags = typeface.italicAngle == 0 ? 32 : 96
        file.object(first, "<< /Type /Font /Subtype /Type0 /BaseFont \(name) /Encoding /Identity-H /DescendantFonts [\(first + 1) 0 R] /ToUnicode \(first + 5) 0 R >>")
        var descendant = "<< /Type /Font /Subtype /CIDFontType2 /BaseFont \(name) /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>"
        descendant += " /FontDescriptor \(first + 2) 0 R /W [0 [\(widths)]] /CIDToGIDMap \(first + 4) 0 R >>"
        file.object(first + 1, descendant)
        var descriptor = "<< /Type /FontDescriptor /FontName \(name) /Flags \(flags) /FontBBox [\(typeface.box.map(number).joined(separator: " "))]"
        descriptor += " /ItalicAngle \(number(typeface.italicAngle)) /Ascent \(number(typeface.ascent * 1000)) /Descent \(number(-typeface.descent * 1000))"
        descriptor += " /CapHeight \(number(typeface.capHeight * 1000)) /StemV 80 /FontFile2 \(first + 3) 0 R >>"
        file.object(first + 2, descriptor)
        file.stream(first + 3, " /Length1 \(program.count)", compressed: PortablePDFFile.deflated(program, stores: stores))
        let glyphs = typeface.codes.flatMap { [UInt8($0.glyph >> 8), UInt8($0.glyph & 0xFF)] }
        file.stream(first + 4, "", compressed: PortablePDFFile.deflated(glyphs, stores: stores))
        file.stream(first + 5, "", compressed: PortablePDFFile.deflated(Array(unicodeMap(typeface.codes).utf8), stores: stores))
        return true
    }

    private static func unicodeMap(_ codes: [PortablePDFTypeface.Code]) -> String {
        var map = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
        map += "/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n"
        let entries = codes.enumerated().filter { !$0.element.text.isEmpty }.map { entry -> String in
            let units = entry.element.text.utf16.prefix(64).map(PortablePDFFile.hex).joined()
            return "<\(PortablePDFFile.hex(UInt16(truncatingIfNeeded: entry.offset)))> <\(units)>\n"
        }
        for start in stride(from: 0, to: entries.count, by: 100) {
            let block = entries[start ..< min(start + 100, entries.count)]
            map += "\(block.count) beginbfchar\n" + block.joined() + "endbfchar\n"
        }
        return map + "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    }
}
