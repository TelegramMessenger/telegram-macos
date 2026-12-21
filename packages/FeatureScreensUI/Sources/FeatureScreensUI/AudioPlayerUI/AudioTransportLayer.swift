import Cocoa
import TelegramMedia
import LocalAnimations
import LoomCore
import LoomUI
import SwiftSignalKit
import LottiePlayer

final class AudioTransportLayer: LoomHostedLayer {
    let layer = CALayer()
    private let renderSize: CGSize
    private var sticker: LocalAnimatedSticker?, animation: LottieAnimation?, context: AnimationPlayerContext?
    private var color: NSColor?
    private var scale: CGFloat = 0
    private var pending: (animated: Bool, isNewSticker: Bool)?
    private var generation = 0
    init(renderSize: CGSize) {
        self.renderSize = renderSize
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
    }
    func setStatus(_ status: APController.State.Status, animated: Bool) {
        guard let next = AudioTransportPlayback.sticker(for: status), sticker != next else { return }
        let isNewSticker = animation?.key.key != .bundle(next.rawValue)
        sticker = next
        play(animated: animated, isNewSticker: isNewSticker)
    }

    func stop() {
        generation += 1
        (sticker, animation) = (nil, nil)
        (context, pending) = (nil, nil)
        layer.contents = nil
    }
    func hosted(in view: NSView?) {
        if view == nil { stop() }
    }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = NSColor(cgColor: theme.color(nil, default: "text")) ?? .textColor
        let changed = self.color != color || self.scale != scale
        self.color = color
        if self.scale != scale {
            self.scale = scale
            layer.contentsScale = scale
        }
        guard sticker != nil else { return }
        if let pending { play(animated: pending.animated, isNewSticker: pending.isNewSticker) } else if changed { play(animated: false, isNewSticker: false) }
    }

    private func play(animated: Bool, isNewSticker: Bool) {
        generation += 1
        guard let sticker, let color, scale > 0, let data = sticker.data else { return pending = (animated, isNewSticker) }
        pending = nil
        let current, total: Int32
        if isNewSticker {
            current = context?.currentFrame ?? 0
            total = context?.totalFrames ?? 0
        } else {
            current = 0
            total = context?.currentFrame ?? 0
        }
        let start = AudioTransportPlayback.startFrame(animated: animated, isNewSticker: isNewSticker, currentFrame: current, totalFrames: total)
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(sticker.rawValue), size: renderSize, backingScale: Int(scale)), cachePurpose: .none, playPolicy: .toEnd(from: start), colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue())
        self.animation = animation
        let revision = generation
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            let apply = {
                guard let self, self.generation == revision else { return }
                self.layer.contents = image
            }
            if Thread.isMainThread { apply() } else { Queue.mainQueue().async(apply) }
        }, release: {}, updateState: { _ in })
    }
}
