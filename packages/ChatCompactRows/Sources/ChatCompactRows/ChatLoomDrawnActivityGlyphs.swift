import LoomAppKit
import InlineStickerLayer
import LoomUI
import Cocoa
import ChatDrawnRows
import ChatModeTypes
import InputDataUI
import InputTextView
import LoomCore
import Postbox

final class ChatLoomDrawnActivityTrack {
    private static let motion = LoomDocumentEvaluator(id: "chat.activity.motion",
        document: try? LoomScreenSource.bundled(id: "chat.activity.motion", bundle: .module).bundledDocument(),
        libraries: .standard, trust: .app, memoizePureResults: 128)

    static func animation(_ name: String, _ arguments: Value...) -> Value? {
        motion.value(name, arguments, slot: "plan")
    }

    struct Glyph {
        let id: Int
        let text: String
        var layout: TelegramTextLayout
        let x: CGFloat
        let leaving: Bool
        let since: Double
        let delay: Double
    }

    static let settleDuration: Double = 0.2
    private static let lifetime: Double = 300
    private static var tracks: [MessageId: ChatLoomDrawnActivityTrack] = [:]
    private static let planner = (try? LoomScreenSource.bundled(id: "chat.activity.counter", bundle: .module).bundledDocument())
        .map { LoomRuntime(document: $0, trust: .app) }
    private static let previousGlyphShape = LoomShape.of(sorted: ["delay", "id", "leaving", "since", "source", "text", "width", "x"])
    private static let measuredGlyphShape = LoomShape.of(sorted: ["text", "width"])

    private struct Measurement: Equatable {
        let text: String
        let width: CGFloat
    }

    var lastBuild: Double = 0
    var seen = false
    var present: Set<String> = []
    var motions: [String: Value] = [:]
    var expanded = false
    var headline = ""
    var state: ChatCustomActivity.State?
    var actionSymbol: String?
    var toggleExpanded: Bool?
    var running = false
    var banging = false
    private(set) var glyphs: [Glyph] = []
    private var nextGlyph = 0
    private var reusableMeasurements: [Measurement]?
    private var reusableOffsets: [CGFloat]?
    private(set) var rollEnd: Double?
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

    func roll(_ layouts: [TelegramTextLayout], offsets: [CGFloat]?, animated: Bool, now: Double) {
        guard let planner = Self.planner else { return }
        let measurements = layouts.map { Measurement(text: $0.value.string, width: $0.layoutSize.width) }
        if reusableMeasurements == measurements, reusableOffsets == offsets {
            for (index, layout) in layouts.enumerated() { glyphs[index].layout = layout }
            return
        }
        let previous = glyphs.enumerated().map { index, glyph in
            Value.record(LoomRecord(shape: Self.previousGlyphShape, values: [
                .double(glyph.delay), .int(glyph.id), .bool(glyph.leaving), .double(glyph.since),
                .int(index), .string(glyph.text), .double(glyph.layout.layoutSize.width), .double(glyph.x)
            ]))
        }
        let current = measurements.map { measurement in
            Value.record(LoomRecord(shape: Self.measuredGlyphShape, values: [.string(measurement.text), .double(measurement.width)]))
        }
        guard planner.handle("roll", [.list(previous), .list(current), .list((offsets ?? []).map { .double($0) }),
                                      .int(nextGlyph), .bool(animated), .double(now)]),
              case let .record(plan)? = planner.value(of: "plan"), let output = plan["glyphs"]?.asList,
              let nextId = plan["nextId"]?.asInt else { return }
        let next = output.compactMap { value -> Glyph? in
            guard case let .record(glyph) = value, let id = glyph["id"]?.asInt, let x = glyph["x"]?.asDouble,
                  let since = glyph["since"]?.asDouble, let delay = glyph["delay"]?.asDouble else { return nil }
            let text: String
            let layout: TelegramTextLayout
            if let index = glyph["layout"]?.asInt, layouts.indices.contains(index) {
                layout = layouts[index]
                text = measurements[index].text
            } else if let index = glyph["source"]?.asInt, glyphs.indices.contains(index) {
                layout = glyphs[index].layout
                text = glyphs[index].text
            } else {
                return nil
            }
            return Glyph(id: id, text: text, layout: layout, x: x, leaving: glyph["leaving"]?.isTruthy == true, since: since, delay: delay)
        }
        guard next.count == output.count, next.count >= layouts.count else { return }
        glyphs = next
        nextGlyph = nextId
        rollEnd = plan["end"]?.asDouble
        reusableMeasurements = plan["reusable"]?.isTruthy == true && next.count == layouts.count ? measurements : nil
        reusableOffsets = offsets
    }
}

