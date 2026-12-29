import Foundation
import PlatformServices
import TelegramRust

struct EmojiReply {
    let bytes: [UInt8]
    var offset = 0
    var remaining: Int { bytes.count - offset }

    mutating func word() -> Int? {
        guard remaining >= 4 else { return nil }
        defer { offset += 4 }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
    }

    mutating func text() -> String? {
        guard let length = word(), length <= remaining else { return nil }
        defer { offset += length }
        return String(decoding: bytes[offset ..< offset + length], as: UTF8.self)
    }
}

public struct EmojiFontInventory {
    public let sequences: [String: String]

    public init(sequences: [String: String]) {
        self.sequences = sequences
    }

    private static let zwj = Unicode.Scalar(0x200D)!
    private static let vs16 = Unicode.Scalar(0xFE0F)!
    private static let tones: [Unicode.Scalar] = (0x1F3FB ... 0x1F3FF).map { Unicode.Scalar($0)! }

    static func load(canonical: [String: String], panelOnly: Bool) -> EmojiFontInventory {
        let checker = GlyphChecker()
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

        var packed: [UInt8] = []
        packed.reserveCapacity(checker.font.glyphCount * 20)
        for glyph in 0 ..< checker.font.glyphCount {
            if let name = checker.font.glyphName(UInt16(glyph)) {
                appendText(name, to: &packed)
            }
        }
        for value in sequences(fromPacked: packed, skipSkinTones: skipSkinTones) {
            consider(value)
        }
        for value in structuralCandidates(includeSkinTones: !skipSkinTones) {
            consider(value)
        }
        return EmojiFontInventory(sequences: result)
    }

    static func appendText(_ name: String, to output: inout [UInt8]) {
        let utf8 = name.utf8
        let length = UInt32(clamping: utf8.count)
        output.append(UInt8(truncatingIfNeeded: length))
        output.append(UInt8(truncatingIfNeeded: length >> 8))
        output.append(UInt8(truncatingIfNeeded: length >> 16))
        output.append(UInt8(truncatingIfNeeded: length >> 24))
        output.append(contentsOf: utf8)
    }

    private static func sequences(fromPacked input: [UInt8], skipSkinTones: Bool) -> [String] {
        guard !input.isEmpty, let bytes = telegram_emoji_glyphs_sequences(skipSkinTones ? 1 : 0, input, input.count).bytes else {
            return []
        }
        var result: [String] = []
        var reply = EmojiReply(bytes: bytes)
        while let value = reply.text() { result.append(value) }
        return result
    }

    static func sequence(forGlyphName name: String, skipSkinTones: Bool) -> String? {
        var packed: [UInt8] = []
        appendText(name, to: &packed)
        return sequences(fromPacked: packed, skipSkinTones: skipSkinTones).first
    }

    private static func build(_ scalars: [Unicode.Scalar], toneFirst: Int = 0, toneLast: Int = 0) -> String {
        var out = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if index > 0 {
                out.append(zwj)
            }
            out.append(scalar)
            let tone = index == 0 ? toneFirst : (index == scalars.count - 1 ? toneLast : 0)
            if tone > 0 {
                out.append(tones[tone - 1])
            } else if scalar.value == 0x2764 {
                out.append(vs16)
            }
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
    let font = Platform.current.fonts.typeface(named: "AppleColorEmoji", size: 20)
    private var isComponentByGlyph: [UInt16: Bool] = [:]

    func isSingleGlyph(_ value: String) -> Bool {
        let runs = font.runs(in: value), glyphs = runs.flatMap(\.glyphs)
        guard (1 ... 4).contains(glyphs.count), !glyphs.contains(0), runs.allSatisfy({ $0.font == "AppleColorEmoji" }) else { return false }
        return glyphs.count == 1 || glyphs.allSatisfy { glyph in
            if let isComponent = isComponentByGlyph[glyph] { return isComponent }
            guard let name = font.glyphName(glyph) else { return false }
            let isComponent = name.hasPrefix("silhouette.") || name.hasSuffix(".L") || name.hasSuffix(".R") || name.hasSuffix(".RA")
            isComponentByGlyph[glyph] = isComponent
            return isComponent
        }
    }
}
