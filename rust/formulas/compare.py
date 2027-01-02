import argparse
import os
import re
import struct
import subprocess
import sys
import time
from pathlib import Path

crate = Path(__file__).resolve().parent
repository = crate.parents[1]
module = "packages/SwiftMath/Sources/SwiftMath/"
platform = "packages/PlatformServices/Sources/"
module_revision = "629cc37101c6dd342be682e5b8ad9daac8d1b34f"
platform_revision = "bda6b90a81e911f1d18eba131422d1d6920c4763"
sources = [
    module + "MathRender/MTFont.swift",
    module + "MathRender/MTFontMathTable.swift",
    module + "MathRender/MTMathAtomFactory.swift",
    module + "MathRender/MTMathList.swift",
    module + "MathRender/MTMathListBuilder.swift",
    module + "MathRender/MTMathListDisplay.swift",
    module + "MathRender/MTMathRenderer.swift",
    module + "MathRender/MTMathUILabel.swift",
    module + "MathRender/MTTypesetter+Line.swift",
    module + "MathRender/MTTypesetter.swift",
    module + "MathRender/MTUnicode.swift",
    platform + "PathRaster/CFF.swift",
    platform + "PathRaster/CFFCharset.swift",
    platform + "PathRaster/TrueTypeOutlines.swift",
    platform + "PlatformServices/OpenTypeFormulaFont.swift",
    platform + "PlatformServices/PlatformFormula.swift",
    platform + "PlatformServices/PlatformGeometry.swift",
]
resources = ["latinmodern-math.otf", "latinmodern-math.plist"]
suffix = ".exe" if os.name == "nt" else ""
unicode_version = 1700

pasted = r"""
extension MTMathAtomFactory {
    static func atom(forPasted character: Character) -> MTMathAtom? {
        let text = String(character)
        guard character.unicodeScalars.count == 1, text.utf8.count > 1 else { return nil }
        switch text {
        case "\u{2212}": return MTMathAtom(type: .binaryOperator, value: text)
        case "·": return atom(forLatexSymbol: "cdot")
        case "∂": return atom(forLatexSymbol: "partial")
        case "²", "³", "¹", "⁰", "⁴"..."⁹", "₀"..."₉", "¼"..."¾": return MTMathAtom(type: .ordinary, value: text)
        default:
            return supportedLatexSymbols.keys.sorted().lazy.compactMap { atom(forLatexSymbol: $0) }.first { $0.nucleus == text }
        }
    }

    static func atom(forVisible character: Character) -> MTMathAtom? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first, scalar.value > 127,
              !character.isWhitespace, scalar.properties.generalCategory != .control else { return nil }
        switch scalar.value {
        case 0xAD, 0x61C, 0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFE00...0xFE0F, 0xFEFF,
             0xFFF9...0xFFFD, 0xE0000...0xE0FFF: return nil
        default: return MTMathAtom(type: .ordinary, value: String(character))
        }
    }

    static func atom(forMarked character: Character) -> MTMathAtom? {
        let names: [UInt32: String] = [
            0x300: "grave", 0x301: "acute", 0x302: "hat", 0x303: "tilde", 0x304: "bar", 0x305: "bar", 0x306: "breve",
            0x307: "dot", 0x308: "ddot", 0x30A: "mathring", 0x30C: "check", 0x20D7: "vec", 0x20DB: "dddot"
        ]
        let scalars = Array(String(character).unicodeScalars)
        guard scalars.count == 2, let name = names[scalars[1].value], let accent = accent(withName: name) else { return nil }
        switch scalars[0].value {
        case 0x41...0x5A, 0x61...0x7A, 0x391...0x3A1, 0x3A3...0x3A9, 0x3B1...0x3C9: break
        default: return nil
        }
        let list = MTMathList()
        switch scalars[0] {
        case "i": list.add(MTMathAtom(type: .ordinary, value: "\u{131}"))
        case "j": list.add(MTMathAtom(type: .ordinary, value: "\u{237}"))
        default: list.add(MTMathAtom(type: .variable, value: String(Character(scalars[0]))))
        }
        accent.innerList = list
        return accent
    }
}
"""

