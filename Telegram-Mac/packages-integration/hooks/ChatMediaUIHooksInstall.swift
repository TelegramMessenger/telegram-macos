import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import TelegramComponents
import InputDataUI
import ModelPreviewUI
import ModelPreviewCore
import EntertainmentUI
import ExternalVideoUtils
import GalleryUI

extension ModelPreviewBubbleView: @retroactive ChatModelPreviewView {

}

private func mapChatMediaStickerPackPreviewSource(_ source: ChatMediaStickerPackPreviewSource) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(reference):
        return .stickers(reference)
    case let .emoji(reference):
        return .emoji(reference)
    }
}

func installChatMediaUIHooks() {
    var hooks = ChatMediaUIHooks(getAudioPlayer: { context in
        return (context as? AccountContext)?.sharedContext.getAudioPlayer()
    }, showQuickLookPreview: { context, media, stableId, delegate in
        #if DEBUG
        if LoomDebugPreview.canOpen(media), let context = context as? AccountContext {
            LoomDebugPreview.open(context: context, media: media)
            return
        }
        #endif
        QuickLookPreview.current.show(context: context as! AccountContext, with: media, stableId: stableId, delegate)
    }, makeStickerPackPreview: { context, peerId, references in
        return StickerPackPreviewModalController(context as! AccountContext, peerId: peerId, references: references.map(mapChatMediaStickerPackPreviewSource))
    })
    hooks.makeStickerPackPreviewWithContext = { context, peerId, references, analyticsContext in
        return StickerPackPreviewModalController(context, peerId: peerId, references: references.map(mapChatMediaStickerPackPreviewSource), analyticsContext: analyticsContext)
    }
    ChatMediaUIHooks.install(hooks)
    ChatMediaUIHooks.isExternalVideoPlayable = { content in
        return ExternalVideoLoader.isPlayable(content)
    }
    ChatMediaUIHooks.externalVideoPlayIcon = { content in
        return ExternalVideoLoader.playIcon(content)
    }
    ChatMediaUIHooks.externalVideoIsFetching = { content in
        return sharedVideoLoader.status(for: content)
            |> map { status in
                if case .fetching? = status {
                    return true
                }
                return false
            }
            |> `catch` { _ in .single(false) }
    }
    ChatMediaUIHooks.fetchExternalVideo = { content in
        _ = sharedVideoLoader.fetch(for: content).start()
    }
    installChatModelPreviewHooks()
    ChatComponentsHooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
    ChatComponentsHooks.makeSendingClockProgress = { frame, face, hour, minute in
        let view = SendingClockProgress(frame: frame)
        view.set(frame: face, hour: hour, minute: minute)
        return view
    }
}

private func installChatModelPreviewHooks() {
    ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, mimeType, fileSize in
        return ModelPreviewStore.shared.canPreview(fileName: fileName, mimeType: mimeType, fileSize: fileSize)
    }, makeView: {
        return ModelPreviewBubbleView(frame: .zero)
    }, open: { request in
        let viewer = ModelViewerRequest(path: request.path, fileName: request.fileName, mimeType: request.mimeType, fileSize: request.fileSize, canOpenExternally: request.canOpenExternally, showInFinder: request.showInFinder, saveAs: request.saveAs)
        if let controller = LoomScreens.modal("model.viewer", environment: telegramLoomUI, native: ["request": viewer]) {
            showModal(with: controller, for: request.window, morphSource: request.morphSource)
        }
    }))
}
