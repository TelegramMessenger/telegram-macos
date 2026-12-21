import AppKit
import InlineStickerLayer
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import LottiePlayer
import TelegramUtils
import LoomAppKit; import Colors

final class StoryChromeAreaState {
    var areas: [MediaArea] = []
    var counts: [Int] = []
    var reactions: AvailableReactions?
    var names: Set<String> = []
    var weatherFiles: [String: TelegramMediaFile] = [:]
    var weatherDisposables: [String: MetaDisposable] = [:]
    var key = ""
    var stickers: [Int: String] = [:]

    deinit {
        for disposable in weatherDisposables.values {
            disposable.dispose()
        }
    }
}

extension StoryChromeView {
    func setAreas(_ item: EngineStoryItem, key: String, reactions: AvailableReactions?, animated: Bool) {
        let areas = item.mediaAreas
        let counts = areas.map { area -> Int in
            guard case let .reaction(_, reaction, _) = area else { return 0 }
            return Int(item.views?.reactions.first(where: { $0.value == reaction })?.count ?? 0)
        }
        guard key != areaState.key || areas != areaState.areas || counts != areaState.counts ||
                reactions?.reactions.count != areaState.reactions?.reactions.count else { return }
        areaState.counts = counts
        areaState.key = key
        areaState.areas = areas
        areaState.reactions = reactions
        publishAreas(animated: animated)
    }

    private func publishAreas(animated: Bool) {
        let state = areaState
        var names: Set<String> = []
        state.stickers = [:]
        let records = state.areas.enumerated().map { index, area -> Value in
            let c = area.coordinates
            var fields: LoomRecord = [
                "kind": .string(area.kind), "index": .int(index), "rotation": .double(c.rotation),
                "x": .double(c.x), "y": .double(c.y), "w": .double(c.width), "h": .double(c.height)
            ]
            let sticker: String
            switch area {
            case let .reaction(_, reaction, flags):
                let dark = flags.contains(.isDark)
                sticker = reactionSticker(index: index, reaction: reaction, dark: dark)
                state.stickers[index] = sticker
                fields["dark"] = .bool(dark)
                fields["flipped"] = .bool(flags.contains(.isFlipped))
                fields["count"] = .int(state.counts[index])
                fields["decimalSeparator"] = .string(Locale.current.decimalSeparator ?? ".")
            case let .weather(_, emoji, temperature, argb):
                sticker = weatherSticker(index: index, emoji: emoji)
                let color = NSColor(argb: UInt32(bitPattern: argb))
                fields["color"] = .string(LoomColorHex.clampedSRGB(color.withAlphaComponent(1), omittingOpaqueAlpha: true))
                fields["cornerRadius"] = c.cornerRadius.map(Value.double) ?? .null
                fields["lightness"] = .double(color.lightness)
                fields["temperature"] = .string(temperature.isFinite ? LoomLocaleFormatters.temperature(temperature) : "")
                fields["emoji"] = .string(emoji)
            default: return .record(fields)
            }
            if !sticker.isEmpty { names.insert(sticker) }
            fields["sticker"] = .string(sticker)
            return .record(fields)
        }
        for stale in state.names.subtracting(names) {
            hub.layerMakers[stale] = nil
        }
        state.names = names
        handle("setAreas", [.bool(animated), .list(records), .string(state.key), .double(bounds.width), .double(bounds.height), .double(System.backingScale)])
    }

    func replayArea(_ index: Int) -> MessageReaction.Reaction? {
        guard areaState.areas.indices.contains(index), case let .reaction(_, reaction, _) = areaState.areas[index],
              let sticker = areaState.stickers[index], !sticker.isEmpty else { return nil }
        hub.replay(sticker)
        return reaction
    }

    private func reactionSticker(index: Int, reaction: MessageReaction.Reaction, dark: Bool) -> String {
        let key: String
        switch reaction {
        case let .builtin(emoji): key = "b" + emoji
        case let .custom(fileId): key = "c\(fileId)"
        case .stars: return ""
        }
        let name = "storyChrome:layer.reaction.\(areaState.key).\(index).\(key)" + (dark ? "d" : "l")
        let context = self.context
        let reactions = areaState.reactions
        let tint: NSColor = dark ? .white : .black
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

    private func weatherSticker(index: Int, emoji: String) -> String {
        let state = areaState
        if state.weatherDisposables[emoji] == nil {
            let disposable = MetaDisposable()
            state.weatherDisposables[emoji] = disposable
            let stripped = emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
            let lookup = StoriesHooks.shared.animatedEmojies(context, [emoji]) |> map { items in
                (items[emoji] ?? items[stripped] ?? items[stripped + "\u{fe0f}"])?.file._parse()
            } |> deliverOnMainQueue
            disposable.set(lookup.start(next: { [weak self] file in
                guard let self else { return }
                let changed = self.areaState.weatherFiles[emoji]?.fileId != file?.fileId
                self.areaState.weatherFiles[emoji] = file
                if changed {
                    self.publishAreas(animated: false)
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
}
