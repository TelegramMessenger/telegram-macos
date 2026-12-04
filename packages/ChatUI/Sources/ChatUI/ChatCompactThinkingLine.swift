import Cocoa
import CoreText
import LoomCore
import SwiftSignalKit
import TGUIKit

final class ChatCompactThinkingTrack {
    var text: String?
    var scrambleStart: Double?
    var dotsSince: Double = 0
    var lastSeen: Double = 0
}

enum ChatCompactThinkingLine {
    typealias Keyframes = ChatLoomDrawnCard.Keyframes

    static let observeId = "thinking.line"
    static let dotsInterval: Double = 0.42
    static let scrambleSwap: Double = 0.055
    static let scrambleStagger: Double = 0.03
    static let scrambleMaxStagger: Double = 0.45
    static let symbolLayers = 3
    static let scrambleGlyphLimit = 64
    static let seenLifetime: Double = 1.5
    private static let edge: Double = 0.0001
    private static let trackLimit = 64
    private static let glyphLimit = 512
    private static var tracks: [AnyHashable: ChatCompactThinkingTrack] = [:]
    private static var glyphs: [String: TextViewLayout] = [:]

    private static func makeTrack(_ key: AnyHashable, now: Double) -> ChatCompactThinkingTrack {
        if let current = tracks[key] { return current }
        if tracks.count >= trackLimit {
            tracks = tracks.filter { now - $0.value.lastSeen < seenLifetime }
            if tracks.count >= trackLimit { tracks.removeAll() }
        }
        let created = ChatCompactThinkingTrack()
        tracks[key] = created
        return created
    }

    static func end(_ key: AnyHashable) {
        tracks[key] = nil
    }

    static func resolveAt(_ index: Int) -> Double {
        ChatDictationTextEffect.scrambleDuration + min(Double(index) * scrambleStagger, scrambleMaxStagger)
    }

    static func scrambleEnd(_ text: String) -> Double {
        resolveAt(max(0, text.count - 1))
    }

    static func isScrambling(_ track: ChatCompactThinkingTrack, now: Double) -> Bool {
        guard let start = track.scrambleStart, let text = track.text else { return false }
        return now < start + scrambleEnd(text)
    }

    static func tick(_ key: AnyHashable, status: String) -> String {
        let now = CACurrentMediaTime()
        let scrambling = tracks[key].map { track in
            track.lastSeen = now
            return isScrambling(track, now: now)
        } ?? false
        return "\(status)|\(scrambling ? 1 : 0)"
    }

