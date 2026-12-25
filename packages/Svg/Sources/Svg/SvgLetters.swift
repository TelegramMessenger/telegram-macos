import Foundation

final class SvgTypeCase {
    private let source: SvgFonts
    private var known: [SvgFontStyle: Range<Int>] = [:], outlines: [Int: [SvgPath]] = [:]
    private(set) var fonts: [SvgFont] = []

    init(_ source: @escaping SvgFonts) { self.source = source }

    func font(_ style: SvgFontStyle, with scalar: Unicode.Scalar) -> (font: Int, glyph: Int)? {
        let choice = fonts(style)
        return choice.lazy.compactMap { index in self.fonts[index].glyph(for: scalar).map { (index, $0) } }.first
    }

    func fonts(_ style: SvgFontStyle) -> Range<Int> {
        if let range = known[style] { return range }
        let start = fonts.count
        fonts += source(style)
        let range = start ..< fonts.count
        known[style] = range
        return range
    }

    func outline(_ font: Int, _ glyph: Int, isItalic: Bool) -> [SvgPath] {
        let key = font << 32 | glyph
        if let paths = outlines[key] { return paths }
        let slant: Float = isItalic && !fonts[font].isItalic ? 0.25 : 0
        let paths = fonts[font].outline(of: glyph).filter { $0.count > 3 && $0.count % 3 == 1 }.map { SvgPath(points: $0.flatMap { [$0.x + $0.y * slant, $0.y] }, isClosed: true) }
        if outlines.count >= 4096 { outlines = [:] }
        outlines[key] = paths
        return paths
    }
}

struct SvgLetter {
    var scalar: Unicode.Scalar
    let look: Int
    var place = SIMD2<Float>(repeating: .nan), move = SIMD2<Float>.zero, turn = Float.nan
    var font = -1, glyph = -1
    var advance: Float = 0, gap: Float = 0, stretch: Float = 1
    var isMark: Bool { scalar.properties.canonicalCombiningClass != .notReordered }
}

struct SvgLine {
    var letters: [SvgLetter] = [], looks: [SvgLook] = [], drops: [Float] = [], fades: [Float] = []
    var lengths: [(letters: Range<Int>, size: Float, scales: Bool)] = []
    var isAfterSpace = true, isLeftOut = false
    var box = SvgPath(points: [], isClosed: true)
}

#if !os(macOS)
extension SvgPainter {
    private static let mostLetters = 1 << 17, lettersOfARun = 256, workOfASpan = 64
    private static let shaped: [ClosedRange<UInt32>] = [0x590 ... 0x109F, 0x1780 ... 0x18AF, 0x1900 ... 0x1CFF, 0x202A ... 0x202E, 0x2066 ... 0x2069, 0xA800 ... 0xA82F, 0xA840 ... 0xA95F, 0xA980 ... 0xABFF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFE, 0x10800 ... 0x11FFF, 0x1E800 ... 0x1EFFF]

    func line(_ spot: Spot) -> SvgLine? {
        var line = SvgLine()
        guard hasRoom, let root = spot.path.last else { return nil }
        gather(root, spot.look, spot, fade: 1, rise: 0, alignment: nil, depth: spot.path.count, into: &line)
        if let last = line.letters.last, last.scalar == " ", !line.looks[last.look].letters.keepsSpaces { line.letters.removeLast() }
        guard !line.letters.isEmpty, !line.isLeftOut else { return nil }
        shape(&line)
        place(&line)
        return line.box.points.isEmpty ? nil : line
    }

