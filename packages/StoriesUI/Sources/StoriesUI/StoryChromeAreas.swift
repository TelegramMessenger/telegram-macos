import AppKit
import InlineStickerLayer
import InlineStickers
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import DiceCache
import TelegramMedia
import TelegramUtils
import TGUIKit

struct StoryChromeReactionArea: Equatable {
    let coordinates: MediaArea.Coordinates
    let reaction: MessageReaction.Reaction
    let isDark: Bool
    let isFlipped: Bool
    let count: Int
}

struct StoryChromeWeatherArea: Equatable {
    let coordinates: MediaArea.Coordinates
    let emoji: String
    let temperature: Double
    let color: Int32
}

enum StoryChromeArea: Equatable {
    case reaction(StoryChromeReactionArea)
    case weather(StoryChromeWeatherArea)

    var coordinates: MediaArea.Coordinates {
        switch self {
        case let .reaction(area): return area.coordinates
        case let .weather(area): return area.coordinates
        }
    }
}

final class StoryChromeAreaState {
    var areas: [StoryChromeArea] = []
    var reactions: AvailableReactions?
    var names: Set<String> = []
    var weatherFiles: [String: TelegramMediaFile] = [:]
    var weatherDisposables: [String: MetaDisposable] = [:]
    var size: CGSize = .zero
    var key = ""
    var stickers: [Int: String] = [:]
    var weatherKeys: Set<String> = []

    deinit {
        for disposable in weatherDisposables.values {
            disposable.dispose()
        }
    }
}

enum StoryChromeAreaGeometry {
    static func rect(_ coordinates: MediaArea.Coordinates, in size: CGSize) -> CGRect {
        let areaW = coordinates.width / 100.0 * size.width
        let areaH = coordinates.height / 100.0 * size.height
        let x = floorToScreenPixels(coordinates.x / 100.0 * size.width - areaW * 0.5)
        let y = floorToScreenPixels(coordinates.y / 100.0 * size.height - areaH * 0.5)
        return CGRect(x: x, y: y, width: floorToScreenPixels(areaW), height: floorToScreenPixels(areaH))
    }

    static func cover(_ rect: CGSize) -> CGRect {
        let left: CGFloat = -0.05
        let top: CGFloat = -0.08
        let right: CGFloat = -0.02
        let bottom: CGFloat = -0.01
        let x = rect.width * left
        let y = rect.height * top
        return CGRect(x: x, y: y, width: rect.width - rect.width * left - rect.width * right, height: rect.height - rect.height * top - rect.height * bottom)
    }

    static func sticker(_ size: CGSize, hasCounter: Bool) -> CGRect {
        let side = floor(min(size.width, size.height) * 0.65)
        let offset: CGFloat = hasCounter ? -0.05 : 0
        return CGRect(x: size.width * 0.49 - side / 2, y: size.height * (0.47 + offset) - side / 2, width: side, height: side)
    }

    static func counterFontSize(_ size: CGSize) -> CGFloat {
        17 * max(0.01, min(1.8, size.width / 140.0))
    }

    static func weatherRadius(_ coordinates: MediaArea.Coordinates, size: CGSize) -> CGFloat {
        let value = coordinates.cornerRadius.map { CGFloat($0) * size.width / 100 } ?? size.height * 0.17
        return min(size.height / 2, max(0, value))
    }

    static func emoji(_ size: CGSize) -> CGRect {
        let side = floor(size.height * 0.71)
        return CGRect(x: size.height * 0.558 - side / 2, y: floor((size.height - side) / 2), width: side, height: side)
    }
}

enum StoryChromeAreaRecord {
    static func reaction(index: Int, key: String, area: StoryChromeReactionArea, rect: CGRect, sticker: String, counter: String) -> Value {
        let cover = StoryChromeAreaGeometry.cover(rect.size)
        let stickerRect = StoryChromeAreaGeometry.sticker(rect.size, hasCounter: area.count > 0)
        var fields: [String: Value] = [:]
        fields["kind"] = .string("reaction")
        fields["index"] = .int(index)
        fields["id"] = .string("area\(key).\(index)")
        fields["x"] = .double(Double(rect.minX))
        fields["y"] = .double(Double(rect.minY))
        fields["w"] = .double(Double(rect.width))
        fields["h"] = .double(Double(rect.height))
        fields["rotation"] = .double(area.coordinates.rotation)
        fields["flip"] = .double(area.isFlipped ? -1 : 1)
        fields["cover"] = .string(area.isDark ? StoryChromeImages.areaCoverDark : StoryChromeImages.areaCoverLight)
        fields["bx"] = .double(Double(cover.minX))
        fields["by"] = .double(Double(cover.minY))
        fields["bw"] = .double(Double(cover.width))
        fields["bh"] = .double(Double(cover.height))
        fields["sticker"] = .string(sticker)
        fields["sx"] = .double(Double(stickerRect.minX))
        fields["sy"] = .double(Double(stickerRect.minY))
        fields["ss"] = .double(Double(stickerRect.width))
        fields["stickerScale"] = .double(area.count > 0 ? 0.8 : 1)
        fields["counter"] = .string(counter)
        fields["count"] = .int(area.count)
        return .record(fields)
    }