reference = r"""import Foundation

struct Dump {
    var bytes: [UInt8] = []

    mutating func put(_ text: String) { bytes.append(contentsOf: text.utf8) }
    mutating func number(_ value: Int) { put(String(value)) }
    mutating func tenths(_ value: CGFloat) { number(Int((value * 10).rounded())) }
    mutating func quoted(_ text: String) {
        number(text.utf8.count)
        put(":")
        put(text)
    }

    mutating func list(_ list: MTMathList?) {
        guard let list else { return put("-") }
        put("(")
        for value in list.atoms { atom(value) }
        put(")")
    }

    mutating func boundary(_ atom: MTMathAtom?) {
        guard let atom else { return put("-") }
        quoted(atom.nucleus)
    }

    mutating func atom(_ atom: MTMathAtom) {
        number(atom.type.rawValue)
        put(".")
        number(atom.fontStyle.rawValue)
        put(" ")
        quoted(atom.nucleus)
        switch atom {
        case let fraction as MTFraction:
            put(fraction.hasRule ? "F1" : "F0")
            quoted(fraction.leftDelimiter)
            quoted(fraction.rightDelimiter)
            put(fraction.isContinuedFraction ? "c" : "n")
            put(fraction.alignment)
            list(fraction.numerator)
            list(fraction.denominator)
        case let radical as MTRadical:
            put("R")
            list(radical.degree)
            list(radical.radicand)
        case let op as MTLargeOperator:
            if let arrow = op.formulaArrow {
                put("X")
                quoted(String(arrow.character))
            } else {
                put(op.limits ? "O1" : "O0")
                tenths(op.spacing)
                list(op.base)
            }
        case let inner as MTInner:
            put("I")
            boundary(inner.leftBoundary)
            boundary(inner.rightBoundary)
            if let height = inner.delimiterHeight { tenths(height) } else { put("-") }
            list(inner.innerList)
        case let line as MTOverLine:
            put("V")
            list(line.innerList)
        case let line as MTUnderLine:
            put(line.isBoxed ? "B" : "U")
            list(line.innerList)
        case let accent as MTAccent:
            put("A")
            switch accent.kind {
            case .regular: put("regular")
            case let .vector(name): put("vector " + name)
            case let .arrow(name): put("arrow " + name)
            case let .wide(name): put("wide " + name)
            }
            list(accent.innerList)
        case let space as MTMathSpace:
            put("S")
            tenths(space.space)
        case let style as MTMathStyle:
            put("Y")
            number(style.style.rawValue)
        case let table as MTMathTable:
            put("T")
            if let style = table.cellStyle { number(style.rawValue) } else { put("-") }
            put(" ")
            number(table.numColumns)
            put(" ")
            tenths(table.interColumnSpacing)
            put(" ")
            tenths(table.interRowAdditionalSpacing)
            put(" ")
            for column in 0 ..< table.numColumns { put(String(table.get(alignmentForColumn: column).rawValue)) }
            for row in table.cells {
                put("{")
                for cell in row { list(cell) }
                put("}")
            }
        default: break
        }
        if let script = atom.superScript {
            put("^")
            list(script)
        }
        if let script = atom.subScript {
            put("_")
            list(script)
        }
        put(";")
    }

    static func reading(_ latex: String) -> [UInt8] {
        var dump = Dump(), error: NSError?
        if let list = MTMathListBuilder.build(fromString: latex, error: &error) {
            precondition(error == nil)
            dump.put(MTMathListBuilder.buildForAuthoring(fromString: latex) == nil ? "R" : "A")
            dump.list(list)
        } else {
            precondition(MTMathListBuilder.buildForAuthoring(fromString: latex) == nil)
            dump.put("E")
            if let error {
                dump.number(error.code)
                dump.put(" ")
                dump.put(error.localizedDescription)
            }
        }
        return dump.bytes
    }
}

func fingerprint(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

public typealias PathPoint = SIMD2<Double>
public struct PlatformColor {}
public final class PlatformImage {}
public final class Platform {
    public static let current = Platform()
    public let formulaFonts: PlatformFormulaFonts = OpenTypeFormulaFonts()
}

extension OpenTypeFormulaFont {
    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage? { nil }
}

func resource(named name: String, withExtension type: String) -> URL? {
    URL(fileURLWithPath: CommandLine.arguments[4]).appendingPathComponent(name + "." + type)
}

final class MeasuringFonts: PlatformFormulaFonts {
    func font(contentsOf url: URL) -> PlatformFormulaFont? {
        (Platform.current.formulaFonts.font(contentsOf: url) as? OpenTypeFormulaFont).map(MeasuringFont.init)
    }
}

final class MeasuringFont: PlatformFormulaFont {
    let font: OpenTypeFormulaFont
    init(_ font: OpenTypeFormulaFont) { self.font = font }
    var unitsPerEm: Int { font.unitsPerEm }
    func glyph(named name: String) -> UInt16 { font.glyph(named: name) }
    func name(of glyph: UInt16) -> String { font.name(of: glyph) }
    func glyph(for character: Character) -> UInt16 { font.glyph(for: character) }
    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics { font.metrics(of: glyph, size: size) }
    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage? { nil }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        guard text.unicodeScalars.contains(where: { font.glyphIndex(for: $0) == 0 }) || text.unicodeScalars.count != text.count else {
            return font.metrics(of: text, size: size)
        }
        let seed = fingerprint(Array(text.utf8))
        let part = { (shift: UInt64, limit: UInt64) in CGFloat((seed >> shift) % limit) / 1000 * size }
        return PlatformGlyphMetrics(advance: part(0, 2000), bounds: NSMakeRect(part(11, 200), -part(21, 400), part(31, 1900), part(41, 1500)))
    }
}

func words(_ text: String, _ font: PlatformFormulaFont) -> [String] {
    guard let font = font as? OpenTypeFormulaFont ?? (font as? MeasuringFont)?.font else { return [text] }
    return text.unicodeScalars.contains { font.glyphIndex(for: $0) == 0 } ? [text] : text.map { String($0) }
}

extension Dump {
    mutating func exact(_ values: CGFloat...) {
        for value in values {
            put("#")
            let digits = String(Double(value).bitPattern, radix: 16)
            put(String(repeating: "0", count: 16 - digits.count))
            put(digits)
        }
    }

    mutating func drawing(_ formula: MTMathRenderedFormula?) {
        guard let formula else { return put("-") }
        exact(formula.width, formula.ascent, formula.descent, formula.size.width, formula.size.height)
        guard let font = formula.drawing.font as? OpenTypeFormulaFont ?? (formula.drawing.font as? MeasuringFont)?.font else { return }
        for mark in formula.drawing.marks {
            switch mark {
            case let .glyphs(glyphs, offsets, size, stretch, at):
                put("G")
                exact(size, stretch, at.x, at.y)
                for (glyph, offset) in zip(glyphs, offsets) {
                    number(Int(glyph))
                    exact(offset.x, offset.y)
                }
            case let .text(text, size, at, origin):
                put("T")
                quoted(text)
                exact(size, origin.x + at.x, origin.y + at.y)
                var advance = 0
                for scalar in text.unicodeScalars {
                    let glyph = font.glyphIndex(for: scalar)
                    number(Int(glyph))
                    exact(CGFloat(advance) * (size / CGFloat(font.unitsPerEm)))
                    advance += font.advance(of: glyph) ?? 0
                }
            case let .line(from, to, thickness, round):
                put(round ? "R" : "L")
                exact(from.x, from.y, to.x, to.y, thickness)
            }
        }
    }

    static func layout(_ latex: String) -> [UInt8] {
        var dump = Dump()
        dump.drawing(MTMathRenderer.render(latex: latex, fontSize: 20, mode: .display))
        dump.put(" ")
        dump.drawing(MTMathRenderer.render(latex: latex, fontSize: 12 * 1.12, mode: .text))
        dump.put(" ")
        let sizes: [CGFloat] = [7.3, 1, 5.9, 6.1, 17, 33, 64, 250]
        let size = sizes[Int(fingerprint(Array(latex.utf8)) % 8)]
        dump.drawing(MTMathRenderer.render(latex: latex, fontSize: size, mode: .display, fonts: MeasuringFonts()))
        return dump.bytes
    }
}

func pooled(_ body: () -> Void) {
    #if canImport(ObjectiveC)
    autoreleasepool(invoking: body)
    #else
    body()
    #endif
}

func cases(_ path: String) throws -> [String] {
    let data = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    var result: [String] = [], at = 0
    while at < data.count {
        let count = (0 ..< 4).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
        at += 4
        result.append(String(decoding: data[at ..< at + count], as: UTF8.self))
        at += count
    }
    return result
}

func littleEndian(_ value: UInt64, count: Int = 8) -> [UInt8] {
    (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

func nanoseconds(_ body: () -> Void) -> UInt64 {
    func measured(_ rounds: Int) -> Duration {
        ContinuousClock().measure {
            for _ in 0 ..< rounds { pooled(body) }
        }
    }
    var rounds = 1
    while measured(rounds) < .milliseconds(20) { rounds *= 2 }
    let samples = (0 ..< 11).map { _ in measured(rounds) }.sorted()
    let parts = samples[5].components
    return UInt64((Double(parts.seconds) * 1e9 + Double(parts.attoseconds) * 1e-9) / Double(rounds))
}

func newestLetters() -> UInt64 {
    var newest = 0
    for value in UInt32(0) ... 0x10FFFF {
        if let age = Unicode.Scalar(value)?.properties.age { newest = max(newest, age.major * 100 + age.minor) }
    }
    return UInt64(newest)
}

let arguments = CommandLine.arguments
var output: [UInt8] = []
if arguments[1] == "unicode" { output = littleEndian(newestLetters()) }
for latex in try cases(arguments[2]) {
    pooled {
        switch arguments[1] {
        case "hash": output += littleEndian(fingerprint(Dump.reading(latex)))
        case "layout-hash": output += littleEndian(fingerprint(Dump.layout(latex)))
        case "dump", "layout-dump":
            let bytes = arguments[1] == "dump" ? Dump.reading(latex) : Dump.layout(latex)
            output += littleEndian(UInt64(bytes.count), count: 4) + bytes
        case "time":
            output += littleEndian(nanoseconds {
                var error: NSError?
                _ = MTMathListBuilder.build(fromString: latex, error: &error)
            })
        case "layout-time": output += littleEndian(nanoseconds { _ = MTMathRenderer.render(latex: latex, fontSize: 20) })
        default: break
        }
    }
}
try Data(output).write(to: URL(fileURLWithPath: arguments[3]))
"""

