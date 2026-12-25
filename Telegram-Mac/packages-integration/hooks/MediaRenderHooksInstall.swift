import FeatureNavigation
import TelegramMedia
import LottiePlayer
import LottieRenderXPC

func installMediaRenderHooks() {
    var hooks = AppHooks.media { appDelegate?.currentApplicationContext?.context }
    hooks.makeLottieRendererFromData = { data, fitz, maxSize in
        LottieRemoteHooks.makeRenderer(data, fitzModifier: fitz, maximumOutputSize: maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }
    MediaRenderHooks.install(hooks)
}
