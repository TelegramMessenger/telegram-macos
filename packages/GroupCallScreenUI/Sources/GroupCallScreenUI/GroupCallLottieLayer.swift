import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import SwiftSignalKit
import TelegramMediaResources

final class GroupCallLottieLayer: LoomHostedPlaybackLayer, LoomLayerProvider {
    static let prefix = "gcLottie:"
    private static let stickers = Atomic<[String: Data]>(value: [:])

    private let player = LottieLayerPlayer(frame: .zero)
    private var source = ""
    var nativeContent: LoomHostLayer { player.layer }
    var onPlaybackEvent: ((Value) -> Void)?

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        player.resize(size)
        guard source != element.style.image else { return player.updateBackingScale(scale.animationScale) }
        guard let parsed = GroupCallLottieRequest.parse(element.style.image, prefix: Self.prefix),
              let tintRef = ColorRef(string: parsed.tintName) else { return }
        source = element.style.image
        play(parsed, tint: theme.color(tintRef, default: "text"), scale: scale.animationScale)
    }

    private func play(_ parsed: GroupCallLottieRequest, tint: LoomColor, scale: Int) {
        let policy: LottiePlayPolicy
        switch parsed.mode {
        case "first": policy = .framesCount(1)
        case "last": policy = .toEnd(from: .max)
        case "follow": policy = .toEnd(from: player.animation == nil ? .max : 1)
        case "wave": policy = .toStart(from: 1)
        case "resume": policy = .toStart(from: player.currentFrame ?? 1)
        case "stop": return player.stop()
        case "fresh":
            player.frameLayer?.contents = nil
            player.set(nil)
            policy = .toEnd(from: 1)
        default: policy = .toEnd(from: 1)
        }
        guard let data = Self.data(parsed.sticker) else { return }
        let side = CGFloat(parsed.side)
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(parsed.bundleCacheKey), size: CGSize(width: side, height: side), backingScale: scale), cachePurpose: .none, playPolicy: policy, colors: [LottieColor(keyPath: "", cgColor: tint)], runOnQueue: .mainQueue())
        guard player.animation != animation else { return }
        animation.onFinish = { [weak self] in self?.onPlaybackEvent?(LoomMediaPlaybackEvent.ended(frame: 0)) }
        player.animation?.onFinish = nil
        player.set(animation, saveContext: true)
    }

    private static func data(_ name: String) -> Data? {
        if let data = stickers.with({ $0[name] }) { return data }
        guard let data = LocalBundleResources.bytes(name: name, ext: "tgs") else { return nil }
        _ = stickers.modify { var d = $0; d[name] = data; return d }
        return data
    }
}
