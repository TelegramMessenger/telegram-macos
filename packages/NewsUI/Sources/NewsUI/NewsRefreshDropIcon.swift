import Colors
import Cocoa
import LoomCore
import LoomUI
import LocalAnimations
import TelegramMedia
import TelegramTheme

enum NewsRefreshDropMedia {
    static let layers: LoomHostedLayerFactory = { element in
        switch element.style.image {
        case "news-drop:rest":
            return NewsRefreshDropLayer(popping: false)
        case "news-drop:pop":
            return NewsRefreshDropLayer(popping: true)
        default:
            return nil
        }
    }
}

private final class NewsRefreshDropLayer: LoomHostedLayer {
    private static let popFrames: ClosedRange<Int32> = 0 ... 53
    private static let restFrame: Int32 = 179

    let layer = CALayer()
    let playsMedia = true
    private let popping: Bool
    private var context: AnimationPlayerContext?
    private var size = CGSize.zero
    private var scale: CGFloat = 0
    private var tint = PlatformColor.clear
    private var playable = false
    private var playbackRevision = 0

    init(popping: Bool) {
        self.popping = popping
        layer.actions = ["contents": NSNull()]
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme loomTheme: LoomTheme) {
        let tint = element.style.foreground.flatMap { PlatformColor(loomTheme.color($0, default: "accent")) } ?? theme.colors.accent
        guard self.size != size || self.scale != scale || self.tint != tint else {
            return
        }
        self.size = size
        self.scale = scale
        self.tint = tint
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        updatePlayback()
    }

    private func updatePlayback() {
        playbackRevision += 1
        guard playable, size.width > 0, size.height > 0, scale > 0, let data = LocalAnimatedSticker.news_drop.data else {
            context = nil
            return
        }
        let revision = playbackRevision
        let colors = [LottieColor(keyPath: "", color: tint)]
        let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.news_drop.rawValue), size: size, backingScale: Int(scale), colors: colors)
        let policy: LottiePlayPolicy = popping ? .loopAt(firstStart: 0, range: Self.popFrames) : .toEnd(from: Self.restFrame)
        let animation = LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: policy, colors: colors)
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.playbackRevision == revision else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}
