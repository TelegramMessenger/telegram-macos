import Colors
import Foundation
import ChatDrawnRows
import LoomUI; import PlatformServices
import InputDataUI
import LoomCore
import SwiftSignalKit
import ChatModeTypes

final class ChatCompactThinkingTrack {
    var plan: Value = .null
    var lastSeen: Double = 0
}

public enum ChatCompactThinkingLine {
    private static let observeId = "thinking.line"
    private static let seenLifetime: Double = 1.5
    private static let trackLimit = 64
    private static var tracks: [AnyHashable: ChatCompactThinkingTrack] = [:]
    private static let planner = (try? LoomScreenSource.bundled(id: "chat.activity.thinking", bundle: .module).bundledDocument())
        .map { LoomRuntime(document: $0, trust: .app) }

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

    public static func end(_ key: AnyHashable) {
        tracks[key] = nil
    }

    public static func tick(_ key: AnyHashable, status: String) -> String {
        let now = ProcessInfo.processInfo.systemUptime
        let track = tracks[key]
        track?.lastSeen = now
        guard let planner, planner.handle("tick", [track?.plan ?? .null, .string(status), .double(now)]) else { return status }
        return planner.value(of: "tickValue")?.asString ?? status
    }

    private static func layout(_ string: String, font: LoomFont, color: PlatformColor) -> ChatHostSelectableText? {
        ChatHostSelectableText(ChatTextSpans(string, color: color, font: font), width: .greatestFiniteMagnitude, lines: 1,
                               alignment: .leading, mode: .textView)
    }

    private static func align(_ label: ChatHostSelectableText, to reference: ChatHostSelectableText, x: CGFloat) -> CGPoint {
        let line = label.host.origins.first ?? .zero
        let base = reference.host.origins.first ?? .zero
        return CGPoint(x: x + base.x - line.x, y: base.y - line.y)
    }

    private static func glyph(_ id: String, index: Int, origin: CGPoint, size: CGSize, keys: Value) -> Value {
        .record([
            "i": .string(id), "pi": .int(index), "x": .double(Double(origin.x)), "y": .double(Double(origin.y)),
            "w": .double(Double(size.width)), "h": .double(Double(size.height)), "kf": keys
        ])
    }

    public static func add(_ key: AnyHashable, status: String, font: LoomFont, color: PlatformColor, origin: CGPoint,
                    families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let track = makeTrack(key, now: now)
        guard let planner, planner.handle("update", [track.plan, .string(status), .double(now),
                                                        .double(ChatCompactRowsHooks.shared.scrambleDuration),
                                                        .list(ChatCompactRowsHooks.shared.scrambleAllSymbols.map(Value.string))]),
              let plan = planner.value(of: "plan"), case let .record(data) = plan else { return false }
        track.plan = plan
        track.lastSeen = now

        guard let full = layout(status + "...", font: font, color: color) else { return false }
        let visibleGlyphs = planner.value(of: "showGlyphs")?.isTruthy == true ? data["glyphs"]?.asList : nil
        guard let elements = glyphElements(status, full: full, font: font, color: color, visibleGlyphs: visibleGlyphs,
                                           dots: data["dots"]?.asList ?? [], origin: origin, families: &families, extras: &extras) else { return false }
        var group = ChatLoomDrawnElement.rect("thinking.text", CGRect(origin: origin, size: full.layoutSize), color: .clear)
        group.custom = "thkText"
        group.extra = ["ch": .list(elements)]
        guard group.valid else { return false }
        extras.rich.append(group)
        return true
    }

    private static func glyphElements(_ display: String, full: ChatHostSelectableText, font: LoomFont, color: PlatformColor, visibleGlyphs: [Value]?, dots: [Value], origin: CGPoint,
                                      families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras) -> [Value]? {
        var children: [Value] = []
        func part(_ id: String, _ layout: ChatHostSelectableText, at point: CGPoint, keys: Value = .null) -> Bool {
            guard let used = ChatLoomTextBubble.textFamilies(layout), layout.layoutSize.width > 0, layout.layoutSize.height > 0 else { return false }
            families.formUnion(used)
            let index = extras.parts.count
            let absolute = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
            extras.parts.append(ChatLoomTextBubble.Part(suffix: "~\(id)", text: ChatLoomTextBubble.Text(layout, drawingSize: layout.layoutSize, origin: absolute)))
            children.append(glyph(id, index: index, origin: point, size: layout.layoutSize, keys: keys))
            return true
        }
        guard let measured = full.host.lines.first else { return nil }
        if let visibleGlyphs {
            var lower = 0
            for (character, value) in zip(display, visibleGlyphs) {
                let string = String(character)
                let upper = lower + string.utf16.count
                defer { lower = upper }
                guard !character.isWhitespace, case let .record(glyph) = value, let id = glyph["id"]?.asString else { continue }
                let x = measured.offset(at: lower)
                let advance = max(0, measured.offset(at: upper) - x)
                guard let real = layout(string, font: font, color: color) else { continue }
                guard part(id, real, at: align(real, to: full, x: x), keys: glyph["keys"] ?? .null) else { return nil }
                for value in glyph["symbols"]?.asList ?? [] {
                    guard case let .record(layer) = value, let id = layer["id"]?.asString, let text = layer["text"]?.asString else { continue }
                    guard let symbol = layout(text, font: font, color: color) else { continue }
                    let symbolX = x + (advance - ChatLoomDrawnActivityGlyphs.width(symbol.value.string, font: font)) / 2
                    guard part(id, symbol, at: align(symbol, to: full, x: symbolX), keys: layer["keys"] ?? .null) else { return nil }
                }
            }
        } else {
            guard let text = layout(display, font: font, color: color) else { return nil }
            guard part("thk.t", text, at: align(text, to: full, x: 0)) else { return nil }
        }
        guard let dot = layout(".", font: font, color: color) else { return children }
        let length = display.utf16.count
        for (index, value) in dots.enumerated() {
            guard case let .record(style) = value, let id = style["id"]?.asString else { continue }
            let x = measured.offset(at: length + index)
            guard part(id, dot, at: align(dot, to: full, x: x), keys: style["keys"] ?? .null) else { return nil }
        }
        return children
    }

    public static func observe(stableId: AnyHashable, key: Int, owner: ChatLoomDrawnRows, listStorage: AnyObject, tick: @escaping () -> String?) {
        guard case let .record(plan)? = tracks[stableId]?.plan, let dotsSince = plan["dotsSince"]?.asDouble,
              let interval = planner?.value(of: "dotInterval")?.asDouble else { return }
        let state = owner.cardState
        state.listStorage = listStorage
        state.observe(key, "\(observeId).\(dotsSince)", signal: { ticks(interval: interval, tick: tick) })
    }

    private static func ticks(interval: Double, tick: @escaping () -> String?) -> Signal<String, NoError> {
        Signal { subscriber in
            var timer: SwiftSignalKit.Timer?
            timer = SwiftSignalKit.Timer(timeout: interval, repeat: true, completion: {
                guard let value = tick() else {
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