timed = [
    ("short formula", r"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}"),
    ("matrix of 50x50", r"\begin{pmatrix}" + r"\\".join(["&".join(["x_{12}"] * 50)] * 50) + r"\end{pmatrix}"),
    ("62 roots deep", r"\sqrt" * 62 + " x"),
    ("100 fractions deep, refused", r"\frac{1}{" * 100 + "x" + "}" * 100),
    ("text of 2000 letters", r"\text{" + "The quick brown fox " * 100 + "}"),
]
message = r"""E=mc^2
a^2+b^2=c^2
x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}
\sum_{i=1}^{n}i=\frac{n(n+1)}{2}
\int_0^\infty e^{-x^2}dx=\frac{\sqrt{\pi}}{2}
e^{i\pi}+1=0
\lim_{x\to 0}\frac{\sin x}{x}=1
f'(x)=\lim_{h\to 0}\frac{f(x+h)-f(x)}{h}
\nabla\times\vec{E}=-\frac{\partial\vec{B}}{\partial t}
\begin{pmatrix}1&0\\0&1\end{pmatrix}
|x|=\begin{cases}x&\text{if }x\geq 0\\-x&\text{otherwise}\end{cases}
\hat{H}\psi=E\psi
\left(\frac{a}{b}\right)^n=\frac{a^n}{b^n}
\binom{n}{k}=\frac{n!}{k!(n-k)!}
\mathbb{P}(A\mid B)=\frac{\mathbb{P}(B\mid A)\mathbb{P}(A)}{\mathbb{P}(B)}
\alpha+\beta=\gamma
\sqrt[3]{x^3+y^3}
x_1,x_2,\ldots,x_n
\log_2 8=3
A\cup B\subseteq C""".split("\n")

sampled = r"""x
x=1
a+b
x_i^2
\frac{1}{2}
\binom{n}{k}
\sqrt{x}
\sqrt[3]{x}
\sum_{i=1}^n i
\int_0^1
\lim_{x\to 0}
\left(x\right)
\left(\frac{1}{\frac{2}{\frac{3}{4}}}\right)
\hat{x}^2
\vec{AB}
\overline{x}
\underline{x}
\boxed{x}
\begin{pmatrix}1&0\\0&1\end{pmatrix}
\text{ab}
\text{ж}
\mathbb{R}
\,
\displaystyle""".split("\n")


added = re.compile(rb"\\((?:" + rb"|".join(rb"""underbrace overbrace middle hline cancel bcancel xcancel phantom hphantom vphantom
    hspace mspace hskip mskip kern mkern tag label nonumber notag mathscr varGamma varDelta varTheta varLambda varXi varPi
    varSigma varUpsilon varPhi varPsi varOmega lbrack rbrack lparen rparen oiint oiiint intop iddots adots ldotp
    matrix pmatrix blacktriangleleft blacktriangleright Colon dblcolon eqcolon coloneq colonequals gtreqless lesseqgtr gtreqqless
    lesseqqgtr eqslantgtr eqslantless curlyeqprec curlyeqsucc gtrdot lessdot mapsfrom Cap doublecap Cup
    doublecup mbox pmb mathord mathbin mathrel mathopen mathclose mathpunct mathinner mathstrut checkmark digamma Alpha
    Beta Epsilon Zeta Eta Iota Kappa Mu Nu Omicron Rho Tau Chi flat natural sharp clubsuit diamondsuit heartsuit
    ratio coloncolon dots N R Z Complex natnums reals Reals cnums isin exist empty sub sube supe lang rang real image
    rarr rArr Rarr larr lArr Larr harr lrarr hArr Harr lrArr Lrarr uarr uArr Uarr darr dArr Darr plusmn sdot bull
    infin alef alefsym overleftarrow overrightarrow overleftrightarrow
    spadesuit llbracket rrbracket ulcorner urcorner llcorner lrcorner vcentcolon Bbb pod enskip negmedspace negthickspace hbox tg ctg arctg arcctg cotg cosec sh ch th cth""".split()) + rb")(?![A-Za-z])|begin\{(?:dcases|rcases|drcases|alignat\*?|alignedat|subarray)\}|begin\{array\}\{[lcr ]*\|)"
                   rb"|\\(?:\\|cr(?![A-Za-z]))\s*(?:\[[^\]]*\]\s*)?\\end\{")


def original(path, revision):
    if revision is None:
        revision = platform_revision if path.startswith(platform) else module_revision
    return subprocess.run(["git", "show", f"{revision}:{path}"], cwd=repository, check=True, stdout=subprocess.PIPE).stdout


def replaced(text, before, after):
    assert before in text, before
    return text.replace(before, after)


def horizontal_parts(data):
    def words(offset, count):
        return struct.unpack_from(f">{count}H", data, offset)

    tables, = words(4, 1)
    math = next(offset for tag, _, offset, _ in (
        struct.unpack_from(">4sIII", data, 12 + record * 16) for record in range(tables)
    ) if tag == b"MATH")
    variants = math + words(math + 8, 1)[0]
    _, _, horizontal, vertical_count, horizontal_count = words(variants, 5)
    coverage = variants + horizontal
    coverage_format, count = words(coverage, 2)
    if coverage_format == 1:
        glyphs = words(coverage + 4, count)
    else:
        assert coverage_format == 2
        glyphs = [glyph for index in range(count)
                  for first, last, _ in [words(coverage + 4 + 6 * index, 3)]
                  for glyph in range(first, last + 1)]
    constructions = words(variants + 10 + 2 * vertical_count, horizontal_count)
    parts = {}
    for glyph, offset in zip(glyphs, constructions, strict=True):
        construction = variants + offset
        assembly, = words(construction, 1)
        if assembly:
            assembly += construction
            count, = words(assembly + 4, 1)
            parts[glyph] = [list(words(assembly + 6 + index * 10, 5)) for index in range(count)]
    return parts


