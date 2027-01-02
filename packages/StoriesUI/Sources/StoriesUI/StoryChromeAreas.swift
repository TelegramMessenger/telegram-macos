import LoomApp; import LoomTelegram
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import Colors
import PlatformServices

final class StoryChromeAreaState {
    var areas: [MediaArea] = []
    var counts: [Int] = []
    var reactions: AvailableReactions?
    var frames: [FrameSourceDescriptor: EmojiFrameRegistration] = [:]
    var weatherFiles: [String: TelegramMediaFile] = [:]
    var weatherDisposables: [String: MetaDisposable] = [:]
    var key = ""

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
        var frames: [FrameSourceDescriptor: EmojiFrameRegistration] = [:]
        let still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
        func frameKey(_ id: Int64, _ file: TelegramMediaFile? = nil) -> String {
            let descriptor = EmojiFrames.descriptor(fileId: id, file: file)
            frames[descriptor] = frames[descriptor] ?? state.frames[descriptor] ?? EmojiFrames.register(fileId: id, file: file, context: context)
            return frames[descriptor]?.key ?? ""
        }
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
                switch reaction {
                case let .custom(fileId): sticker = frameKey(fileId); fields["tint"] = .bool(true)
                case .builtin:
                    let found = state.reactions?.reactions.first { $0.value == reaction }
                    sticker = found.map { frameKey($0.selectAnimation.fileId.id, $0.selectAnimation._parse()) } ?? ""
                    fields["effect"] = found?.aroundAnimation.map { .string(frameKey($0.fileId.id, $0._parse())) }
                case .stars: sticker = ""
                }
                fields["dark"] = .bool(dark)
                fields["flipped"] = .bool(flags.contains(.isFlipped))
                fields["count"] = .int(state.counts[index])
            case let .weather(_, emoji, temperature, argb):
                sticker = weatherFile(emoji).map { frameKey($0.fileId.id, $0) } ?? ""
                let color = PlatformColor(argb: UInt32(bitPattern: argb))
                fields["color"] = .string(LoomColorHex.clampedSRGB(color.withAlphaComponent(1), omittingOpaqueAlpha: true))
                fields["cornerRadius"] = c.cornerRadius.map(Value.double) ?? .null
                fields["lightness"] = .double(color.lightness)
                fields["temperature"] = .string(temperature.isFinite ? LoomLocaleFormatters.temperature(temperature) : "")
                fields["emoji"] = .string(emoji)
            default: return .record(fields)
            }
            fields["sticker"] = .string(sticker)
            fields["still"] = .bool(still)
            return .record(fields)
        }
        state.frames = frames
        handle("setAreas", [.bool(animated), .list(records), .string(state.key), .double(bounds.width), .double(bounds.height), .double(System.backingScale)])
    }

    func areaReaction(_ index: Int) -> MessageReaction.Reaction? {
        guard areaState.areas.indices.contains(index), case let .reaction(_, reaction, _) = areaState.areas[index] else { return nil }
        return reaction
    }

    private func weatherFile(_ emoji: String) -> TelegramMediaFile? {
        let state = areaState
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
                    self.publishAreas(animated: false)
                }
            }))
        }
        return state.weatherFiles[emoji]
    }
}
