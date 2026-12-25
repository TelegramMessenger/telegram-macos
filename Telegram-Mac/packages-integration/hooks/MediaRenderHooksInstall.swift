import InputDataUI
import FeatureNavigation
import TelegramMedia
import LockdownDialogs
import ChatListUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import EntertainmentUI

extension DownloadedMediaStoreManagerImpl: @retroactive DownloadedMediaStoreManager {}

private func fetchManagerCategory(_ category: MediaFetchCategory) -> FetchManagerCategory {
    switch category {
    case .image: return .image
    case .file: return .file
    case .voice: return .voice
    case .animation: return .animation
    }
}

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
    }, interactivelyFetched: { context, category, messageId, mediaReference, resourceReference, ranges, statsCategory, userInitiated in
        guard let fetchManager = accountFetchManager(for: context) else { return .complete() }
        return fetchManager.interactivelyFetched(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), mediaReference: mediaReference, resourceReference: resourceReference, ranges: ranges, statsCategory: statsCategory, elevatedPriority: false, userInitiated: userInitiated, priority: .userInitiated)
    }, cancelInteractiveFetches: { context, category, messageId, resource in
        accountFetchManager(for: context)?.cancelInteractiveFetches(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: resource)
    }, toggleInteractiveFetchPaused: { context, resourceId, isPaused in
        accountFetchManager(for: context)?.toggleInteractiveFetchPaused(resourceId: resourceId, isPaused: isPaused)
    }, fetchStatus: { context, category, messageId, resource in
        guard let fetchManager = accountFetchManager(for: context) else { return .single(.Local) }
        return fetchManager.fetchStatus(category: fetchManagerCategory(category), location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: resource)
    }, presentStickerPreview: { source, window, context, initial, tracksPress in
        QuickPreviewPlayback.present(source, window: window, context: context, initial: initial, tracksPress: tracksPress)
    }, makeLottieRendererFromData: { data, fitz, maxSize in
        LottieRenderHooks.shared.makeRendererFromData(data, fitz, maxSize).map { r in
            MediaLottieRenderer(endFrame: { r.endFrame() }, renderFrameIfPossible: { r.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
        }
    }))
}