def build_swift(out, revision):
    folder = out / "swift"
    folder.mkdir(exist_ok=True)
    names = ["main.swift"]
    for path in sources:
        text = original(path, revision).decode("utf-8").replace("\r\n", "\n")
        for name in ("PlatformServices", "PathRaster"):
            text = text.replace(f"import {name}\n", "")
        if path.endswith("/MTFont.swift"):
            text = replaced(text, "fontBundle.url(forResource:", "resource(named:")
            text = replaced(text, "Bundle.module", "Bundle.main")
            text = replaced(text, "private(set) var fontSize: CGFloat", "private(set) var fontSize: CGFloat\n    var nominalSize: CGFloat?")
            text = replaced(text, "return copy(withSize: max(size, 6))",
                            '''var scaledFont = copy(withSize: max(size, 6))
        scaledFont.nominalSize = nominalSize.map { max($0 * (size / fontSize), 6) }
        return scaledFont''')
        if path.endswith("/MTMathAtomFactory.swift"):
            text = replaced(text, '"textrm": .roman,', '"textrm": .roman,\n        "textnormal": .roman,\n        "textmd": .roman,\n        "textup": .roman,')
            text = replaced(text, '("min", "min"),', r'''("min", "min"),
            ("argmin", "arg\u{2006}min"), ("argmax", "arg\u{2006}max"),
            ("injlim", "inj\u{2006}lim"), ("projlim", "proj\u{2006}lim"),''')
            text = replaced(text, '"mathbf": .bold,', '"mathbf": .bold,\n        "bold": .bold,')
            text = replaced(text, 'case "\\u{0410}"..."\\u{044F}":',
                            'case _ where ["Α"..."Ρ", "Σ"..."Ω", "α"..."ω"].contains { $0.contains(ch.unicodeScalars.first!) } && ch.unicodeScalars.count == 1:\n'
                            '                return MTMathAtom(type: .variable, value: chStr)\n            case "\\u{0410}"..."\\u{044F}":')
        if path.endswith("/MTMathList.swift"):
            text = replaced(text, "var limits: Bool = false",
                            "var formulaArrow: (character: Character, minimum: CGFloat)?\n    var limits: Bool = false")
            text = replaced(text, "var fontStyle: MTFontStyle = .defaultStyle",
                            "var fontStyle: MTFontStyle = .defaultStyle\n    var scaledSize: CGFloat = 0")
            text = replaced(text, "previous.type == .number, previous.subScript",
                            "previous.type == .number, previous.scaledSize == atom.scaledSize, previous.subScript")
            text = replaced(text, "createLineForMathList(degree, font: font, style: .script)", "createLineForMathList(degree, font: font.scaled(for: .scriptOfScript), style: .scriptOfScript)")
            text = replaced(text, "var limits: Bool = false", "var limits: Bool = false\n    var explicitLimits = false")
            text = replaced(text, "var count = 0\n", "var before: MTMathAtomType?\n        var count = 0\n")
            text = replaced(text, "atom.type.isUnary(after: previous?.type)", "atom.type.isUnary(after: before)")
            text = replaced(text, "            if count != index {",
                            "            if atom.type != .space, atom.type != .style { before = atom.type }\n            if count != index {")
            text = replaced(text, "limits && (base != nil || style == .display || style == .text)",
                            "limits && (explicitLimits || style == .display)")
            text = replaced(text, "self.limits = true\n        if spacing", "self.limits = true\n        self.explicitLimits = true\n        if spacing")
            text = replaced(text, "atom.subScript == nil, atom.superScript == nil else { return nil }\n        return atom\n    }",
                            '''atom.subScript == nil, atom.superScript == nil else { return nil }
        return baseLetter == nil ? nil : atom
    }

    var baseLetter: Character? {
        guard let atoms = innerList?.atoms, atoms.count == 1, let atom = atoms.first,
              atom.nucleus.count == 1, atom.subScript == nil, atom.superScript == nil else { return nil }
        guard let accent = atom as? MTAccent else { return atom.nucleus.first }
        if case .arrow = accent.kind { return nil }
        return accent.baseLetter
    }''')
        if path.endswith("/MTMathListBuilder.swift"):
            text = replaced(text, "base.atoms.count == 1 ? base.atoms[0].type.operatorSpacingMu : 0",
                            "base.atoms.count == 1 && (base.atoms[0] as? MTLargeOperator)?.formulaArrow == nil ? base.atoms[0].type.operatorSpacingMu : 0")
            text = replaced(text, '        } else if command == "xrightarrow" || command == "xleftarrow" {\n'
                            '            let arrow = MTMathAtomFactory.atom(forLatexSymbol: command == "xrightarrow" ? "longrightarrow" : "longleftarrow")!\n'
                            '            let op = MTLargeOperator(base: MTMathList(atoms: [arrow]), spacing: MTMathAtomType.relation.operatorSpacingMu)',
                            '''        } else if let arrow = Self.formulaArrows[command] {
            let op = MTLargeOperator(value: "", limits: true)
            op.type = .relation
            op.formulaArrow = (arrow.0, arrow.1)''')
            text = replaced(text, "    mutating func buildInternal(_ oneCharOnly: Bool) -> MTMathList?",
                            r'''    private static let formulaArrows: [String: (Character, CGFloat)] = [
        "xrightarrow": ("\u{2192}", 1469), "xleftarrow": ("\u{2190}", 1469),
        "xRightarrow": ("\u{21D2}", 1526), "xLeftarrow": ("\u{21D0}", 1526),
        "xleftrightarrow": ("\u{2194}", 1750), "xLeftrightarrow": ("\u{21D4}", 1750),
        "xmapsto": ("\u{21A6}", 1500), "xhookleftarrow": ("\u{21A9}", 1080), "xhookrightarrow": ("\u{21AA}", 1080),
        "xleftharpoonup": ("\u{21BC}", 888), "xleftharpoondown": ("\u{21BD}", 888),
        "xrightharpoonup": ("\u{21C0}", 888), "xrightharpoondown": ("\u{21C1}", 888),
        "xleftrightharpoons": ("\u{21CB}", 1750), "xrightleftharpoons": ("\u{21CC}", 1750),
        "xtofrom": ("\u{21C4}", 1750), "xlongequal": ("=", 888),
        "xtwoheadleftarrow": ("\u{219E}", 888), "xtwoheadrightarrow": ("\u{21A0}", 888)
    ]
    mutating func buildInternal(_ oneCharOnly: Bool) -> MTMathList?''')
            text = replaced(text, "    mutating func buildInternal(_ oneCharOnly: Bool) -> MTMathList?",
                            r'''    private static let formulaSizes: [String: CGFloat] = [
        "tiny": 500, "sixptsize": 600, "scriptsize": 700, "footnotesize": 800,
        "small": 900, "normalsize": 1000, "large": 1200, "Large": 1440, "LARGE": 1728,
        "huge": 2074, "Huge": 2488
    ]
    private static let formulaFonts: [String: MTFontStyle] = ["it": .italic, "sf": .sansSerif, "tt": .typewriter]
    private static let formulaTextSymbols: [String: String] = [
        "textdollar": "$", "textsterling": "\u{A3}", "textdegree": "\u{B0}",
        "textasciitilde": "~", "textasciicircum": "^", "textbackslash": "\\",
        "textbar": "|", "textbardbl": "\u{2016}", "textbraceleft": "{", "textbraceright": "}",
        "textdagger": "\u{2020}", "textdaggerdbl": "\u{2021}", "textellipsis": "\u{2026}",
        "textemdash": "\u{2014}", "textendash": "\u{2013}", "textgreater": ">", "textless": "<",
        "textquotedblleft": "\u{201C}", "textquotedblright": "\u{201D}",
        "textquoteleft": "\u{2018}", "textquoteright": "\u{2019}", "textregistered": "\u{AE}",
        "textunderscore": "_", "sect": "\u{A7}", "i": "\u{131}", "j": "\u{237}"
    ]
    private static let formulaTextAccents: [String: String] = [
        "'": "\u{301}", "\u{60}": "\u{300}", "^": "\u{302}", "~": "\u{303}", "=": "\u{304}",
        ".": "\u{307}", "\"": "\u{308}", "u": "\u{306}", "v": "\u{30C}", "r": "\u{30A}", "H": "\u{30B}"
    ]
    private var formulaSize: CGFloat = 0

    mutating func buildInternal(_ oneCharOnly: Bool) -> MTMathList?''')
            text = replaced(text, "        self.currentParseDepth += 1\n        defer {",
                            '''        self.currentParseDepth += 1
        let previous = (currentFontStyle, formulaSize)
        defer {
            (currentFontStyle, formulaSize) = previous''')
            text = replaced(text, "                let command = readCommand()\n",
                            r'''                if stop == "\0", hasCharacters, string[currentCharIndex] == ")" {
                    _ = self.getNextCharacter()
                    return list
                }
                let command = readCommand()
                if command == "allowbreak" && !spacesAllowed {
                    continue
                }
                if let size = Self.formulaSizes[command] {
                    formulaSize = size
                    self.skipWhitespace()
                    continue
                }
                if let font = Self.formulaFonts[command] {
                    currentFontStyle = font
                    self.skipWhitespace()
                    continue
                }
''')
            text = replaced(text, "                if let fontStyle = isColor ? currentFontStyle : MTMathAtomFactory.fontStyleWithName(command) {",
                            '''                let emphasis: MTFontStyle? = command == "emph" ? (currentFontStyle == .italic ? .roman : .italic) : nil
                if let fontStyle = isColor ? currentFontStyle : (emphasis ?? MTMathAtomFactory.fontStyleWithName(command)) {''')
            text = replaced(text, 'isColor ? spacesAllowed : command.hasPrefix("text")',
                            'isColor ? spacesAllowed : (command.hasPrefix("text") || command == "emph")')
            text = replaced(text, "            atom?.fontStyle = currentFontStyle",
                            "            atom?.fontStyle = currentFontStyle\n            atom?.scaledSize = formulaSize")
            text = replaced(text, r'"{}$#%&_| ,>:;!\\".contains(string[currentCharIndex])',
                            r'''("{}$#%&_| ,>:;!\\".contains(string[currentCharIndex]) ||
            (spacesAllowed && "'\".^~=(\u{60}".contains(string[currentCharIndex])))''')
            text = replaced(text, "    mutating func atomForCommand(_ command:String) -> MTMathAtom? {",
                            r'''    mutating func atomForCommand(_ command:String) -> MTMathAtom? {
        if spacesAllowed, let value = Self.formulaTextSymbols[command] {
            self.skipWhitespace()
            return MTMathAtom(type: .ordinary, value: value)
        }
        if spacesAllowed, let mark = Self.formulaTextAccents[command] {
            if command.first?.isLetter == true { self.skipWhitespace() }
            let accent = MTAccent(value: mark, kind: .regular)
            accent.innerList = self.buildInternal(true)
            return accent
        }
        if command == "lq" || command == "rq" {
            return MTMathAtom(type: .ordinary, value: command == "lq" ? "\u{2018}" : "\u{2019}")
        }
        if command == "fbox" || (spacesAllowed && command == "(") {
            let previous = (currentFontStyle, spacesAllowed)
            defer { (currentFontStyle, spacesAllowed) = previous }
            if command == "fbox" {
                self.skipWhitespace()
                (currentFontStyle, spacesAllowed) = (.roman, true)
                return self.atomForCommand("boxed")
            }
            (currentFontStyle, spacesAllowed) = (.defaultStyle, false)
            guard let list = self.buildInternal(false, stopChar: "\0") else { return nil }
            list.insert(MTMathStyle(style: .text), at: 0)
            let inner = MTInner()
            inner.innerList = list
            return inner
        }''')
            text = replaced(text, 'command == "operatorname" || command == "operatorname*"',
                            'command == "operatorname" || command == "operatorname*" || command == "operatornamewithlimits"')
            text = replaced(text, 'let hasLimits = command.hasSuffix("*")', 'let hasLimits = command != "operatorname"')
            text = replaced(text, '        } else if command == "operatorname" ||',
                            r'''        } else if command == "mathop" {
            guard let base = self.buildInternal(true) else { return nil }
            let op = MTLargeOperator(base: base, spacing: 0)
            op.limits = false
            return op
        } else if command == "plim" {
            let op = MTLargeOperator(value: "plim", limits: true)
            op.explicitLimits = true
            return op
        } else if command == "varlimsup" || command == "varliminf" {
            let decoration = command == "varlimsup" ? "\\overline" : "\\underline"
            var error: NSError?
            guard let base = MTMathListBuilder.build(fromString: decoration + "{lim}", error: &error) else { return nil }
            if let stroke = base.atoms.first {
                let inner = (stroke as? MTOverLine)?.innerList ?? (stroke as? MTUnderLine)?.innerList
                inner?.atoms.forEach { $0.type = .ordinary }
            }
            let op = MTLargeOperator(base: base, spacing: 0)
            op.explicitLimits = false
            return op
        } else if command == "operatorname" ||''')
            text = replaced(text, "op.limits = true\n", "op.limits = true\n                op.explicitLimits = true\n")
        if path.endswith("/MTMathAtomFactory.swift"):
            text = replaced(text, "private static let supportedLatexSymbols =", "static let supportedLatexSymbols =")
            text += pasted
        if path.endswith("/MTMathListBuilder.swift"):
            text = replaced(text, "isTextMark ? nil : MTMathAtomFactory.atom(forCharacter: char)",
                            "isTextMark ? nil : (spacesAllowed ? nil : MTMathAtomFactory.atom(forPasted: char))"
                            " ?? MTMathAtomFactory.atom(forCharacter: char)"
                            " ?? (isTextMark || spacesAllowed ? nil : MTMathAtomFactory.atom(forVisible: char))"
                            " ?? (isTextMark || spacesAllowed ? nil : MTMathAtomFactory.atom(forMarked: char))")
            text = replaced(text, "            let char = self.getNextCharacter()\n            \n            if oneCharOnly {",
                            r'''            let char = self.getNextCharacter()
            if char == "%", !spacesAllowed, string[..<string.index(before: currentCharIndex)].last.map({ "0123456789".contains($0) }) != true {
                while hasCharacters, !["\n", "\r", "\r\n"].contains(string[currentCharIndex]) { _ = getNextCharacter() }
                continue
            }

            if oneCharOnly {''')
            text = replaced(text, 'case "displaylines", "gather", "gather*", "equation", "equation*":',
                            'case "displaylines", "gather", "gather*", "gathered", "equation", "equation*":\n'
                            '            if env == "gathered" { table.cellStyle = .display }')
        if path.endswith("/MTTypesetter.swift"):
            text = "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\nimport Foundation\n" + text
            text = replaced(text, "var prevNode:MTMathAtom! = nil\n", "var prevNode:MTMathAtom! = nil\n        var before: MTMathAtomType?\n")
            text = replaced(text, "atom.type.isUnary(after: prevNode?.type ?? prefix)", "atom.type.isUnary(after: before)")
            text = replaced(text, "            if atom.type == .ordinary {\n                // This is Rule 14",
                            "            if atom.type != .space, atom.type != .style { before = atom.type }\n            if atom.type == .ordinary {\n                // This is Rule 14")
            text = replaced(text, "func constructGlyph(_ glyph: UInt16, withHeight requestedHeight: CGFloat)",
                            "func constructGlyph(_ glyph: UInt16, withHeight requestedHeight: CGFloat, horizontal: Bool = false)")
            text = replaced(text, "let target = min(requestedHeight, font.fontSize * Self.maximumConstructedGlyphHeightInEms)",
                            "let target = min(requestedHeight, horizontal ? 8192 : font.fontSize * Self.maximumConstructedGlyphHeightInEms)")
            text = replaced(text, "let parts = font.getVerticalGlyphAssembly(forGlyph: glyph)",
                            "let parts = horizontal ? font.formulaHorizontalParts(glyph) : font.getVerticalGlyphAssembly(forGlyph: glyph)")
            text = replaced(text, "            let gap = target > minHeight ?", '''            if horizontal {
                let gap = target > minHeight ? (target - minHeight) / CGFloat(count - 1) : 0
                var (glyphs, ends, at) = ([UInt16](), [CGPoint](), CGFloat(0))
                previous = nil
                for part in parts where !part.isExtender || repeats > 0 {
                    if let previous { at += previous.distance(to: part) + gap }
                    let start = at
                    if part.isExtender { at += CGFloat(repeats - 1) * (part.distance(to: part) + gap) }
                    glyphs.append(part.glyph)
                    ends.append(CGPoint(x: start, y: at))
                    previous = part
                }
                let display = MTGlyphDisplay(glyphs: glyphs, offsets: ends, font: font)
                display.width = target > minHeight ? target : at + last.fullAdvance
                return display
            }
            let gap = target > minHeight ?''')
            text = replaced(text, "    func makeLargeOp(_ op: MTLargeOperator) -> MTDisplay? {",
                            r'''    private func makeFormulaArrow(_ op: MTLargeOperator, character: Character, minimum: CGFloat) -> MTDisplay {
        let (upper, lower) = Self.scriptLines(for: op, font: font, style: style, cramped: cramped)
        op.superScript = nil
        op.subScript = nil
        let arrowFont = styleFont
        let size = arrowFont.fontSize
        let label = max(upper?.width ?? 0, lower?.width ?? 0)
        let target = max(size * minimum / 1000, label + 0.6 * size)
        let glyph = arrowFont.typeface.glyph(for: character)
        let variants = arrowFont.getHorizontalVariantsForGlyph(glyph)
        let body = variants.first(where: { arrowFont.metrics(of: $0).advance >= target })
        let assembled = body == glyph ? nil : constructGlyph(glyph, withHeight: target, horizontal: true)
        let pieces: [MTDisplay]
        let shaftWidth: CGFloat
        func piece(_ glyph: UInt16, from: CGFloat, to: CGFloat) -> MTDisplay {
            let sign = MTGlyphDisplay(glyph: glyph, range: op.indexRange, font: arrowFont)
            let metrics = arrowFont.metrics(of: glyph)
            sign.scaleX = metrics.bounds.width > 0 ? 1 + (to - from) / metrics.bounds.width : 1
            sign.width = to - from + metrics.advance
            sign.ascent = metrics.bounds.maxY
            sign.descent = -metrics.bounds.minY
            sign.position.x = from + metrics.bounds.minX * (1 - sign.scaleX)
            return sign
        }
        if let assembled, body.map({ assembled.width < arrowFont.metrics(of: $0).advance }) ?? true {
            shaftWidth = assembled.width
            pieces = zip(assembled.glyphs, assembled.offsets).map { piece($0.0, from: $0.1.x, to: $0.1.y) }
        } else {
            let sign = piece(body ?? variants.last ?? glyph, from: 0, to: 0)
            shaftWidth = sign.width
            pieces = [sign]
        }
        let top = pieces.map(\.ascent).max() ?? 0
        let bottom = -(pieces.map(\.descent).max() ?? 0)
        let center = arrowFont.axisHeight - (top + bottom) / 2
        let side = size / 18 * 5
        let gap = size / 18 * 2
        let width = max(shaftWidth, label)
        var displays: [MTDisplay] = []
        if let upper {
            upper.position = CGPoint(x: side + (width - upper.width) / 2, y: center + top + gap + upper.descent)
            displays.append(upper)
        }
        if let lower {
            lower.position = CGPoint(x: side + (width - lower.width) / 2, y: center + bottom - gap - lower.ascent)
            displays.append(lower)
        }
        let shaft = MTMathListDisplay(withDisplays: pieces, range: op.indexRange)
        shaft.position = CGPoint(x: side + (width - shaftWidth) / 2, y: center)
        displays.append(shaft)
        let result = MTMathListDisplay(withDisplays: displays, range: op.indexRange)
        result.width = 2 * side + width
        return result
    }

    func makeLargeOp(_ op: MTLargeOperator) -> MTDisplay? {
        if let arrow = op.formulaArrow { return makeFormulaArrow(op, character: arrow.character, minimum: arrow.minimum) }''')
            text = replaced(text, "let font: MTFont\n", "var font: MTFont\n")
            text = replaced(text, "prevNode.fontStyle == atom.fontStyle {",
                            "prevNode.fontStyle == atom.fontStyle && prevNode.scaledSize == atom.scaledSize {")
            text = replaced(text, "if case .vector = accent.kind, metrics.advance == 0,",
                            "if needsAdvance, metrics.advance == 0,")
            text = replaced(text, "func variant(_ glyph: UInt16, fitting width: CGFloat)",
                            "func variant(_ glyph: UInt16, fitting width: CGFloat, needsAdvance: Bool = false)")
            text = replaced(text, "fitting: 1).display", "fitting: 1, needsAdvance: true).display")
            text = replaced(text, "variant(accentFont.typeface.glyph(named: name), fitting: width)",
                            "variant(glyph, fitting: width, needsAdvance: true)")
            text = replaced(text, "func stretched(_ name: String,", "func stretched(_ glyph: UInt16,")
            text = replaced(text, "single?.nucleus.first.map", "accent.baseLetter.map")
            text = replaced(text, "stretched(name, fitting: base.width * 1.1", "stretched(accentFont.typeface.glyph(named: name), fitting: base.width * 1.1")
            text = replaced(text, "if mark.width < base.width {", "if mark.width < base.width || (padding == 0 && base.width > 0) {")
            text = replaced(text, "stretched(name, fitting: base.width * wideAccentMultiplier(list), padding: accentFont.fontSize / 10",
                            "stretched(accentFont.typeface.glyph(for: accent.nucleus.last!), fitting: base.width, padding: 0")
        if path.endswith("/MTMathListDisplay.swift"):
            text = replaced(text, "private let glyphs: [UInt16]", "let glyphs: [UInt16]")
            text = replaced(text, "private let offsets: [CGPoint]", "let offsets: [CGPoint]")
            text = replaced(text, "self.degree = degree\n",
                            "self.degree = degree\n        let higher = max(ascent, raise + degree.ascent)\n        topKern += higher - ascent\n        ascent = higher\n")
            text = replaced(text, "degree.appendMarks(to: &marks, origin: origin, at: degree.position)",
                            "degree.appendMarks(to: &marks, origin: origin.offset(by: position), at: degree.position)")
        if path.endswith("/MTMathRenderer.swift"):
            text = replaced(text, "private static func render(mathList", '''private static func ink(_ marks: [PlatformFormulaMark], _ font: MTFont) -> [CGFloat] {
        var left = CGFloat(0), right = CGFloat(0), top = CGFloat(0), bottom = CGFloat(0)
        func cover(_ at: CGPoint, _ from: CGFloat, _ to: CGFloat, _ above: CGFloat, _ below: CGFloat) {
            left = min(left, at.x + from)
            right = max(right, at.x + to)
            top = max(top, at.y + above)
            bottom = min(bottom, at.y + below)
        }
        for mark in marks {
            switch mark {
            case let .glyphs(glyphs, offsets, size, stretch, at):
                for (glyph, offset) in zip(glyphs, offsets) {
                    let bounds = font.typeface.metrics(of: glyph, size: size).bounds
                    cover(CGPoint(x: at.x, y: at.y + offset.y), NSMinX(bounds) * stretch, NSMaxX(bounds) * stretch, NSMaxY(bounds), NSMinY(bounds))
                }
            case let .text(text, size, at, origin):
                guard !text.isEmpty else { continue }
                let (advance, bounds) = { ($0.advance, $0.bounds) }(font.typeface.metrics(of: text, size: size))
                cover(CGPoint(x: origin.x + at.x, y: origin.y + at.y), NSMinX(bounds), max(advance, NSMaxX(bounds)),
                      max(0, NSMaxY(bounds)), min(0, NSMinY(bounds)))
            case .line: break
            }
        }
        return [left, right, top, bottom]
    }

    private static func render(mathList''')
            text = replaced(text, """        let width = max(1.0, ceil(displayList.width))
        let height""", """        var marks: [PlatformFormulaMark] = []
        displayList.appendMarks(to: &marks, origin: CGPoint(), at: CGPoint(x: 0, y: displayList.descent))
        let drawn = ink(marks, font)
        let (shownWidth, shownHeight) = (max(1.0, ceil(displayList.width)), max(1.0, ceil(displayList.ascent + displayList.descent)))
        var start = CGFloat(0)
        if max(-drawn[0], drawn[1] - shownWidth, drawn[2] - shownHeight, -drawn[3]) > 0.05 {
            start = -drawn[0]
            displayList.width = max(displayList.width, drawn[1]) - drawn[0]
            displayList.ascent = max(displayList.ascent, drawn[2] - displayList.descent)
            displayList.descent = max(displayList.descent, displayList.descent - drawn[3])
        }
        let width = max(1.0, ceil(displayList.width))
        let height""")
            text = replaced(text, """        var marks: [PlatformFormulaMark] = []
        displayList.appendMarks(to: &marks, origin: CGPoint(), at: CGPoint(x: 0, y: displayList.descent))
        let drawing""", """        marks = []
        displayList.appendMarks(to: &marks, origin: CGPoint(), at: CGPoint(x: start, y: displayList.descent))
        let drawing""")
        if path.endswith("/MTTypesetter+Line.swift"):
            text = replaced(text, "        case .largeOperator:\n            guard let op",
                            "        case .largeOperator, .relation where atom is MTLargeOperator:\n            guard let op")
            text = replaced(text, "            let scripted = atom.superScript",
                            '''            let nominal = font.nominalSize ?? font.fontSize
            typesetter.font = atom.scaledSize == 0 ? font : font.copy(withSize: nominal * atom.scaledSize / 1000)
            if atom.scaledSize != 0 { typesetter.font.nominalSize = nominal }
            let scripted = atom.superScript''')
            text = replaced(text, "range: atom.indexRange, font: font)\n                    displays.append(run)",
                            "range: atom.indexRange, font: typesetter.font)\n                    displays.append(run)")
            text = replaced(text, "if op.base != nil {",
                            "if op.formulaArrow != nil || (op.base != nil && base is MTLargeOpLimitsDisplay) {")
            text = replaced(text, "let first = displays[start]\n",
                            "let first = displays[start]\n        if displays.count == start + [upper, lower].compactMap({ $0 }).count { return width + spacing }\n")
            text = replaced(text, "let advance = run.advance + 2 * gap",
                            "let advance = run.advance + (style == .script || style == .scriptOfScript ? 0 : 2 * gap)")
            text = replaced(text, "for character in atom.nucleus {", "for word in words(atom.nucleus, font.typeface) {")
            text = replaced(text, "text: String(character),", "text: word,")
            text = replaced(text, "if let glyph = displays[start...].first as? MTGlyphDisplay {",
                            "if let base = displays[start...].first, !(base is MTCTLineDisplay) {")
            text = replaced(text, "glyph.ascent - scriptFont", "base.ascent - scriptFont")
            text = replaced(text, "glyph.descent + scriptFont", "base.descent + scriptFont")
            text = replaced(text, "if upper != nil {", "if upper != nil, let glyph = base as? MTGlyphDisplay {")
            text = replaced(text, "first.ascent = ascent",
                            "if first is MTRadicalDisplay || first is MTBoxDisplay { return width + spacing }\n        first.ascent = ascent")
        names.append(path.rpartition("/")[2])
        (folder / names[-1]).write_text(text, encoding="utf-8")
    for name in resources:
        (folder / name).write_bytes(original(module + "Resources/" + name, revision))
    parts = horizontal_parts((folder / "latinmodern-math.otf").read_bytes())
    assembly = ",\n".join(f"        {glyph}: {rows}" for glyph, rows in parts.items())
    (folder / "MTFontMathTable.swift").open("a", encoding="utf-8").write(f'''

extension MTFont {{
    private static let formulaParts: [UInt16: [[UInt16]]] = [
{assembly}
    ]

    func formulaHorizontalParts(_ glyph: UInt16) -> [GlyphPart] {{
        (Self.formulaParts[glyph] ?? []).map {{
            GlyphPart(glyph: $0[0], fullAdvance: CGFloat($0[3]) * fontSize / unitsPerEm,
                      startConnectorLength: CGFloat($0[1]) * fontSize / unitsPerEm,
                      endConnectorLength: CGFloat($0[2]) * fontSize / unitsPerEm, isExtender: $0[4] != 0)
        }}
    }}
}}
''')
    (folder / "main.swift").write_text(reference, encoding="utf-8")
    program = out / ("reference" + suffix)
    subprocess.run(["swiftc", "-O", "-wmo", "-suppress-warnings", "-o", str(program), *names], cwd=folder, check=True)
    return program