    private func gather(_ index: Int, _ look: SvgLook, _ spot: Spot, fade: Float, rise: Float, alignment: SvgLetterLook.Baseline?, depth: Int, into line: inout SvgLine) {
        let element = tree.elements[index], start = line.letters.count, own = line.looks.count
        guard depth < Self.depth, !look.letters.isVertical, canvas.allows(Self.workOfASpan + element.children.count) else {
            line.isLeftOut = true
            return
        }
        let alignment = look.letters.alignment ?? alignment, font = type.fonts(look.letters.style).first.map { type.fonts[$0] }
        let rise = rise + (font.map { look.letters.rise($0, size: look.fontSize) } ?? 0)
        line.looks.append(look)
        line.fades.append(fade)
        line.drops.append((font.map { (alignment ?? look.letters.baseline).drop($0) } ?? 0) * look.fontSize - rise)
        for child in element.children where !line.isLeftOut {
            if let text = tree.elements[child].text {
                add(text, own, into: &line)
            } else if tree.elements[child].isNamed("tspan", "a") {
                guard let declarations = tree.declarations(of: child, canvas.allows(_:)) else { return }
                var inner = look
                inner.read(declarations, view: spot.view)
                if inner.own.isShown { gather(child, inner, spot, fade: fade * inner.own.opacity, rise: rise, alignment: alignment, depth: depth + 1, into: &line) }
            }
        }
        let letters = start ..< line.letters.count
        func list(_ name: String, of whole: Float) -> [Float] {
            guard let value = element[name], canvas.allows(value.count / 4), !letters.isEmpty else { return [] }
            return value.split(maxSplits: letters.count) { svgIsSpace($0) || $0 == UInt8(ascii: ",") }.prefix(letters.count).prefix { $0.startsNumber(at: $0.startIndex) }.map { $0.pixels(fontSize: look.fontSize, from: 0, of: whole) }
        }
        for (axis, names) in [("x", "dx"), ("y", "dy")].enumerated() {
            for (letter, value) in zip(letters, list(names.0, of: spot.view[axis])) where line.letters[letter].place[axis].isNaN { line.letters[letter].place[axis] = value }
            for (letter, value) in zip(letters, list(names.1, of: spot.view[axis])) where line.letters[letter].move[axis] == 0 { line.letters[letter].move[axis] = value }
        }
        let turns = list("rotate", of: 0)
        if let last = turns.last { for letter in letters where line.letters[letter].turn.isNaN { line.letters[letter].turn = letter - start < turns.count ? turns[letter - start] : last } }
        if let size = list("textLength", of: spot.view.x).first, size >= 0 { line.lengths.append((letters, size, element["lengthAdjust"]?.isWord("spacingandglyphs") == true)) }
    }

    private func add(_ text: SvgText, _ look: Int, into line: inout SvgLine) {
        guard canvas.allows(1 + text.count / 16) else { return }
        let keepsSpaces = line.looks[look].letters.keepsSpaces
        for scalar in String(decoding: text, as: UTF8.self).unicodeScalars {
            let isSpace = [32, 9, 10, 13].contains(scalar.value)
            if isSpace, !keepsSpaces, line.isAfterSpace { continue }
            guard line.letters.count < Self.mostLetters, canvas.allows(16), !Self.shaped.contains(where: { $0.contains(scalar.value) }) else {
                line.isLeftOut = true
                return
            }
            line.letters.append(SvgLetter(scalar: isSpace ? " " : scalar, look: look))
            line.isAfterSpace = isSpace && !keepsSpaces
        }
    }

    private func shape(_ line: inout SvgLine) {
        var last = 0
        for index in line.letters.indices {
            let letter = line.letters[index], look = line.looks[letter.look]
            if letter.scalar.properties.isDefaultIgnorableCodePoint { continue }
            if index > 0, letter.isMark, line.letters[last].glyph >= 0 {
                let base = line.letters[last].scalar, whole = String(String.UnicodeScalarView([base, letter.scalar])).precomposedStringWithCanonicalMapping.unicodeScalars
                if whole.count == 1, let first = whole.first, let found = type.font(look.letters.style, with: first) {
                    line.letters[last].scalar = first
                    (line.letters[last].font, line.letters[last].glyph) = found
                    continue
                }
            }
            if let found = type.font(look.letters.style, with: letter.scalar) {
                (line.letters[index].font, line.letters[index].glyph) = found
                line.letters[index].advance = type.fonts[found.font].advance(of: found.glyph) * look.fontSize
            } else {
                line.letters[index].advance = (letter.isMark ? 0 : letter.scalar.properties.isWhitespace ? 0.25 : 1) * look.fontSize
            }
            if !letter.isMark { last = index }
        }
        for index in line.letters.indices {
            let letter = line.letters[index], look = line.looks[letter.look]
            if letter.advance > 0 { line.letters[index].advance += look.letters.spacing + (letter.scalar == " " || letter.scalar == "\u{A0}" ? look.letters.wordSpacing : 0) }
            guard index + 1 < line.letters.count, letter.glyph >= 0 else { continue }
            let next = line.letters[index + 1]
            if next.font == letter.font, next.place.x.isNaN, line.looks[next.look].fontSize == look.fontSize { line.letters[index].advance += type.fonts[letter.font].kerning(letter.glyph, next.glyph) * look.fontSize }
        }
        for (range, size, scales) in line.lengths where canvas.allows(range.count) {
            let letters = range.clamped(to: line.letters.indices)
            let natural = letters.reduce(0) { $0 + line.letters[$1].advance + ($1 > letters.lowerBound ? line.letters[$1].move.x : 0) }
            guard natural > 0 else { continue }
            for index in letters {
                if scales {
                    line.letters[index].advance *= size / natural
                    line.letters[index].stretch *= size / natural
                } else if letters.count > 1 {
                    line.letters[index].gap += (size - natural) / Float(letters.count - 1)
                }
            }
        }
    }

