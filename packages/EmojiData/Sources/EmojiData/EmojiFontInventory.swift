import Foundation
import CoreText

public struct EmojiFontInventory {
    public let sequences: [String: String]

    public init(sequences: [String: String]) {
        self.sequences = sequences
    }

    public func contains(_ value: String) -> Bool {
        return self.sequences[EmojiOrdering.key(value)] != nil
    }

    private static let zwj = Unicode.Scalar(0x200D)!
    private static let vs16 = Unicode.Scalar(0xFE0F)!
    private static let tones: [Unicode.Scalar] = (0x1F3FB ... 0x1F3FF).map { Unicode.Scalar($0)! }

    public static func load(canonical: [String: String] = [:]) -> EmojiFontInventory {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        let checker = GlyphChecker(font: font)
        var result: [String: String] = [:]

        func consider(_ value: String) {
            let key = EmojiOrdering.key(value)
            guard result[key] == nil else {
                return
            }
            let preferred = canonical[key] ?? value
            if checker.isSingleGlyph(preferred) {
                result[key] = preferred
            } else if preferred != value, checker.isSingleGlyph(value) {
                result[key] = value
            }
        }

        let count = CTFontGetGlyphCount(font)
        for glyph in 0 ..< count {
            guard let name = CTFontCopyNameForGlyph(font, CGGlyph(glyph)) as String?, let value = sequence(forGlyphName: name) else {
                continue
            }
            consider(value)
        }
        for value in structuralCandidates() {
            consider(value)
        }
        return EmojiFontInventory(sequences: result)
    }

    static func scalar(_ part: Substring) -> Unicode.Scalar? {
        guard part.hasPrefix("u"), part.count >= 5, part.count <= 7, let value = UInt32(part.dropFirst(), radix: 16) else {
            return nil
        }
        return Unicode.Scalar(value)
    }

    public static func sequence(forGlyphName name: String) -> String? {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard let head = parts.first, head.hasPrefix("u") else {
            return nil
        }
        let components = head.split(separator: "_").map(scalar)
        guard !components.isEmpty, components.allSatisfy({ $0 != nil }) else {
            return nil
        }
        let scalars = components.map { $0! }
        var toneFirst: Int?
        var toneLast: Int?
        var suffixes: [Unicode.Scalar] = []
        for (index, part) in parts.dropFirst().enumerated() {
            if index == 0, part.allSatisfy({ $0.isNumber }) {
                let digits = part.compactMap { Int(String($0)) }
                if digits.count == 1, digits[0] <= 5 {
                    toneFirst = digits[0]
                } else if digits.count == 2, digits.allSatisfy({ $0 <= 6 }), scalars.count > 1 {
                    toneFirst = digits[0] % 6
                    toneLast = digits[1] % 6
                } else {
                    return nil
                }
            } else if part == "M" {
                suffixes.append(Unicode.Scalar(0x2642)!)
            } else if part == "W" {
                suffixes.append(Unicode.Scalar(0x2640)!)
            } else if part == "u27A1" {
                suffixes.append(Unicode.Scalar(0x27A1)!)
            } else {
                return nil
            }
        }
        if scalars.count == 1 {
            let value = scalars[0].value
            if value < 0x80 || value == 0x20E3 || (0x1F1E6 ... 0x1F1FF).contains(value) || (0x1F3FB ... 0x1F3FF).contains(value) || (0xE0020 ... 0xE007F).contains(value) || (0x1F9B0 ... 0x1F9B3).contains(value) {
                return nil
            }
        }
        return build(scalars, toneFirst: toneFirst, toneLast: toneLast, suffixes: suffixes)
    }