def build_rust(out):
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "-j", "4"], cwd=crate, env=env, check=True)
    return out / "target/release/examples" / ("compare" + suffix)


def write_cases(path, cases):
    path.write_bytes(b"".join(struct.pack("<I", len(case)) + case for case in cases))


def read_cases(path, count=None):
    data, cases, at = path.read_bytes(), [], 0
    while at < len(data):
        if len(data) - at < 4:
            raise SystemExit(f"{path}: incomplete length at byte {at}")
        end = at + 4 + struct.unpack_from("<I", data, at)[0]
        if end > len(data):
            raise SystemExit(f"{path}: incomplete case at byte {at}")
        cases.append(data[at + 4:end])
        at = end
    if count is not None and len(cases) != count:
        raise SystemExit(f"{path}: expected {count} cases, got {len(cases)}")
    return cases


def answer(program, mode, cases):
    answers = cases.with_suffix("." + program.stem + "." + mode)
    answers.write_bytes(b"")
    start = time.perf_counter()
    subprocess.run([str(program), mode, str(cases), str(answers), str(program.parent / "swift")], check=True)
    return answers, time.perf_counter() - start


def numbers(path, count):
    data = path.read_bytes()
    if len(data) != 8 * count:
        raise SystemExit(f"{path}: expected {count} 64-bit values ({8 * count} bytes), got {len(data)} bytes")
    return struct.unpack(f"<{count}Q", data)


