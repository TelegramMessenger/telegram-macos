import FeatureNavigation
import TelegramMedia

func installMediaRenderHooks() {
    var hooks = AppHooks.media { appDelegate?.currentApplicationContext?.context }
    hooks.makeLottieRendererFromData = { data, fitz, maxSize in
        LottieRenderHooks.shared.makeRendererFromData(data, fitz, maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }
    MediaRenderHooks.install(hooks)
}
