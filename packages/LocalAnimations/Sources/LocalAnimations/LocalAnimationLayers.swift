import Colors
import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices

public enum LocalAnimationLayers {
    private static let prefix = "lottie:"

    public static func claims(_ element: any LoomMediaSlot) -> Bool { source(element.image) != nil }

    public static func make(_ element: any LoomMediaSlot, menuIcons: MenuIconFrames, playsOnHover: @escaping () -> Bool) -> LoomHostedLayer? {
        guard let source = source(element.image), let data = source.sticker.data else { return nil }
        return layer(source, data: data, menuIcons: menuIcons, playsOnHover: playsOnHover)
    }

    static func layer(_ source: Source, data: Data, menuIcons: MenuIconFrames, playsOnHover: @escaping () -> Bool) -> LoomHostedLayer {
        guard source.isMenuIcon else { return LocalAnimationLayer(source, data: data) }
        return LocalMenuIconLayer(MenuIconPlayer(source.sticker, frames: menuIcons, playsOnHover: playsOnHover))
    }

    public struct Source {
        public let sticker: LocalAnimatedSticker
        let flags: [String]
        let recolor: (color: PlatformColor, keyPaths: [String])?

        var isMenuIcon: Bool { flags.first == "menu" }
        public var isOnce: Bool { flags.contains("once") }
        public var isStill: Bool { !isOnce && flags.contains("still") }
        public var isTinted: Bool { flags.contains("tint") }

        public var policy: LottiePlayPolicy {
            if isOnce { return .onceEnd }
            if isStill { return .framesCount(1) }
            return flags.contains("loop") ? .loop : sticker.playPolicy
        }

        public func colors(tint: PlatformColor?) -> [LottieColor] {
            let tinted = tint.map { [LottieColor(keyPath: "", color: $0)] } ?? []
            if isOnce { return tinted }
            if isStill { return isTinted ? tinted : [] }
            if isTinted, !tinted.isEmpty { return tinted }
            return recolor.map { recolor in recolor.keyPaths.map { LottieColor(keyPath: $0, color: recolor.color) } } ?? []
        }
    }

    public static func source(_ image: String) -> Source? {
        guard image.hasPrefix(prefix) else { return nil }
        let parts = image.dropFirst(prefix.count).split(separator: ":").map(String.init)
        guard let name = parts.first, let sticker = LocalAnimatedSticker(rawValue: name) else { return nil }
        var recolor: (color: PlatformColor, keyPaths: [String])?
        if let index = parts.firstIndex(of: "recolor"), index + 1 < parts.count, let rgb = UInt32(parts[index + 1]) {
            recolor = (PlatformColor(rgb: rgb), Array(parts[(index + 2)...]))
        }
        return Source(sticker: sticker, flags: Array(parts.dropFirst()), recolor: recolor)
    }
}

private final class LocalAnimationLayer: LoomSlotLayer {
    private let source: LocalAnimationLayers.Source
    private let layer: LottieLoomLayer
    private let tint = Tint()

    private final class Tint {
        var color: PlatformColor?
    }

    init(_ source: LocalAnimationLayers.Source, data: Data) {
        self.source = source
        let tint = tint
        layer = LottieLoomLayer(name: source.sticker.rawValue, data: data, playPolicy: source.policy, colors: { source.colors(tint: tint.color) })
    }

    var nativeContent: LoomHostLayer { layer.nativeContent }
    var playsMedia: Bool { layer.playsMedia }

    func setPlayable(_ playable: Bool) { layer.setPlayable(playable) }

    func updateSlot(_ element: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        tint.color = element.foreground.map { PlatformColor(theme.color($0, default: "text")) }
        layer.updateSlot(element, size: size, scale: scale, space: space, theme: theme)
    }
}