def has_letters_outside_ascii(case):
    return any(byte >= 0x80 for byte in case)


def compare(swift, rust, part, path, is_same_unicode):
    cases = read_cases(path)
    (expected, swift_time), (found, rust_time) = (answer(program, part + "hash", path) for program in (swift, rust))
    expected, found = numbers(expected, len(cases)), numbers(found, len(cases))
    different = [case for case, left, right in zip(cases, expected, found) if left != right]
    def changed(case):
        return added.search(case) or (part == "layout-" and re.search(rb":\s*=|=\s*:|\\pmod(?![A-Za-z])", case))

    newer = [case for case in different if changed(case)]
    different = [case for case in different if not changed(case)]
    if different:
        short = path.with_name("refused.bin")
        write_cases(short, different)
        dumps = read_cases(answer(swift, "dump", short)[0], len(different))
        refused = [case for case, dump in zip(different, dumps) if b"Unsupported \\not" in dump]
        newer += refused
        different = [case for case in different if case not in refused]
    older = [] if is_same_unicode else [case for case in different if has_letters_outside_ascii(case)]
    faults = [case for case in different if case not in older]
    name = part + path.stem
    print(f"{name}: {len(cases)} formulas, {len(faults)} different, Swift {swift_time:.1f} s, Rust {rust_time:.1f} s")
    if newer:
        print(f"{name}: {len(newer)} more use newer commands or spacing rules")
    if older:
        print(f"{name}: {len(older)} more differ in letters whose Unicode data is older in this Swift")
    if faults:
        short = path.with_name("different.bin")
        samples = sorted(faults, key=len)[:10]
        write_cases(short, samples)
        answers = [read_cases(answer(program, part + "dump", short)[0], len(samples)) for program in (swift, rust)]
        for case, left, right in zip(samples, *answers):
            print(f"formula {case[:300]!r}\n  Swift {left[:600]!r}\n  Rust  {right[:600]!r}")
    return len(faults)


