import AppWiring
import CodeHighlightXPC
import DocumentXPC
import ImageDecodeXPC
import LockdownDialogs
import LoomUI
import LottieRenderXPC
import MediaDecodeXPC
import SceneEffects

func installLottieRenderHooks() {
    LockdownDialogsHooks.startRadialDust = { panel, host, originView, origin, backdrop, prepareFallback, done in
        guard let panel = panel.appKitView, let host = host.appKitView, let originView = originView.appKitView, let backdrop = backdrop.appKitView else { done(); return {} }
        let effect = RadialDustView(panel: panel, host: host, originView: originView, origin: origin, prepareFallback: prepareFallback)
        effect.start(backdrop: backdrop, completion: done)
        return {
            effect.cancel()
        }
    }
    DocumentClient.log = AppServiceLog.limited("DocumentService")
    ImageDecodeClient.defaultLog = AppServiceLog.limited("ImageDecodeService")
    MediaDecodeClient.log = AppServiceLog.limited("MediaDecodeService")
    CodeHighlightClient.log = AppServiceLog.limited("CodeHighlightService")
    LottieRenderPool.install(log: { AppServiceLog.write("LottieRender", $0) }).prewarm()
}