    private static func layout(_ string: String, font: NSFont, color: NSColor) -> TextViewLayout {
        let key = "\(font.fontName)|\(font.pointSize)|\(ChatLoomTextBubble.color(color))|\(string)"
        if let current = glyphs[key] { return current }
        if glyphs.count > glyphLimit { glyphs.removeAll() }
        let layout = TextViewLayout(.initialize(string: string, color: color, font: font), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        glyphs[key] = layout
        return layout
    }

    private static func width(_ string: String, font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font])), nil, nil, nil))
    }

    private static func align(_ layout: TextViewLayout, to reference: TextViewLayout, x: CGFloat) -> CGPoint {
        let line = layout.lines.first?.frame ?? .zero
        let base = reference.lines.first?.frame ?? .zero
        return CGPoint(x: x + base.minX - line.minX, y: base.minY - line.minY)
    }

    private static func step(on: Double, duration: Double, repeats: Bool, since: Double, base: Double) -> Keyframes {
        var keys = Keyframes()
        keys.base = base
        keys.opacity = [0, 0, 1, 1]
        keys.opacityTimes = [0, max(0, on - edge), on, 1]
        keys.opacityDuration = duration
        keys.since = since
        keys.repeats = repeats
        return keys
    }

    private static func symbolKeys(index: Int, layer: Int, since: Double) -> Keyframes? {
        let end = resolveAt(index)
        let steps = Int(ceil(end / scrambleSwap))
        guard steps > layer else { return nil }
        var values: [Double] = []
        var times: [Double] = []
        for n in 0 ..< steps {
            let start = Double(n) * scrambleSwap / end
            let finish = min(1, Double(n + 1) * scrambleSwap / end)
            let value: Double = n % symbolLayers == layer ? 1 : 0
            values += [value, value]
            times += [start, max(start, finish - edge)]
        }
        values.append(0)
        times.append(1)
        var keys = Keyframes()
        keys.base = 0
        keys.opacity = values
        keys.opacityTimes = times
        keys.opacityDuration = end
        keys.since = since
        return keys
    }

    private static func glyph(_ id: String, index: Int, origin: CGPoint, size: CGSize, keys: Keyframes?) -> Value {
        var record: [String: Value] = [
            "i": .string(id), "pi": .int(index), "x": .double(Double(origin.x)), "y": .double(Double(origin.y)),
            "w": .double(Double(size.width)), "h": .double(Double(size.height))
        ]
        record["kf"] = keys.map(ChatLoomDrawnCard.keyframesValue) ?? .null
        return .record(LoomRecord(record))
    }

    static func add(_ key: AnyHashable, status: String, font: NSFont, color: NSColor, origin: CGPoint,
                    families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let now = CACurrentMediaTime()
        let track = makeTrack(key, now: now)
        if let current = track.text, current != status {
            track.scrambleStart = now
        }
        track.text = status
        if track.dotsSince == 0 { track.dotsSince = now }
        track.lastSeen = now

        let full = layout(status + "...", font: font, color: color)
        guard let elements = glyphElements(status, full: full, font: font, color: color, track: track, origin: origin, now: now, families: &families, extras: &extras) else { return false }
        var group = ChatLoomDrawnElement.rect("thinking.text", CGRect(origin: origin, size: full.layoutSize), color: .clear)
        group.custom = "thkText"
        group.extra = ["ch": .list(elements)]
        guard group.valid else { return false }
        extras.rich.append(group)
        return true
    }

    private static func glyphElements(_ display: String, full: TextViewLayout, font: NSFont, color: NSColor, track: ChatCompactThinkingTrack, origin: CGPoint, now: Double,
                                      families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> [Value]? {
        var children: [Value] = []
        func part(_ id: String, _ layout: TextViewLayout, at point: CGPoint, keys: Keyframes?) -> Bool {
            guard let used = ChatLoomTextBubble.textFamilies(layout), layout.layoutSize.width > 0, layout.layoutSize.height > 0 else { return false }
            families.formUnion(used)
            let index = extras.parts.count
            let absolute = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
            extras.parts.append(ChatLoomTextBubble.Part(suffix: "~\(id)", text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: absolute)))
            children.append(glyph(id, index: index, origin: point, size: layout.layoutSize, keys: keys))
            return true
        }
        let measured = CTLineCreateWithAttributedString(NSAttributedString(string: display + "...", attributes: [.font: font]))
        let scrambling = isScrambling(track, now: now) && display.count <= scrambleGlyphLimit
        if scrambling, let since = track.scrambleStart {
            let symbols = ChatDictationTextEffect.allSymbols
            var offset = display.startIndex
            for (index, character) in display.enumerated() {
                let next = display.index(after: offset)
                defer { offset = next }
                guard !character.isWhitespace else { continue }
                let lower = display.utf16.distance(from: display.startIndex, to: offset)
                let upper = display.utf16.distance(from: display.startIndex, to: next)
                let x = CTLineGetOffsetForStringIndex(measured, lower, nil)
                let advance = max(0, CTLineGetOffsetForStringIndex(measured, upper, nil) - x)
                let real = layout(String(character), font: font, color: color)
                guard !real.lines.isEmpty else { continue }
                guard part("thk.g\(index)", real, at: align(real, to: full, x: x), keys: step(on: 1, duration: resolveAt(index), repeats: false, since: since, base: 1)) else { return nil }
                guard !symbols.isEmpty else { continue }
                for layer in 0 ..< symbolLayers {
                    guard let keys = symbolKeys(index: index, layer: layer, since: since) else { continue }
                    let symbol = layout(symbols[(index * 7 + layer) % symbols.count], font: font, color: color)
                    guard !symbol.lines.isEmpty else { continue }
                    let symbolX = x + (advance - width(symbol.attributedString.string, font: font)) / 2
                    guard part("thk.s\(index).\(layer)", symbol, at: align(symbol, to: full, x: symbolX), keys: keys) else { return nil }
                }
            }
        } else {
            let text = layout(display, font: font, color: color)
            guard part("thk.t", text, at: align(text, to: full, x: 0), keys: nil) else { return nil }
        }
        let dot = layout(".", font: font, color: color)
        guard !dot.lines.isEmpty else { return children }
        let length = display.utf16.count
        let period = dotsInterval * 3
        for index in 0 ..< 3 {
            let x = CTLineGetOffsetForStringIndex(measured, length + index, nil)
            let keys: Keyframes? = index == 0 ? nil : step(on: Double(index) / 3, duration: period, repeats: true, since: track.dotsSince, base: 1)
            guard part("thk.d\(index)", dot, at: align(dot, to: full, x: x), keys: keys) else { return nil }
        }
        return children
    }

    static func observe(_ item: ChatCompactTextItem, key: Int, owner: ChatLoomDrawnRows, list: ChatLoomHistoryList) {
        guard let track = tracks[item.stableId] else { return }
        let state = ChatLoomDrawnCardState.state(for: owner)
        state.list = list
        state.observe(key, "\(observeId).\(track.dotsSince)", signal: { [weak list] in ticks(key: key, list: list) })
    }

    private static func ticks(key: Int, list: ChatLoomHistoryList?) -> Signal<String, NoError> {
        Signal { [weak list] subscriber in
            var timer: SwiftSignalKit.Timer?
            timer = SwiftSignalKit.Timer(timeout: dotsInterval, repeat: true, completion: {
                guard let item = list?.item(for: key) as? ChatCompactTextItem, let value = item.thinkingTick() else {
                    timer?.invalidate()
                    timer = nil
                    subscriber.putCompletion()
                    return
                }
                subscriber.putNext(value)
            }, queue: .mainQueue())
            timer?.start()
            return ActionDisposable {
                timer?.invalidate()
                timer = nil
            }
        }
    }
}
