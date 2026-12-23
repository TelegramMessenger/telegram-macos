import Colors; import Foundation; import LoomAppKit
import PlatformServices
import LoomUI
import LottiePlayer

final class ChatListLoomRevealIcon {
    private let layer = CALayer()
    private let animation: LottieAnimation
    private var player: AnimationPlayerContext?
    private var generation = 0

    static func make(action: String, color: CGColor, maxSide: CGFloat, displayScale: CGFloat) -> LoomRevealIcon? {
        let spec = ChatListSlots(ChatListShell().decide("swipeIcon", .string(action), .double(Double(maxSide)), .double(Double(displayScale))))
        let name = spec.text("name")
        let side = spec.number("side")
        guard name.hasPrefix("anim_"), !name.contains("/"), side > 0, side <= 128,
              let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let size = CGSize(width: side, height: side)
        let tint = PlatformColor(color).sRGB
        let key = spec.text("tint")
        let colors = key.isEmpty ? [] : [LottieColor(keyPath: key, color: tint)]
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(name), size: size, backingScale: Int(displayScale)), cachePurpose: .none,
                                        playPolicy: .framesCount(1), maximumFps: 60, colors: colors, runOnQueue: .mainQueue())
        let icon = ChatListLoomRevealIcon(animation: animation, size: size, flipped: spec["flip"])
        return LoomRevealIcon(layer: icon.layer, size: size, verticalOffset: spec.number("verticalOffset"), setPlaying: icon.setPlaying)
    }

    private init(animation: LottieAnimation, size: CGSize, flipped: Bool) {
        self.animation = animation
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
        if flipped { layer.setAffineTransform(CGAffineTransform(scaleX: 1, y: -1)) }
        setPlaying(false)
    }

    private func setPlaying(_ playing: Bool) {
        generation += 1
        let request = generation
        let animation = playing ? animation.withUpdatedPolicy(.toEnd(from: 1)) : animation
        player = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}
