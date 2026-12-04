import Cocoa
import ChatModeTypes
import Postbox
import TGUIKit

final class ChatLoomDrawnActivityTrack {
    typealias Keyframes = ChatLoomDrawnCard.Keyframes

    struct Glyph {
        let id: Int
        var text: String
        var layout: TextViewLayout
        var x: CGFloat
        var leaving: Bool
        var since: Double
        var delay: Double

        var end: Double { since + delay + ChatLoomDrawnActivityKeys.rollMotion }
    }

    static let settleDuration: Double = 0.2
    private static let lifetime: Double = 300
    private static var tracks: [MessageId: ChatLoomDrawnActivityTrack] = [:]

    var lastBuild: Double = 0
    var seen = false
    var present: Set<String> = []
    var motions: [String: Keyframes] = [:]
    var expanded = false
    var headline = ""
    var state: ChatCustomActivity.State?
    var actionSymbol: String?
    var toggleExpanded: Bool?
    var running = false
    var banging = false
    var glyphs: [Glyph] = []
    var nextGlyph = 0
    var flowStart: Double?
    var flowText = ""
    var flowRect: CGRect = .zero
    var resolveStart: Double?
    var settleUntil: Double?

    static func track(_ id: MessageId, now: Double) -> ChatLoomDrawnActivityTrack {
        if tracks.count > 64 {
            tracks = tracks.filter { now - $0.value.lastBuild < lifetime }
        }
        if let track = tracks[id] { return track }
        let track = ChatLoomDrawnActivityTrack()
        tracks[id] = track
        return track
    }

    func roll(_ layouts: [TextViewLayout], offsets: [CGFloat]?, animated: Bool, now: Double) {
        glyphs.removeAll { $0.leaving && $0.end + 0.05 <= now }
        let segments = layouts.map { $0.attributedString.string }
        let live = glyphs.filter { !$0.leaving }
        let old = live.map(\.text)
        var prefix = 0
        while prefix < min(old.count, segments.count), old[prefix] == segments[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(old.count, segments.count) - prefix, old[old.count - 1 - suffix] == segments[segments.count - 1 - suffix] {
            suffix += 1
        }
        var kept: [Int: Glyph] = [:]
        var removed: [Glyph] = []
        for (index, glyph) in live.enumerated() {
            if index < prefix {
                kept[index] = glyph
            } else if index >= old.count - suffix {
                kept[index - old.count + segments.count] = glyph
            } else {
                removed.append(glyph)
            }
        }
        var next = glyphs.filter { $0.leaving }
        let outFirstX = removed.map { $0.x + $0.layout.layoutSize.width / 2 }.min()
        for var glyph in removed where animated {
            glyph.leaving = true
            glyph.since = now
            glyph.delay = Double(max(0, glyph.x + glyph.layout.layoutSize.width / 2 - (outFirstX ?? glyph.x))) * ChatLoomDrawnActivityKeys.rollDelayPerPoint
            next.append(glyph)
        }
        let origins = ChatLoomDrawnActivityGeometry.counterOrigins(offsets: offsets, advances: layouts.map { $0.attributedString.string == " " ? 4 : $0.layoutSize.width })
        var inFirstX: CGFloat?
        for (index, layout) in layouts.enumerated() {
            let origin = origins[index]
            if var glyph = kept[index] {
                glyph.text = segments[index]
                glyph.layout = layout
                glyph.x = origin
                next.append(glyph)
                continue
            }
            nextGlyph += 1
            var delay: Double = 0
            if animated {
                let firstX = inFirstX ?? origin
                inFirstX = firstX
                delay = Double(max(0, origin - firstX)) * ChatLoomDrawnActivityKeys.rollDelayPerPoint
            }
            next.append(Glyph(id: nextGlyph, text: segments[index], layout: layout, x: origin, leaving: false, since: animated ? now : 0, delay: delay))
        }
        glyphs = next
    }

    var rollEnd: Double? {
        glyphs.filter { $0.since > 0 }.map(\.end).max()
    }
}

enum ChatLoomDrawnActivityGlyphs {
    typealias Layer = ChatLoomDrawnCard.Layer
    typealias Keys = ChatLoomDrawnActivityKeys

    private static var cache: [String: TextViewLayout] = [:]