def short_formulas():
    lines = (crate / "tests/formulas.txt").read_text(encoding="utf-8").splitlines()
    return [line.replace("\\\\", "\\").encode() for line in lines if line.replace("\\\\", "").count("\\") == 0]


def recording(swift, part, path, samples):
    name = "layout" if part else "reading"
    count = len(read_cases(path))
    fingerprints = numbers(answer(swift, part + "hash", path)[0], count)
    hashes = b"".join(struct.pack("<I", value & 0xFFFFFFFF) for value in fingerprints)
    short = path.with_name("samples.bin")
    write_cases(short, samples)
    answers = read_cases(answer(swift, part + "dump", short)[0], len(samples))
    text = b"".join(formula + b"\n" + result + b"\n" for formula, result in zip(samples, answers))
    return {crate / f"tests/{name}.hashes": hashes, crate / f"tests/{name}.txt": text}


def print_times(swift, rust, out):
    path = out / "timed.bin"
    cases = [formula.encode() for _, formula in timed] + [formula.encode() for formula in message]
    write_cases(path, cases)
    for title, mode in (("reading", "time"), ("reading and layout", "layout-time")):
        left, right = (numbers(answer(program, mode, path)[0], len(cases)) for program in (swift, rust))
        rows = [(name, left[index], right[index]) for index, (name, _) in enumerate(timed)]
        rows.append(("message with 100 formulas", 5 * sum(left[len(timed):]), 5 * sum(right[len(timed):])))
        for name, before, after in rows:
            speed = f"Swift {before / 1000:.1f} us, Rust {after / 1000:.2f} us, {before / after:.0f} times faster"
            print(f"{title}, {name}: {speed}")