    static func weather(index: Int, key: String, area: StoryChromeWeatherArea, rect: CGRect, textOrigin: CGPoint, spans: Value, sticker: String) -> Value {
        let emoji = StoryChromeAreaGeometry.emoji(rect.size)
        var fields: [String: Value] = [:]
        fields["kind"] = .string("weather")
        fields["index"] = .int(index)
        fields["id"] = .string("area\(key).\(index)")
        fields["x"] = .double(Double(rect.minX))
        fields["y"] = .double(Double(rect.minY))
        fields["w"] = .double(Double(rect.width))
        fields["h"] = .double(Double(rect.height))
        fields["rotation"] = .double(area.coordinates.rotation)
        fields["color"] = .string(StoryChromeColor.hex(NSColor(argb: UInt32(bitPattern: area.color))))
        fields["radius"] = .double(Double(StoryChromeAreaGeometry.weatherRadius(area.coordinates, size: rect.size)))
        fields["tx"] = .double(Double(textOrigin.x))
        fields["ty"] = .double(Double(textOrigin.y))
        fields["spans"] = spans
        fields["emoji"] = .string(area.emoji)
        fields["ex"] = .double(Double(emoji.minX))
        fields["ey"] = .double(Double(emoji.minY))
        fields["es"] = .double(Double(emoji.width))
        fields["efont"] = .double(Double(emoji.width * 0.9))
        fields["sticker"] = .string(sticker)
        return .record(fields)
    }
}

extension StoryChromeView {
    func setAreas(_ areas: [StoryChromeArea], key: String, reactions: AvailableReactions?, animated: Bool) {
        guard key != areaState.key || areas != areaState.areas || reactions?.reactions.count != areaState.reactions?.reactions.count else {
            return
        }
        areaState.key = key
        areaState.areas = areas
        areaState.reactions = reactions
        layoutAreas(animated: animated)
    }

    func layoutAreas(animated: Bool) {
        let state = areaState
        state.size = bounds.size
        var records: [Value] = []
        var names: Set<String> = []
        var weatherKeys: Set<String> = []
        state.stickers = [:]
        for (index, area) in state.areas.enumerated() {
            let rect = StoryChromeAreaGeometry.rect(area.coordinates, in: bounds.size)
            switch area {
            case let .reaction(reaction):
                let sticker = reactionSticker(index: index, area: reaction, rect: rect)
                let counter = reactionCounter(index: index, area: reaction, rect: rect)
                if !sticker.isEmpty { names.insert(sticker) }
                if !counter.isEmpty { names.insert(counter) }
                state.stickers[index] = sticker
                records.append(StoryChromeAreaRecord.reaction(index: index, key: state.key, area: reaction, rect: rect, sticker: sticker, counter: counter))
            case let .weather(weather):
                let sticker = weatherSticker(index: index, area: weather, rect: rect)
                if !sticker.isEmpty { names.insert(sticker) }
                let temperature = weatherText(index: index, area: weather, size: rect.size)
                weatherKeys.insert("weather.\(index)")
                records.append(StoryChromeAreaRecord.weather(index: index, key: state.key, area: weather, rect: rect, textOrigin: temperature.origin, spans: temperature.spans, sticker: sticker))
            }
        }
        for stale in state.names.subtracting(names) {
            hub.layerMakers[stale] = nil
            hub.counters[stale] = nil
        }
        state.names = names
        for stale in state.weatherKeys.subtracting(weatherKeys) {
            registry.unregister(stale)
        }
        state.weatherKeys = weatherKeys
        put("areas", .record(["animated": .bool(animated), "items": .list(records)]))
        commit()
    }

    func replayArea(_ index: Int) -> Bool {
        guard case let .reaction(area)? = areaState.areas.indices.contains(index) ? areaState.areas[index] : nil, areaState.stickers[index]?.isEmpty == false else { return false }
        hub.replay(reactionStickerName(index: index, area: area))
        return true
    }

