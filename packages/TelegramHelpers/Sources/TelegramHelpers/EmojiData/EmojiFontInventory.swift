import Foundation
import CoreText

public struct EmojiFontInventory {
    public let sequences: [String: String]

    public init(sequences: [String: String]) {
        self.sequences = sequences
    }

    private static let zwj = Unicode.Scalar(0x200D)!
    private static let vs16 = Unicode.Scalar(0xFE0F)!
    private static let tones: [Unicode.Scalar] = (0x1F3FB ... 0x1F3FF).map { Unicode.Scalar($0)! }

    static func load(canonical: [String: String], panelOnly: Bool) -> EmojiFontInventory {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        let checker = GlyphChecker(font: font)
        var result: [String: String] = [:]
        result.reserveCapacity(panelOnly ? max(canonical.count, 1800) : 3800)
        let skipSkinTones = panelOnly && !canonical.keys.contains { !EmojiPanel.isPanelCandidate($0) }

        func consider(_ value: String) {
            let key = EmojiOrdering.key(value)
            guard result[key] == nil else {
                return
            }
            let ordered = canonical[key]
            if panelOnly && ordered == nil && !EmojiPanel.isPanelCandidate(value) {
                return
            }
            let preferred = ordered ?? value
            if checker.isSingleGlyph(preferred) {
                result[key] = preferred
            } else if preferred != value, checker.isSingleGlyph(value) {
                result[key] = value
            }
        }

        let count = CTFontGetGlyphCount(font)
        for glyph in 0 ..< count {
            guard let name = CTFontCopyNameForGlyph(font, CGGlyph(glyph)) as String?, let value = sequence(forGlyphName: name, skipSkinTones: skipSkinTones) else {
                continue
            }
            consider(value)
        }
        for value in structuralCandidates(includeSkinTones: !skipSkinTones) {
            consider(value)
        }
        return EmojiFontInventory(sequences: result)
    }

    static func scalar(_ part: Substring) -> Unicode.Scalar? {
        let utf8 = part.utf8
        let length = utf8.count
        guard length >= 5, length <= 7 else {
            return nil
        }
        var iterator = utf8.makeIterator()
        guard iterator.next() == UInt8(ascii: "u") else {
            return nil
        }
        var value: UInt32 = 0
        while let byte = iterator.next() {
            let digit: UInt32
            if byte >= 48 && byte <= 57 {
                digit = UInt32(byte - 48)
            } else if byte >= 65 && byte <= 70 {
                digit = UInt32(byte - 55)
            } else if byte >= 97 && byte <= 102 {
                digit = UInt32(byte - 87)
            } else {
                return nil
            }
            value = (value << 4) | digit
        }
        return Unicode.Scalar(value)
    }

