import Colors
import Foundation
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

private final class NewsRefreshDropLayer: LoomHostedArtwork {
    private let player = LottieLayerPlayer(frame: .zero)
    private let policy: LottiePlayPolicy
    private var playback = NewsDropPlayback<PlatformColor>()

    init(popping: Bool) {
        policy = popping ? .loopAt(firstStart: 0, range: 0 ... 53) : .toEnd(from: 179)
        super.init(player.layer)
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme) {
        let tint = element.style.foreground.flatMap { PlatformColor(loomTheme.color($0, default: "accent")) } ?? theme.colors.accent
        playback.configure(size: size, scale: scale, tint: tint)
        playbackChanged()
    }

    override func playbackChanged() {
        guard playback.update(visible: isPlayable) else { return }
        guard let request = playback.current, let data = LocalAnimatedSticker.news_drop.data else {
            _ = playback.update(visible: false)
            player.set(nil)
            return
        }
        let colors = [LottieColor(keyPath: "", color: request.tint)]
        let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.news_drop.rawValue), size: request.size,
                                         backingScale: request.scale, colors: colors)
        player.layer.bounds = CGRect(origin: .zero, size: request.size)
        player.set(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: policy, colors: colors), reset: true)
    }
}