    private func place(_ line: inout SvgLine) {
        var pen = SIMD2<Float>.zero, start = 0, low: Float = .infinity, high: Float = -.infinity
        func anchor(before end: Int) {
            guard start < end else { return }
            let letters = line.looks[line.letters[start].look].letters, anchor = letters.isRightToLeft ? 1 - letters.anchor : letters.anchor
            let shift = line.letters[start].place.x - low - (high - low) * anchor
            if shift != 0, shift.isFinite { for index in start ..< end { line.letters[index].place.x += shift } }
            (start, low, high) = (end, .infinity, -.infinity)
        }
        for index in line.letters.indices {
            let letter = line.letters[index]
            if !letter.place.x.isNaN || !letter.place.y.isNaN { anchor(before: index) }
            for axis in 0 ... 1 where !letter.place[axis].isNaN { pen[axis] = letter.place[axis] }
            pen += letter.move
            line.letters[index].place = pen
            pen.x += letter.advance
            (low, high) = (min(low, line.letters[index].place.x, pen.x), max(high, line.letters[index].place.x, pen.x))
            pen.x += letter.gap
        }
        anchor(before: line.letters.count)
        frame(&line)
    }

    private func frame(_ line: inout SvgLine) {
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        for index in line.letters.indices {
            line.letters[index].place.y += line.drops[line.letters[index].look]
            let letter = line.letters[index], size = line.looks[letter.look].fontSize
            guard letter.font >= 0, letter.place.x.isFinite, letter.place.y.isFinite, size > 0 else {
                line.letters[index].font = -1
                continue
            }
            let font = type.fonts[letter.font]
            for corner in [SIMD2(0, -font.ascent * size), SIMD2(letter.advance, font.descent * size)] {
                low = pointwiseMin(low, letter.place + corner)
                high = pointwiseMax(high, letter.place + corner)
            }
        }
        guard low.x <= high.x else { return }
        let corners = [low, low, SIMD2(high.x, low.y), SIMD2(high.x, low.y), SIMD2(high.x, low.y), high, high, high, SIMD2(low.x, high.y), SIMD2(low.x, high.y)]
        line.box = SvgPath(points: corners.flatMap { [$0.x, $0.y] }, isClosed: true)
    }

    func paths(of line: SvgLine, from next: inout Int, _ matrix: AffineTransform) -> [SvgPath] {
        let own = line.letters[next].look, look = line.looks[own], size = look.fontSize, reach = SIMD2<Float>(repeating: 2 * size + 2 * look.width * look.miterLimit)
        var paths: [SvgPath] = [], count = 0
        while next < line.letters.count, line.letters[next].look == own, count < Self.lettersOfARun {
            let letter = line.letters[next], place = letter.place, end = place + SIMD2(letter.advance, 0)
            next += 1
            guard letter.font >= 0, look.isVisible, canvas.isNear(window(from: pointwiseMin(place, end) - reach, to: pointwiseMax(place, end) + reach, matrix)) else { continue }
            count += 1
            let turn = letter.turn.isNaN ? SvgMatrix.identity : .rotation(letter.turn)
            paths += type.outline(letter.font, letter.glyph, isItalic: look.letters.isItalic).map { $0.mapped {
                let (x, y) = turn.point($0 * size * letter.stretch, -$1 * size)
                return (place.x + x, place.y + y)
            } }
        }
        return paths
    }
}
#endif