def main():
    parser = argparse.ArgumentParser(description="Compare the Swift reader and layout of formulas with the Rust ones")
    parser.add_argument("out", type=Path, help="folder for the programs and the cases")
    parser.add_argument("--revision", help="another commit that still has the Swift module")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=100_000, help="number of random formulas")
    parser.add_argument("--time", action="store_true", help="measure both")
    parser.add_argument("--record", action="store_true", help="write the answers of Swift into the tests")
    arguments = parser.parse_args()
    sys.stdout.reconfigure(line_buffering=True)
    out = arguments.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift, rust = build_swift(out, arguments.revision), build_rust(out)
    paths = {name: out / (name + ".bin") for name in ("recorded", "laid-out", "random", "empty")}
    for name in ("recorded", "laid-out"):
        subprocess.run([str(rust), name, str(paths[name])], check=True)
    subprocess.run([str(rust), "random", str(arguments.seed), str(arguments.count), str(paths["random"])], check=True)
    if arguments.record:
        files = recording(swift, "", paths["recorded"], short_formulas())
        files.update(recording(swift, "layout-", paths["laid-out"], [formula.encode() for formula in sampled]))
        for path, data in files.items():
            path.write_bytes(data)
        return
    write_cases(paths["empty"], [])
    version = numbers(answer(swift, "unicode", paths["empty"])[0], 1)[0]
    print(f"Unicode of this Swift: {version / 100:.1f}, of the crate: {unicode_version / 100:.1f}")
    parts = [("", "recorded"), ("", "random"), ("layout-", "laid-out"), ("layout-", "random")]
    faults = sum(compare(swift, rust, part, paths[name], version == unicode_version) for part, name in parts)
    if arguments.time:
        print_times(swift, rust, out)
    raise SystemExit(1 if faults else 0)


if __name__ == "__main__":
    main()
