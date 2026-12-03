import Cocoa
import LoomUI
import TelegramMedia

final class ChatListLoomRevealIcon {
    private let layer = CALayer()
    private let animation: LottieAnimation
    private var player: AnimationPlayerContext?
    private var generation = 0

    static func make(action: String, color: CGColor, maxSide: CGFloat, displayScale: CGFloat) -> LoomRevealIcon? {
        guard let spec = ChatListRevealKey.actions[action]?.animation,
              let url = Bundle.main.url(forResource: spec.name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let naturalSide = 66 * 0.8 * spec.scale
        let side = naturalSide > maxSide ? floor(maxSide * 1.5 * displayScale) / displayScale : naturalSide
        let size = CGSize(width: side, height: side)
        let tint = NSColor(cgColor: color)?.usingColorSpace(.deviceRGB) ?? .black
        let colors = spec.keysToColor.map { LottieColor(keyPath: $0, color: tint) }
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(spec.name), size: size, backingScale: Int(displayScale)), cachePurpose: .none,
                                        playPolicy: .framesCount(1), maximumFps: 60, colors: colors, runOnQueue: .mainQueue())
        let icon = ChatListLoomRevealIcon(animation: animation, size: size, flipped: spec.flip)
        return LoomRevealIcon(layer: icon.layer, size: size, verticalOffset: (6 + spec.offset) * side / 56, setPlaying: icon.setPlaying)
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