    static func needsPresentationSelector(_ scalar: Unicode.Scalar) -> Bool {
        if #available(macOS 10.15, *) {
            return !scalar.properties.isEmojiPresentation
        }
        return scalar.value < 0x1F000
    }

    static func build(_ scalars: [Unicode.Scalar], toneFirst: Int? = nil, toneLast: Int? = nil, suffixes: [Unicode.Scalar] = []) -> String {
        var out = String.UnicodeScalarView()
        let isFlag = scalars.allSatisfy { (0x1F1E6 ... 0x1F1FF).contains($0.value) }
        let isTagSequence = scalars.count > 1 && scalars.dropFirst().allSatisfy { (0xE0020 ... 0xE007F).contains($0.value) }
        let isKeycap = scalars.count == 2 && scalars[1].value == 0x20E3
        if isFlag || isTagSequence {
            out.append(contentsOf: scalars)
            return String(out)
        }
        if isKeycap {
            out.append(scalars[0])
            out.append(vs16)
            out.append(scalars[1])
            return String(out)
        }
        for (index, scalar) in scalars.enumerated() {
            if index > 0 {
                out.append(zwj)
            }
            out.append(scalar)
            let tone: Int?
            if index == 0 {
                tone = toneFirst
            } else if index == scalars.count - 1 {
                tone = toneLast
            } else {
                tone = nil
            }
            if let tone = tone, tone > 0 {
                out.append(tones[tone - 1])
            } else if needsPresentationSelector(scalar) {
                out.append(vs16)
            }
        }
        for suffix in suffixes {
            out.append(zwj)
            out.append(suffix)
            out.append(vs16)
        }
        return String(out)
    }

    static func structuralCandidates() -> [String] {
        let person = Unicode.Scalar(0x1F9D1)!
        let man = Unicode.Scalar(0x1F468)!
        let woman = Unicode.Scalar(0x1F469)!
        let boy = Unicode.Scalar(0x1F466)!
        let girl = Unicode.Scalar(0x1F467)!
        let child = Unicode.Scalar(0x1F9D2)!
        let heart = Unicode.Scalar(0x2764)!
        let kiss = Unicode.Scalar(0x1F48B)!
        let pairs: [(Unicode.Scalar, Unicode.Scalar)] = [(person, person), (woman, man), (man, man), (woman, woman)]
        let tonePairs: [(Int, Int)] = [(0, 0)] + (1 ... 5).flatMap { a in (1 ... 5).map { b in (a, b) } }
        var result: [String] = []
        for (first, second) in pairs {
            for (a, b) in tonePairs {
                result.append(build([first, heart, second], toneFirst: a, toneLast: b))
                result.append(build([first, heart, kiss, second], toneFirst: a, toneLast: b))
            }
        }
        let handshake = Unicode.Scalar(0x1F91D)!
        for (a, b) in tonePairs {
            result.append(build([person, handshake, person], toneFirst: a, toneLast: b))
        }
        let adults: [[Unicode.Scalar]] = [[man], [woman], [man, woman], [man, man], [woman, woman], [person], [person, person]]
        let children: [[Unicode.Scalar]] = [[boy], [girl], [girl, boy], [boy, boy], [girl, girl], [child], [child, child]]
        for parents in adults {
            for kids in children {
                result.append(build(parents + kids))
            }
        }
        let rightHand = Unicode.Scalar(0x1FAF1)!
        let leftHand = Unicode.Scalar(0x1FAF2)!
        for (a, b) in tonePairs where a != b {
            result.append(build([rightHand, leftHand], toneFirst: a, toneLast: b))
        }
        return result
    }
}

final class GlyphChecker {
    private let font: CTFont
    private let fontName: String

    init(font: CTFont) {
        self.font = font
        self.fontName = CTFontCopyPostScriptName(font) as String
    }

    func isSingleGlyph(_ value: String) -> Bool {
        let attributed = NSAttributedString(string: value, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): self.font])
        let line = CTLineCreateWithAttributedString(attributed)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], !runs.isEmpty else {
            return false
        }
        var glyphs: [CGGlyph] = []
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let runFont = attributes[kCTFontAttributeName as String], CTFontCopyPostScriptName(runFont as! CTFont) as String == self.fontName else {
                return false
            }
            var buffer = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &buffer)
            glyphs.append(contentsOf: buffer)
        }
        guard !glyphs.isEmpty, !glyphs.contains(0) else {
            return false
        }
        if glyphs.count == 1 {
            return true
        }
        guard glyphs.count <= 4 else {
            return false
        }
        return glyphs.allSatisfy { glyph in
            guard let name = CTFontCopyNameForGlyph(self.font, glyph) as String? else {
                return false
            }
            return name.hasPrefix("silhouette.") || name.hasSuffix(".L") || name.hasSuffix(".R") || name.hasSuffix(".RA")
        }
    }
}