    static func layout(_ string: String, font: NSFont, color: NSColor) -> TextViewLayout {
        let key = "\(font.fontName)|\(font.pointSize)|\(ChatLoomTextBubble.color(color))|\(string)"
        if let current = cache[key] { return current }
        if cache.count > 512 { cache.removeAll() }
        let layout = TextViewLayout(.initialize(string: string, color: color, font: font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        cache[key] = layout
        return layout
    }

    static func width(_ string: String, font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font])), nil, nil, nil))
    }

    static func flow(text headline: String, rect: CGRect, font: NSFont, color: NSColor, start: Double?, resolve: Double?) -> [Layer] {
        var text = headline
        var dotted = false
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            dotted = true
            break
        }
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let ellipsisWidth = width("…", font: font)
        let total = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
        let limit = rect.width > 0 && total > rect.width ? rect.width - ellipsisWidth : .greatestFiniteMagnitude
        var glyphs: [(character: String, x: CGFloat, width: CGFloat, space: Bool)] = []
        var truncated = false
        var offset = text.startIndex
        for character in text {
            let next = text.index(after: offset)
            let lower = text.utf16.distance(from: text.startIndex, to: offset)
            let upper = text.utf16.distance(from: text.startIndex, to: next)
            let x = CTLineGetOffsetForStringIndex(full, lower, nil)
            let end = CTLineGetOffsetForStringIndex(full, upper, nil)
            if end > limit {
                truncated = true
                break
            }
            glyphs.append((String(character), x, max(0, end - x), character.isWhitespace))
            offset = next
        }
        let baseline = ChatLoomDrawnActivityGeometry.flowBaseline(height: rect.height, ascender: font.ascender, descender: font.descender)
        func place(_ layout: TextViewLayout, x: CGFloat) -> CGPoint {
            let line = layout.lines.first
            return CGPoint(x: rect.minX + x - (line?.frame.minX ?? 0), y: rect.minY + baseline - (line?.frame.minY ?? 0))
        }
        let symbols = ChatDictationTextEffect.symbols
        let count = glyphs.count
        var layers: [Layer] = []
        for (index, glyph) in glyphs.enumerated() where !glyph.space {
            let real = layout(glyph.character, font: font, color: color)
            guard !real.lines.isEmpty else { continue }
            guard let start else {
                layers.append(.text(real, place(real, x: glyph.x)))
                continue
            }
            var keys = Keys.wave(index: index, count: count, symbol: false, since: start)
            if let resolve {
                keys = Keys.resolveMask(keys, index: index, count: count, since: resolve)
            }
            layers.append(.animated(.text(real, place(real, x: glyph.x)), keys))
            guard !symbols.isEmpty else { continue }
            let symbol = layout(symbols[Keys.symbolIndex(index, count: count, symbols: symbols.count)], font: font, color: color)
            guard !symbol.lines.isEmpty else { continue }
            let symbolX = glyph.x + (glyph.width - width(symbol.attributedString.string, font: font)) / 2
            layers.append(.animated(.text(symbol, place(symbol, x: symbolX)), Keys.wave(index: index, count: count, symbol: true, since: start)))
            if let resolve {
                let scramble = layout(symbols[abs(index &* 31) % symbols.count], font: font, color: color)
                if !scramble.lines.isEmpty {
                    let scrambleX = glyph.x + (glyph.width - width(scramble.attributedString.string, font: font)) / 2
                    layers.append(.animated(.text(scramble, place(scramble, x: scrambleX)), Keys.resolveSymbol(index: index, count: count, since: resolve)))
                }
            }
        }
        if let last = glyphs.last {
            if truncated {
                let ellipsis = layout("…", font: font, color: color)
                if !ellipsis.lines.isEmpty {
                    let point = place(ellipsis, x: last.x + last.width)
                    layers.append(start != nil ? Layer.animated(.text(ellipsis, point), Keys.constant(Keys.baseAlpha)) : Layer.text(ellipsis, point))
                }
            } else if dotted {
                let dot = layout(".", font: font, color: color)
                let dotWidth = width(".", font: font)
                if !dot.lines.isEmpty {
                    for index in 0 ..< 3 {
                        let point = place(dot, x: last.x + last.width + CGFloat(index) * dotWidth)
                        layers.append(start.map { Layer.animated(.text(dot, point), Keys.dot(index, since: $0)) } ?? Layer.text(dot, point))
                    }
                }
            }
        }
        return layers
    }
}