    private func reactionKey(_ area: StoryChromeReactionArea) -> String {
        let value: String
        switch area.reaction {
        case let .builtin(emoji): value = "b" + emoji
        case let .custom(fileId): value = "c\(fileId)"
        case .stars: value = "s"
        }
        return value + (area.isDark ? "d" : "l")
    }

    private func reactionStickerName(index: Int, area: StoryChromeReactionArea) -> String {
        "storyChrome:layer.reaction.\(areaState.key).\(index).\(reactionKey(area))"
    }

    private func reactionSticker(index: Int, area: StoryChromeReactionArea, rect: CGRect) -> String {
        let name = reactionStickerName(index: index, area: area)
        let context = self.context
        let reactions = areaState.reactions
        let reaction = area.reaction
        let tint: NSColor = area.isDark ? .white : .black
        hub.layerMakers[name] = { size, view in
            let layer: InlineStickerItemLayer?
            switch reaction {
            case let .custom(fileId):
                layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .loop, getColors: { file in
                    var colors: [LottieColor] = []
                    if isDefaultStatusesPackId(file.emojiReference) || file.paintToText {
                        colors.append(.init(keyPath: "", color: tint))
                    }
                    return colors
                })
            case .builtin:
                if let animation = reactions?.reactions.first(where: { $0.value == reaction }) {
                    layer = InlineStickerItemLayer(account: context.account, file: animation.selectAnimation._parse(), size: size, playPolicy: .loop)
                } else {
                    layer = nil
                }
            case .stars:
                layer = nil
            }
            layer?.superview = view
            layer?.isPlayable = true
            return layer
        }
        switch reaction {
        case .stars: return ""
        case .builtin: return reactions?.reactions.contains(where: { $0.value == reaction }) == true ? name : ""
        case .custom: return name
        }
    }

    private func reactionCounter(index: Int, area: StoryChromeReactionArea, rect: CGRect) -> String {
        guard area.count > 0 else { return "" }
        let name = StoryChromeImages.counterPrefix + "\(areaState.key).\(index)"
        hub.counters[name] = StoryChromeCounter(count: area.count, fontSize: StoryChromeAreaGeometry.counterFontSize(rect.size), dark: area.isDark, rotation: area.coordinates.rotation, size: rect.size)
        return name
    }

    private func weatherSticker(index: Int, area: StoryChromeWeatherArea, rect: CGRect) -> String {
        let state = areaState
        let emoji = area.emoji
        if state.weatherDisposables[emoji] == nil {
            let disposable = MetaDisposable()
            state.weatherDisposables[emoji] = disposable
            let stripped = emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
            let lookup = context.diceCache.animatedEmojies(for: [emoji]) |> map { items in
                (items[emoji] ?? items[stripped] ?? items[stripped + "\u{fe0f}"])?.file._parse()
            } |> deliverOnMainQueue
            disposable.set(lookup.start(next: { [weak self] file in
                guard let self else { return }
                let changed = self.areaState.weatherFiles[emoji]?.fileId != file?.fileId
                self.areaState.weatherFiles[emoji] = file
                if changed {
                    self.layoutAreas(animated: false)
                }
            }))
        }
        guard let file = state.weatherFiles[emoji] else { return "" }
        let name = "storyChrome:layer.weather.\(areaState.key).\(index).\(file.fileId.id)"
        let context = self.context
        hub.layerMakers[name] = { size, view in
            let layer = InlineStickerItemLayer(account: context.account, file: file, size: size)
            layer.superview = view
            layer.isPlayable = true
            return layer
        }
        return name
    }

    private func weatherText(index: Int, area: StoryChromeWeatherArea, size: CGSize) -> (spans: Value, origin: CGPoint) {
        let color = NSColor(argb: UInt32(bitPattern: area.color))
        let text = area.temperature.isFinite ? stringForTemperature(area.temperature).localizedUppercase : ""
        let string = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size.height * 0.69, weight: .semibold),
            .foregroundColor: color.lightness > 0.705 ? NSColor.black : NSColor.white,
            .kern: -size.height / 38,
        ])
        let key = "weather.\(index)"
        guard let layout = TextSystem.shapeAttributedText(string, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: nil) else {
            registry.unregister(key)
            return (.list([]), .zero)
        }
        let generation = registry.register(key, layout.withFixedColors())
        let spans: Value = .list([.record(["text": .string(text), "host": .string(key), "gen": .int(Int(generation))])])
        let origin = CGPoint(x: size.width - layout.size.width - size.height * 0.2, y: StoryChromeHeaderLayout.centered(size.height, layout.size.height))
        return (spans, origin)
    }
}
