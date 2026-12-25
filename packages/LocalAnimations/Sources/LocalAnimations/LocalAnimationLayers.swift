import Colors
import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices

public enum LocalAnimationLayers {
    private static let prefix = "lottie:"

    public static func claims(_ element: Element) -> Bool { source(element.style.image) != nil }

    public static func make(_ element: Element) -> LoomHostedLayer? {
        guard let source = source(element.style.image), let data = source.sticker.data else { return nil }
        return LocalAnimationLayer(source, data: data)
    }

    struct Source {
        let sticker: LocalAnimatedSticker
        let flags: [String]
        let recolor: (color: PlatformColor, keyPaths: [String])?

        var policy: LottiePlayPolicy {
            if flags.contains("still") { return .framesCount(1) }
            if flags.contains("once") { return .onceEnd }
            return flags.contains("loop") ? .loop : sticker.playPolicy
        }

        func colors(tint: PlatformColor?) -> [LottieColor] {
            let tinted = tint.map { [LottieColor(keyPath: "", color: $0)] } ?? []
            if flags.contains("still") { return flags.contains("tint") ? tinted : [] }
            if flags.contains("once") { return tinted }
            if flags.contains("tint"), !tinted.isEmpty { return tinted }
            return recolor.map { recolor in recolor.keyPaths.map { LottieColor(keyPath: $0, color: recolor.color) } } ?? []
        }
    }

    static func source(_ image: String) -> Source? {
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

private final class LocalAnimationLayer: LoomLayerProvider {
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

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        tint.color = element.style.foreground.map { PlatformColor(theme.color($0, default: "text")) }
        layer.update(element, size: size, scale: scale, space: space, theme: theme)
    }
}
