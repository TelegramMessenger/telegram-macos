import InputDataUI
import FeatureNavigation
import TelegramMedia
import LockdownDialogs
import ChatListUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import EntertainmentUI
import LottiePlayer
import LottieRenderXPC

func installMediaRenderHooks() {
    MediaRenderHooks.install(MediaRenderHooks(interactiveSymbolData: { baseSymbol, synchronous in
        appDelegate?.currentApplicationContext?.context.diceCache.interactiveSymbolData(baseSymbol: baseSymbol, synchronous: synchronous) ?? .complete()
    }, savePanel: { path, ext, window, defaultName in
        FeatureFilePanelsHooks.savePanel(file: path, ext: ext, for: window, defaultName: defaultName)
    }, showSavedPathSuccess: { FeatureFilePanelsHooks.showSavedPathSuccess($0) }, activeWindow: { mainWindow }, confirmLockdownCategory: { window, category, scope, title, information, action, blockedInformation, useLoomCaption, completion in
        confirmLockdownCategory(for: window, category: category, scope: scope, title: title, information: information, action: action, blockedInformation: blockedInformation, useLoomCaption: useLoomCaption, completion: completion)
    }, alert: { window, info in
        LoomAppUI.info(info, for: window)
    }, toast: { window, text, button, callback in
        LoomAppUI.toast(text, button: button, for: window, callback: callback.map { action in { _ in action() } })
    }, presentStickerPreview: { source, window, context, initial, tracksPress in
        QuickPreviewPlayback.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, makeLottieRendererFromData: { data, fitz, maxSize in
        LottieRemoteHooks.makeRenderer(data, fitzModifier: fitz, maximumOutputSize: maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }))
}