    static func sequence(forGlyphName name: String, skipSkinTones: Bool) -> String? {
        let utf8 = name.utf8
        guard utf8.first == UInt8(ascii: "u") else { return nil }
        let separator = utf8.firstIndex(of: UInt8(ascii: "."))
        let headEnd = separator ?? utf8.endIndex
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(4)
        var partStart = utf8.startIndex
        while partStart < headEnd {
            let nextUnderscore = utf8[partStart..<headEnd].firstIndex(of: UInt8(ascii: "_")) ?? headEnd
            guard let value = scalar(name[partStart..<nextUnderscore]) else { return nil }
            scalars.append(value)
            if nextUnderscore == headEnd {
                break
            }
            partStart = utf8.index(after: nextUnderscore)
            if partStart == headEnd {
                return nil
            }
        }
        guard !scalars.isEmpty else { return nil }
        var toneFirst: Int?
        var toneLast: Int?
        var suffixes: [Unicode.Scalar] = []
        if let separator = separator {
            var index = 0
            var modStart = utf8.index(after: separator)
            while true {
                let nextDot = utf8[modStart..<utf8.endIndex].firstIndex(of: UInt8(ascii: "."))
                let modEnd = nextDot ?? utf8.endIndex
                let part = name[modStart..<modEnd]
                let partUtf8 = part.utf8
                if index == 0, !partUtf8.isEmpty, partUtf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) {
                    let digitCount = partUtf8.count
                    if digitCount == 1 {
                        let d0 = Int(partUtf8[partUtf8.startIndex] - 48)
                        guard d0 <= 5 else { return nil }
                        toneFirst = d0
                    } else if digitCount == 2, scalars.count > 1 {
                        let d0 = Int(partUtf8[partUtf8.startIndex] - 48)
                        let d1 = Int(partUtf8[partUtf8.index(after: partUtf8.startIndex)] - 48)
                        guard d0 <= 6, d1 <= 6 else { return nil }
                        toneFirst = d0 % 6
                        toneLast = d1 % 6
                    } else {
                        return nil
                    }
                    if skipSkinTones && ((toneFirst ?? 0) > 0 || (toneLast ?? 0) > 0) {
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
                guard let dot = nextDot else { break }
                modStart = utf8.index(after: dot)
                index += 1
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

    static func structuralCandidates(includeSkinTones: Bool = true) -> [String] {
        let person = Unicode.Scalar(0x1F9D1)!
        let man = Unicode.Scalar(0x1F468)!
        let woman = Unicode.Scalar(0x1F469)!
        let boy = Unicode.Scalar(0x1F466)!
        let girl = Unicode.Scalar(0x1F467)!
        let child = Unicode.Scalar(0x1F9D2)!
        let heart = Unicode.Scalar(0x2764)!
        let kiss = Unicode.Scalar(0x1F48B)!
        let pairs: [(Unicode.Scalar, Unicode.Scalar)] = [(person, person), (woman, man), (man, man), (woman, woman)]
        let tonePairs: [(Int, Int)] = includeSkinTones ? ([(0, 0)] + (1 ... 5).flatMap { a in (1 ... 5).map { b in (a, b) } }) : [(0, 0)]
        var result: [String] = []
        result.reserveCapacity(includeSkinTones ? 310 : 60)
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
        if includeSkinTones {
            let rightHand = Unicode.Scalar(0x1FAF1)!
            let leftHand = Unicode.Scalar(0x1FAF2)!
            for (a, b) in tonePairs where a != b {
                result.append(build([rightHand, leftHand], toneFirst: a, toneLast: b))
            }
        }
        return result
    }
}

final class GlyphChecker {
    private let font: CTFont
    private let fontName: String
    private let fontAttributeKey: NSString
    private let fontAttributes: CFDictionary
    private var isComponentByGlyph: [CGGlyph: Bool] = [:]

    init(font: CTFont) {
        self.font = font
        self.fontName = CTFontCopyPostScriptName(font) as String
        self.fontAttributeKey = kCTFontAttributeName as NSString
        self.fontAttributes = [kCTFontAttributeName as String: font] as CFDictionary
    }

    func isSingleGlyph(_ value: String) -> Bool {
        guard let attributed = CFAttributedStringCreate(nil, value as CFString, self.fontAttributes) else {
            return false
        }
        let line = CTLineCreateWithAttributedString(attributed)
        guard (1 ... 4).contains(CTLineGetGlyphCount(line)), let runs = CTLineGetGlyphRuns(line) as? [CTRun], !runs.isEmpty else {
            return false
        }
        var glyphs: [CGGlyph] = []
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let runFont = attributes[self.fontAttributeKey] else {
                return false
            }
            if !CFEqual(runFont as CFTypeRef, self.font), CTFontCopyPostScriptName(runFont as! CTFont) as String != self.fontName {
                return false
            }
            var buffer = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &buffer)
            if glyphs.isEmpty {
                glyphs = buffer
            } else {
                glyphs.append(contentsOf: buffer)
            }
        }
        guard !glyphs.isEmpty, !glyphs.contains(0) else {
            return false
        }
        if glyphs.count == 1 {
            return true
        }
        return glyphs.allSatisfy { glyph in
            if let isComponent = isComponentByGlyph[glyph] {
                return isComponent
            }
            guard let name = CTFontCopyNameForGlyph(self.font, glyph) as String? else {
                return false
            }
            let isComponent = name.hasPrefix("silhouette.") || name.hasSuffix(".L") || name.hasSuffix(".R") || name.hasSuffix(".RA")
            isComponentByGlyph[glyph] = isComponent
            return isComponent
        }
    }
}
