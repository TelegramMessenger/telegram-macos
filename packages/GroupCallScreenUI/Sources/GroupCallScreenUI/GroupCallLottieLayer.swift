import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import QuartzCore
import SwiftSignalKit
import TelegramMediaResources

final class GroupCallLottieLayer: LoomHostedPlaybackLayer {
    static let prefix = "gcLottie:"
    private static let stickers = Atomic<[String: Data]>(value: [:])

    let layer = CALayer()
    var onPlaybackEvent: ((Value) -> Void)?
    private var context: AnimationPlayerContext?
    private var current: LottieAnimation?
    private var request: (source: String, scale: Int)?
    private var generation = 0

    init() {
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "contentsScale": NSNull()]
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let (source, scale) = (element.style.image, max(1, Int(scale)))
        guard request?.source != source else {
            if request?.scale != scale, let current {
                request = (source, scale)
                start(current.withUpdatedBackingScale(scale))
            }
            return
        }
        let parts = source.dropFirst(Self.prefix.count).split(separator: ":").map(String.init)
        guard parts.count == 6, let side = Double(parts[3]), let tintRef = ColorRef(string: parts[5]) else { return }
        let tint = theme.color(tintRef, default: "text")
        let isFresh = current == nil
        request = (source, scale)
        play(sticker: parts[1], mode: parts[2], side: CGFloat(side), run: parts[4], tint: tint, isFresh: isFresh, scale: scale)
    }

    private func play(sticker: String, mode: String, side: CGFloat, run: String, tint: CGColor, isFresh: Bool, scale: Int) {
        let policy: LottiePlayPolicy
        switch mode {
        case "first": policy = .framesCount(1)
        case "last": policy = .toEnd(from: .max)
        case "follow": policy = .toEnd(from: isFresh ? .max : 1)
        case "wave": policy = .toStart(from: 1)
        case "resume": policy = .toStart(from: context?.currentFrame ?? 1)
        case "stop":
            generation &+= 1
            context = nil
            return
        case "fresh":
            (context, current, layer.contents) = (nil, nil, nil)
            policy = .toEnd(from: 1)
        default: policy = .toEnd(from: 1)
        }
        guard let data = Self.data(sticker) else { return }
        let key = mode == "wave" || mode == "resume" ? sticker + run : sticker
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(key), size: CGSize(width: side, height: side), backingScale: scale), cachePurpose: .none, playPolicy: policy, colors: [LottieColor(keyPath: "", cgColor: tint)], runOnQueue: .mainQueue())
        guard current != animation else { return }
        start(animation)
    }

    private func start(_ animation: LottieAnimation) {
        generation &+= 1
        let playing = generation
        current = animation
        animation.onFinish = { [weak self] in
            guard let self, self.generation == playing else { return }
            self.onPlaybackEvent?(LoomMediaPlaybackEvent.ended(frame: 0))
        }
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                if let self, self.generation == playing { self.layer.contents = image }
            }
        }, release: {}, updateState: { _ in })
    }

    private static func data(_ name: String) -> Data? {
        if let data = stickers.with({ $0[name] }) { return data }
        guard let data = LocalBundleResources.bytes(name: name, ext: "tgs") else { return nil }
        _ = stickers.modify { var d = $0; d[name] = data; return d }
        return data
    }
}
