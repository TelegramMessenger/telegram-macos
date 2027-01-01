import Foundation
import PlatformServices
import TelegramRust

public struct EmojiFontInventory {
    public let sequences: [String]

    public init(sequences: [String]) {
        self.sequences = sequences
    }

    static func load(_ ordering: EmojiOrdering, panelOnly: Bool) -> EmojiFontInventory {
        let checker = GlyphChecker()
        var input = ordering.wire
        input.reserveCapacity(input.count + checker.font.glyphCount * 20)
        for glyph in 0 ..< checker.font.glyphCount {
            if let name = checker.font.glyphName(UInt16(glyph)) {
                input.append(counted: name.utf8)
            }
        }
        var reply = TelegramRustReader(telegram_emoji_glyphs_sequences(panelOnly ? 1 : 0, input, input.count).bytes ?? [])
        var result: [String] = []
        result.reserveCapacity(3800)
        while let count = reply.items(of: 4) {
            let spellings = (0 ..< count).compactMap { _ in reply.string() }
            if let spelling = spellings.first(where: checker.isSingleGlyph) {
                result.append(spelling)
            }
        }
        return EmojiFontInventory(sequences: result)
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