enum ChatLoomDrawnActivityGlyphs {
    typealias Layer = ChatLoomDrawnCard.Layer

    private static var cache: [String: TelegramTextLayout] = [:]

    static func layout(_ string: String, font: NSFont, color: NSColor) -> TelegramTextLayout {
        let key = "\(font.fontName)|\(font.pointSize)|\(ChatLoomTextBubble.color(color))|\(string)"
        if let current = cache[key] { return current }
        if cache.count > 512 { cache.removeAll() }
        let layout = TelegramTextLayout(LoomCoreTextBackend.Label(string, font: font, color: color), lineLimit: 1)
        cache[key] = layout
        return layout
    }

    static func width(_ string: String, font: NSFont) -> CGFloat {
        guard let line = ChatTextSpans(string, color: .clear, font: font).singleLine?.host.lines.first else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private static func headlineParts(_ headline: String) -> (text: String, dotted: Bool) {
        for suffix in ["…", "..."] where headline.hasSuffix(suffix) {
            return (String(headline.dropLast(suffix.count)), true)
        }
        return (headline, false)
    }

    static func naturalWidth(_ headline: String, font: NSFont) -> CGFloat {
        let (text, dotted) = headlineParts(headline)
        return ceil(width(text, font: font) + (dotted ? width(".", font: font) * 3 : 0))
    }

    static func flow(text headline: String, rect: CGRect, font: NSFont, color: NSColor, start: Double?, resolve: Double?) -> [Layer] {
        let (text, dotted) = headlineParts(headline)
        guard let full = ChatTextSpans(text, color: color, font: font).singleLine?.host.lines.first else { return [] }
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
        func place(_ label: TelegramTextLayout, x: CGFloat) -> CGPoint {
            let line = label.lines.first
            return CGPoint(x: rect.minX + x - (line?.frame.minX ?? 0), y: rect.minY + baseline - (line?.frame.minY ?? 0))
        }
        let symbols = ChatCompactRowsHooks.shared.scrambleSymbols
        let count = glyphs.count
        var layers: [Layer] = []
        for (index, glyph) in glyphs.enumerated() where !glyph.space {
            let real = layout(glyph.character, font: font, color: color)
            guard real.lineCount > 0 else { continue }
            guard let start else {
                layers.append(.text(real, place(real, x: glyph.x)))
                continue
            }
            guard case let .record(plan)? = ChatLoomDrawnActivityTrack.animation("glyph", .int(index), .int(count), .double(start),
                                                                                   resolve.map(Value.double) ?? .null, .int(symbols.count)),
                  let letter = plan["letter"] else {
                layers.append(.text(real, place(real, x: glyph.x)))
                continue
            }
            layers.append(.animated(.text(real, place(real, x: glyph.x)), letter))
            for (key, position) in [("symbol", "index"), ("scramble", "finalIndex")] {
                guard let keys = plan[key], keys != .null, let slot = plan[position]?.asInt, symbols.indices.contains(slot) else { continue }
                let symbol = layout(symbols[slot], font: font, color: color)
                guard symbol.lineCount > 0 else { continue }
                let x = glyph.x + (glyph.width - width(symbol.value.string, font: font)) / 2
                layers.append(.animated(.text(symbol, place(symbol, x: x)), keys))
            }
        }
        func dotLayer(_ label: TelegramTextLayout, x: CGFloat, index: Int) -> Layer {
            let text = Layer.text(label, place(label, x: x))
            guard let start, let keys = ChatLoomDrawnActivityTrack.animation("dots", .int(index), .double(index < 0 ? 0 : start)) else { return text }
            return .animated(text, keys)
        }
        if let last = glyphs.last {
            if truncated {
                let ellipsis = layout("…", font: font, color: color)
                if ellipsis.lineCount > 0 {
                    layers.append(dotLayer(ellipsis, x: last.x + last.width, index: -1))
                }
            } else if dotted {
                let dot = layout(".", font: font, color: color)
                let dotWidth = width(".", font: font)
                if dot.lineCount > 0 {
                    for index in 0 ..< 3 {
                        layers.append(dotLayer(dot, x: last.x + last.width + CGFloat(index) * dotWidth, index: index))
                    }
                }
            }
        }
        return layers
    }
}
